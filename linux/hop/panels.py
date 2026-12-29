"""The pages that aren't lists: Controls, Timer and Settings."""

import time

from gi.repository import Adw, Gio, GLib, Gtk

from . import look, media, release, shortcut, startup


def _settings(schema, key):
    """GNOME's own setting, or None where there isn't one."""
    source = Gio.SettingsSchemaSource.get_default()
    found = source and source.lookup(schema, True)
    return Gio.Settings.new(schema) if found and found.has_key(key) else None


class Panel(Gtk.ScrolledWindow):
    def __init__(self, *groups):
        super().__init__(hscrollbar_policy=Gtk.PolicyType.NEVER, vexpand=True, child=look.box(*groups, space=18, margin_bottom=12))


def _group(title, *rows, about=""):
    made = Adw.PreferencesGroup(title=title, description=about)
    for row in rows:
        made.add(row)
    return made


def _action(title, about, name, act, *styles):
    row = Adw.ActionRow(title=title, subtitle=about)
    made = look.button(name, act, *styles)
    made.set_valign(Gtk.Align.CENTER)
    row.add_suffix(made)
    return row


class Controls(Panel):
    def __init__(self, window):
        self.window, self.waiting, self.is_filling = window, None, False
        self.slider = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, 100, 1)
        self.slider.set_size_request(260, -1)
        self.slider.connect("value-changed", self.louder)
        self.volume = Adw.ActionRow(title="Volume")
        self.volume.add_suffix(self.slider)
        self.mute = Adw.SwitchRow(title="Mute")
        self.mute.connect("notify::active", lambda row, _: None if self.is_filling else window.run(media.set_muted(row.get_active()), window.told("Couldn’t mute it")))
        switches = []
        interface = _settings("org.gnome.desktop.interface", "color-scheme")
        if interface:
            dark = Adw.SwitchRow(title="Dark Mode", active=interface.get_string("color-scheme") == "prefer-dark")
            dark.connect("notify::active", lambda row, _: interface.set_string("color-scheme", "prefer-dark" if row.get_active() else "default"))
            switches.append(dark)
        for title, about, schema, key, is_backward in (("Night Light", "Warmer colors in the evening", "org.gnome.settings-daemon.plugins.color", "night-light-enabled", False),
                                                       ("Do Not Disturb", "Keeps banners away", "org.gnome.desktop.notifications", "show-banners", True)):
            if settings := _settings(schema, key):
                row = Adw.SwitchRow(title=title, subtitle=about)
                settings.bind(key, row, "active", Gio.SettingsBindFlags.INVERT_BOOLEAN if is_backward else Gio.SettingsBindFlags.DEFAULT)
                switches.append(row)
        self.awake = Adw.SwitchRow(title="Keep Awake", subtitle="Until you turn it off or quit Hop")
        self.awake.connect("notify::active", lambda row, _: window.keep_awake(row.get_active()))
        switches.append(self.awake)
        super().__init__(_group("Sound", self.volume, self.mute), _group("This Computer", *switches),
                         _group("Power", _action("Lock Screen", "", "Lock", window.lock), _action("Sleep", "Your other devices can’t reach it while it sleeps", "Sleep", window.sleep),
                                _action("Restart", "", "Restart…", lambda: window.ask_power("reboot")), _action("Shut Down", "", "Shut Down…", lambda: window.ask_power("poweroff"), "destructive-action")),
                         _group("Updates", _action("Software Updater", "Ubuntu’s own", "Open", window.open_updates)))

    def fill(self):
        def done(worked, said, _problem):
            found = media.volume(said) if worked else None
            self.volume.set_sensitive(found is not None)
            self.mute.set_sensitive(found is not None)
            self.volume.set_subtitle("" if found else "There’s no speaker to change")
            if found:
                self.is_filling = True
                self.slider.set_value(found[0] * 100)
                self.mute.set_active(found[1])
                self.is_filling = False
        self.window.run(media.VOLUME, done)

    def louder(self, slider):
        if self.is_filling or self.waiting:
            return
        # A drag changes it many times a second.
        def change():
            self.waiting = None
            self.window.run(media.set_volume(slider.get_value() / 100), self.window.told("Couldn’t change the volume"))
        self.waiting = GLib.timeout_add(120, change)


class Timer(Panel):
    CHOICES = (5, 15, 25, 45, 60)

    def __init__(self, window):
        self.window, self.until, self.length = window, None, 0
        self.clock, self.about = look.label("", "hop-clock", x=0.5), look.label("", "dim-label", x=0.5)
        self.bar = Gtk.ProgressBar(margin_start=60, margin_end=60)
        self.choices = look.box(across=True, halign=Gtk.Align.CENTER)
        for minutes in self.CHOICES:
            self.choices.append(look.button(f"{minutes} min", lambda minutes=minutes: self.start(minutes), "pill"))
        self.end = look.button("End", self.stop, "pill")
        self.end.set_halign(Gtk.Align.CENTER)
        super().__init__(look.box(self.clock, self.about, self.bar, self.choices, self.end, space=16, margin_top=50))
        self.fill()

    @property
    def left(self):
        return max(self.until - time.monotonic(), 0) if self.until else None

    def words(self):
        left = self.left
        return "" if left is None else f"{int(left + .99) // 60}:{int(left + .99) % 60:02}"

    def start(self, minutes):
        self.window.prefs["minutes"] = minutes
        self.length, self.until = minutes * 60, time.monotonic() + minutes * 60
        # Its own, so it ends on time with the window closed.
        GLib.timeout_add(1000, self.tick)
        self.fill()

    def tick(self):
        if self.until is None:
            return False
        if self.left <= 0:
            minutes, self.until = self.length // 60, None
            self.window.notify_done(f"{minutes} minutes are up")
        self.fill()
        return self.until is not None

    def stop(self):
        self.until = None
        self.fill()

    def fill(self):
        going = self.until is not None
        self.clock.set_text(self.words() if going else f"{self.window.prefs['minutes']}:00")
        self.about.set_text("Hop tells you when it’s over, even with this window closed" if going else "How long do you want to focus?")
        self.bar.set_visible(going)
        if going:
            self.bar.set_fraction(1 - self.left / self.length)
        self.choices.set_visible(not going)
        self.end.set_visible(going)


class Settings(Panel):
    def __init__(self, window):
        self.window = window
        swatches, group = look.box(across=True, space=12, halign=Gtk.Align.CENTER, margin_top=6, margin_bottom=6), None
        for key, (name, *_colors) in look.THEMES.items():
            one = Gtk.ToggleButton(tooltip_text=name, active=window.prefs["theme"] == key, group=group)
            one.update_property([Gtk.AccessibleProperty.LABEL], [name])
            group = group or one
            one.add_css_class("hop-swatch")
            one.add_css_class(key)
            one.connect("toggled", lambda one, key=key: window.set_theme(key) if one.get_active() else None)
            swatches.append(one)
        theme = _group("Theme")
        theme.add(swatches)
        rows = []
        self.keys = None
        if shortcut.is_there():
            self.keys = Adw.SwitchRow(title=f"Open Hop with {shortcut.WORDS}", subtitle="From any app. To use other keys, change it in Settings ▸ Keyboard ▸ Custom Shortcuts", active=shortcut.is_on())
            self.keys.connect("notify::active", lambda row, _: window.set_shortcut(row.get_active()) if row.get_active() != shortcut.is_on() else None)
            rows.append(self.keys)
        login = Adw.SwitchRow(title="Open at Login", subtitle="Without its window, ready for its keys and what your other devices send", active=startup.is_on())
        login.connect("notify::active", lambda row, _: startup.turn(row.get_active()) or window.say("Hop couldn’t change that"))
        rows.append(login)
        background = []
        for key, title, about, changed in (("alerts", "Say When Something’s Wrong", "A service or homebase app fails, the disk is almost full, it runs hot, or it needs a restart", lambda: window.get_application().look_around()),
                                           ("receives", "Receive Files by Themselves", "What your devices send goes into Downloads as it comes, with a notification", lambda: window.get_application().sync_receiver()),
                                           ("keeps_clipboard", "Keep What You Copy", "The last 50 texts, under Clipboard, until Hop quits. Not what a password manager marks as private", lambda: window.get_application().sync_clipboard()),
                                           ("looks_for_new", "Look for New Versions of Hop", "Asks GitHub once a day, and tells you", lambda: window.get_application().look_for_newer())):
            row = Adw.SwitchRow(title=title, subtitle=about, active=window.prefs[key])
            row.connect("notify::active", lambda row, _, key=key, changed=changed: (window.prefs.__setitem__(key, row.get_active()), changed()))
            background.append(row)
        rows.append(_action("Quit Hop", "It stays running with its window closed, to open faster", "Quit", window.get_application().quit))
        about = []
        if release.VERSION:
            about.append(_group("About", _action(f"Hop {release.VERSION}", "For Ubuntu", "Check for a New One", self.check)))
        super().__init__(theme, _group("Opening", *rows), _group("In the Background", *background, about="While Hop is running, even with its window closed"), *about)

    def check(self):
        app = self.window.get_application()
        app.look_for_newer(lambda worked: app.offer_update() if app.newer else self.window.say(f"Hop {release.VERSION} is the latest" if worked else "GitHub didn’t answer. Try again later"))

    def fill(self):
        if self.keys:
            self.keys.set_active(shortcut.is_on())
