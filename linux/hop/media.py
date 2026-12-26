"""What's playing in any app that says so (MPRIS), and the computer's volume."""

import re
from dataclasses import dataclass

PREFIX, PATH, PLAYER = "org.mpris.MediaPlayer2.", "/org/mpris/MediaPlayer2", "org.mpris.MediaPlayer2.Player"


@dataclass(frozen=True)
class Playing:
    bus: str
    app: str
    title: str
    artist: str
    is_playing: bool
    can_next: bool
    can_previous: bool


def playing(bus, app, properties):
    """From a player's properties; None when it has nothing on."""
    about = properties.get("Metadata") or {}
    state, title = properties.get("PlaybackStatus"), str(about.get("xesam:title") or "")
    if state not in ("Playing", "Paused") or not title:
        return None
    artists = about.get("xesam:artist") or []
    return Playing(bus, app, title, ", ".join(artists) if isinstance(artists, list) else str(artists), state == "Playing",
                   bool(properties.get("CanGoNext")), bool(properties.get("CanGoPrevious")))


def _call(bus, path, interface, method, arguments, wait=700):
    from gi.repository import Gio
    # Never starts an app that isn't running.
    return Gio.bus_get_sync(Gio.BusType.SESSION).call_sync(bus, path, interface, method, arguments, None, Gio.DBusCallFlags.NO_AUTO_START, wait, None)


def look():
    """The one that's playing, or else the first that's paused."""
    from gi.repository import GLib
    found = []
    try:
        names = _call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "ListNames", None).unpack()[0]
    except GLib.Error:
        return None
    for bus in sorted(name for name in names if name.startswith(PREFIX)):
        try:
            get = lambda interface: _call(bus, PATH, "org.freedesktop.DBus.Properties", "GetAll", GLib.Variant("(s)", (interface,))).unpack()[0]
            one = playing(bus, str(get("org.mpris.MediaPlayer2").get("Identity") or ""), get(PLAYER))
            if one:
                found.append(one)
        except GLib.Error:
            continue
    return next((one for one in found if one.is_playing), found[0] if found else None)


def press(one, what):
    """PlayPause, Next or Previous. False if it has gone."""
    from gi.repository import GLib
    try:
        _call(one.bus, PATH, PLAYER, what, None)
        return True
    except GLib.Error:
        return False


VOLUME = ["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"]


def volume(text):
    """From VOLUME: how loud from 0 to 1, and whether it's muted."""
    found = re.search(r"Volume: ([\d.]+)", text)
    return (min(float(found[1]), 1.0), "[MUTED]" in text) if found else None


def set_volume(share):
    return ["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", f"{min(max(share, 0), 1):.2f}"]


def set_muted(is_muted):
    return ["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "1" if is_muted else "0"]
