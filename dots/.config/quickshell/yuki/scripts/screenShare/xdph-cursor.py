#!/usr/bin/env python3
"""Whether a shared screen shows the pointer, as xdph is told in xdph.conf.

xdg-desktop-portal-hyprland draws the pointer into a screen cast when the
program asking for it says so, and the picker has no say in it: its answer
carries the source and nothing else. A program that says nothing, Vesktop
among them, gets what `screencopy:cursor_mode` sets, and with it unset the
pointer is left out. So the one place a person can decide this is that key.

xdph reads its configuration once, at start, so a value written here is in
force only from its next start. `status` says whether that has happened yet.

    status          print JSON: mode, path, pending, running, sharing
    set <mode>      write the mode, "shown" or "hidden"
"""

import json
import os
import re
import subprocess
import sys
from pathlib import Path

UNIT = "xdg-desktop-portal-hyprland.service"
# xdph's own numbers: 0 leaves it to the program, 1 hides, 2 draws it in.
MODES = {"shown": 2, "hidden": 1}
KEY = re.compile(r"^(\s*)(screencopy:)?cursor_mode\s*=.*$", re.MULTILINE)
BLOCK = re.compile(r"^\s*screencopy\s*\{[^\n]*\n", re.MULTILINE)


def config_path() -> Path:
    base = os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
    return Path(base) / "hypr" / "xdph.conf"


def read_mode(text: str) -> int:
    found = KEY.search(text)
    if not found:
        return 0
    value = found.group(0).split("=", 1)[1].split("#", 1)[0].strip()
    return int(value) if value.isdigit() else 0


def write_mode(path: Path, mode: int) -> None:
    text = path.read_text(encoding="utf-8") if path.is_file() else ""
    line = f"cursor_mode = {mode}"
    if KEY.search(text):
        # Every occurrence, in place: xdph takes the last one, this reads the
        # first, and the two must not disagree.
        text = KEY.sub(lambda m: f"{m.group(1)}{m.group(2) or ''}{line}", text)
    elif (block := BLOCK.search(text)) is not None:
        text = text[:block.end()] + f"    {line}\n" + text[block.end():]
    else:
        if text and not text.endswith("\n"):
            text += "\n"
        if text:
            text += "\n"
        text += f"screencopy {{\n    {line}\n}}\n"
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(text, encoding="utf-8")
    temporary.replace(path)


def portal_started_at() -> float | None:
    """When the running xdph started, in seconds since the epoch, or None if it is not running."""
    try:
        pid = subprocess.run(["systemctl", "--user", "show", "-p", "MainPID", "--value", UNIT],
                             capture_output=True, text=True, timeout=5).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return None
    if not pid.isdigit() or pid == "0":
        return None
    try:
        # Field 22 of stat, counted after the command name, which may hold spaces.
        fields = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
        ticks = int(fields[19])
        boot = next(int(line.split()[1]) for line in Path("/proc/stat").read_text().splitlines() if line.startswith("btime "))
    except (OSError, ValueError, IndexError, StopIteration):
        return None
    return boot + ticks / os.sysconf("SC_CLK_TCK")


def sharing() -> bool:
    """Whether xdph is casting anything right now: each cast is a PipeWire node of its own."""
    try:
        listing = subprocess.run(["pw-cli", "ls", "Node"], capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return False
    return "xdph-streaming-" in listing


def status() -> dict:
    path = config_path()
    text = path.read_text(encoding="utf-8") if path.is_file() else ""
    mode = read_mode(text)
    started = portal_started_at()
    # Written after the portal started: on disk, not yet what it does. Second
    # precision is enough, a person does not toggle and restart in one second.
    pending = path.is_file() and started is not None and path.stat().st_mtime > started
    return {
        "mode": "shown" if mode == 2 else "hidden",
        "path": str(path),
        "pending": pending,
        "running": started is not None,
        "sharing": sharing(),
    }


def main() -> int:
    if len(sys.argv) == 2 and sys.argv[1] == "status":
        json.dump(status(), sys.stdout)
        sys.stdout.write("\n")
        return 0
    if len(sys.argv) == 3 and sys.argv[1] == "set" and sys.argv[2] in MODES:
        path = config_path()
        current = read_mode(path.read_text(encoding="utf-8")) if path.is_file() else 0
        if current != MODES[sys.argv[2]]:
            write_mode(path, MODES[sys.argv[2]])
        return 0
    sys.stderr.write(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main())
