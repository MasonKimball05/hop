"""The apps homebase runs on this computer (github.com/MasonKimball05/homebase)."""

import http.client
import json
import re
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


def apps(data):
    """From /api/status; None when that isn't homebase."""
    try:
        found = []
        for one in json.loads(data)["apps"]:
            if not re.fullmatch(r"[A-Za-z0-9._-]+", one["name"]):
                continue
            url = one.get("url") or ""
            found.append(App(one["name"], one.get("title") or one["name"], str(one.get("state", "")), url if url.startswith(("http://", "https://")) else "",
                             int(one.get("memory_bytes") or 0), int(one.get("restarts") or 0)))
        return sorted(found, key=lambda one: (one.is_running, one.title.casefold()))
    except (ValueError, KeyError, TypeError, AttributeError):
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
