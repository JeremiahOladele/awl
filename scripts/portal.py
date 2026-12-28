#!/usr/bin/env python3
"""Files Plus as the desktop's file picker and file manager, over D-Bus.

  org.freedesktop.impl.portal.desktop.awl  the FileChooser portal backend: when an app asks for a
      file to upload or open, a place to save one, or a folder, xdg-desktop-portal asks this, and it
      shows FilePicker.qml. "Classic picker" in it hands the same request to the KDE or GTK backend.
  org.freedesktop.FileManager1             "Show in folder" from browsers and other apps: shows the
      file or folder in Files Plus.

D-Bus starts it when it is needed (~/.local/share/dbus-1/services) and it leaves after a quiet while.
Which apps' requests reach it is set in ~/.config/xdg-desktop-portal/*-portals.conf.
"""
import json
import mimetypes
import os
import re
import subprocess
import sys
import tempfile
import urllib.parse

from gi.repository import Gio, GLib

HERE = os.path.dirname(os.path.abspath(__file__))
PICKER = os.path.join(os.path.dirname(HERE), "FilePicker.qml")
FILES_PLUS = os.path.join(HERE, "files-plus")
QUIET = 5 * 60  # seconds without a request before it leaves

CHOOSER_XML = """<node>
 <interface name="org.freedesktop.impl.portal.FileChooser">
  <method name="OpenFile"><arg type="o" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="in"/>
   <arg type="a{sv}" direction="in"/><arg type="u" direction="out"/><arg type="a{sv}" direction="out"/></method>
  <method name="SaveFile"><arg type="o" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="in"/>
   <arg type="a{sv}" direction="in"/><arg type="u" direction="out"/><arg type="a{sv}" direction="out"/></method>
  <method name="SaveFiles"><arg type="o" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="s" direction="in"/>
   <arg type="a{sv}" direction="in"/><arg type="u" direction="out"/><arg type="a{sv}" direction="out"/></method>
  <property name="version" type="u" access="read"/>
 </interface>
</node>"""
REQUEST_XML = """<node><interface name="org.freedesktop.impl.portal.Request"><method name="Close"/></interface></node>"""
MANAGER_XML = """<node>
 <interface name="org.freedesktop.FileManager1">
  <method name="ShowFolders"><arg type="as" direction="in"/><arg type="s" direction="in"/></method>
  <method name="ShowItems"><arg type="as" direction="in"/><arg type="s" direction="in"/></method>
  <method name="ShowItemProperties"><arg type="as" direction="in"/><arg type="s" direction="in"/></method>
 </interface>
</node>"""

loop = GLib.MainLoop()
bus = None
busy = 0
quiet_timer = 0


def rest():
    """Leaves after QUIET seconds with nothing to do."""
    global quiet_timer
    if quiet_timer:
        GLib.source_remove(quiet_timer)
    quiet_timer = GLib.timeout_add_seconds(QUIET, lambda: (loop.quit() if not busy else None, False)[1])


def unbytes(v):
    """A path sent as bytes ending in a zero."""
    if v is None:
        return ""
    b = bytes(v)
    return b.rstrip(b"\0").decode(errors="surrogateescape")


def exts_of(rules):
    """The file endings a filter lets through: from globs like *.png or *.[jJ][pP][gG] and mime types."""
    out = []
    for kind, pattern in rules:
        if kind == 0:
            if pattern.strip() in ("*", "*.*"):
                return ["*"]
            p = re.sub(r"\[(.)(.)\]", lambda m: m.group(1).lower(), pattern)
            m = re.fullmatch(r"\*\.([\w.+-]+)", p.strip())
            if m:
                out.append(m.group(1).lower())
        else:
            if pattern in ("application/octet-stream", "*/*", "*"):
                return ["*"]
            if pattern.endswith("/*"):
                top = pattern[:-1]
                out += [e.lstrip(".") for e, t in mimetypes.types_map.items() if t.startswith(top)]
            else:
                out += [e.lstrip(".") for e in mimetypes.guess_all_extensions(pattern)]
    return sorted(set(out)) or ["*"]


def app_name(app_id):
    """What to call the app asking: the name in its desktop file, if it has one."""
    if not app_id:
        return ""
    data = [os.path.expanduser("~/.local/share")] + (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
    data += ["/var/lib/flatpak/exports/share", os.path.expanduser("~/.local/share/flatpak/exports/share")]
    for d in data:
        p = os.path.join(d, "applications", app_id + ".desktop")
        if os.path.exists(p):
            with open(p, errors="replace") as f:
                for line in f:
                    if line.startswith("Name="):
                        return line[5:].strip()
    return app_id.split(".")[-1].capitalize()


def classic_backend():
    desktops = (os.environ.get("XDG_CURRENT_DESKTOP") or "").lower().split(":")
    return "kde" if "kde" in desktops else "gtk"


class Chooser:
    def __init__(self, invocation, method, params):
        self.invocation, self.method, self.params = invocation, method, params
        self.handle, self.app_id, self.parent, self.title, self.options = params
        self.proc = None
        self.closed = False
        self.request_id = bus.register_object(self.handle, Gio.DBusNodeInfo.new_for_xml(REQUEST_XML).interfaces[0], self.on_close, None, None)

    def on_close(self, conn, sender, path, iface, method, params, invocation):
        self.closed = True
        if self.proc:
            self.proc.force_exit()
        invocation.return_value(None)

    def start(self):
        global busy
        busy += 1
        o = self.options
        filters = [{"name": name, "exts": exts_of(rules)} for name, rules in (o.get("filters") or [])]
        current = o.get("current_filter")
        index = 0
        if current:
            names = [f["name"] for f in filters]
            if current[0] in names:
                index = names.index(current[0])
            else:
                filters.insert(0, {"name": current[0], "exts": exts_of(current[1])})
        mode = {"OpenFile": "folder" if o.get("directory") else "open", "SaveFile": "save", "SaveFiles": "files"}[self.method]
        folder = unbytes(o.get("current_folder"))
        name = o.get("current_name") or ""
        if o.get("current_file"):
            current_file = unbytes(o.get("current_file"))
            folder, name = os.path.dirname(current_file), name or os.path.basename(current_file)
        fd, self.out = tempfile.mkstemp(prefix="awl-pick-", suffix=".json", dir=os.environ.get("XDG_RUNTIME_DIR"))
        os.close(fd)
        req = {"mode": mode, "title": self.title, "app": app_name(self.app_id), "multiple": bool(o.get("multiple")),
               "accept": o.get("accept_label") or "", "filters": filters, "filter": index, "name": name, "folder": folder, "out": self.out}
        launcher = Gio.SubprocessLauncher.new(Gio.SubprocessFlags.STDOUT_SILENCE | Gio.SubprocessFlags.STDERR_SILENCE)
        launcher.setenv("AWL_PICK", json.dumps(req), True)
        try:
            self.proc = launcher.spawnv(["qs", "-p", PICKER])
        except GLib.Error:
            self.forward()
            return
        self.proc.wait_async(None, self.picked)

    def picked(self, proc, result):
        try:
            proc.wait_finish(result)
        except GLib.Error:
            pass
        try:
            with open(self.out) as f:
                answer = json.loads(f.read() or "{}")
        except (OSError, ValueError):
            answer = {}
        try:
            os.remove(self.out)
        except OSError:
            pass
        if self.closed:
            return self.done()
        if answer.get("classic"):
            return self.forward()
        if answer.get("response") != 0:
            return self.reply(1, {})
        paths = answer.get("paths") or []
        if self.method == "SaveFiles":
            names = [os.path.basename(unbytes(f)) for f in (self.options.get("files") or [])]
            paths = [os.path.join(paths[0], n) for n in names] if paths else []
        results = {"uris": GLib.Variant("as", ["file://" + urllib.parse.quote(p) for p in paths])}
        filters = self.options.get("filters") or []
        i = answer.get("filter")
        if isinstance(i, int) and 0 <= i < len(filters):
            results["current_filter"] = GLib.Variant("(sa(us))", filters[i])
        if self.options.get("choices"):  # extra options some apps show (like "Encoding"): their defaults
            results["choices"] = GLib.Variant("a(ss)", [(c[0], c[3]) for c in self.options["choices"]])
        results["writable"] = GLib.Variant("b", True)
        self.reply(0, results)

    def forward(self):
        """Hands the request to the classic picker: KDE's in Plasma, GTK's elsewhere."""
        name = classic_backend()
        params = GLib.Variant("(osssa{sv})", (self.handle, self.app_id, self.parent, self.title, self.options))
        bus.call(f"org.freedesktop.impl.portal.desktop.{name}", "/org/freedesktop/portal/desktop", "org.freedesktop.impl.portal.FileChooser",
                 self.method, params, GLib.VariantType("(ua{sv})"), Gio.DBusCallFlags.NONE, GLib.MAXINT, None, self.forwarded)

    def forwarded(self, conn, result):
        try:
            response, results = conn.call_finish(result).unpack()
        except GLib.Error:
            response, results = 2, {}
        self.reply(response, {k: GLib.Variant(v_type(k), v) for k, v in results.items() if v_type(k)})

    def reply(self, response, results):
        self.invocation.return_value(GLib.Variant("(ua{sv})", (response, results)))
        self.done()

    def done(self):
        global busy
        busy -= 1
        bus.unregister_object(self.request_id)
        rest()


def v_type(key):
    return {"uris": "as", "choices": "a(ss)", "current_filter": "(sa(us))", "writable": "b"}.get(key)


def on_chooser(conn, sender, path, iface, method, params, invocation):
    Chooser(invocation, method, params.unpack()).start()


def on_property(conn, sender, path, iface, prop):
    return GLib.Variant("u", 4)


def on_manager(conn, sender, path, iface, method, params, invocation):
    uris = params.unpack()[0]
    paths = [urllib.parse.unquote(urllib.parse.urlparse(u).path) if u.startswith("file:") else u for u in uris]
    if paths:
        # Files Plus shows one place at a time: the first one asked for
        subprocess.Popen([FILES_PLUS, "show", paths[0]], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)
    invocation.return_value(None)
    rest()


def on_bus(conn, name):
    global bus
    bus = conn
    conn.register_object("/org/freedesktop/portal/desktop", Gio.DBusNodeInfo.new_for_xml(CHOOSER_XML).interfaces[0],
                         on_chooser, on_property, None)
    conn.register_object("/org/freedesktop/FileManager1", Gio.DBusNodeInfo.new_for_xml(MANAGER_XML).interfaces[0],
                         on_manager, None, None)


def main():
    Gio.bus_own_name(Gio.BusType.SESSION, "org.freedesktop.impl.portal.desktop.awl", Gio.BusNameOwnerFlags.NONE, on_bus, None, None)
    # "Show in folder" too, unless another file manager already answers it
    Gio.bus_own_name(Gio.BusType.SESSION, "org.freedesktop.FileManager1", Gio.BusNameOwnerFlags.NONE, None, None, None)
    rest()
    loop.run()


if __name__ == "__main__":
    main()
