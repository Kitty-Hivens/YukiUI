"""Waffle's windows float, as on Windows, and are placed above the taskbar.

It tiled at first, for want of anything to maximise and snap a floating window
with. Without the minimize plugin, through which a window's own request to be
maximised is heard, it still does.

Each half runs on a compositor of its own under Waffle's rules. The taskbar is
a stand-in that takes its room and leaves under a fullscreen window by the same
binding the real one does.
"""

import json
import time

import pytest

from bench.bench import HEIGHT, RESERVED_BOTTOM, SHELL, WIDTH, Bench, wait_until
from bench.shell import Shell
from bench.windows import WaylandWindow
from blueberry.test_snap import drag_by_title

RULES = SHELL / "environments/waffle/compositor/rules.lua"
PROBE = SHELL / "benchWaffleWindowsProbe.qml"
TASKBAR = 48
AREA = (0, 0, WIDTH, HEIGHT - RESERVED_BOTTOM - TASKBAR)
SOURCE = """import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.core
import qs.core.services
import qs.waffle.windows

// Written by tests/waffle/test_windows.py for a test run, and removed after it.
ShellRoot {
    Binding {
        target: Minimize
        property: "enabled"
        value: true
    }
    PanelWindow {
        id: taskbar
        property bool fullscreenHere: Hyprland.workspaces.values.some(ws => ws.active
            && ws.toplevels.values.some(w => w.wayland?.fullscreen))
        visible: !taskbar.fullscreenHere
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: implicitHeight
        implicitHeight: 48
        color: "black"
        WlrLayershell.namespace: "quickshell:bar"
        anchors {
            left: true
            right: true
            bottom: true
        }
    }
    WPlacement {
        id: placement
    }
    WSnap {
        id: snap
        placement: placement
    }
    IpcHandler {
        target: "wafflePlacement"
        // As the host says once the rules of the environment are the ones in force.
        function settled(): void {
            Environments.rulesSettled();
        }
        function state(): string {
            return JSON.stringify({ config: Config.ready, active: placement.active, adopted: placement.adopted, zone: snap.zone,
                focused: HyprlandData.windowList.find(w => w.focusHistoryID === 0)?.address ?? "" });
        }
    }
}
"""


def state(shell) -> dict:
    return json.loads(shell.call("wafflePlacement", "state"))


@pytest.fixture(scope="module")
def bench(tmp_path_factory):
    bench = Bench(tmp_path_factory.mktemp("wafflebench"), rules=RULES)
    bench.start()
    yield bench
    bench.stop()


@pytest.fixture(scope="module")
def shell(bench):
    shell = Shell(bench, probe=PROBE, source=SOURCE, ready=("wafflePlacement", "state"))
    shell.start()
    wait_until(lambda: (lambda s: s["config"] and s["adopted"])(state(shell)), what="the windows to be learnt")
    yield shell
    shell.stop()
    shell.remove_probe()


@pytest.fixture
def taskbar(desk):
    wait_until(lambda: reserved(desk) == RESERVED_BOTTOM + TASKBAR, what="the taskbar to take its room")
    # The fit that follows the reload before each test has been made.
    time.sleep(0.8)


def reserved(desk) -> int:
    return desk.bench.monitors()[0]["reserved"][3]


def rect(client) -> tuple:
    return (*client["at"], *client["size"])


def focused_window(desk) -> WaylandWindow:
    """A new window the shell knows to be the focused one, which is what its keys act on."""
    window = desk.wayland()
    wait_until(lambda: state(desk.shell)["focused"] == window.address, what="the shell to know the window")
    return window


def test_a_window_opens_floating_and_at_its_own_size(desk, taskbar):
    window = desk.wayland()
    client = window.wait(lambda c: c["floating"], "floating")
    assert client["size"] == [700, 450]
    assert not client["tags"]


def test_maximised_by_its_own_button_it_stands_above_the_taskbar(desk, taskbar):
    window = desk.wayland()
    before = window.rect
    # Told it is maximised whatever its size, its button asks to be put back.
    window.command("unmaximize")
    window.wait(lambda c: rect(c) == AREA and set(c["tags"]) == {"maximized", "square", "bare"}, "maximised above the taskbar")
    window.command("unmaximize")
    window.wait(lambda c: rect(c) == before and not c["tags"], "put back where it stood")


def test_super_and_an_arrow_place_a_window(desk, taskbar):
    window = focused_window(desk)
    kb = desk.keyboard
    x, y, w, h = AREA
    for key, place in (("Left", (x, y, w // 2, h)), ("Right", None), ("Up", AREA)):
        kb.type(*kb.hold("Super_L", "logo"), *kb.tap(key), *kb.let_go("Super_L", "logo"))
        if place:
            window.wait(lambda c, place=place: rect(c) == place, f"after {key} at {place}")
        else:
            window.wait(lambda c: not c["tags"], f"put back after {key}")


def test_a_window_dragged_to_an_edge_snaps_where_the_pane_shows(desk, taskbar):
    window = desk.wayland()
    pointer = drag_by_title(desk, window, WIDTH - 1, 500)
    # Moved on along the edge, as a hand pushing against it does: the plugin
    # spaces its reports, and the one of the very last step can be left out.
    pointer.glide(WIDTH - 1, 560)
    wait_until(lambda: state(desk.shell)["zone"] == "right", what="the right half to be offered")
    layers = [layer["namespace"] for level in desk.bench.json("layers")["BENCH"]["levels"].values() for layer in level]
    assert "quickshell:wSnapPreview" in layers
    pointer.release()
    x, y, w, h = AREA
    window.wait(lambda c: rect(c) == (x + w // 2, y, w - w // 2, h) and set(c["tags"]) == {"snapped", "square"}, "snapped right")


def test_super_d_shows_the_desktop_and_brings_the_windows_back(desk, taskbar):
    window = focused_window(desk)
    kb = desk.keyboard
    show_desktop = (*kb.hold("Super_L", "logo"), *kb.tap("d"), *kb.let_go("Super_L", "logo"))
    kb.type(*show_desktop)
    window.wait(lambda c: c["workspace"]["name"].startswith("special:min-"), "minimised")
    time.sleep(0.5)
    kb.type(*show_desktop)
    window.wait(lambda c: c["workspace"]["id"] == 1, "back")


def test_a_maximised_window_keeps_its_size_while_the_taskbar_is_away(desk, taskbar):
    under = desk.wayland()
    desk.place(under, "maximized")
    under.wait(lambda c: rect(c) == AREA, "maximised above the taskbar")
    game = desk.wayland()
    game.command("fullscreen")
    game.wait(lambda c: c["fullscreen"] == 2, "fullscreen")
    wait_until(lambda: reserved(desk) == RESERVED_BOTTOM, what="the taskbar to leave")

    # A reload fits every placed window again, and is put off with the rest.
    desk.bench.reload()
    for _ in range(12):
        assert rect(under.client()) == AREA, "resized under the fullscreen window"
        time.sleep(0.1)

    # One maximised meanwhile is fitted to the taskbar once it is back.
    late = desk.wayland()
    desk.place(late, "maximized")
    late.wait(lambda c: "maximized" in c["tags"], "maximised")
    game.command("unfullscreen")
    game.wait(lambda c: c["fullscreen"] == 0, "out of fullscreen")
    wait_until(lambda: reserved(desk) == RESERVED_BOTTOM + TASKBAR, what="the taskbar back")
    late.wait(lambda c: rect(c) == AREA, "above the taskbar")
    assert rect(under.client()) == AREA


def test_windows_left_tiled_are_taken_over_as_the_shell_starts(desk, taskbar):
    # As they stand after an update, or once the plugin has been built.
    windows = [desk.wayland(), desk.wayland()]
    for window in windows:
        desk.bench.eval(f'hl.dispatch(hl.dsp.window.float({{ action = "disable", window = "address:{window.address}" }}))')
        window.wait(lambda c: not c["floating"], "tiled")
    desk.shell.call("wafflePlacement", "settled")
    for window in windows:
        window.wait(lambda c: c["floating"] and not c["tags"], "floating")
    assert windows[0].rect != windows[1].rect, "one hides the other whole"


@pytest.fixture(scope="module")
def without_plugins(tmp_path_factory):
    bench = Bench(tmp_path_factory.mktemp("waffletiles"), rules=RULES, plugins=())
    bench.start()
    yield bench
    bench.stop()


def test_without_the_plugins_windows_tile_and_are_left_to_the_layout(without_plugins):
    probe = SHELL / "benchWaffleTilesProbe.qml"
    tiles = Shell(without_plugins, probe=probe, source=SOURCE, ready=("wafflePlacement", "state"))
    first = second = None
    try:
        tiles.start()
        first = WaylandWindow(without_plugins, "bench.waffletiles.first")
        second = WaylandWindow(without_plugins, "bench.waffletiles.second")
        first.wait(lambda c: not c["floating"] and c["size"][0] < WIDTH // 2 + 50, "tiled beside the other")
        assert not second.client()["floating"]
        tiles.call("wafflePlacement", "settled")
        time.sleep(2)
        assert state(tiles)["active"] is False
        assert not first.client()["floating"] and not first.client()["tags"]
    finally:
        for window in (first, second):
            if window:
                window.close()
        tiles.stop()
        tiles.remove_probe()
