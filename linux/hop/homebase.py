"""The apps homebase runs on this computer (github.com/MasonKimball05/homebase)."""

import datetime
import http.client
import json
import re
import time
import urllib.request
from dataclasses import dataclass

BASE = "http://127.0.0.1:8090"


@dataclass(frozen=True)
class App:
    name: str
    title: str
    state: str
    url: str
    memory: int
    restarts: int
    # When it was last backed up (0 for not yet), if homebase does that for it, and what went wrong since.
    backed_up: float | None = None
    backup_problem: str = ""

    @property
    def is_running(self):
        return self.state in ("running", "external")

    @property
    def can_stop(self):
        # Not one homebase didn't start, but one it keeps starting again too.
        return self.state in ("running", "starting", "backoff")

    @property
    def has_crashed(self):
        # One you stopped is only "stopped".
        return self.state in ("crashed", "backoff")

    def backup_words(self, now=None):
        if self.backup_problem:
            return "backup failed"
        if self.backed_up is None:
            return ""
        if not self.backed_up:
            return "not backed up yet"
        hours = int(((now or time.time()) - self.backed_up) // 3600)
        return "backed up just now" if hours < 1 else f"backed up {hours} h ago" if hours < 48 else f"backed up {hours // 24} days ago"


def apps(data):
    """From /api/status; None when that isn't homebase."""
    try:
        found, status = [], json.loads(data)
        saved = ((status.get("extra") or {}).get("backups") or {}).get("apps") or {}
        for one in status["apps"]:
            if not re.fullmatch(r"[A-Za-z0-9._-]+", one["name"]):
                continue
            url, backup = one.get("url") or "", saved.get(one["name"])
            found.append(App(one["name"], one.get("title") or one["name"], str(one.get("state", "")), url if url.startswith(("http://", "https://")) else "",
                             int(one.get("memory_bytes") or 0), int(one.get("restarts") or 0),
                             None if backup is None else _when(backup.get("last_good")), str((backup or {}).get("error") or "")))
        return sorted(found, key=lambda one: (one.is_running, one.title.casefold()))
    except (ValueError, KeyError, TypeError, AttributeError):
        return None


def _when(text):
    try:
        # Go's own word for never is the year 1.
        found = datetime.datetime.fromisoformat(text or "")
        return found.timestamp() if found.year > 1 else 0
    except (ValueError, OverflowError):
        return 0


def lines(data):
    """From /api/apps/NAME/logs: the text, with the time in front of each line."""
    try:
        return "\n".join(f"{datetime.datetime.fromisoformat(one['time']).astimezone():%H:%M:%S}  {one['text']}" for one in json.loads(data) or [])
    except (ValueError, KeyError, TypeError):
        return None


def logs(name):
    """What it has said lately; None when homebase doesn't answer."""
    if not re.fullmatch(r"[A-Za-z0-9._-]+", name):
        return None
    try:
        with urllib.request.urlopen(f"{BASE}/api/apps/{name}/logs", timeout=5) as answer:
            return lines(answer.read(5_000_000))
    except (OSError, ValueError, http.client.HTTPException):
        return None


def look():
    try:
        with urllib.request.urlopen(BASE + "/api/status", timeout=3) as answer:
            return apps(answer.read(2_000_000))
    except (OSError, ValueError, http.client.HTTPException):
        return None


def request(what, name):
    if what not in ("start", "stop", "restart") or not re.fullmatch(r"[A-Za-z0-9._-]+", name):
        raise ValueError("not something Hop does")
    # homebase only takes these with a header that other websites can't add.
    return urllib.request.Request(f"{BASE}/api/apps/{name}/{what}", method="POST", data=b"", headers={"X-Homebase": "1"})


def change(what, name):
    """Whether it worked, and why not."""
    try:
        with urllib.request.urlopen(request(what, name), timeout=15):
            return True, ""
    except (OSError, http.client.HTTPException) as problem:
        return False, str(problem)
