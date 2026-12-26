"""Opening Hop when you log in: a small file of its own in ~/.config/autostart."""

import os

NAME = "com.masonkimball.Hop.desktop"
TEXT = """[Desktop Entry]
Type=Application
Name=Hop
Comment=Ready in the background
Exec=hop background
Icon=com.masonkimball.Hop
"""


def _path():
    return os.path.join(os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config"), "autostart", NAME)


def is_on():
    return os.path.exists(_path())


def turn(on):
    """Whether it worked."""
    try:
        if on:
            os.makedirs(os.path.dirname(_path()), exist_ok=True)
            with open(_path(), "w", encoding="utf-8") as file:
                file.write(TEXT)
        elif is_on():
            os.remove(_path())
        return True
    except OSError:
        return False
