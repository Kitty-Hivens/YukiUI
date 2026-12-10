"""Add to Desktop, in Nautilus's menu for the files picked.

A file or a folder gets a shortcut on the desktop, a symbolic link to it, so
the desktop opens the thing itself and nothing is copied. An application's
launcher, a .desktop file, is copied there instead and made executable: the
desktop runs only launchers allowed to run, as GNOME and KDE do with one
outside the system's own folders, and one added from here is allowed by being
added. Names already taken on the desktop are numbered. Nothing is offered for
what already lies on the desktop.
"""

import os
import shutil
import subprocess

# Nautilus loads this with the version of its interface it has already chosen,
# so none is asked for here: 4.0 is gone from a Nautilus that offers 4.1.
from gi.repository import GLib, GObject, Nautilus


def desktop_folder() -> str:
    return GLib.get_user_special_dir(GLib.UserDirectory.DIRECTORY_DESKTOP) or os.path.expanduser("~/Desktop")


def russian() -> bool:
    for variable in ("LANGUAGE", "LC_ALL", "LC_MESSAGES", "LANG"):
        value = os.environ.get(variable, "")
        if value:
            return value.startswith("ru")
    return False


def free_name(folder: str, name: str, is_folder: bool) -> str:
    """The name in `folder`, or numbered after it as a file manager numbers a copy."""
    base, extension = (name, "") if is_folder else os.path.splitext(name)
    candidate = name
    number = 2
    while os.path.lexists(os.path.join(folder, candidate)):
        candidate = f"{base} {number}{extension}"
        number += 1
    return candidate


class AddToDesktop(GObject.GObject, Nautilus.MenuProvider):
    def get_file_items(self, files):
        desktop = desktop_folder()
        paths = []
        for item in files:
            if item.get_uri_scheme() != "file":
                return []
            path = item.get_location().get_path()
            if not path or os.path.dirname(os.path.normpath(path)) == os.path.normpath(desktop):
                return []
            paths.append(path)
        if not paths:
            return []
        entry = Nautilus.MenuItem(
            name="YukiAddToDesktop::add",
            label="Добавить на рабочий стол" if russian() else "Add to Desktop",
        )
        entry.connect("activate", self.add, paths)
        return [entry]

    def add(self, _entry, paths):
        desktop = desktop_folder()
        failed = []
        try:
            os.makedirs(desktop, exist_ok=True)
        except OSError as error:
            self.say(str(error))
            return
        for path in paths:
            is_folder = os.path.isdir(path)
            name = os.path.basename(os.path.normpath(path))
            target = os.path.join(desktop, free_name(desktop, name, is_folder))
            try:
                if not is_folder and path.endswith(".desktop"):
                    shutil.copyfile(path, target)
                    os.chmod(target, 0o755)
                else:
                    os.symlink(path, target)
            except OSError as error:
                failed.append(f"{name}: {error.strerror or error}")
        if failed:
            self.say("\n".join(failed))

    @staticmethod
    def say(text: str):
        title = "Не удалось добавить на рабочий стол" if russian() else "Could not add to the desktop"
        subprocess.Popen(["notify-send", "-a", "Nautilus", title, text])
