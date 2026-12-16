"""What programs are told about whether there is a tray.

A program asks the StatusNotifierWatcher whether a tray is registered before it
hides its window in one. yuki-tray says yes for a while after the last tray
leaves, so a restart of the shell goes unnoticed, and no after that.

The helper runs on a session bus of the test's own, with a short grace, and
needs no compositor.
"""

import subprocess
import time

import pytest
from gi.repository import Gio, GLib

from bench.bench import REPO, wait_until

WATCHER = "org.kde.StatusNotifierWatcher"
PATH = "/StatusNotifierWatcher"
HOST = "org.kde.StatusNotifierHost-1-1"
GRACE = 1.0


class Client:
    """A connection of its own to the test's bus, hearing what the watcher says."""

    def __init__(self, address):
        flags = Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION
        self.bus = Gio.DBusConnection.new_for_address_sync(address, flags, None, None)
        self.bus.set_exit_on_close(False)
        self.heard = []
        self.bus.signal_subscribe(None, None, None, PATH, None, Gio.DBusSignalFlags.NONE, self._hear)

    def _hear(self, _bus, _sender, _path, _interface, signal, parameters):
        # What the property says by the time the signal is heard, as a program would read it.
        self.heard.append((signal, parameters.unpack(), self.has_tray()))

    def call(self, name, path, interface, method, parameters):
        return self.bus.call_sync(name, path, interface, method, parameters, None, Gio.DBusCallFlags.NONE, 2000, None)

    def own(self, name, flags=0):
        self.call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                  GLib.Variant("(su)", (name, flags)))

    def owner(self, name):
        try:
            return self.call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetNameOwner",
                             GLib.Variant("(s)", (name,))).unpack()[0]
        except GLib.Error:
            return None

    def register(self, kind, service):
        self.call(WATCHER, PATH, WATCHER, f"RegisterStatusNotifier{kind}", GLib.Variant("(s)", (service,)))

    def has_tray(self):
        return self.call(WATCHER, PATH, "org.freedesktop.DBus.Properties", "Get",
                         GLib.Variant("(ss)", (WATCHER, "IsStatusNotifierHostRegistered"))).unpack()[0]

    def signals(self):
        while GLib.MainContext.default().iteration(False):
            pass
        return self.heard

    def close(self):
        if not self.bus.is_closed():
            self.bus.close_sync(None)


@pytest.fixture
def address():
    daemon = subprocess.Popen(["dbus-daemon", "--session", "--nofork", "--print-address=1"],
                              stdout=subprocess.PIPE, text=True)
    try:
        yield daemon.stdout.readline().strip()
    finally:
        daemon.terminate()
        daemon.wait(5)


@pytest.fixture
def connect(address):
    clients = []

    def make():
        clients.append(Client(address))
        return clients[-1]

    yield make
    for client in clients:
        client.close()


@pytest.fixture
def start_keeper(address, tmp_path):
    built = tmp_path / "yuki-tray"
    subprocess.run(["make", "-s", "-C", str(REPO / "helpers/tray"), f"OUT={built}"], check=True)
    started = []

    def start():
        started.append(subprocess.Popen([str(built), str(int(GRACE * 1000))],
                                        env={"DBUS_SESSION_BUS_ADDRESS": address}))

    yield start
    for process in started:
        assert process.poll() is None, "yuki-tray ended by itself"
        process.terminate()
        process.wait(5)


def changes(client):
    return [(body[1], read) for signal, body, read in client.signals() if signal == "PropertiesChanged"]


def named(client, name):
    return [read for signal, _, read in client.signals() if signal == name]


def test_no_tray_is_said_only_after_the_grace(connect, start_keeper):
    program, tray = connect(), connect()
    start_keeper()
    wait_until(lambda: program.owner(WATCHER), what="the watcher")
    assert program.has_tray(), "a tray may come a moment after the watcher"

    time.sleep(GRACE / 2)
    tray.own(HOST)
    tray.register("Host", HOST)
    time.sleep(GRACE)
    assert program.has_tray(), "the wait goes on after the tray came"
    assert changes(program) == []

    tray.close()
    time.sleep(GRACE / 2)
    assert program.has_tray(), "the tray was given no time to come back"
    wait_until(lambda: not program.has_tray(), what="the answer to become no")
    wait_until(lambda: changes(program), what="the change to be announced")
    assert named(program, "StatusNotifierHostUnregistered") == [False]
    assert changes(program) == [({"IsStatusNotifierHostRegistered": False}, False)]

    back = connect()
    back.own(HOST)
    back.register("Host", HOST)
    assert program.has_tray()
    wait_until(lambda: len(changes(program)) == 2, what="the return to be announced")
    assert named(program, "StatusNotifierHostRegistered")[-1] is True
    assert changes(program)[-1] == ({"IsStatusNotifierHostRegistered": True}, True)


def test_a_tray_back_within_the_grace_goes_unnoticed(connect, start_keeper):
    program, tray = connect(), connect()
    start_keeper()
    wait_until(lambda: program.owner(WATCHER), what="the watcher")
    tray.own(HOST)
    tray.register("Host", HOST)
    tray.close()
    time.sleep(GRACE / 2)
    back = connect()
    back.own(HOST)
    back.register("Host", HOST)
    time.sleep(GRACE * 1.5)
    assert program.has_tray()
    assert changes(program) == []
    assert named(program, "StatusNotifierHostUnregistered") == []


def test_a_tray_of_the_watcher_before_is_counted(connect, start_keeper):
    program, shell, panel = connect(), connect(), connect()
    shell.own(WATCHER)
    panel.own(HOST)
    start_keeper()
    wait_until(lambda: program.owner("org.yuki.TrayKeeper"), what="the keeper")
    time.sleep(0.3)  # queued for the name behind the shell

    # The panel never registers with the new watcher.
    shell.close()
    wait_until(lambda: program.owner(WATCHER), what="the keeper to take the name over")
    time.sleep(GRACE * 1.5)
    assert program.has_tray()

    panel.close()
    wait_until(lambda: not program.has_tray(), what="the answer to become no")


def test_icons_are_announced_as_a_property_too(connect, start_keeper):
    program, owner = connect(), connect()
    start_keeper()
    wait_until(lambda: program.owner(WATCHER), what="the watcher")
    owner.own("org.example.Icon")
    owner.register("Item", "org.example.Icon")
    wait_until(lambda: len(changes(program)) == 1, timeout=GRACE / 2, what="the icon to be announced")
    owner.close()
    wait_until(lambda: len(changes(program)) == 2, timeout=GRACE / 2, what="its leaving to be announced")
    assert [change for change, _ in changes(program)] == [
        {"RegisteredStatusNotifierItems": ["org.example.Icon/StatusNotifierItem"]},
        {"RegisteredStatusNotifierItems": []},
    ]
