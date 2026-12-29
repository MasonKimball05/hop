"""Whether there's a newer Hop, from its releases on GitHub. Asking says nothing about you."""

import hashlib
import json
import os
import re
import subprocess
import urllib.request
from dataclasses import dataclass

try:
    from .version import VERSION  # Written by build-deb.py.
except ImportError:
    VERSION = None  # Not from a package, so there's nothing to compare.

LATEST = "https://api.github.com/repos/MasonKimball05/hop/releases/latest"
PLACE = "https://github.com/MasonKimball05/hop/releases/"
MOST = 20_000_000
# The terminal stays, so you can read what went wrong.
INSTALL = 'sudo apt install "$1"; printf "\\nPress Return to close this. "; read -r _'


@dataclass(frozen=True)
class Release:
    version: str
    link: str
    # The file's SHA-256, as GitHub says it.
    digest: str

    @property
    def file(self):
        return f"hop-launcher_{self.version}_all.deb"

    @property
    def page(self):
        return f"{PLACE}tag/v{self.version}"


def is_newer(version, than):
    # As numbers: 1.10 comes after 1.9.
    return [int(part) for part in version.split(".")] > [int(part) for part in than.split(".")]


def newer(data, than):
    """From LATEST: the release if it's newer and has a package for Ubuntu."""
    try:
        found = json.loads(data)
        if found.get("draft") or found.get("prerelease") or not re.fullmatch(r"v\d+(\.\d+){1,3}", found["tag_name"]):
            return None
        version = found["tag_name"][1:]
        if not is_newer(version, than):
            return None
        for one in found["assets"]:
            made = Release(version, one["browser_download_url"], (one.get("digest") or "").removeprefix("sha256:"))
            # Only from where Hop's own releases are, and only one that can be checked.
            if one["name"] == made.file and made.link == f"{PLACE}download/v{version}/{made.file}" and re.fullmatch(r"[0-9a-f]{64}", made.digest):
                return made
    except (ValueError, KeyError, TypeError, AttributeError):
        pass
    return None


def _get(link, most, wait):
    asked = urllib.request.Request(link, headers={"User-Agent": "Hop", "Accept": "*/*"})
    with urllib.request.urlopen(asked, timeout=wait) as answer:
        data = answer.read(most + 1)
    if len(data) > most:
        raise ValueError("it’s too big")
    return data


def look():
    """(whether GitHub answered, a newer release or None)"""
    try:
        return True, newer(_get(LATEST, 2_000_000, 15), VERSION)
    except Exception:  # Offline, most often. It's asked again later.
        return False, None


def download(release, folder):
    """Puts the package in `folder`: (where it is, or None; what went wrong)."""
    try:
        data = _get(release.link, MOST, 60)
        if hashlib.sha256(data).hexdigest() != release.digest:
            return None, "what came isn’t what GitHub has"
        path = os.path.join(folder, release.file)
        with open(path + ".part", "wb") as file:
            file.write(data)
        os.replace(path + ".part", path)
        return path, ""
    except Exception as problem:
        return None, str(problem)


def install(path):
    """For a terminal: apt asks for your password there, and Hop never sees it."""
    return ["sh", "-c", INSTALL, "hop", path]


def install_here(path):
    """The same without a terminal: Ubuntu's own window asks for your password."""
    return ["pkexec", "/usr/bin/apt-get", "-y", "-o", "DPkg::Lock::Timeout=120", "install", os.path.abspath(path)]


# What pkexec ends with when you cancel, and when there's nothing to ask you with.
CANCELED, CANT_ASK = 126, 127


def is_whole():
    """Whether Hop's package is there and finished, not in the middle of an update."""
    try:
        found = subprocess.run(["dpkg-query", "-W", "-f", "${db:Status-Status}", "hop-launcher"], capture_output=True, text=True, timeout=5)
        return found.stdout == "installed"
    except (OSError, subprocess.TimeoutExpired):
        return False
