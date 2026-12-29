"""What you copy, noticed with Hop's window closed.

Ubuntu tells only the window in front what's copied. Older programs, which run through X11,
still hear of it, so this is a small one of those: `hop clipboard`. It says what's copied and
takes what to copy, a line of JSON each: {"text": "..."}. Hop runs it for its history, and a
Mac over SSH for one clipboard on both. It ends when whoever started it goes away.
"""

import json
import os
import subprocess
import sys
import threading

MOST = 100_000
# Password managers mark what's not to be kept.
PRIVATE = "x-kde-passwordmanagerhint"


def line(text):
    return json.dumps({"text": text}) + "\n"


def text_of(said):
    """The text in one line; None for anything else, or too much."""
    try:
        text = json.loads(said)["text"]
    except (ValueError, KeyError, TypeError):
        return None
    return text if isinstance(text, str) and text.strip() and len(text) <= MOST else None


def is_private(kinds):
    return any(PRIVATE in kind.lower() for kind in kinds)


class History:
    """The last things you copied, only for as long as Hop runs."""

    KEPT = 50

    def __init__(self):
        self.items = []

    def add(self, text):
        self.items = [text, *(one for one in self.items if one != text)][:self.KEPT]

    def remove(self, text):
        self.items = [one for one in self.items if one != text]


class Watcher:
    """`copied` gets each text, on a thread of its own."""

    PAUSE = 60

    def __init__(self, command, copied):
        self.command, self.copied = command, copied
        self.stopped, self.process = None, None

    @property
    def is_on(self):
        return self.stopped is not None

    def start(self):
        if not self.is_on:
            self.stopped = threading.Event()
            threading.Thread(target=self._watch, args=(self.stopped,), daemon=True).start()

    def stop(self):
        if self.is_on:
            self.stopped.set()
            self.stopped = None
            if self.process:
                self.process.terminate()

    def _watch(self, stopped):
        while not stopped.is_set():
            try:
                self.process = subprocess.Popen(self.command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, encoding="utf-8")
                if stopped.is_set():
                    self.process.terminate()
                for said in self.process.stdout:
                    if not stopped.is_set() and (text := text_of(said)):
                        self.copied(text)
                self.process.wait()
            except OSError:
                pass
            stopped.wait(self.PAUSE)


def _desktop():
    """Over SSH there's no word of where the desktop is, but the one you're logged in to says."""
    said = subprocess.run(["systemctl", "--user", "show-environment"], capture_output=True, text=True, timeout=10).stdout
    return dict(one.split("=", 1) for one in said.splitlines() if one.startswith(("DISPLAY=", "XAUTHORITY=")))


def use_x11():
    """Only counts before GTK is loaded: it stays with the desktop it opened first."""
    if not os.environ.get("DISPLAY"):
        os.environ.update(_desktop())
    os.environ.update(GDK_BACKEND="x11", GTK_A11Y="none")


def main():
    import gi
    gi.require_version("Gdk", "4.0")
    gi.require_version("Gtk", "4.0")
    from gi.repository import Gdk, GLib, Gtk
    if not os.environ.get("DISPLAY") or not Gtk.init_check():
        return "Nobody is logged in to the desktop there"
    if "X11" not in Gdk.Display.get_default().__gtype__.name:
        return "Hop couldn’t reach the clipboard there"
    board, loop = Gdk.Display.get_default().get_clipboard(), GLib.MainLoop()
    last, waiting = None, 0

    def read(number, tries):
        # Something newer came, or it's this one's own.
        if number != waiting or board.is_local():
            return
        kinds = board.get_formats().get_mime_types() or []
        if is_private(kinds):
            return

        def done(_, answer):
            nonlocal last
            try:
                text = board.read_text_finish(answer)
            except GLib.Error:
                # Whoever has it isn't always ready at once, and a picture has none.
                if tries > 1:
                    GLib.timeout_add(300, lambda: read(number, tries - 1))
                return
            if number != waiting or not text or text == last:
                return
            last = text
            if text_of(line(text)):
                sys.stdout.write(line(text))
                sys.stdout.flush()
        board.read_text_async(None, done)

    def changed(_):
        # Said twice for each: once before it's known what kind it is.
        nonlocal waiting
        waiting += 1
        GLib.timeout_add(150, read, waiting, 4)

    def put(text):
        nonlocal last, waiting
        last, waiting = text, waiting + 1
        board.set(text)

    def listen():
        for said in sys.stdin.buffer:
            if text := text_of(said):
                GLib.idle_add(put, text)
        GLib.idle_add(loop.quit)

    # What was copied before this started isn't news.
    GLib.timeout_add(700, lambda: board.connect("changed", changed) and False)
    threading.Thread(target=listen, daemon=True).start()
    try:
        loop.run()
    except (BrokenPipeError, KeyboardInterrupt):
        pass
    return 0
