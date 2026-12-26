"""What another of your devices sent with `hop receive`, over SSH."""

import urllib.parse

MOST = 100_000


def read(stream):
    return stream.read(MOST).decode("utf-8", "replace").replace("\0", "").strip()


def page(text):
    """The web page it is, if that's all it is."""
    if len(text) > 8000 or any(letter.isspace() for letter in text):
        return None
    try:
        parts = urllib.parse.urlsplit(text)
    except ValueError:
        return None
    return text if parts.scheme in ("http", "https") and parts.netloc else None


def is_open(name):
    """Whether Hop is running; it can't be started without the screen it's for."""
    from gi.repository import Gio, GLib
    try:
        return Gio.bus_get_sync(Gio.BusType.SESSION).call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameHasOwner", GLib.Variant("(s)", (name,)), None, 0, 2000, None).unpack()[0]
    except GLib.Error:
        return False
