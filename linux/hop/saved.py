"""What you've saved to use again: commands to run, and text to copy."""

import json
import os
import re
import subprocess
import time
import uuid
from dataclasses import asdict, dataclass

MOST = 20_000


@dataclass(frozen=True)
class Item:
    id: str
    name: str
    text: str


def _path(kind, folder=None):
    base = folder or os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "hop")
    return os.path.join(base, {"commands": "commands.json", "snippets": "snippets.json"}[kind])


def is_id(text):
    return bool(re.fullmatch(r"[0-9a-f]{12}", text))


def load(kind, folder=None):
    """In the order of their names. Hop on a Mac reads the commands' file too."""
    try:
        with open(_path(kind, folder), encoding="utf-8") as file:
            found = [Item(one["id"], one["name"], one["text"]) for one in json.load(file)]
    except (OSError, ValueError, KeyError, TypeError):
        return []
    return sorted((one for one in found if all(isinstance(part, str) for part in (one.id, one.name, one.text)) and is_id(one.id)), key=lambda one: one.name.casefold())


def save(kind, items, folder=None):
    """Whether it worked. For your eyes only: a command can have anything in it."""
    path = _path(kind, folder)
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(os.open(path + ".new", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as file:
            json.dump([asdict(one) for one in items], file, ensure_ascii=False, indent=1)
        os.replace(path + ".new", path)
        return True
    except OSError:
        return False


def put(kind, name, text, id_=None, folder=None):
    """A new one, or another version of `id_`."""
    name, text = name.strip()[:80], text.strip("\n")[:MOST]
    if not name or not text.strip():
        return False
    one = Item(id_ or uuid.uuid4().hex[:12], name, text)
    return save(kind, [old for old in load(kind, folder) if old.id != one.id] + [one], folder)


def remove(kind, id_, folder=None):
    return save(kind, [one for one in load(kind, folder) if one.id != id_], folder)


def shell(text):
    """As you'd type it in a terminal, from your home folder."""
    return ["/bin/bash", "-lc", text]


def run_here(id_, folder=None):
    """`hop run ID`, which is how a Mac asks: only one that's saved here, never what to run."""
    one = next((one for one in load("commands", folder) if one.id == id_), None)
    if one is None:
        print("That command isn’t saved here any more")
        return 1
    try:
        return subprocess.run(shell(one.text), cwd=os.path.expanduser("~"), stdin=subprocess.DEVNULL, stderr=subprocess.STDOUT, timeout=600).returncode
    except subprocess.TimeoutExpired:
        print("It was still going after ten minutes, so Hop stopped it")
        return 124


def filled(text, copied="", now=None):
    """With {date}, {time}, {isodate} and {clipboard} filled in, the same as on a Mac."""
    now = time.localtime(now)
    for word, value in (("{date}", f"{time.strftime('%b', now)} {now.tm_mday}, {now.tm_year}"), ("{time}", f"{(now.tm_hour - 1) % 12 + 1}:{now.tm_min:02} {'AM' if now.tm_hour < 12 else 'PM'}"),
                        ("{isodate}", time.strftime("%Y-%m-%d", now)), ("{clipboard}", copied)):
        text = text.replace(word, value)
    return text
