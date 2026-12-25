"""The capture-report plugin: which programs take the screen from the compositor.

The compositor says the screen is being taken, and what of it, but not by whom.
The plugin names every program taking it whenever that changes, and again when
asked. A screen recorder on the bench stands in for any such program.
"""

import json
import signal
import subprocess
import time

from bench.bench import OUTPUT, wait_until
from bench.windows import Pointer


def capturers(bench, since):
    return [json.loads(event.data) for event in bench.events.since(since, "capturers")]


def test_a_recorder_is_named_while_it_records(bench, tmp_path):
    mark = bench.events.mark()
    recorder = subprocess.Popen(["wf-recorder", "-o", OUTPUT, "-f", str(tmp_path / "taken.mp4"), "-y"],
                                env=bench.environment(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        def named():
            lists = capturers(bench, mark)
            return next((entry for entries in lists for entry in entries if entry["pid"] == recorder.pid), None)
        entry = wait_until(named, timeout=5, what="the recorder to be named")
        assert entry["name"] == "wf-recorder"
        assert entry["type"] in ("monitor", "region")

        # A recorder is given a frame only as the screen changes, and Hyprland
        # calls the capture over after half a second without one. On a screen
        # that stands still it waits for the next, and is still named. The
        # compositor's own notice, which the nested one starts with, moves.
        bench.hyprctl("dismissnotify")
        time.sleep(2.5)
        assert any(e["pid"] == recorder.pid for e in capturers(bench, mark)[-1]), "dropped while the screen stood still"

        # Asked for again, as a shell that has just started does.
        asked = bench.events.mark()
        bench.eval("hl.plugin.capture_report.announce()")
        wait_until(lambda: any(e["pid"] == recorder.pid for entries in capturers(bench, asked) for e in entries),
                   what="the list to be told again")
    finally:
        recorder.send_signal(signal.SIGINT)
        try:
            recorder.wait(timeout=3)
        except subprocess.TimeoutExpired:
            recorder.kill()
            recorder.wait(timeout=5)

    # Told without being asked, though nothing in Hyprland says a program that
    # waited for a frame has gone.
    wait_until(lambda: all(e["pid"] != recorder.pid for e in capturers(bench, mark)[-1]),
               timeout=5, what="the recorder to be gone from the list")


def test_a_recorder_just_gone_is_not_named(bench, tmp_path):
    # Hyprland counts the capture as going on for half a second after its last
    # frame, the program gone or not, and keeps a pointer to the client that
    # is no longer there. Asked for the list then, the plugin read it.
    mark = bench.events.mark()
    recorder = subprocess.Popen(["wf-recorder", "-o", OUTPUT, "-f", str(tmp_path / "taken.mp4"), "-y"],
                                env=bench.environment(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    pointer = Pointer(bench)
    try:
        wait_until(lambda: any(e["pid"] == recorder.pid for entries in capturers(bench, mark) for e in entries),
                   timeout=5, what="the recorder to be named")
        # The pointer moving, so that frames are taken up to the end.
        for step in range(10):
            pointer.move(300 + 20 * step, 300)
            time.sleep(0.05)
        recorder.kill()
        recorder.wait(timeout=5)
        time.sleep(0.1)
        asked = bench.events.mark()
        bench.eval("hl.plugin.capture_report.announce()")
        assert wait_until(lambda: capturers(bench, asked), what="the list to be told")[0] == []
    finally:
        pointer.close()
        if recorder.poll() is None:
            recorder.kill()
            recorder.wait(timeout=5)
