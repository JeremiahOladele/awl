#!/usr/bin/env python3
"""awl's link to logind, the system's session and power manager, for the lock screen (Lock.qml).

Prints a line when something happens:
  block WHAT   what apps are keeping from happening (logind's BlockInhibited, e.g. "idle:sleep");
               once at the start, then whenever it changes
  lock         something asked for the screen to be locked (loginctl lock-session, ...)
  sleep        the computer is about to sleep
  wake         it has woken up
Reads lines:
  ready        the lock screen is up: the computer may go to sleep now
  hint 1|0     tells logind whether the session is locked (its LockedHint)

With --hold, sleep waits (logind's "delay" inhibitor, a few seconds at most) until "ready", so the
screen is locked before the computer sleeps, not only once it wakes up.

AWL_LOGIND_BUS=session talks to a logind on the session bus instead: the tests' stand-in.
"""
import os
import sys

from gi.repository import Gio, GLib

NAME = "org.freedesktop.login1"
PATH = "/org/freedesktop/login1"
MANAGER = "org.freedesktop.login1.Manager"
SESSION = "org.freedesktop.login1.Session"
PROPS = "org.freedesktop.DBus.Properties"

hold = "--hold" in sys.argv
bus = Gio.bus_get_sync(Gio.BusType.SESSION if os.environ.get("AWL_LOGIND_BUS") == "session" else Gio.BusType.SYSTEM, None)
state = {"fd": -1, "block": None, "session": None, "letgo": 0, "heard": b""}
loop = GLib.MainLoop()


def say(line):
    try:
        print(line, flush=True)
    except BrokenPipeError:
        loop.quit()


def call(path, iface, method, args, reply):
    return bus.call_sync(NAME, path, iface, method, args, GLib.VariantType(reply) if reply else None,
                         Gio.DBusCallFlags.NONE, 5000, None).unpack()


def take():
    """Keeps sleep waiting for the lock screen."""
    if not hold or state["fd"] >= 0:
        return
    try:
        res, fds = bus.call_with_unix_fd_list_sync(
            NAME, PATH, MANAGER, "Inhibit", GLib.Variant("(ssss)", ("sleep", "awl", "Locking the screen first", "delay")),
            GLib.VariantType("(h)"), Gio.DBusCallFlags.NONE, 5000, None, None)
        got = fds.steal_fds()
        index = res.unpack()[0]
        state["fd"] = got[index]
        for i, fd in enumerate(got):
            if i != index:
                os.close(fd)
    except GLib.Error as e:
        print("couldn't hold sleep for the lock screen:", e.message, file=sys.stderr)


def letgo():
    if state["letgo"]:
        GLib.source_remove(state["letgo"])
        state["letgo"] = 0
    if state["fd"] >= 0:
        os.close(state["fd"])
        state["fd"] = -1
    return False


def find_session():
    tries = [("GetSession", ("auto",))]
    if os.environ.get("XDG_SESSION_ID"):
        tries.append(("GetSession", (os.environ["XDG_SESSION_ID"],)))
    tries.append(("GetSessionByPID", (os.getpid(),)))
    for method, args in tries:
        try:
            sig = "(u)" if method == "GetSessionByPID" else "(s)"
            return call(PATH, MANAGER, method, GLib.Variant(sig, args), "(o)")[0]
        except GLib.Error:
            continue
    try:  # not in a session itself: the user's graphical one
        user = call(PATH, MANAGER, "GetUser", GLib.Variant("(u)", (os.getuid(),)), "(o)")[0]
        display = call(user, PROPS, "Get", GLib.Variant("(ss)", ("org.freedesktop.login1.User", "Display")), "(v)")[0]
        return display[1] if display and display[1] != "/" else None
    except GLib.Error:
        return None


def check():
    try:
        what = call(PATH, PROPS, "Get", GLib.Variant("(ss)", (MANAGER, "BlockInhibited")), "(v)")[0]
    except GLib.Error:
        what = ""
    if what != state["block"]:
        state["block"] = what
        say("block " + what)
    return True


def on_sleep(_bus, _sender, _path, _iface, _signal, params):
    if params.unpack()[0]:
        say("sleep")
        if state["fd"] >= 0 and not state["letgo"]:  # never longer than logind would wait anyway
            state["letgo"] = GLib.timeout_add(4000, letgo)
    else:
        say("wake")
        if state["letgo"]:  # still held: keep it for the next sleep
            GLib.source_remove(state["letgo"])
            state["letgo"] = 0
        take()


def on_session(_bus, _sender, _path, _iface, signal, _params):
    if signal == "Lock":
        say("lock")


def on_input(fd, _cond):
    data = os.read(fd, 4096)
    if not data:  # the shell has gone
        loop.quit()
        return False
    state["heard"] += data
    while b"\n" in state["heard"]:  # every line that came, not only the first
        line, state["heard"] = state["heard"].split(b"\n", 1)
        heard(line.decode(errors="replace").split())
    return True


def heard(words):
    if words == ["ready"]:
        letgo()
    elif len(words) == 2 and words[0] == "hint" and state["session"]:
        try:
            call(state["session"], SESSION, "SetLockedHint", GLib.Variant("(b)", (words[1] == "1",)), None)
        except GLib.Error:
            pass


def main():
    bus.signal_subscribe(NAME, MANAGER, "PrepareForSleep", PATH, None, Gio.DBusSignalFlags.NONE, on_sleep)
    state["session"] = find_session()
    if state["session"]:
        bus.signal_subscribe(NAME, SESSION, None, state["session"], None, Gio.DBusSignalFlags.NONE, on_session)
    take()
    check()
    GLib.timeout_add_seconds(15, check)  # logind doesn't say when it changes
    GLib.io_add_watch(sys.stdin.fileno(), GLib.IO_IN | GLib.IO_HUP, on_input)
    try:
        loop.run()
    finally:
        letgo()


if __name__ == "__main__":
    main()
