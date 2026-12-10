#!/usr/bin/env python3
"""Pictures of files, as the file managers show them, for the desktop.

A file manager does not draw a file's picture itself. A thumbnailer made for
the file's type does, a program named in a .thumbnailer file under
share/thumbnailers, and the picture goes into ~/.cache/thumbnails, where every
program that shows files looks for it first. This does what they do, by the
freedesktop thumbnail specification: a picture already in the cache is used
when it still stands for the file as it is, its Thumb::URI and Thumb::MTime
saying so, and otherwise the thumbnailer for the file's type makes one, which
goes into the same cache for everyone else.

    thumbnails.py

Reads one absolute path a line on its standard input, and answers each with a
line `path<TAB>picture<TAB>stamp`, the picture a PNG on disk, or empty when
there is none: no thumbnailer for the type, or one that could not make it. The
stamp changes whenever the picture is made again, for whoever shows it to read
it again, as its path stays the same.

A file asked about is watched from then on, its folder rather, and answered
again when it changes: the listing of a folder says nothing of a file written
over in place, and its picture would have stayed the old one.

A thumbnailer reads files that came from anywhere, a download among them, so
it is run as GNOME runs it, in bubblewrap: the system's programs read only, the
one file it is asked about, a folder for its picture, and no network, no home,
nothing else. Without bubblewrap nothing is run, and only the cache is read.
A failure is written down, as the specification has it, so a file that cannot
be pictured is not tried again until it changes.
"""

import hashlib
import os
import shutil
import subprocess
import sys
import tempfile

import gi

gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf, Gio, GLib  # noqa: E402

CACHE = os.path.join(GLib.get_user_cache_dir(), "thumbnails")
# Made at the large size, 256 pixels: the desktop draws its icons at up to 72,
# twice that on a doubled screen. Any size already in the cache will do.
MADE = ("large", 256)
SIZES = ("large", "x-large", "xx-large", "normal")
FAILED = os.path.join(CACHE, "fail", "yuki-desktop")
SOFTWARE = "YukiUI"
TIMEOUT = 20


def thumbnailers():
    """MIME type -> argv template, the first found winning as the data folders rank."""
    found = {}
    folders = [GLib.get_user_data_dir(), *GLib.get_system_data_dirs()]
    for folder in folders:
        path = os.path.join(folder, "thumbnailers")
        try:
            names = sorted(os.listdir(path))
        except OSError:
            continue
        for name in names:
            if not name.endswith(".thumbnailer"):
                continue
            keys = GLib.KeyFile()
            try:
                keys.load_from_file(os.path.join(path, name), GLib.KeyFileFlags.NONE)
                command = keys.get_string("Thumbnailer Entry", "Exec")
                types = keys.get_string_list("Thumbnailer Entry", "MimeType")
            except GLib.Error:
                continue
            try:
                try_exec = keys.get_string("Thumbnailer Entry", "TryExec")
            except GLib.Error:
                try_exec = ""
            ok, argv = GLib.shell_parse_argv(command)
            if not ok or not argv or not shutil.which(try_exec or argv[0]):
                continue
            for kind in types:
                found.setdefault(kind, argv)
    return found


def text_of(picture, key):
    return picture.get_option(f"tEXt::{key}") if picture else None


def standing(path, uri, mtime):
    """The picture at `path` when it still stands for the file, else None."""
    try:
        picture = GdkPixbuf.Pixbuf.new_from_file(path)
    except GLib.Error:
        return None
    if text_of(picture, "Thumb::URI") != uri or text_of(picture, "Thumb::MTime") != str(mtime):
        return None
    return picture


def save(picture, target, uri, mtime):
    os.makedirs(os.path.dirname(target), mode=0o700, exist_ok=True)
    handle, temporary = tempfile.mkstemp(dir=os.path.dirname(target), suffix=".png")
    os.close(handle)
    try:
        picture.savev(temporary, "png", ["tEXt::Thumb::URI", "tEXt::Thumb::MTime", "tEXt::Software"],
                      [uri, str(mtime), SOFTWARE])
        os.chmod(temporary, 0o600)
        os.replace(temporary, target)
    except (GLib.Error, OSError):
        try:
            os.unlink(temporary)
        except OSError:
            pass
        raise


def sandboxed(argv, source, extension):
    """Runs a thumbnailer on `source`, and returns its picture, or None."""
    with tempfile.TemporaryDirectory(prefix="yuki-thumbnail-") as work:
        inside = f"/tmp/file-to-thumbnail{extension}"
        output = "/tmp/thumbnail.png"
        size = str(MADE[1])
        command = []
        for part in argv:
            part = (part.replace("%%", "\0").replace("%i", inside).replace("%u", Gio.File.new_for_path(inside).get_uri())
                    .replace("%o", output).replace("%s", size).replace("\0", "%"))
            command.append(part)
        wrap = ["bwrap", "--ro-bind", "/usr", "/usr", "--ro-bind-try", "/etc/ld.so.cache", "/etc/ld.so.cache",
                "--ro-bind-try", "/etc/fonts", "/etc/fonts"]
        for top in ("/bin", "/lib", "/lib64", "/sbin"):
            if os.path.islink(top):
                wrap += ["--symlink", os.readlink(top), top]
            elif os.path.isdir(top):
                wrap += ["--ro-bind", top, top]
        wrap += ["--proc", "/proc", "--dev", "/dev", "--bind", work, "/tmp", "--ro-bind", source, inside,
                 "--chdir", "/tmp", "--setenv", "HOME", "/tmp", "--setenv", "GIO_USE_VFS", "local",
                 "--unshare-all", "--die-with-parent", "--new-session", "--"]
        try:
            subprocess.run(wrap + command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=TIMEOUT, check=False)
        except (OSError, subprocess.TimeoutExpired):
            return None
        made = os.path.join(work, "thumbnail.png")
        try:
            picture = GdkPixbuf.Pixbuf.new_from_file(made)
        except GLib.Error:
            return None
    # No larger than the size asked for, whatever the thumbnailer made.
    longest = max(picture.get_width(), picture.get_height())
    if longest > MADE[1]:
        scale = MADE[1] / longest
        picture = picture.scale_simple(max(1, round(picture.get_width() * scale)),
                                       max(1, round(picture.get_height() * scale)), GdkPixbuf.InterpType.HYPER)
    return picture


def picture_for(path, makers, can_run):
    try:
        mtime = int(os.stat(path).st_mtime)
    except OSError:
        return ""
    if not os.path.isfile(path):
        return ""
    uri = Gio.File.new_for_path(path).get_uri()
    name = hashlib.md5(uri.encode()).hexdigest() + ".png"
    for size in SIZES:
        cached = os.path.join(CACHE, size, name)
        if os.path.exists(cached) and standing(cached, uri, mtime):
            return cached
    if not can_run or standing(os.path.join(FAILED, name), uri, mtime):
        return ""
    try:
        info = Gio.File.new_for_path(path).query_info("standard::content-type", Gio.FileQueryInfoFlags.NONE, None)
        kind = Gio.content_type_get_mime_type(info.get_content_type()) or ""
    except GLib.Error:
        return ""
    argv = makers.get(kind)
    if argv is None:
        argv = next((maker for listed, maker in makers.items() if Gio.content_type_is_a(kind, listed)), None)
    # No thumbnailer for the type is no failure: one installed later is tried.
    if argv is None:
        return ""
    picture = sandboxed(argv, path, os.path.splitext(path)[1])
    target = os.path.join(CACHE, MADE[0], name)
    try:
        if picture is None:
            save(GdkPixbuf.Pixbuf.new(GdkPixbuf.Colorspace.RGB, True, 8, 1, 1), os.path.join(FAILED, name), uri, mtime)
            return ""
        save(picture, target, uri, mtime)
    except (GLib.Error, OSError):
        return ""
    return target


class Pictures:
    def __init__(self):
        self.makers = thumbnailers()
        self.can_run = shutil.which("bwrap") is not None
        self.asked = set()
        self.monitors = {}
        self.loop = GLib.MainLoop()
        self.pending = b""

    def answer(self, path):
        # A file gone has nothing to say. Answered with no picture, its icon
        # dropped the one it had for the moment before it went itself.
        if not os.path.lexists(path):
            return
        picture = picture_for(path, self.makers, self.can_run) if os.path.isabs(path) else ""
        try:
            stamp = os.stat(picture).st_mtime_ns if picture else 0
        except OSError:
            stamp = 0
        try:
            print(f"{path}\t{picture}\t{stamp}", flush=True)
        except BrokenPipeError:
            self.loop.quit()

    def watch(self, path):
        folder = os.path.dirname(path)
        if folder in self.monitors:
            return
        try:
            monitor = Gio.File.new_for_path(folder).monitor_directory(Gio.FileMonitorFlags.WATCH_MOVES, None)
        except GLib.Error:
            return
        monitor.connect("changed", self.changed)
        self.monitors[folder] = monitor

    def changed(self, _monitor, changed, other, event):
        # Written over in place, or another file moved onto its name.
        if event == Gio.FileMonitorEvent.CHANGES_DONE_HINT:
            path = changed.get_path()
        elif event in (Gio.FileMonitorEvent.MOVED_IN, Gio.FileMonitorEvent.RENAMED) and other is not None:
            path = other.get_path()
        else:
            return
        if path in self.asked:
            self.answer(path)

    def read(self, source, condition):
        if condition & (GLib.IOCondition.HUP | GLib.IOCondition.ERR):
            data = b""
        else:
            data = os.read(source, 65536)
        if not data:
            self.loop.quit()
            return False
        self.pending += data
        *lines, self.pending = self.pending.split(b"\n")
        for line in lines:
            path = line.decode(errors="replace")
            if not path:
                continue
            self.asked.add(path)
            self.watch(path)
            self.answer(path)
        return True

    def run(self):
        GLib.io_add_watch(sys.stdin.fileno(), GLib.PRIORITY_DEFAULT, GLib.IOCondition.IN | GLib.IOCondition.HUP | GLib.IOCondition.ERR,
                          self.read)
        self.loop.run()


def main():
    Pictures().run()
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(0)
