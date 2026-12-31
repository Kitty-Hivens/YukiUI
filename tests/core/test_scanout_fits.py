"""The scanout-feedback plugin: which buffers it lets Hyprland try on a screen.

Hyprland changes the output's format for a game before it finds out that the
screen cannot take the game's buffer, and did so for every frame: a black
screen with a cursor. The plugin asks first. The bench's screen takes whatever
the graphics card draws, so the question is put here to lists as real outputs
give them.
"""

import subprocess

import pytest

from bench.bench import REPO

# A Vega's primary plane: linear and two layouts, none of them compressed.
# aquamarine lists every format as linear and as unknown first, then again
# with what the driver names.
PROGRAM = r"""
#include "fits.hpp"
#include <cstdio>

int main() {
    constexpr uint64_t UNKNOWN = DRM_FORMAT_MOD_INVALID, LINEAR = DRM_FORMAT_MOD_LINEAR;
    constexpr uint64_t TILED = 0x200000004801a01, STANDARD = 0x200000000000a01;
    constexpr uint64_t COMPRESSED = TILED | 1ull << 13, INTEL_TILED = I915_FORMAT_MOD_4_TILED;

    std::vector<Aquamarine::SDRMFormat> vega;
    for (const uint32_t format : {DRM_FORMAT_XRGB8888, DRM_FORMAT_XBGR8888, DRM_FORMAT_XRGB2101010}) {
        vega.push_back({.drmFormat = format, .modifiers = {LINEAR, UNKNOWN}});
        vega.push_back({.drmFormat = format, .modifiers = {TILED}});
        vega.push_back({.drmFormat = format, .modifiers = {STANDARD}});
    }
    const std::vector<Aquamarine::SDRMFormat> unnamed = {{.drmFormat = DRM_FORMAT_XRGB8888, .modifiers = {UNKNOWN}}};

    std::printf("tiled %d\n", fitsOutput(DRM_FORMAT_XBGR8888, TILED, vega));
    std::printf("linear %d\n", fitsOutput(DRM_FORMAT_XRGB8888, LINEAR, vega));
    std::printf("compressed %d\n", fitsOutput(DRM_FORMAT_XBGR8888, COMPRESSED, vega));
    std::printf("other-card %d\n", fitsOutput(DRM_FORMAT_XRGB8888, INTEL_TILED, vega));
    std::printf("other-format %d\n", fitsOutput(DRM_FORMAT_NV12, LINEAR, vega));
    std::printf("untold %d\n", fitsOutput(DRM_FORMAT_XRGB8888, UNKNOWN, vega));
    std::printf("unnamed %d\n", fitsOutput(DRM_FORMAT_XRGB8888, TILED, unnamed));
    std::printf("no-list %d\n", fitsOutput(DRM_FORMAT_XRGB8888, TILED, {}));
}
"""


@pytest.fixture(scope="module")
def answers(tmp_path_factory) -> dict[str, bool]:
    folder = tmp_path_factory.mktemp("fits")
    (folder / "ask.cpp").write_text(PROGRAM)
    flags = subprocess.run(["pkg-config", "--cflags", "aquamarine", "libdrm"], capture_output=True, text=True, check=True).stdout.split()
    subprocess.run(["g++", "-std=c++2c", "-I", str(REPO / "hypr-plugins/scanout-feedback"), *flags, str(folder / "ask.cpp"), "-o", str(folder / "ask")], check=True)
    said = subprocess.run([str(folder / "ask")], capture_output=True, text=True, check=True).stdout
    return {name: value == "1" for name, value in (line.split() for line in said.splitlines())}


@pytest.mark.parametrize("buffer", ["tiled", "linear"])
def test_a_buffer_the_screen_names_is_tried(answers, buffer):
    assert answers[buffer]


@pytest.mark.parametrize("buffer", ["compressed", "other-card", "other-format"])
def test_a_buffer_the_screen_does_not_name_is_left_to_the_compositor(answers, buffer):
    assert not answers[buffer]


@pytest.mark.parametrize("buffer", ["untold", "unnamed", "no-list"])
def test_what_nothing_is_said_about_is_tried(answers, buffer):
    assert answers[buffer]
