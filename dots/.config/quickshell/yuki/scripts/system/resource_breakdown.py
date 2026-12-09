#!/usr/bin/env python3
"""What is behind each of the performance readings: where the memory in use
went, and which programs keep the processor and the graphics card busy.

Memory first. A system monitor shows memory in use as one figure, and its list
of processes adds up to far less: on a machine with integrated graphics and
zram, most of the difference is in two places no process list shows. The
graphics driver keeps every buffer it hands out, and a pool of freed pages
besides, in memory taken straight from the system, and zram keeps the swap it
compresses in memory too. Neither is any process's, and neither has a line of
its own in /proc/meminfo: both are what is left over once the lines there are
added up.

    resource_breakdown.py [SECONDS]

Prints one line of JSON every SECONDS, three by default. Amounts in KiB:

    used       in use, as a monitor reckons it: MemTotal less MemAvailable
    total      MemTotal
    programs   what processes hold themselves, AnonPages and Shmem
    graphics   the graphics driver's buffers and its pool, the part of the
               leftover zram does not explain
    swap       what zram takes to keep what it holds
    swapHeld   how much it holds
    kernel     the kernel's own: unreclaimable slab, stacks, page tables,
               vmalloc, per-CPU areas
    other      the rest of what is in use: cache that cannot be dropped now,
               and whatever the lines above miss

and three lists of the programs at the top, each entry { name, app, value }:

    memoryTop  KiB held in memory itself
    cpuTop     share of the whole processor, all of its cores, from 0 to 1,
               since the reading before, the first over a short span measured
               before it, so it is there as soon as anything is
    gpuTop     share of the graphics card's busiest engine, from 0 to 1, as
               gpu_busy.py reckons the card's own, over the same spans

A program is an application started in a unit of its own, every process of it
together, by the app id the unit is named after. Anything else counts by the
executable it runs, so a browser's content processes, each named for its role,
count with it: a terminal's unit holds whatever runs in it, and the
compositor's whatever it started without a unit of its own. A script counts by
its own name rather than its interpreter's, and one program counted both ways
is one entry. This helper leaves itself out.

Runs until its output is closed. Reads only what any user may: /proc/meminfo,
the zram devices' mm_stat, the control groups, and the processes' status, stat
and DRM fdinfo.
"""

import json
import os
import sys
import time

# gpu_busy.py, beside this file. Isolated mode leaves this directory off the path.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gpu_busy  # noqa: E402

CGROUP_ROOT = "/sys/fs/cgroup"
MEMORY_TOP = 4
BUSY_TOP = 8
# What the first reading of who is busy is measured over. The helper runs only
# while the readings are on screen, and a first reading with nothing to compare
# with left them saying they were still measuring for a whole interval.
FIRST_SPAN = 0.5
HERTZ = os.sysconf("SC_CLK_TCK")
CORES = os.cpu_count() or 1
SELF = str(os.getpid())
# Programs that run another script: named after what they run. Not java, whose
# first plain argument is as often the value of an option, a class path say.
INTERPRETERS = ("python", "node", "perl", "ruby", "bash", "sh", "dash", "zsh", "fish", "lua")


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


def memory():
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


def leaves(root):
    """Every control group with no groups under it, where processes live."""
    for folder, subfolders, _ in os.walk(root):
        groups = [name for name in subfolders if os.path.isfile(os.path.join(folder, name, "cgroup.procs"))]
        if not groups and folder != root:
            yield folder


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
    if base.rstrip("0123456789.").startswith(INTERPRETERS):
        return script(pid) or base
    # The shell's binary goes by both names, and a copy started from a
    # terminal is the same program as the one started in its own unit.
    if base == "qs":
        return "quickshell"
    return base


def script(pid):
    """The file an interpreter was given to run, by name, or empty when it was given none."""
    try:
        with open(f"/proc/{pid}/cmdline", "rb") as handle:
            arguments = handle.read().split(b"\0")[1:]
    except OSError:
        return ""
    for argument in arguments:
        text = argument.decode(errors="replace")
        if text and not text.startswith("-"):
            return os.path.basename(text)
        if text == "-c":
            return ""
    return ""


def status(pid):
    try:
        with open(f"/proc/{pid}/status") as handle:
            return dict(line.split(":", 1) for line in handle if ":" in line)
    except (OSError, ValueError):
        return None


def cpu_ticks(pid):
    try:
        with open(f"/proc/{pid}/stat") as handle:
            fields = handle.read().rsplit(")", 1)[1].split()
        return int(fields[11]) + int(fields[12])
    except (OSError, ValueError, IndexError):
        return None


def survey():
    """Who every process belongs to, and what each program holds in memory.

    Returns (owner, held): pid -> (name, app id or empty), and
    (name, app id) -> KiB.
    """
    owner = {}
    held = {}
    for path in leaves(CGROUP_ROOT):
        try:
            with open(f"{path}/cgroup.procs") as handle:
                pids = handle.read().split()
        except OSError:
            continue
        app = app_id(os.path.basename(path))
        if app:
            key = (app, app)
            held[key] = held.get(key, 0) + resident(path)
            for pid in pids:
                owner[pid] = key
            continue
        for pid in pids:
            if pid == SELF:
                continue
            fields = status(pid)
            if fields is None:
                continue
            key = (program(pid, fields.get("Name", "?").strip()), "")
            owner[pid] = key
            kb = sum(int(fields.get(name, "0 kB").split()[0]) for name in ("RssAnon", "RssShmem"))
            held[key] = held.get(key, 0) + kb
    return owner, held


def top(totals, count):
    # By name: the same program found as an application in one place and by its
    # executable in another, a second copy of the shell say, is one entry.
    merged = {}
    for (name, app), value in totals.items():
        entry = merged.setdefault(name, {"name": name, "app": "", "value": 0})
        entry["value"] += value
        entry["app"] = entry["app"] or app
    ranked = sorted((entry for entry in merged.values() if entry["value"] > 0), key=lambda entry: -entry["value"])
    return ranked[:count]


def gpu_by_pid(files, before, after, seconds):
    """pid -> share of the busiest engine since the reading before, over the clients it holds."""
    client_pid = {}
    for pid, fd in files:
        try:
            with open(f"/proc/{pid}/fdinfo/{fd}") as handle:
                text = handle.read()
        except OSError:
            continue
        for line in text.splitlines():
            if line.startswith("drm-client-id:"):
                client_pid.setdefault(line.split(":", 1)[1].strip(), pid)
                break
    result = {}
    for client in after:
        pid = client_pid.get(client)
        if pid is None or client not in before:
            continue
        shares = gpu_busy.shares({client: before[client]}, {client: after[client]}, seconds)
        if shares:
            engines = result.setdefault(pid, {})
            for engine, share in shares.items():
                engines[engine] = engines.get(engine, 0.0) + share
    return {pid: max(engines.values()) for pid, engines in result.items()}


def main():
    interval = float(sys.argv[1]) if len(sys.argv) > 1 else 3.0
    interval = min(60.0, max(0.5, interval))
    owner, _ = survey()
    ticks_before = {pid: t for pid in owner if (t := cpu_ticks(pid)) is not None}
    files = gpu_busy.drm_files()
    scanned = time.monotonic()
    accounts_before = gpu_busy.read_accounts(files)
    then = time.monotonic()
    time.sleep(FIRST_SPAN)
    while True:
        owner, held = survey()
        reading = memory()
        reading["memoryTop"] = top(held, MEMORY_TOP)

        now = time.monotonic()
        seconds = max(1e-3, now - then)
        ticks = {pid: t for pid in owner if (t := cpu_ticks(pid)) is not None}
        busy = {}
        for pid, t in ticks.items():
            spent = t - ticks_before.get(pid, t)
            if spent > 0:
                key = owner[pid]
                busy[key] = busy.get(key, 0.0) + spent / HERTZ / seconds / CORES
        reading["cpuTop"] = top(busy, BUSY_TOP)
        ticks_before = ticks

        if now - scanned >= gpu_busy.RESCAN_SECONDS:
            files = gpu_busy.drm_files()
            scanned = now
        accounts = gpu_busy.read_accounts(files)
        engines = {}
        for pid, share in gpu_by_pid(files, accounts_before, accounts, seconds).items():
            key = owner.get(pid, (program(pid, (status(pid) or {}).get("Name", "?").strip()), ""))
            engines[key] = engines.get(key, 0.0) + share
        reading["gpuTop"] = top({key: min(1.0, value) for key, value in engines.items()}, BUSY_TOP)
        accounts_before = accounts
        then = now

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
