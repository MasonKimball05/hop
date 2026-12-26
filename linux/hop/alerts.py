"""What's worth telling you about this computer, once each, while Hop is in the background."""

import os
import re
import subprocess
from dataclasses import dataclass

from . import computer, homebase

FULL, HOT = 0.9, 90
UPDATES, RESTART = "/var/lib/update-notifier/updates-available", "/run/reboot-required"


@dataclass(frozen=True)
class Problem:
    id: str
    title: str
    about: str
    # The page of Hop's that shows it.
    page: str


def updates(path=UPDATES):
    """How many are waiting and how many of those are for security, as Ubuntu last counted;
    None if it doesn't say."""
    try:
        with open(path, encoding="utf-8", errors="replace") as file:
            text = file.read()
    except OSError:
        return None
    every = re.search(r"^(\d+) updates? can be applied immediately", text, re.M)
    safety = re.search(r"^(\d+) of these updates (?:is a|are) standard security update", text, re.M)
    return (int(every[1]), int(safety[1]) if safety else 0) if every else (0, 0)


def needs_restart(path=RESTART):
    return os.path.exists(path)


def problems(services, apps, used, free, warm, restart):
    found = [Problem(("yours:" if one.is_yours else "service:") + one.unit, f"{one.name} failed", one.about, "services") for one in services if one.state == "failed"]
    found += [Problem("homebase:" + one.name, f"{one.title} crashed", "homebase is starting it again" if one.state == "backoff" else "homebase won’t start it again by itself", "homebase") for one in apps or [] if one.has_crashed]
    found += [Problem("backup:" + one.name, f"{one.title} wasn’t backed up", one.backup_problem, "homebase") for one in apps or [] if one.backup_problem]
    if used is not None and used >= FULL:
        found.append(Problem("disk", "The disk is almost full", f"{computer.size(free)} left", "files"))
    if warm is not None and warm >= HOT:
        found.append(Problem("heat", "It’s running hot", f"{warm:.0f}°C", "processes"))
    if restart:
        found.append(Problem("restart", "Restart to finish updating", "Ubuntu has installed updates that need it", "controls"))
    return found


class News:
    """Tells what's new since the last look. The first look only learns what's already so."""

    AGAIN = 3600

    def __init__(self):
        self.last, self.told, self.is_first = {}, {}, True

    def look(self, found, now):
        """(those to tell, ids that are over)"""
        ids = {one.id: one for one in found}
        over = [id_ for id_ in self.last if id_ not in ids]
        tell = []
        for one in found:
            # A moment's heat isn't news: it has to be so twice in a row.
            is_new = one.id not in self.told if one.id != "heat" else one.id in self.last and one.id not in self.told
            if self.is_first:
                self.told[one.id] = now
            elif is_new:
                self.told[one.id] = now
                tell.append(one)
        # One that comes and goes is told again only after a while.
        self.told = {id_: at for id_, at in self.told.items() if id_ in ids or now - at < self.AGAIN}
        self.last, self.is_first = ids, False
        return tell, over


def _said(command):
    try:
        return subprocess.run(command, capture_output=True, text=True, errors="replace", timeout=15, env={**os.environ, "LC_ALL": "C"}).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


def look():
    """Everything there is to see now. Slow: not for the window's own thread."""
    used, free = computer.disk()
    services = computer.services(_said(computer.SERVICES), _said(computer.YOURS), computer.own_units())
    return problems(services, homebase.look(), used, free, computer.Watcher().temperature(), needs_restart())
