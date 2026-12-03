#!/usr/bin/env python3
"""portal-pick.py TITLE — pick files with the system's own file chooser.

Prints one path per line. Exit 0 picked, 1 cancelled, 2 the portal failed.
Goes to xdg-desktop-portal, so it opens whatever portals.conf names (filefinder
here). zenity draws its own GTK dialog and ignores that setting.
"""
import os, signal, sys
from gi.repository import Gio, GLib, GLibUnix

title = sys.argv[1] if len(sys.argv) > 1 else "Choose files"
NAME, PATH = "org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop"
loop, rc = GLib.MainLoop(), 2
try:
    bus = Gio.bus_get_sync(Gio.BusType.SESSION)
    # The request path is predictable, so subscribe BEFORE asking: an answer
    # could otherwise land before anyone listens.
    token = f"taildrop{os.getpid()}"
    sender = bus.get_unique_name()[1:].replace(".", "_")
    req = f"{PATH}/request/{sender}/{token}"

    def response(_c, _s, _p, _i, _sig, params):
        global rc
        code, results = params.unpack()
        rc = 0 if code == 0 else 1 if code == 1 else 2
        if code == 0:
            for uri in results.get("uris", []):
                path = Gio.File.new_for_uri(uri).get_path()
                if path:
                    print(path)
        loop.quit()

    def stop():  # killed: take the chooser's window down too
        bus.call_sync(NAME, req, "org.freedesktop.portal.Request", "Close",
                      None, None, 0, 2000, None)
        loop.quit()

    bus.signal_subscribe(NAME, "org.freedesktop.portal.Request", "Response",
                         req, None, Gio.DBusSignalFlags.NONE, response)
    bus.call_sync(NAME, PATH, "org.freedesktop.portal.FileChooser", "OpenFile",
                  GLib.Variant("(ssa{sv})", ("", title, {
                      "handle_token": GLib.Variant("s", token),
                      "multiple": GLib.Variant("b", True)})),
                  None, 0, 10000, None)
    GLibUnix.signal_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, stop)
    loop.run()
except GLib.Error as e:
    print(e.message, file=sys.stderr)
sys.exit(rc)
