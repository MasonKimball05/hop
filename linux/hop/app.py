"""Hop itself: one that stays running, and what other programs and devices can ask of it."""

import os
import shutil
import sys
import threading
import time

from . import clip

if sys.argv[1:] == ["clipboard"]:
    clip.use_x11()  # Before GTK, which opens the desktop as soon as it's loaded.

import gi  # noqa: E402

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw, Gdk, Gio, GLib, Gtk  # noqa: E402

from . import alerts, look, prefs, receive, receiver, release, saved  # noqa: E402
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
        self.clips = clip.History()
        self.clip_watcher = clip.Watcher([*START, "clipboard"], lambda text: GLib.idle_add(lambda: self.copied(text) and False))
        self.sync_clipboard()
        self.look_around()
        GLib.timeout_add_seconds(60, self.look_around)
        # Stays running with its window closed, so the next time is quick.
        self.hold()

    def do_shutdown(self):
        if self.receiver:
            self.receiver.stop()
            self.clip_watcher.stop()
        Adw.Application.do_shutdown(self)

    # MARK: In the background

    def sync_clipboard(self):
        if self.prefs["keeps_clipboard"]:
            self.clip_watcher.start()
        else:
            self.clip_watcher.stop()
            self.clips.items = []

    def copied(self, text):
        # One on its way when you turned it off.
        if not self.prefs["keeps_clipboard"]:
            return
        self.clips.add(text)
        if self.window and self.window.page == "clipboard" and self.window.get_visible():
            self.window.fill()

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

    @property
    def is_busy(self):
        """With something going that wouldn't outlast starting again."""
        return bool(self.window and (self.window.panels["timer"].left or self.window.awake or self.window.is_working))

    @property
    def is_updated(self):
        """Whether there's another Hop on the disk by now, all of it."""
        now = _installed()
        return bool(now and now != self.began_as and release.is_whole())

    def start_again(self, words):
        """The one on the disk takes over from this one, and does what `words` say."""
        self.receiver.stop()
        self.clip_watcher.stop()
        GLib.idle_add(lambda: os.execv(sys.executable, [*START, *words]))

    def look_around(self):
        """Every minute, for something you'd want to know."""
        # Installed without Hop, as by Ubuntu's updater. Not while you're using it.
        if not self.is_busy and not (self.window and self.window.get_visible()) and self.is_updated:
            self.start_again(["background"])
            return False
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

    def command_done(self, name, worked):
        note = Gio.Notification.new(f"{name} is done" if worked else f"{name} didn’t work")
        note.set_default_action_and_target("app.page", GLib.Variant("s", "commands"))
        self.send_notification("command", note)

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
        # What you sent is for this one: started again with it, it would be in the list of processes.
        if words[:1] != ["receive"] and not self.is_busy and self.is_updated:
            # Updated since it started. A window that's open comes back.
            self.start_again([] if words == ["background"] and self.window and self.window.get_visible() else words)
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
    if sys.argv[1:2] == ["run"]:
        sys.exit(saved.run_here(sys.argv[2]) if len(sys.argv) == 3 else "hop run ID")
    if sys.argv[1:] == ["clipboard"]:
        sys.exit(clip.main())
    if sys.argv[1:2] == ["receive"]:
        text = receive.read(sys.stdin.buffer)
        if not text:
            sys.exit("There was nothing to receive")
        if not receive.is_open(APP_ID):
            sys.exit("Hop isn’t open there")
        sys.argv = [sys.argv[0], "receive", text]
    return Hop().run(sys.argv)
