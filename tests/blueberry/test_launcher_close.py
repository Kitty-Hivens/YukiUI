"""A closed launcher leaves nothing on the screen to take the pointer.

Kept ready, which it is unless switched off, the launcher is built a moment
after the shell comes up and never taken down: closed, its window is parked, a
point that takes no pointer. Not kept, it shows its way out and then unloads,
its window taking no pointer meanwhile. Its unloading
waits for the way out to reach its end, so a launcher closed in the moment it
opened, which never sets out at all, is checked as well as one closed after
showing.

Over a fullscreen window the compositor draws no layer, and need not give one
it covers any frames, so a way out run on frames can stop halfway there. The
launcher does not open over one, and closed under one it takes no clicks,
whatever its way out is doing. The bench does keep giving it frames, so the
second of these guards the clicks rather than showing the way out stopped.
"""

import time

import pytest

from bench.bench import OUTPUT, SHELL, wait_until
from bench.shell import Shell

PROBE = SHELL / "benchLauncherProbe.qml"
SOURCE = """import QtQuick
import Quickshell
import Quickshell.Io
import qs.core
import qs.blueberry
import qs.blueberry.launcher

// Written by tests/blueberry/test_launcher_close.py for a test run, and removed after it.
ShellRoot {
    ExLauncher {}
    IpcHandler {
        target: "launcherProbe"
        function ready(): bool {
            return Config.ready;
        }
        function keepReady(on: bool): void {
            Config.options.blueberry.keepReady = on;
        }
        // Opened and closed in one go, as a quick second press of Super does.
        function flick(): void {
            ExStates.launcherOpen = true;
            ExStates.launcherOpen = false;
        }
        function isOpen(): bool {
            return ExStates.launcherOpen;
        }
    }
}
"""


@pytest.fixture
def launcher(bench):
    shell = Shell(bench, probe=PROBE, source=SOURCE, ready=("launcherProbe", "ready"))
    try:
        shell.start()
        # Kept, whatever the test before left in the config: put back as its
        # probe was stopped, the setting did not always reach the file in time.
        wait_until(lambda: shell.call("launcherProbe", "ready") == "true", what="the config to be read")
        shell.call("launcherProbe", "keepReady", "true")
        yield shell
        assert not shell.errors(), "the shell reported errors:\n" + "\n".join(shell.errors())
    finally:
        try:
            shell.call("launcherProbe", "keepReady", "true")
        except Exception:
            pass
        shell.stop()
        shell.remove_probe()


@pytest.fixture
def unkept(launcher):
    launcher.call("launcherProbe", "keepReady", "false")
    wait_until(lambda: len(launcher_layers(launcher.bench)) == 0, timeout=3, what="the parked launcher to go")
    return launcher


def launcher_layers(bench) -> list[dict]:
    found = []
    for monitor in bench.json("layers").values():
        for layer in monitor["levels"].values():
            found += [surface for surface in layer if surface["namespace"] == "quickshell:launcher"]
    return found


def parked(bench) -> bool:
    layers = launcher_layers(bench)
    return len(layers) == 1 and layers[0]["w"] <= 1 and layers[0]["h"] <= 1


def full_screen(bench) -> bool:
    layers = launcher_layers(bench)
    return len(layers) == 1 and layers[0]["w"] > 1000 and layers[0]["h"] > 600


def test_a_kept_launcher_is_built_ahead_and_parked(bench, launcher):
    # Never opened, it is there all the same, as a point.
    wait_until(lambda: parked(bench), timeout=8, what="the launcher to be built ahead and parked")


def test_a_kept_launcher_closes_back_to_its_park(bench, launcher):
    wait_until(lambda: parked(bench), timeout=8, what="the launcher to be parked")
    launcher.call("search", "open")
    wait_until(lambda: full_screen(bench), timeout=3, what="the launcher to take the screen")
    time.sleep(0.5)
    launcher.call("search", "close")
    wait_until(lambda: parked(bench), timeout=3, what="the launcher to go back to its park")
    # And comes out of it again.
    launcher.call("search", "open")
    wait_until(lambda: full_screen(bench), timeout=3, what="the launcher to take the screen again")
    launcher.call("search", "close")
    wait_until(lambda: parked(bench), timeout=3, what="the launcher to be parked again")


def test_a_kept_launcher_closed_as_it_opened_goes_back_to_its_park(bench, launcher):
    wait_until(lambda: parked(bench), timeout=8, what="the launcher to be parked")
    launcher.call("launcherProbe", "flick")
    time.sleep(0.3)
    wait_until(lambda: parked(bench), timeout=3, what="the launcher to stay parked")


def test_a_kept_launcher_comes_back_after_the_screens_went_away(bench, launcher):
    # The compositor closes the layers of an output that goes, and a window it
    # closed is never shown again. Kept, the launcher would not open for good.
    wait_until(lambda: parked(bench), timeout=8, what="the launcher to be parked")
    try:
        bench.eval(f'hl.monitor({{ output = "{OUTPUT}", disabled = true }})')
        wait_until(lambda: OUTPUT not in [m["name"] for m in bench.monitors()], what="the only screen gone")
        time.sleep(1.0)
    finally:
        bench.reload()
        wait_until(lambda: [m["name"] for m in bench.monitors()] == [OUTPUT], what="the bench's screen back")
        bench.focus_output()
    wait_until(lambda: parked(bench), timeout=8, what="the launcher to be built again and parked")
    launcher.call("search", "open")
    wait_until(lambda: full_screen(bench), timeout=3, what="the launcher to take the screen")
    launcher.call("search", "close")
    wait_until(lambda: parked(bench), timeout=3, what="the launcher to be parked again")


def test_a_launcher_closed_after_showing_goes(bench, unkept):
    unkept.call("search", "open")
    wait_until(lambda: len(launcher_layers(bench)) == 1, what="the launcher to open")
    time.sleep(0.5)
    unkept.call("search", "close")
    wait_until(lambda: len(launcher_layers(bench)) == 0, timeout=3, what="the launcher's window to go")


def test_a_launcher_closed_as_it_opened_goes(bench, unkept):
    unkept.call("launcherProbe", "flick")
    time.sleep(0.3)
    wait_until(lambda: len(launcher_layers(bench)) == 0, timeout=3, what="the launcher's window to go")


def make_fullscreen(bench, window):
    bench.eval(f'hl.dispatch(hl.dsp.window.fullscreen({{ mode = "fullscreen", action = "toggle", window = "address:{window.address}" }}))')
    window.wait(lambda client: client["fullscreen"] == 2, what="to go fullscreen")
    # Seen by the shell as well, which reads it off the compositor's workspaces.
    time.sleep(0.5)


def test_it_does_not_open_over_a_fullscreen_window(bench, desk, launcher):
    wait_until(lambda: parked(bench), timeout=8, what="the launcher to be parked")
    window = desk.wayland()
    window.wait(lambda client: desk.active() == client["address"], what="to have the keyboard")
    make_fullscreen(bench, window)
    launcher.call("search", "open")
    time.sleep(0.5)
    assert launcher.call("launcherProbe", "isOpen") == "false", "the launcher opened unseen over the fullscreen window"
    assert parked(bench)
    assert desk.active() == window.address, "the fullscreen window lost the keyboard"


def test_a_launcher_closed_under_a_fullscreen_window_takes_no_clicks(bench, desk, launcher):
    wait_until(lambda: parked(bench), timeout=8, what="the launcher to be parked")
    window = desk.wayland()
    window.wait(lambda client: desk.active() == client["address"], what="to have the keyboard")
    launcher.call("search", "open")
    wait_until(lambda: full_screen(bench), timeout=3, what="the launcher to take the screen")
    time.sleep(0.5)
    # As a game started from it does: it goes fullscreen, and the launcher closes under it.
    make_fullscreen(bench, window)
    launcher.call("search", "close")
    time.sleep(0.5)
    window.command("clicks")
    pointer = desk.pointer()
    # Where the panel stood, in the middle of the screen above the dock.
    pointer.click(960, 700)
    time.sleep(0.3)
    assert window.command("clicks")["clicks"] == 1, "a click where the closed launcher's panel stood did not reach the window"
