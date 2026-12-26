"""Your files, by name. Looked through once when Hop opens, and kept only in memory."""

import os
import time

MOST, LONGEST = 60_000, 6.0
SKIPPED = {"node_modules", "__pycache__", "venv", "target", "build", "dist", "snap", "site-packages"}


def find(home, most=MOST, longest=LONGEST):
    """Everything under `home` that isn't hidden or a program's own, nearest first."""
    found, waiting, until = [], [home], time.monotonic() + longest
    while waiting and len(found) < most and time.monotonic() < until:
        folder = waiting.pop(0)
        try:
            with os.scandir(folder) as entries:
                for entry in entries:
                    if entry.name.startswith(".") or entry.name in SKIPPED:
                        continue
                    found.append(entry.path)
                    if entry.is_dir(follow_symlinks=False):
                        waiting.append(entry.path)
        except OSError:
            continue
    return found[:most]


def matches(text, paths, most=8):
    """Those with every word in their name, the shortest names first."""
    words = text.casefold().split()
    if len(text.strip()) < 3:
        return []
    fits = [path for path in paths if all(word in os.path.basename(path).casefold() for word in words)]
    start = words[0]
    return sorted(fits, key=lambda path: (not os.path.basename(path).casefold().startswith(start), len(os.path.basename(path)), path))[:most]
