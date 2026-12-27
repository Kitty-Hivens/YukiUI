"""Looking a region of the screen up with Google Lens.

The picture went to a file host for Lens to fetch, and once the host was gone
Lens opened without a picture and nothing said why. The browser now sends it
itself, from a page the shell writes. Nothing here reaches the network: gio,
curl and notify-send are played by stand-ins.
"""

import base64
import json
import os
import re
import stat
import subprocess

import pytest

from bench.bench import SHELL, wait_until
from bench.shell import Shell

SCRIPT = SHELL / "scripts/images/lens-search.sh"
STAND_INS = {
    # The page is copied, since the script takes its own away.
    "gio": 'printf "%s\\n" "$3" >> "$OUT/opened"; [ -f "$3" ] && cp -- "$3" "$OUT/page.html"; exit "${GIO_STATUS:-0}"',
    "curl": 'printf "%s\\n" "$*" >> "$OUT/curl"; printf "%s" "$CURL_ANSWER"',
    "notify-send": 'printf "%s\\n" "$*" >> "$OUT/notified"',
}


@pytest.fixture
def stand_ins(tmp_path):
    folder = tmp_path / "bin"
    folder.mkdir()
    for name, body in STAND_INS.items():
        file = folder / name
        file.write_text(f"#!/bin/sh\n{body}\n")
        file.chmod(file.stat().st_mode | stat.S_IEXEC)
    return dict(os.environ, PATH=f"{folder}:{os.environ['PATH']}", OUT=str(tmp_path),
                YUKI_RUNTIME_DIR=str(tmp_path / "runtime"), CURL_ANSWER="")


def picture_in(page: str) -> bytes:
    return base64.b64decode(re.search(r'const picture = "([^"]*)"', page).group(1))


def test_the_page_holds_the_picture_and_posts_it_to_lens(stand_ins, tmp_path):
    picture = tmp_path / "it's a picture"
    picture.write_bytes(bytes(range(256)) * 2000)
    subprocess.run(["bash", str(SCRIPT), str(picture), "Tom & <b>Jerry"], env=stand_ins, check=True)
    page = (tmp_path / "page.html").read_text()
    assert picture_in(page) == picture.read_bytes()
    assert "https://lens.google.com/v3/upload" in page
    assert "<p>Tom &amp; &lt;b>Jerry</p>" in page
    assert not (tmp_path / "curl").exists()
    written = tmp_path / "runtime/media/lens"
    assert stat.S_IMODE(written.stat().st_mode) == 0o700
    assert [stat.S_IMODE(f.stat().st_mode) for f in written.iterdir()] == [0o600]


def test_no_picture_opens_nothing(stand_ins, tmp_path):
    (tmp_path / "empty").touch()
    assert subprocess.run(["bash", str(SCRIPT), str(tmp_path / "empty")], env=stand_ins).returncode != 0
    assert not (tmp_path / "opened").exists()


PROBE = SHELL / "benchImageSearchProbe.qml"
SOURCE = """import QtQuick
import Quickshell
import Quickshell.Io
import qs.core
import qs.core.utils

// Written by tests/core/test_image_search.py for a test run, and removed after it.
ShellRoot {
    IpcHandler {
        target: "imageSearchProbe"
        function command(engine: string, picture: string): string {
            if (!Config.ready)
                return "";
            ScreenshotAction.imageSearchEngineBaseUrl = engine;
            return JSON.stringify(ScreenshotAction.getCommand(10, 20, 40, 30, picture, ScreenshotAction.Action.Search));
        }
        function standardEngine(): string {
            return Config.ready ? Config.options.search.imageSearch.imageSearchEngineBaseUrl : "";
        }
    }
}
"""
OTHER_ENGINE = "https://engine.example/search?url="


@pytest.fixture(scope="module")
def probe(bench):
    shell = Shell(bench, probe=PROBE, source=SOURCE, ready=("imageSearchProbe", "standardEngine"))
    shell.start()
    wait_until(lambda: shell.call("imageSearchProbe", "standardEngine"), what="the config to be read")
    yield shell
    shell.stop()
    shell.remove_probe()


@pytest.fixture
def search(probe, stand_ins, tmp_path):
    """Runs what the shell runs for a region, and says what came of it."""
    def run(engine: str | None = None, **env) -> dict:
        shot = tmp_path / "it's image-BENCH"
        subprocess.run(["magick", "-size", "200x100", "xc:red", f"png:{shot}"], check=True)
        engine = engine or probe.call("imageSearchProbe", "standardEngine")
        command = json.loads(probe.call("imageSearchProbe", "command", engine, str(shot)))
        subprocess.run(command, env={**stand_ins, **env}, timeout=30)
        assert not shot.exists(), "the screenshot was left behind"
        return {name: (tmp_path / name).read_text() if (tmp_path / name).exists() else ""
                for name in ("opened", "page.html", "curl", "notified")}
    return run


def test_the_region_alone_goes_to_lens(search, tmp_path):
    seen = search()
    (tmp_path / "sent.png").write_bytes(picture_in(seen["page.html"]))
    size = subprocess.run(["magick", "identify", "-format", "%m %wx%h", str(tmp_path / "sent.png")],
                          capture_output=True, text=True, check=True).stdout
    assert size == "PNG 40x30"
    assert seen["curl"] == "" and seen["notified"] == ""


def test_a_browser_that_does_not_open_is_said(search):
    assert "Could not send the picture" in search(GIO_STATUS="1")["notified"]


def test_another_engine_is_given_the_address(search):
    seen = search(OTHER_ENGINE, CURL_ANSWER='{"files": [{"url": "https://host.example/a.png"}]}')
    assert seen["opened"].strip() == f"{OTHER_ENGINE}https://host.example/a.png"
    assert seen["notified"] == ""


@pytest.mark.parametrize("answer", ["", "{}", "<html>gone</html>"])
def test_another_engine_is_not_opened_without_a_picture(search, answer):
    seen = search(OTHER_ENGINE, CURL_ANSWER=answer)
    assert seen["opened"] == ""
    assert "Could not send the picture" in seen["notified"]
