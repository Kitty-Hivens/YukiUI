"""The compositor rules of the environment that is up, as the shell writes them.

The compositor reloads its whole config whenever a file it read is replaced,
which re-registers every global shortcut and drops every setting made at
runtime. The shell writes the rules each time it starts, so writing them must
cost a reload only when they change, and the first time, when the config did
not read the file because it was not there yet.
"""

import json
import subprocess
import time

import pytest

from bench.bench import SHELL

SCRIPT = SHELL / "scripts/hyprland/environment_rules.sh"


@pytest.fixture
def rules(bench, tmp_path):
    bench.environment_rules.unlink(missing_ok=True)
    bench.reload()

    def write(probe: str, shared: str = ""):
        sources = []
        if shared:
            sources.append(tmp_path / "shared.lua")
            sources[0].write_text(shared)
        sources.append(tmp_path / "rules.lua")
        sources[-1].write_text(f'YUKI_RULES_PROBE = "{probe}"\n')
        subprocess.run(["bash", str(SCRIPT), "-- header", str(bench.environment_rules), *map(str, sources)],
                       env=bench.environment(), check=True)

    yield write
    bench.environment_rules.unlink(missing_ok=True)
    bench.reload()


def reloads_after(bench, mark, settle: float = 1.5) -> int:
    time.sleep(settle)
    return len(bench.events.since(mark, "configreloaded"))


def test_first_write_is_read_at_once(bench, rules):
    mark = bench.events.mark()
    rules("first")
    assert reloads_after(bench, mark) == 1
    assert bench.lua_value("YUKI_RULES_PROBE") == "first"


def test_same_rules_again_do_not_reload(bench, rules):
    rules("same")
    mark = bench.events.mark()
    rules("same")
    assert reloads_after(bench, mark) == 0
    assert not list(bench.environment_rules.parent.glob("environment.lua.*")), "a staged copy was left behind"


def test_changed_rules_are_read(bench, rules):
    rules("before")
    mark = bench.events.mark()
    rules("after")
    assert reloads_after(bench, mark) == 1
    assert bench.lua_value("YUKI_RULES_PROBE") == "after"


def test_a_shared_part_is_read_before_the_rules_and_a_change_in_it_is_read(bench, rules):
    rules("same", shared='YUKI_RULES_PROBE = "shared"\nYUKI_SHARED_PROBE = "first"\n')
    assert bench.lua_value("YUKI_RULES_PROBE .. YUKI_SHARED_PROBE") == "samefirst"
    mark = bench.events.mark()
    rules("same", shared='YUKI_SHARED_PROBE = "second"\n')
    assert reloads_after(bench, mark) == 1
    assert bench.lua_value("YUKI_SHARED_PROBE") == "second"


def test_every_shared_part_a_desktop_names_is_there():
    for manifest in SHELL.glob("environments/*/manifest.json"):
        for part in json.loads(manifest.read_text()).get("compositorParts", []):
            assert (SHELL / f"core/compositor/{part}.lua").is_file(), f"{manifest.parent.name} names {part}"
