"""The keys that open Hop, kept with GNOME's own custom shortcuts.

Apps can't listen for keys everywhere on Ubuntu's desktop, so GNOME does the listening. It's
listed in Settings ▸ Keyboard ▸ Custom Shortcuts, where the keys can be changed.
"""

SCHEMA = "org.gnome.settings-daemon.plugins.media-keys"
BASE = "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/"
PATH = BASE + "hop/"
KEYS, WORDS = "<Control><Alt>space", "Ctrl+Alt+Space"


def adding(paths):
    return list(paths) if PATH in paths else list(paths) + [PATH]


def without(paths):
    return [path for path in paths if path != PATH]


def _settings():
    from gi.repository import Gio
    source = Gio.SettingsSchemaSource.get_default()
    # Not GNOME, so there's nowhere to put it.
    if source is None or source.lookup(SCHEMA, True) is None:
        return None, None
    return Gio.Settings.new(SCHEMA), Gio.Settings.new_with_path(SCHEMA + ".custom-keybinding", PATH)


def is_there():
    return _settings()[0] is not None


def is_on():
    all_, _ = _settings()
    return all_ is not None and PATH in all_.get_strv("custom-keybindings")


def turn(on):
    from gi.repository import Gio
    all_, own = _settings()
    if all_ is None:
        return False
    paths = all_.get_strv("custom-keybindings")
    if on:
        own.set_string("name", "Open Hop")
        own.set_string("command", "hop")
        # Keys you chose yourself in Settings stay.
        if not own.get_string("binding"):
            own.set_string("binding", KEYS)
    all_.set_strv("custom-keybindings", adding(paths) if on else without(paths))
    Gio.Settings.sync()
    return is_on() == on
