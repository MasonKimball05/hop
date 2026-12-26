"""Puts files your other devices send into Downloads as they come, through Tailscale."""

import re
import subprocess
import threading

from . import tailnet


def names(text):
    """What arrived, from "wrote report.pdf as /home/me/Downloads/report.pdf (12 bytes)"."""
    return [found[1] for found in re.finditer(r"^(?:waiting for file\.*\s*)?wrote (.+) as .+ \(\d+ bytes\)$", text, re.M)]


class Receiver:
    """`arrived` gets the names, on a thread of its own. `needs_permission` once Tailscale
    has said this account may not."""

    PAUSE = 60

    def __init__(self, folder, arrived):
        self.folder, self.arrived = folder, arrived
        self.needs_permission = False
        self.stopped, self.process = None, None

    @property
    def is_on(self):
        return self.stopped is not None

    def start(self):
        if not self.is_on:
            self.needs_permission, self.stopped = False, threading.Event()
            threading.Thread(target=self._wait, args=(self.stopped,), daemon=True).start()

    def stop(self):
        if self.is_on:
            self.stopped.set()
            self.stopped = None
            if self.process:
                self.process.terminate()

    def _wait(self, stopped):
        while not stopped.is_set():
            try:
                # Ends once something has come.
                self.process = subprocess.Popen(tailnet.wait_for_files(self.folder), stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
                if stopped.is_set():
                    self.process.terminate()
                said = self.process.communicate()[0]
                worked = self.process.returncode == 0
            except OSError as problem:
                said, worked = str(problem), False
            if stopped.is_set():
                return
            came = names(said)
            # It only ends well once something came, even if it says so in words Hop doesn't know.
            if came or worked:
                self.arrived(came)
            # Not when it worked: a file's name can have those words in it.
            if not worked and tailnet.wants_permission(said):
                self.needs_permission = True
                return
            # Off, or signed out. One that ends at once without a file mustn't spin either.
            if not worked or not came:
                stopped.wait(self.PAUSE)
