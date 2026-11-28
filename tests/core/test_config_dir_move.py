"""The shell's settings move from ~/.config/illogical-impulse to ~/.config/yuki.

That is where the shell YukiUI grew out of kept them. The installer moves them
before it reads anything there, and the shell does when it finds them still
there, both with the same script. Plugin settings land in plugin-settings,
since the new folder's plugins holds the plugins themselves. Nothing already in
the new place is written over.
"""

import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

from bench.bench import SHELL, wait_until
from bench.shell import Shell

SCRIPT = SHELL / "scripts/config/move-config-dir.sh"


def move(config: Path) -> subprocess.CompletedProcess:
    env = dict(os.environ, XDG_CONFIG_HOME=str(config))
    return subprocess.run(["bash", str(SCRIPT)], env=env, capture_output=True, text=True, timeout=30)


@pytest.fixture
def config(tmp_path):
    old = tmp_path / "illogical-impulse"
    (old / "plugins").mkdir(parents=True)
    (old / "actions").mkdir()
    (old / "config.json").write_text('{"panelFamily": "blueberry"}\n')
    (old / "plugins/systemdVpn.json").write_text('{"unit": "wg"}\n')
    (old / "actions/hello.sh").write_text("echo hello\n")
    (old / "installed_true").write_text("")
    (old / "installed_listfile").write_text(f"{old}/installed_true\n{old}/plugins/systemdVpn.json\n/elsewhere/file\n")
    # The person's own plugin, already in the new place.
    (tmp_path / "yuki/plugins/mine").mkdir(parents=True)
    (tmp_path / "yuki/plugins/mine/manifest.json").write_text("{}\n")
    return tmp_path


def test_everything_moves_and_the_old_folder_goes(config):
    result = move(config)
    assert result.returncode == 0, result.stderr
    new = config / "yuki"
    assert not (config / "illogical-impulse").exists()
    assert json.loads((new / "config.json").read_text()) == {"panelFamily": "blueberry"}
    assert (new / "plugin-settings/systemdVpn.json").read_text() == '{"unit": "wg"}\n'
    assert (new / "actions/hello.sh").exists()
    assert (new / "installed_true").exists()
    # The plugins themselves are where they were, and alone there.
    assert sorted(p.name for p in (new / "plugins").iterdir()) == ["mine"]
    assert (new / "installed_listfile").read_text().splitlines() == [
        f"{new}/installed_true", f"{new}/plugin-settings/systemdVpn.json", "/elsewhere/file"]


def test_a_folder_already_there_is_merged_into(config):
    (config / "yuki/actions").mkdir(parents=True)
    (config / "yuki/actions/other.sh").write_text("echo other\n")
    assert move(config).returncode == 0
    assert sorted(p.name for p in (config / "yuki/actions").iterdir()) == ["hello.sh", "other.sh"]


def test_nothing_in_the_new_place_is_written_over(config):
    (config / "yuki/config.json").write_text('{"panelFamily": "waffle"}\n')
    result = move(config)
    assert result.returncode == 1
    assert "config.json" in result.stderr
    assert json.loads((config / "yuki/config.json").read_text()) == {"panelFamily": "waffle"}
    # What could not move stays, and only that.
    assert sorted(p.name for p in (config / "illogical-impulse").iterdir()) == ["config.json"]


def test_a_second_run_does_nothing(config):
    assert move(config).returncode == 0
    snapshot = sorted(str(p.relative_to(config)) for p in config.rglob("*"))
    assert move(config).returncode == 0
    assert sorted(str(p.relative_to(config)) for p in config.rglob("*")) == snapshot


PROBE = SHELL / "benchConfigMoveProbe.qml"
SOURCE = """import QtQuick
import Quickshell
import Quickshell.Io
import qs.core

// Written by tests/core/test_config_dir_move.py for a test run, and removed after it.
ShellRoot {
    IpcHandler {
        target: "configMoveProbe"
        function read(): string {
            if (!Config.ready)
                return "";
            return JSON.stringify({ style: Config.options.blueberry.dock.style });
        }
    }
}
"""


@pytest.fixture
def legacy(bench):
    new = bench.config_home / "yuki"
    old = bench.config_home / "illogical-impulse"
    saved = (new / "config.json").read_text() if (new / "config.json").exists() else None
    (new / "config.json").unlink(missing_ok=True)
    (old / "plugins").mkdir(parents=True, exist_ok=True)
    (old / "config.json").write_text(json.dumps({"panelFamily": "blueberry", "blueberry": {"dock": {"style": "island"}}}))
    (old / "plugins/benchMove.json").write_text('{"kept": true}\n')
    yield new
    shutil.rmtree(old, ignore_errors=True)
    (new / "plugin-settings/benchMove.json").unlink(missing_ok=True)
    if saved is None:
        (new / "config.json").unlink(missing_ok=True)
    else:
        (new / "config.json").write_text(saved)


def test_the_shell_moves_what_it_finds_in_the_old_place(bench, legacy):
    shell = Shell(bench, probe=PROBE, source=SOURCE, ready=("configMoveProbe", "read"))
    try:
        shell.start()
        # Asked while the shell starts again after the move, the call answers
        # that there is nobody to ask, which is no answer.
        seen = wait_until(lambda: (answer := shell.call("configMoveProbe", "read")).startswith("{") and answer,
                          timeout=20, what="the moved config to be read")
        assert json.loads(seen) == {"style": "island"}
        assert shell.errors() == [], "\n".join(shell.errors())
    finally:
        shell.stop()
        shell.remove_probe()
    assert not (bench.config_home / "illogical-impulse").exists()
    assert json.loads((legacy / "config.json").read_text())["blueberry"]["dock"]["style"] == "island"
    assert (legacy / "plugin-settings/benchMove.json").read_text() == '{"kept": true}\n'
