"""Hop itself: one that stays running, and what other programs and devices can ask of it."""

import os
import shutil
import sys
import threading
import time

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gdk, Gio, GLib, Gtk  # noqa: E402

from . import alerts, look, prefs, receive, receiver, release  # noqa: E402
from .window import Window, in_background  # noqa: E402

APP_ID = "com.masonkimball.Hop"
DAY = 86400
# How this Hop was started, without what it was asked.
START = sys.orig_argv[:len(sys.orig_argv) - len(sys.argv) + 1]


def _installed():
    """Which copy of Hop is on the disk; another one after an update."""
    try:
        found = os.stat(__file__)
        return found.st_ino, found.st_ctime_ns
    except OSError:
        return None  # In the middle of an update, or removed.


class Hop(Adw.Application):
    def __init__(self):
        # Opened again, as by its shortcut, it shows the window it has.
        super().__init__(application_id=APP_ID, flags=Gio.ApplicationFlags.HANDLES_COMMAND_LINE)
        self.window, self.style = None, None
        self.began_as = _installed()
        self.prefs, self.receiver, self.news, self.is_looking = None, None, alerts.News(), False
        # A newer Hop, once there is one, and when to ask again.
        self.newer, self.asks_again, self.is_asking = None, 0, False

    def do_startup(self):
        Adw.Application.do_startup(self)
        self.style = Gtk.CssProvider()
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), self.style, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
        copy = Gio.SimpleAction.new("copy", GLib.VariantType.new("s"))
        copy.connect("activate", lambda _, text: self.copy(text.get_string()))
        self.add_action(copy)
        send = Gio.SimpleAction.new("send-page", GLib.VariantType.new("s"))
        send.connect("activate", lambda _, link: self.send_page(link.get_string()))
        self.add_action(send)
        page = Gio.SimpleAction.new("page", GLib.VariantType.new("s"))
        page.connect("activate", lambda _, name: self.show_page(name.get_string()))
        self.add_action(page)
        update = Gio.SimpleAction.new("update", None)
        update.connect("activate", lambda *_: self.offer_update())
        self.add_action(update)
        downloads = Gio.SimpleAction.new("downloads", None)
        downloads.connect("activate", lambda *_: Gio.AppInfo.launch_default_for_uri_async(GLib.filename_to_uri(self.downloads(), None), None, None, None))
        self.add_action(downloads)
        self.prefs = prefs.Prefs(os.path.join(GLib.get_user_data_dir(), "hop"))
        self.receiver = receiver.Receiver(self.downloads(), lambda names: GLib.idle_add(lambda: self.files_came(names) and False))
        self.sync_receiver()
        self.look_around()
        GLib.timeout_add_seconds(60, self.look_around)
        # Stays running with its window closed, so the next time is quick.
        self.hold()

    def do_shutdown(self):
        if self.receiver:
            self.receiver.stop()
        Adw.Application.do_shutdown(self)

    # MARK: In the background

    @staticmethod
    def downloads():
        return GLib.get_user_special_dir(GLib.UserDirectory.DIRECTORY_DOWNLOAD) or os.path.expanduser("~")

    def sync_receiver(self):
        if self.prefs["receives"] and shutil.which("tailscale"):
            self.receiver.start()
        else:
            self.receiver.stop()

    def files_came(self, names):
        note = Gio.Notification.new(f"{names[0]} arrived" if len(names) == 1 else f"{len(names)} files arrived" if names else "Files arrived")
        note.set_body("In Downloads, from one of your devices")
        note.set_default_action("app.downloads")
        note.add_button("Show", "app.downloads")
        self.send_notification(None, note)

    def look_around(self):
        """Every minute, for something you'd want to know."""
        self.look_for_newer()
        if self.prefs["alerts"] and not self.is_looking:
            self.is_looking = True

            def work():
                try:
                    found = alerts.look()
                except Exception as problem:  # It's asked again in a minute.
                    print(f"Hop couldn’t look around: {problem!r}")
                    found = None
                GLib.idle_add(lambda: self.saw(found) and False)
            threading.Thread(target=work, daemon=True).start()
        return True

    def saw(self, found):
        self.is_looking = False
        if found is None or not self.prefs["alerts"]:
            return
        tell, over = self.news.look(found, time.monotonic())
        for id_ in over:
            self.withdraw_notification("alert:" + id_)
        for one in tell:
            note = Gio.Notification.new(one.title)
            note.set_body(one.about)
            note.set_default_action_and_target("app.page", GLib.Variant("s", one.page))
            self.send_notification("alert:" + one.id, note)

    def look_for_newer(self, done=None):
        """Once a day, or now if `done` wants to know; it gets whether GitHub answered."""
        # By the clock on the wall, which goes on while the computer sleeps.
        now = time.time()
        if release.VERSION is None or self.is_asking or done is None and (not self.prefs["looks_for_new"] or now < self.asks_again):
            return
        self.is_asking, self.asks_again = True, now + DAY

        def found(answer):
            self.is_asking = False
            worked, newer = answer
            if worked:
                self.newer = newer
                if newer and done is None and self.prefs["told_version"] != newer.version:
                    self.prefs["told_version"] = newer.version
                    note = Gio.Notification.new(f"Hop {newer.version} is out")
                    note.set_body(f"You have {release.VERSION}")
                    note.set_default_action("app.update")
                    note.add_button("Get It…", "app.update")
                    self.send_notification("update", note)
            else:
                self.asks_again = time.time() + 3600
            if self.window:
                self.window.first.fill()
            if done:
                done(worked)
        in_background(release.look, found)

    def offer_update(self):
        if self.window is None:
            self.window = Window(self)
        self.window.present()
        if self.newer:
            self.window.ask_to_update(self.newer)
        else:
            # From a notification that was there before Hop was opened again.
            self.look_for_newer(lambda worked: self.window.ask_to_update(self.newer) if self.newer else self.window.say("You have the latest Hop" if worked else "GitHub didn’t answer"))

    def show_page(self, name):
        if name not in Window.LISTS and name not in Window.PANELS or name == "device":
            return
        if self.window is None:
            self.window = Window(self)
        self.window.present()
        self.window.go(name)

    def set_theme(self, theme):
        self.style.load_from_string(look.css(theme))

    def do_activate(self):
        if self.window is None:
            self.window = Window(self)
        # GTK can call a window it has just put away active.
        if self.window.get_visible() and self.window.is_active():
            self.window.set_visible(False)
        else:
            self.window.present()

    def do_command_line(self, line):
        words = line.get_arguments()[1:]
        now = _installed()
        is_busy = self.window and (self.window.panels["timer"].left or self.window.awake)
        # What you sent is for this one: started again with it, it would be in the list of processes.
        if now and now != self.began_as and not is_busy and words[:1] != ["receive"]:
            # Updated since it started: the new one takes over, and does what was asked.
            self.receiver.stop()
            GLib.idle_add(lambda: os.execv(sys.executable, [*START, *words]))
            return 0
        if words[:1] == ["receive"] and len(words) == 2:
            self.receive(words[1])
        # At login it only gets ready.
        elif words != ["background"]:
            self.activate()
        return 0

    def receive(self, text):
        """Something you sent from another device: a page opens, and text waits to be copied."""
        if page := receive.page(text):
            Gio.AppInfo.launch_default_for_uri_async(page, None, None, None)
            return
        note = Gio.Notification.new("Text from another device")
        note.set_body(text[:150])
        note.set_default_action_and_target("app.copy", GLib.Variant("s", text))
        note.add_button_with_target("Copy", "app.copy", GLib.Variant("s", text))
        self.send_notification("received", note)

    def send_page(self, link):
        if not receive.page(link):
            return
        if self.window is None:
            self.window = Window(self)
            self.window.present()
        # The first time, once it knows which devices are on.
        GLib.timeout_add(100 if self.window.devices else 1500, lambda: self.window.send_page(link) and False)

    def copy(self, text):
        # Ubuntu lets only the window in front change what's copied.
        if self.window is None or not self.window.is_active():
            self.activate()
        GLib.timeout_add(300, lambda: self.window.copy(text) and False)


def main():
    GLib.set_application_name("Hop")
    if sys.argv[1:2] == ["receive"]:
        text = receive.read(sys.stdin.buffer)
        if not text:
            sys.exit("There was nothing to receive")
        if not receive.is_open(APP_ID):
            sys.exit("Hop isn’t open there")
        sys.argv = [sys.argv[0], "receive", text]
    return Hop().run(sys.argv)
