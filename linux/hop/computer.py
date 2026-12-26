"""What this computer is doing, from /proc, systemd and Docker."""

import os
import pwd
import re
import shutil
import signal
from dataclasses import dataclass


@dataclass(frozen=True)
class Process:
    pid: int
    name: str
    user: str
    is_mine: bool
    # Percent of one core, so it can be over 100, and bytes.
    cpu: float
    memory: int
    # When it began. A number can be used again for another process, but not with this too.
    began: int
    # How it was started, to tell one "python" from another.
    command: str = ""


@dataclass(frozen=True)
class Service:
    unit: str
    about: str
    state: str  # "running", "failed", "exited", "dead"…
    # Set up under your own account, so changing it takes no password.
    is_yours: bool = False

    @property
    def name(self):
        return self.unit.removesuffix(".service")

    @property
    def can_stop(self):
        # One that crashes and is started again and again too.
        return self.state in ("running", "auto-restart", "auto-restart-queued", "start", "start-pre", "start-post")


@dataclass(frozen=True)
class Container:
    name: str
    state: str
    status: str
    image: str

    @property
    def can_stop(self):
        return self.state in ("running", "restarting", "paused")


def _read(*path):
    try:
        with open(os.path.join(*path), encoding="utf-8", errors="replace") as file:
            return file.read()
    except OSError:
        return ""


class Watcher:
    """Looks at /proc now and then; how busy things are is what changed since the last look."""

    def __init__(self, proc="/proc", sys="/sys", tick=None, page=None):
        self.proc, self.sys = proc, sys
        self.tick = tick or os.sysconf("SC_CLK_TCK")
        self.page = page or os.sysconf("SC_PAGE_SIZE")
        self._total, self._spent = None, {}
        self._names = {}

    def busy(self):
        """The share of the processor in use since the last call, from 0 to 1; None at first."""
        # Guests' time, after the eighth, is in the first two as well.
        now = [int(n) for n in (_read(self.proc, "stat").split("\n")[0].split()[1:9])]
        was, self._total = self._total, now
        if not was or len(now) < 5:
            return None
        spent = [b - a for a, b in zip(was, now)]
        return min(max(1 - (spent[3] + spent[4]) / sum(spent), 0), 1) if sum(spent) > 0 else None

    def memory(self):
        """The share in use, and how much there is in bytes."""
        sizes = {m[1]: int(m[2]) * 1024 for m in re.finditer(r"^(\w+):\s+(\d+) kB", _read(self.proc, "meminfo"), re.M)}
        total = sizes.get("MemTotal", 0)
        return (1 - sizes.get("MemAvailable", total) / total, total) if total else (None, 0)

    def temperature(self):
        """Of the processor, in Celsius, from its own sensor if it has one."""
        found = {}
        for folder, name, value in (("class/hwmon", "name", "temp1_input"), ("class/thermal", "type", "temp")):
            base = os.path.join(self.sys, folder)
            for one in sorted(os.listdir(base)) if os.path.isdir(base) else []:
                degrees = _read(base, one, value).strip()
                if degrees.isdigit() and 1000 <= int(degrees) <= 150_000:
                    found.setdefault(_read(base, one, name).strip(), int(degrees) / 1000)
        return next((found[n] for n in ("coretemp", "k10temp", "zenpower", "x86_pkg_temp", "cpu_thermal", "cpu-thermal", "acpitz") if n in found), None)

    def uptime(self):
        words = _read(self.proc, "uptime").split()
        return float(words[0]) if words else None

    def processes(self, now):
        """Every process but the system's own threads, the busiest first. `now` in seconds."""
        found, spent = [], {}
        for pid in os.listdir(self.proc):
            if not pid.isdigit():
                continue
            # Its name is in parentheses, and can have spaces and parentheses of its own.
            text = _read(self.proc, pid, "stat")
            start, end = text.find("("), text.rfind(")")
            rest = text[end + 2:].split()
            if start < 0 or len(rest) < 22 or rest[1] == "2" or pid == "2":
                continue
            ticks, began = int(rest[11]) + int(rest[12]), int(rest[19])
            key = (int(pid), began)
            spent[key] = (ticks, now)
            was = self._spent.get(key)
            cpu = (ticks - was[0]) / self.tick / (now - was[1]) * 100 if was and now > was[1] else 0.0
            try:
                owner = os.stat(os.path.join(self.proc, pid)).st_uid
            except OSError:
                continue
            found.append(Process(int(pid), text[start + 1:end], self._user(owner), owner == os.getuid(), max(cpu, 0.0), int(rest[21]) * self.page, began,
                                 " ".join(_read(self.proc, pid, "cmdline").replace("\0", " ").split())))
        self._spent = spent
        return sorted(found, key=lambda one: (-round(one.cpu, 1), -one.memory, one.pid))

    def began(self, pid):
        text = _read(self.proc, str(pid), "stat")
        rest = text[text.rfind(")") + 2:].split()
        return int(rest[19]) if len(rest) > 19 else None

    def quit(self, process, force=False):
        """Asks it to quit, or makes it. False if it has already gone."""
        if self.began(process.pid) != process.began:
            return False
        try:
            os.kill(process.pid, signal.SIGKILL if force else signal.SIGTERM)
        except ProcessLookupError:
            return False
        return True

    def _user(self, number):
        if number not in self._names:
            try:
                self._names[number] = pwd.getpwuid(number).pw_name
            except KeyError:
                self._names[number] = str(number)
        return self._names[number]


def disk(path="/"):
    """The share of the disk in use, and what's free in bytes."""
    use = shutil.disk_usage(path)
    return (use.used / (use.used + use.free) if use.used + use.free else None), use.free


# MARK: Services and containers

SERVICES = ["systemctl", "list-units", "--type=service", "--all", "--plain", "--no-legend", "--no-pager"]
YOURS = SERVICES[:1] + ["--user"] + SERVICES[1:]
CONTAINERS = ["docker", "ps", "-a", "--format", "{{.Names}}|{{.State}}|{{.Status}}|{{.Image}}"]


def own_units():
    """The services you've added to your account; the rest of an account's are the desktop's."""
    try:
        return set(os.listdir(os.path.expanduser("~/.config/systemd/user")))
    except OSError:
        return set()


def services(text, yours="", own=()):
    """From SERVICES and YOURS: failed ones first, then those you added, then those running.
    Ones that aren't installed are left out, and so are the desktop's own."""
    found = [Service(one.unit, one.about, one.state, True) for one in _services(yours) if one.unit in own or one.state == "failed"] + _services(text)
    order = {"failed": 0, "running": 2}
    return sorted(found, key=lambda one: (1 if one.is_yours and one.state != "failed" else order.get(one.state, 3), one.name.casefold()))


def _services(text):
    found = []
    for line in text.splitlines():
        words = line.split(None, 4)
        if len(words) >= 4 and words[0].endswith(".service") and words[1] == "loaded":
            found.append(Service(words[0], words[4].strip() if len(words) > 4 else "", words[3]))
    return found


def containers(text):
    found = [Container(*line.split("|", 3)) for line in text.splitlines() if line.count("|") >= 3]
    return sorted(found, key=lambda one: (one.state != "running", one.name))


def change(kind, what, name, is_yours=False):
    """The command that starts, stops or restarts one. Ubuntu itself asks for a password when
    it wants one; Hop never sees it."""
    if what not in ("start", "stop", "restart") or not name or name.startswith("-"):
        raise ValueError("not something Hop does")
    return ["systemctl"] + (["--user"] if is_yours else []) + [what, "--", name] if kind == "service" else ["docker", what, "--", name]


# MARK: Words

def size(count):
    for unit in ("bytes", "KB", "MB"):
        if count < 1000:
            return f"{count:.0f} {unit}"
        count /= 1000
    return f"{count:.1f} GB" if count < 100 else f"{count:.0f} GB"


def length(seconds):
    minutes = int(max(seconds, 0)) // 60
    hours = minutes // 60
    if hours >= 48:
        return f"{hours // 24} days"
    if hours:
        return f"{hours} h {minutes % 60} min" if minutes % 60 else f"{hours} h"
    return f"{minutes} min"
