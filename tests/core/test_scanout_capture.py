"""The scanout-feedback plugin: a game scanned out directly can be captured.

While a game's buffer goes straight to the screen the output is in the game's
format, and a capture was offered that one. For a format Hyprland has no
capture format for, which a game drawing through Vulkan has, it offered one it
then refused: every screenshot of the game failed at once, and so did a
recording. The plugin keeps the game's format after the scanout is left as
well, so the capture after a failed one failed too.
"""

import io
import select
import subprocess

import pytest
from PIL import Image

from bench.bench import HEIGHT, OUTPUT, WIDTH, wait_until

# What the client fills its window with, see tests/bench/scanout/client.c.
COLOUR = (0x33, 0x99, 0xCC)


class Game:
    """The bench's game shown straight from its buffer, in the DRM format named."""

    def __init__(self, bench, drm_format: str):
        self.bench = bench
        self.app_id = f"bench.scanout.{drm_format.lower()}"
        self.process = subprocess.Popen([str(bench.scanout_client), self.app_id, drm_format], env=bench.environment(),
                                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)

    def wait_for_scanout(self):
        said = select.select([self.process.stdout], [], [], 10)[0] and self.process.stdout.readline().strip()
        assert said == "ready", f"the game did not come up, exit status {self.process.poll()}"
        # A notice of the compositor's own is drawn over the game, and the
        # nested one starts with one.
        self.bench.hyprctl("dismissnotify")

        def scanned_out():
            address = next((c["address"] for c in self.bench.clients() if c["class"] == self.app_id), "")
            monitor = next(m for m in self.bench.monitors() if m["name"] == OUTPUT)
            return address and int(monitor["directScanoutTo"], 16) == int(address, 16)

        wait_until(scanned_out, what="the game to be scanned out directly")

    def close(self):
        self.process.stdin.close()
        try:
            self.process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.process.kill()


@pytest.fixture
def scanout(bench, desk):
    """Direct scanout on, as the person has it. A cursor drawn by the compositor, as a headless screen's is, blocks it."""
    assert "scanout-feedback" in bench.hyprctl("plugin", "list")
    bench.eval("hl.config({ render = { direct_scanout = 1 }, cursor = { invisible = true } })")
    yield
    bench.reload()


def is_the_games(pixel) -> bool:
    return all(abs(have - want) <= 2 for have, want in zip(pixel, COLOUR))


def captured(bench) -> Image.Image:
    result = subprocess.run(["grim", "-o", OUTPUT, "-t", "ppm", "-"], env=bench.environment(), capture_output=True, timeout=5)
    assert result.returncode == 0, f"the capture failed: {result.stderr.decode().strip()}"
    return Image.open(io.BytesIO(result.stdout)).convert("RGB")


@pytest.mark.parametrize("drm_format", ["AB24", "AB30"])
def test_a_game_scanned_out_is_captured(bench, scanout, drm_format):
    game = Game(bench, drm_format)
    try:
        game.wait_for_scanout()
        # The first takes the game out of the scanout, the second comes while
        # the output is still kept in the game's format.
        for _ in range(2):
            picture = captured(bench)
            assert picture.size == (WIDTH, HEIGHT)
            pixel = picture.getpixel((WIDTH // 2, HEIGHT // 2))
            assert is_the_games(pixel), f"the picture is not of the game: {pixel}"
    finally:
        game.close()
