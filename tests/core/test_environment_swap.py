"""One environment giving way to another, as the host swaps them.

Two made for the test, kept where a person keeps their own: the first minimises
with an animator and names the shared rules of a floating desktop, the second
does neither. What the first set on the shared services stayed behind it, its
animator destroyed and still set, so windows were minimised with no animation
in the next environment, and by one that does not minimise at all.
"""

import json
import shutil

import pytest

from bench.bench import SHELL, wait_until
from bench.shell import Shell

PROBE = SHELL / "benchEnvironmentSwapProbe.qml"
SOURCE = """import QtQuick
import Quickshell
import Quickshell.Io
import qs.core
import qs.core.services

// Written by tests/core/test_environment_swap.py for a test run, and removed after it.
ShellRoot {
    Component.onCompleted: Environments.load()

    IpcHandler {
        target: "swapProbe"
        function installed(): string {
            return Config.ready && Persistent.ready ? Environments.ids.join(" ") : "";
        }
        function use(id: string): void {
            Environments.activeId = id;
        }
        function state(): string {
            return JSON.stringify({
                up: Environments.active?.name ?? "",
                enabled: Minimize.enabled,
                animator: Minimize.animator !== null
            });
        }
    }
}
"""
FLOATS = """import QtQuick
import Quickshell
import qs.core.services

Scope {
    readonly property string name: "floats"
    QtObject {
        id: animator
    }
    Binding {
        target: Minimize
        property: "enabled"
        value: true
    }
    Binding {
        target: Minimize
        property: "animator"
        value: animator
    }
}
"""
PLAIN = """import QtQuick
import Quickshell

Scope {
    readonly property string name: "plain"
}
"""


def environment(home, id: str, entry: str, rules: str, parts: list[str]):
    place = home / id
    place.mkdir(parents=True)
    (place / "Entry.qml").write_text(entry)
    (place / "rules.lua").write_text(rules)
    (place / "manifest.json").write_text(json.dumps({
        "id": id, "name": id, "apiVersion": 1, "entry": "Entry.qml", "compositor": "rules.lua", "compositorParts": parts}))


@pytest.fixture
def swap(bench):
    home = bench.config_home / "yuki/environments"
    environment(home, "benchfloats", FLOATS, 'YUKI_FLOATING_DESKTOP()\nYUKI_SWAP_PROBE = "floats"\n', ["floating"])
    environment(home, "benchplain", PLAIN, 'YUKI_SWAP_PROBE = "plain"\n', [])
    shell = Shell(bench, probe=PROBE, source=SOURCE, ready=("swapProbe", "installed"))
    try:
        shell.start()
        wait_until(lambda: {"benchfloats", "benchplain"} <= set(shell.call("swapProbe", "installed").split()), timeout=15,
                   what="both environments to be found")
        yield shell
    finally:
        shell.stop()
        shell.remove_probe()
        for id in ("benchfloats", "benchplain"):
            shutil.rmtree(home / id, ignore_errors=True)
        bench.environment_rules.unlink(missing_ok=True)
        bench.reload()


def state(shell) -> dict:
    return json.loads(shell.call("swapProbe", "state"))


def test_what_an_environment_set_on_minimising_goes_with_it(bench, swap):
    swap.call("swapProbe", "use", "benchfloats")
    wait_until(lambda: state(swap) == {"up": "floats", "enabled": True, "animator": True}, what="the first to be up")
    wait_until(lambda: bench.lua_value("YUKI_SWAP_PROBE") == "floats", what="its rules to be read")
    # The part its manifest names is written ahead of its rules, which call it.
    assert bench.environment_rules.read_text().index("function YUKI_FLOATING_DESKTOP()") \
        < bench.environment_rules.read_text().index("\nYUKI_FLOATING_DESKTOP()")

    swap.call("swapProbe", "use", "benchplain")
    wait_until(lambda: state(swap) == {"up": "plain", "enabled": False, "animator": False}, what="the second to be up without it")
    wait_until(lambda: bench.lua_value("YUKI_SWAP_PROBE") == "plain", what="the second's rules to be read")
    assert "YUKI_FLOATING_DESKTOP" not in bench.environment_rules.read_text()

    # And set again by one that wants it.
    swap.call("swapProbe", "use", "benchfloats")
    wait_until(lambda: state(swap) == {"up": "floats", "enabled": True, "animator": True}, what="the first to be up again")
