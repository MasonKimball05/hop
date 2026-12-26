"""Hop's first page: how this computer is, your devices, what's playing, and its tools."""

from gi.repository import Gtk

from . import computer, look, release, shortcut


class Home(Gtk.ScrolledWindow):
    def __init__(self, window):
        super().__init__(hscrollbar_policy=Gtk.PolicyType.NEVER, vexpand=True)
        self.window, self.shown = window, {}
        self.offer = look.box()
        processes = lambda: window.go("processes")
        self.processor, self.memory = look.Stat("Processor", processes), look.Stat("Memory", processes)
        self.disk, self.heat = look.Stat("Free Space", lambda: window.open_path(window.home), graph=False), look.Stat("Temperature", processes)
        stats = look.box(self.processor, self.memory, self.disk, self.heat, across=True, homogeneous=True)
        self.playing, self.devices, self.apps = look.box(), look.box(space=6), look.box(space=6)
        self.tools = Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE, homogeneous=True, min_children_per_line=5, max_children_per_line=5, column_spacing=8, row_spacing=8)
        self.set_child(look.box(self.offer, stats, self.playing, self.devices, look.box(look.label("Tools", "hop-section"), self.tools, space=6), self.apps, space=14, margin_bottom=8))

    def _changed(self, part, what):
        """So a part is only made again when it would look different, and never under a click."""
        if self.shown.get(part) == what:
            return False
        self.shown[part] = what
        return True

    @staticmethod
    def _clear(part):
        while child := part.get_first_child():
            part.remove(child)

    def tick(self, busy, memory, total, free, used, warm, uptime):
        if busy is not None:
            self.processor.show(f"{busy:.0%}", busy, f"Up {computer.length(uptime)}" if uptime else "")
        if memory is not None:
            self.memory.show(f"{memory:.0%}", memory, f"of {computer.size(total)}")
        self.disk.show(computer.size(free), used, f"{used:.0%} full" if used is not None else "")
        self.heat.set_visible(warm is not None)
        if warm is not None:
            self.heat.show(f"{warm:.0f}°C", (warm - 20) / 80, "Hot" if warm >= 85 else "Warm" if warm >= 70 else "Fine")

    def fill(self):
        window = self.window
        newer = window.get_application().newer
        offers = shortcut.is_there() and not shortcut.is_on() and not window.prefs["asked_shortcut"]
        if self._changed("offer", (offers, newer)):
            self._clear(self.offer)
            if newer:
                words = look.box(look.label(f"Hop {newer.version} is out", "heading"), look.label(f"You have {release.VERSION}", "hop-small"), space=2, hexpand=True)
                card = look.box(words, look.button("Get It…", lambda: window.ask_to_update(newer), "suggested-action"), across=True)
                for part in ("hop-card", "hop-offer"):
                    card.add_css_class(part)
                self.offer.append(card)
            if offers:
                words = look.box(look.label("Open Hop from anywhere", "heading"), look.label(f"Press {shortcut.WORDS} in any app. It’s off until you turn it on.", "hop-small", lines=0), space=2, hexpand=True)
                card = look.box(words, look.button("Not Now", window.put_off_shortcut, "flat"), look.button("Turn On", lambda: window.set_shortcut(True), "suggested-action"), across=True)
                for part in ("hop-card", "hop-offer"):
                    card.add_css_class(part)
                self.offer.append(card)

        one = window.playing
        if self._changed("playing", one):
            self._clear(self.playing)
            if one:
                words = look.box(look.label(one.title, "heading"), look.label(" · ".join(part for part in (one.artist, one.app) if part), "hop-small", "dim-label"), space=1, hexpand=True)
                buttons = look.box(across=True, space=2, valign=Gtk.Align.CENTER)
                for there, icon, name, what in ((one.can_previous, "media-skip-backward-symbolic", "Previous", "Previous"),
                                                (True, "media-playback-pause-symbolic" if one.is_playing else "media-playback-start-symbolic", "Pause" if one.is_playing else "Play", "PlayPause"),
                                                (one.can_next, "media-skip-forward-symbolic", "Next", "Next")):
                    if there:
                        buttons.append(look.button(name, lambda what=what: window.press(what), "flat", "circular", icon=icon))
                card = look.box(look.image("audio-x-generic-symbolic", 24), words, buttons, across=True, space=12)
                card.add_css_class("hop-card")
                self.playing.append(card)

        others = [one for one in window.devices or [] if not one.is_me][:4]
        if self._changed("devices", others):
            self._clear(self.devices)
            if others:
                row = look.box(across=True, homogeneous=True)
                for one in others:
                    title = look.box(look.label(one.name, "heading"), look.box(look.dot(one.is_online), look.label("On" if one.is_online else "Off", "hop-small", "dim-label"), across=True, space=5), space=2)
                    card = Gtk.Button(child=look.box(look.image(one.icon, 22), title, across=True, space=10), hexpand=True, tooltip_text=f"{one.name}: {one.kind}")
                    card.add_css_class("hop-card")
                    card.connect("clicked", lambda _, one=one: window.show_device(one))
                    row.append(card)
                self.devices.append(look.label("Your Devices", "hop-section"))
                self.devices.append(row)

        tools = window.tools()
        if self._changed("tools", [(key, title, detail) for key, title, _, detail, _ in tools]):
            self.tools.remove_all()
            for _, title, icon, detail, act in tools:
                child = Gtk.FlowBoxChild(child=look.tile(title, icon, act, detail), focusable=False)
                self.tools.append(child)

        often = window.often()
        if self._changed("apps", [app.get_id() for app in often]):
            self._clear(self.apps)
            if often:
                row = look.box(across=True, homogeneous=True)
                for app in often:
                    row.append(look.tile(app.get_name(), app.get_icon() or "application-x-executable-symbolic", lambda app=app: window.open(app)))
                self.apps.append(look.label("Apps You Use Most", "hop-section"))
                self.apps.append(row)

    def recolor(self, theme):
        colors = tuple(look.rgba(color) for color in look.THEMES[theme][1:3])
        for stat in (self.processor, self.memory, self.heat):
            stat.graph.colors = colors
            stat.graph.queue_draw()
