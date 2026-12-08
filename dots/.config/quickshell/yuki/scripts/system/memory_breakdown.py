#!/usr/bin/env python3
"""Where the memory in use went, as the kernel and its drivers account for it.

A system monitor shows memory in use as one figure, and its list of processes
adds up to far less: on a machine with integrated graphics and zram, most of
the difference is in two places no process list shows. The graphics driver
keeps every buffer it hands out, and a pool of freed pages besides, in memory
taken straight from the system, and zram keeps the swap it compresses in
memory too. Neither is any process's, and neither has a line of its own in
/proc/meminfo: both are what is left over once the lines there are added up.

    memory_breakdown.py [SECONDS]

Prints one line of JSON every SECONDS, three by default, in KiB:

    used       in use, as a monitor reckons it: MemTotal less MemAvailable
    programs   what processes hold themselves, AnonPages and Shmem
    graphics   the graphics driver's buffers and its pool, the part of the
               leftover zram does not explain
    swap       what zram takes to keep what it holds, and how much it holds
    kernel     the kernel's own: unreclaimable slab, stacks, page tables,
               vmalloc, per-CPU areas
    other      the rest of what is in use: cache that cannot be dropped now,
               and whatever the lines above miss
    top        the programs holding the most, as name, app id or empty, KiB.
               An application started in a unit of its own counts once, every
               process of it together, by the app id the unit is named after.
               Anything else is counted by the program it runs, the name of
               its executable, so a browser's content processes, each named
               for its role, count with it: a terminal's unit
               holds whatever runs in it, and the compositor's whatever it
               started without one of its own.

Runs until its output is closed. Reads only /proc/meminfo, the zram devices'
mm_stat, the control groups' memory.stat and processes' status, all of which
any user may read.
"""

import json
import os
import sys
import time

CGROUP_ROOT = "/sys/fs/cgroup"
TOP = 5


def meminfo():
    fields = {}
    with open("/proc/meminfo") as handle:
        for line in handle:
            key, _, value = line.partition(":")
            fields[key] = int(value.split()[0])
    return fields


def zram():
    """KiB zram takes in memory, and KiB of swap it holds, over every device."""
    taken = held = 0
    try:
        devices = [name for name in os.listdir("/sys/block") if name.startswith("zram")]
    except OSError:
        return 0, 0
    for device in devices:
        try:
            with open(f"/sys/block/{device}/mm_stat") as handle:
                values = [int(part) for part in handle.read().split()]
        except (OSError, ValueError):
            continue
        # orig_data_size, compr_data_size, mem_used_total, in bytes.
        if len(values) >= 3:
            held += values[0] // 1024
            taken += values[2] // 1024
    return taken, held


def breakdown():
    m = meminfo()
    get = lambda key: m.get(key, 0)
    used = get("MemTotal") - get("MemAvailable")
    programs = get("AnonPages") + get("Shmem")
    kernel = (get("SUnreclaim") + get("KernelStack") + get("PageTables") + get("SecPageTables")
              + get("VmallocUsed") + get("Percpu"))
    listed = (get("MemFree") + get("Buffers") + get("Cached") + get("AnonPages") + get("Slab")
              + get("KernelStack") + get("PageTables") + get("SecPageTables") + get("VmallocUsed")
              + get("Percpu") + get("SwapCached"))
    leftover = max(0, get("MemTotal") - listed)
    swap_taken, swap_held = zram()
    graphics = max(0, leftover - swap_taken)
    other = max(0, used - programs - kernel - swap_taken - graphics)
    return {
        "used": used,
        "total": get("MemTotal"),
        "programs": programs,
        "graphics": graphics,
        "swap": swap_taken,
        "swapHeld": swap_held,
        "kernel": kernel,
        "other": other,
    }


def unescape(text):
    """systemd writes a dash inside a name as \\x2d."""
    return text.replace("\\x2d", "-")


def app_id(unit):
    """The application a unit runs, for units named after the XDG scheme, else empty.

    app-<launcher>-<app id>-<random>.scope and app-<launcher>-<app id>@<random>.service,
    the launcher part optional.
    """
    if not unit.startswith("app-"):
        return ""
    name = unit[len("app-"):]
    if name.endswith(".scope"):
        name = name[: -len(".scope")]
        name = name.rsplit("-", 1)[0] if "-" in name else name
    elif name.endswith(".service"):
        name = name[: -len(".service")].split("@", 1)[0]
    else:
        return ""
    # A launcher is a plain word. An app id is reverse DNS, and some carry a
    # dash of their own that systemd was not told to escape.
    launcher, dash, rest = name.partition("-")
    if dash and rest and "." not in launcher:
        name = rest
    return unescape(name)


def resident(path):
    """KiB a control group holds in memory itself: anon and shmem."""
    try:
        with open(f"{path}/memory.stat") as handle:
            stats = dict(line.split() for line in handle)
    except (OSError, ValueError):
        return 0
    return (int(stats.get("anon", 0)) + int(stats.get("shmem", 0))) // 1024


def program(pid, name):
    """The executable a process runs, by file name, or its own name where that cannot be read."""
    try:
        target = os.readlink(f"/proc/{pid}/exe")
    except OSError:
        return name
    # An executable replaced since it was started, by an update say.
    if target.endswith(" (deleted)"):
        target = target[: -len(" (deleted)")]
    base = os.path.basename(target)
    # One kept under its version number, as some self-updating tools keep
    # theirs, says more by the name it runs under.
    if not any(char.isalpha() for char in base):
        return name
    return base


def processes(path):
    """(program, KiB held in memory itself) of every process in a control group."""
    try:
        with open(f"{path}/cgroup.procs") as handle:
            pids = handle.read().split()
    except OSError:
        return
    for pid in pids:
        try:
            with open(f"/proc/{pid}/status") as handle:
                fields = dict(line.split(":", 1) for line in handle if ":" in line)
        except (OSError, ValueError):
            continue
        held = sum(int(fields.get(key, "0 kB").split()[0]) for key in ("RssAnon", "RssShmem"))
        if held > 0:
            yield program(pid, fields.get("Name", "?").strip()), held


def leaves(root):
    """Every control group with no groups under it, where processes live."""
    for folder, subfolders, _ in os.walk(root):
        groups = [name for name in subfolders if os.path.isfile(os.path.join(folder, name, "cgroup.procs"))]
        if not groups and folder != root:
            yield folder


def top_programs():
    apps = {}
    named = {}
    for path in leaves(CGROUP_ROOT):
        app = app_id(os.path.basename(path))
        if app:
            apps[app] = apps.get(app, 0) + resident(path)
            continue
        for name, held in processes(path):
            named[name] = named.get(name, 0) + held
    found = [{"name": app, "app": app, "kb": held} for app, held in apps.items() if held > 0]
    found += [{"name": name, "app": "", "kb": held} for name, held in named.items()]
    found.sort(key=lambda entry: -entry["kb"])
    return found[:TOP]


def main():
    interval = float(sys.argv[1]) if len(sys.argv) > 1 else 3.0
    interval = min(60.0, max(0.5, interval))
    while True:
        reading = breakdown()
        reading["top"] = top_programs()
        try:
            print(json.dumps(reading), flush=True)
        except BrokenPipeError:
            return 0
        time.sleep(interval)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(0)
