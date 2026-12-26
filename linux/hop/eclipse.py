"""Eclipse's tabs, over the session bus. Only there while Eclipse is open and offers it."""

import json
from dataclasses import dataclass

BUS, PATH, FACE = "io.github.masonkimball05.Eclipse", "/io/github/masonkimball05/Eclipse", "io.github.masonkimball05.Eclipse1"


@dataclass(frozen=True)
class Tab:
    id: str
    title: str
    url: str
    space: str


@dataclass(frozen=True)
class Space:
    id: str
    name: str
    is_active: bool


def _list(text, make):
    try:
        return [make(one) for one in json.loads(text)]
    except (ValueError, KeyError, TypeError, AttributeError):
        return []


def read(text):
    # The ones in no Space are Favorites, which are in all of them.
    return _list(text, lambda one: Tab(str(one["id"]), str(one.get("title") or ""), str(one.get("url") or ""), str(one.get("space") or "Favorites")))


def read_spaces(text):
    return _list(text, lambda one: Space(str(one["id"]), str(one.get("name") or "Space"), bool(one.get("active"))))


def _call(method, *words):
    from gi.repository import Gio, GLib
    arguments = GLib.Variant("(" + "s" * len(words) + ")", words) if words else None
    # Never starts it.
    return Gio.bus_get_sync(Gio.BusType.SESSION).call_sync(BUS, PATH, FACE, method, arguments, None, Gio.DBusCallFlags.NO_AUTO_START, 1500, None).unpack()


def look():
    """(tabs, spaces); None when Eclipse isn't open, or doesn't share them."""
    from gi.repository import GLib
    try:
        found = read(_call("ListTabs")[0])
    except GLib.Error:
        return None
    try:
        return found, read_spaces(_call("ListSpaces")[0])
    except GLib.Error:
        return found, []


def _did(method, *words):
    from gi.repository import GLib
    try:
        return bool(_call(method, *words)[0])
    except GLib.Error:
        return False


def show(tab, token=""):
    """`token` is what lets its window come to the front."""
    return _did("ActivateTab", tab.id, token)


def close(tab):
    """A pinned one or a Favorite is only put to sleep."""
    return _did("CloseTab", tab.id)


def switch(space):
    return _did("SwitchSpace", space.id)


def open_page(link, token=""):
    return _did("OpenURL", link, token)
