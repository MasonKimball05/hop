"""Your other devices, through the `tailscale` command and its own sign-in."""

import json
import re
from dataclasses import dataclass

STATUS = ["tailscale", "status", "--json"]
ICONS = {"macOS": "computer-symbolic", "iOS": "phone-symbolic", "android": "phone-symbolic", "windows": "computer-symbolic", "linux": "network-server-symbolic", "tvOS": "video-display-symbolic"}
NAMES = {"macOS": "Mac", "iOS": "iPhone or iPad", "android": "Android", "windows": "Windows", "linux": "Linux", "tvOS": "Apple TV"}


@dataclass(frozen=True)
class Device:
    id: str
    name: str
    # What it's reached by: its short name on your tailnet.
    host: str
    address: str
    system: str
    is_online: bool
    is_me: bool = False

    @property
    def icon(self):
        return ICONS.get(self.system, "computer-symbolic")

    @property
    def kind(self):
        return NAMES.get(self.system, self.system)

    @property
    def takes_ssh(self):
        return self.system in ("macOS", "linux", "windows")

    @property
    def screen(self):
        """The link that shows its screen, for those that can share it."""
        return {"windows": f"rdp://{self.host}", "macOS": f"vnc://{self.host}"}.get(self.system)


def devices(text):
    """From STATUS: this one first, then those that are on. None when Tailscale is off."""
    try:
        status = json.loads(text)
        if status.get("BackendState") != "Running":
            return None
        me = status["Self"]
        # Computers other people have shared with you aren't yours to send things to.
        others = [peer for peer in (status.get("Peer") or {}).values() if peer.get("UserID") == me.get("UserID") and not peer.get("ShareeNode")]
        found = [_device(me, True)] + sorted((_device(peer) for peer in others), key=lambda one: (not one.is_online, one.name.casefold()))
        return [one for one in found if one.host and one.address]
    except (ValueError, KeyError, TypeError, AttributeError):
        return None


def _device(info, is_me=False):
    host = (info.get("DNSName") or "").split(".")[0]
    host = host if re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9-]*", host) else ""
    name = info.get("HostName") or host
    # What an iPhone calls itself; its name on the tailnet says more.
    name = host if name == "localhost" else name
    addresses = info.get("TailscaleIPs") or []
    return Device(str(info.get("ID", host)), name, host, addresses[0] if addresses else "", info.get("OS", ""), bool(info.get("Online")) or is_me, is_me)


def send(paths, device):
    # Whole paths, so a file called "-x" isn't an option.
    if not paths or not all(path.startswith("/") for path in paths):
        raise ValueError("not files")
    return ["tailscale", "file", "cp", *paths, device.host + ":"]


def fetch(folder):
    return ["tailscale", "file", "get", "--conflict=rename", folder]


def wait_for_files(folder):
    return ["tailscale", "file", "get", "--wait", "--verbose", "--conflict=rename", folder]


def ping(device):
    return ["tailscale", "ping", "--c=1", "--timeout=4s", device.address]


def pinged(text):
    """How long it took and how it got there, from "pong from … via … in 12ms"."""
    found = re.search(r"via (\S+) in (\S+)", text)
    if not found:
        return None
    return f"{found[2]}, {'through a relay' if found[1].startswith('DERP') else 'directly'}"


def is_name(text):
    """Whether it can be the name you sign in with somewhere."""
    return re.fullmatch(r"[A-Za-z_][A-Za-z0-9._-]*", text) is not None


def ssh(device, name=""):
    if name and not is_name(name):
        raise ValueError("not a name")
    return ["ssh", "--", f"{name}@{device.host}" if name else device.host]


def wants_permission(problem):
    """Tailscale lets only root change things until it's told who else may."""
    return any(words in problem.lower() for words in ("access denied", "operator", "permission denied", "requires root"))
