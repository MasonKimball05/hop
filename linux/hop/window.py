"""Hop's window: its first page, and everything that opens from it."""

import os
import shutil
import subprocess
import threading
import time
import urllib.parse

from gi.repository import Adw, Gdk, Gio, GLib, Gtk

from . import alerts, computer, eclipse, files, home, homebase, look, media, panels, release, saved, search, shortcut, tailnet, units

MOST = 60


class Row:
    """One line in a list: what it says, and what happens when you choose it."""

    def __init__(self, key, title, detail="", icon=None, act=None, value="", bad=False, buttons=(), on=None):
        self.key, self.title, self.detail, self.icon, self.act = key, title, detail, icon, act
        self.value, self.bad, self.on = value, bad, on
        # (icon, what it does, action)
        self.buttons = buttons

    def looks(self):
        return (self.key, self.title, self.detail, self.value, self.bad, self.on, tuple(b[:2] for b in self.buttons))


def in_background(work, done):
    """Does something slow without holding up the window; `done` gets what it found."""
    def go():
        found = work()
        GLib.idle_add(lambda: done(found) and False)
    threading.Thread(target=go, daemon=True).start()


def run(command, done, wait=60, folder=None):
    """`done` gets whether a command worked, what it said, and what went wrong."""
    def work():
        try:
            result = subprocess.run(command, capture_output=True, text=True, errors="replace", timeout=wait, stdin=subprocess.DEVNULL, cwd=folder, env=dict(os.environ) if folder else {**os.environ, "LC_ALL": "C"})
            return result.returncode == 0, result.stdout, result.stderr.strip()
        except subprocess.TimeoutExpired:
            return False, "", "It took too long"
        except OSError as problem:
            return False, "", problem.strerror or str(problem)
    in_background(work, lambda answer: done(*answer))


class Window(Adw.ApplicationWindow):
    # What each list page is called, and what its search field says.
    LISTS = {"processes": "Processes", "services": "Services", "containers": "Containers", "homebase": "homebase", "devices": "Devices", "device": "", "files": "Files", "eclipse": "Eclipse", "commands": "Commands", "snippets": "Snippets", "clipboard": "Clipboard"}
    PANELS = {"controls": "Controls", "timer": "Timer", "settings": "Settings"}

    def __init__(self, app):
        super().__init__(application=app, title="Hop", default_width=820, default_height=700)
        self.add_css_class("hop")
        self.set_hide_on_close(True)
        self.prefs, self.watcher = app.prefs, computer.Watcher()
        self.home, self.run = os.path.expanduser("~"), run
        self.page, self.apps, self.rows, self.shown = None, [], [], None
        self.processes, self.services, self.containers, self.paths, self.eclipse = [], None, None, None, None
        self.devices, self.device, self.bases, self.playing = None, None, None, None
        self.trouble, self.said, self.looking, self.awake = {}, {}, set(), 0
        # What's been found out at least once, what to look for again, and whether the list is behind.
        self.known, self.again, self.is_behind = set(), {}, False
        # How many of your commands, or an update, are going.
        self.working = 0
        self.commands, self.snippets = saved.load("commands"), saved.load("snippets")
        self.looked_at_files = -1000

        self.back = look.button("Back", self.go_back, icon="go-previous-symbolic")
        self.heading = Adw.WindowTitle(title="Hop")
        bar = Adw.HeaderBar(title_widget=self.heading)
        bar.pack_start(self.back)
        bar.pack_end(look.button("Settings", lambda: self.go("settings"), icon="emblem-system-symbolic"))

        self.entry = Gtk.SearchEntry(hexpand=True)
        self.entry.add_css_class("hop-search")
        self.entry.connect("search-changed", lambda _: self.fill(top=True))
        self.entry.connect("activate", lambda _: self.choose())
        self.entry.connect("stop-search", lambda _: self.leave())
        self.entry.set_search_delay(0)

        self.list = Gtk.ListBox(selection_mode=Gtk.SelectionMode.SINGLE, valign=Gtk.Align.START)
        self.list.add_css_class("hop-list")
        self.list.connect("row-activated", lambda _, row: self.act(row.get_index()))
        self.pointer = Gtk.EventControllerMotion()
        self.pointer.connect("leave", lambda _: self.fill() if self.is_behind else None)
        self.list.add_controller(self.pointer)
        self.scroll = Gtk.ScrolledWindow(vexpand=True, hscrollbar_policy=Gtk.PolicyType.NEVER, child=self.list)

        self.first = home.Home(self)
        self.panels = {"controls": panels.Controls(self), "timer": panels.Timer(self), "settings": panels.Settings(self)}
        self.stack = Gtk.Stack(transition_type=Gtk.StackTransitionType.CROSSFADE, transition_duration=120)
        for name, part in {"home": self.first, "list": self.scroll, **self.panels}.items():
            self.stack.add_named(part, name)

        view = Adw.ToolbarView(content=look.box(self.entry, self.stack, space=14, margin_start=18, margin_end=18, margin_bottom=14, margin_top=2))
        view.add_top_bar(bar)
        self.toasts = Adw.ToastOverlay(child=view)
        self.set_content(self.toasts)

        keys = Gtk.EventControllerKey(propagation_phase=Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self.pressed)
        self.add_controller(keys)
        # Typing anywhere searches, not only with the field picked.
        self.entry.set_key_capture_widget(self)
        # Files dropped on the window are for one of your devices.
        drop = Gtk.DropTarget.new(Gdk.FileList, Gdk.DragAction.COPY)
        drop.connect("drop", lambda _, dropped, _x, _y: self.dropped([file.get_path() for file in dropped.get_files() if file.get_path()]))
        self.add_controller(drop)

        self.set_theme(self.prefs["theme"])
        self.connect("map", lambda _: self.start())
        self.connect("unmap", lambda _: self.stop())
        self.timer, self.ticks = None, 0

    @property
    def is_working(self):
        return self.working > 0

    # MARK: Coming and going

    def start(self):
        self.apps = [app for app in Gio.AppInfo.get_all() if app.should_show() and app.get_id() != "com.masonkimball.Hop.desktop"]
        self.ticks = 0
        self.go(None)
        self.tick()
        if self.timer is None:
            self.timer = GLib.timeout_add_seconds(2, self.tick)
        # It goes through a lot of folders, so not every time you open Hop.
        if time.monotonic() - self.looked_at_files > 300:
            self.looked_at_files = time.monotonic()
            self.look_for("paths", lambda: files.find(self.home))

    def stop(self):
        if self.timer is not None:
            GLib.source_remove(self.timer)
            self.timer = None

    def go(self, page):
        self.page = page
        self.shown = None
        title = self.device.name if page == "device" else {**self.LISTS, **self.PANELS}.get(page, "Hop")
        self.heading.set_title(title)
        self.back.set_visible(page is not None)
        self.entry.set_visible(page not in self.PANELS)
        self.entry.set_placeholder_text("Search apps, files and devices, or type a sum" if page is None else f"Search {title}")
        self.entry.set_text("")
        if page in self.PANELS:
            self.stack.set_visible_child_name(page)
            self.panels[page].fill()
            return
        self.entry.grab_focus()
        if page in ("services", "containers"):
            self.reload(page)
        elif page == "processes":
            # How busy each is comes from two looks, so a second one right away.
            self.watcher.processes(time.monotonic())
            GLib.timeout_add(400, self.look_at_processes)
        elif page == "eclipse":
            self.look_for("eclipse", eclipse.look)
        elif page in ("devices", "homebase"):
            self.ask_around()
        elif page in ("commands", "snippets"):
            setattr(self, page, saved.load(page))
        self.fill(top=True)

    def go_back(self):
        self.go("devices" if self.page == "device" else None)

    def leave(self):
        """Esc: clears what you typed, then goes back, then puts Hop away."""
        if self.entry.get_text():
            self.entry.set_text("")
        elif self.page:
            self.go_back()
        else:
            self.set_visible(False)

    def look_at_processes(self):
        if self.page == "processes":
            self.processes = self.watcher.processes(time.monotonic())
            # Nothing moves out from under the pointer while it's on the list.
            if not self.pointer.contains_pointer() or not self.rows:
                self.fill()
        return False

    def tick(self):
        """Every two seconds while the window's open."""
        memory, total = self.watcher.memory()
        used, free = computer.disk()
        self.first.tick(self.watcher.busy(), memory, total, free, used, self.watcher.temperature(), self.watcher.uptime())
        self.look_for("playing", media.look)
        if self.ticks % 8 == 0:
            self.ask_around()
        self.ticks += 1
        if self.page == "processes":
            self.look_at_processes()
        elif self.page is None:
            self.first.fill()
        return True

    def ask_around(self):
        """Your other devices, homebase and Eclipse, for those that are here."""
        if shutil.which("tailscale"):
            def ask():
                try:
                    return tailnet.devices(subprocess.run(tailnet.STATUS, capture_output=True, text=True, timeout=5).stdout)
                except (OSError, subprocess.TimeoutExpired):
                    return None
            self.look_for("devices", ask)
        self.look_for("bases", homebase.look)
        self.look_for("eclipse", eclipse.look)

    def look_for(self, what, work, now=False):
        """Finds something out in the background, once at a time, and shows it if it's new:
        `now` even under the pointer, as after something you did."""
        if what in self.looking:
            if now:
                # The look that's going may have been before it.
                self.again[what] = work
            return
        self.looking.add(what)

        def done(found):
            self.looking.discard(what)
            is_first = what not in self.known
            self.known.add(what)
            if again := self.again.pop(what, None):
                self.look_for(what, again, now=True)
            if found == getattr(self, what) and not is_first and not (now and self.is_behind):
                return
            setattr(self, what, found)
            if self.device and what == "devices":
                self.device = next((one for one in found or [] if one.id == self.device.id), self.device)
            if self.page in self.PANELS:
                return
            if self.page and self.pointer.contains_pointer() and self.rows and not now:
                # Nothing moves out from under the pointer; it's shown once it leaves.
                self.is_behind = True
            else:
                self.fill()

        def safely():
            try:
                return work()
            except Exception as problem:  # Whatever it is, the rest of Hop still works.
                print(f"Hop couldn’t look for {what}: {problem!r}")
                return None
        in_background(safely, done)

    def reload(self, page):
        def show(found, worked, problem):
            setattr(self, page, found)
            self.known.add(page)
            self.trouble[page] = "" if worked else problem or "It didn’t answer"
            if self.page == page:
                self.fill()

        def done(worked, said, problem):
            if page == "services":
                # Then the ones under your account; those can be missing without it being a problem.
                return run(computer.YOURS, lambda _, yours, __: show(computer.services(said, yours, computer.own_units()) if worked else [], worked, problem))
            show(computer.containers(said) if worked else [], worked, problem)
        run(computer.SERVICES if page == "services" else computer.CONTAINERS, done)

    def say(self, text):
        # What a command said can have anything in it, so it's never read as markup.
        self.toasts.add_toast(Adw.Toast(title=text[:200], timeout=4, use_markup=False))

    # MARK: What there is

    @property
    def tabs(self):
        return self.eclipse and self.eclipse[0]

    def tools(self):
        """(key, title, icon, detail, action) for each tile."""
        going = self.panels["timer"].words()
        failed = sum(not one.is_running for one in self.bases or [])
        found = [("processes", "Processes", "view-list-symbolic", ""), ("services", "Services", "applications-engineering-symbolic", "")]
        if shutil.which("docker"):
            found.append(("containers", "Containers", "package-x-generic-symbolic", ""))
        if self.bases:
            found.append(("homebase", "homebase", "go-home-symbolic", f"{failed} stopped" if failed else f"{len(self.bases)} running"))
        if self.devices:
            found.append(("devices", "Devices", "network-workgroup-symbolic", f"{sum(one.is_online for one in self.devices if not one.is_me)} on"))
        if self.eclipse is not None:
            found.append(("eclipse", "Eclipse", "web-browser-symbolic", f"{len(self.tabs)} tabs" if len(self.tabs) != 1 else "1 tab"))
        found += [("commands", "Commands", "system-run-symbolic", ""), ("snippets", "Snippets", "document-edit-symbolic", ""), ("clipboard", "Clipboard", "edit-paste-symbolic", "")]
        found += [("files", "Files", "folder-symbolic", ""), ("timer", "Timer", "alarm-symbolic", going), ("controls", "Controls", "preferences-other-symbolic", "")]
        return [(key, title, icon, detail, lambda key=key: self.go(key)) for key, title, icon, detail in found] + [
            ("updates", "Updates", "software-update-available-symbolic", self.updates_words(), self.open_updates),
            ("terminal", "Terminal", "utilities-terminal-symbolic", "", lambda: self.in_terminal([]))]

    @staticmethod
    def updates_words():
        if alerts.needs_restart():
            return "Restart to finish"
        every, safety = alerts.updates() or (0, 0)
        return f"{safety} for security" if safety else f"{every} waiting" if every else ""

    def often(self):
        found = [app for app in self.apps if self.prefs.used.get(app.get_name())]
        return sorted(found, key=lambda app: (-self.prefs.used[app.get_name()], app.get_name().casefold()))[:5]

    def everything(self, text):
        rows = []
        for sum_ in (search.answer(text), units.convert(text)):
            if sum_ is not None:
                rows.append(Row("sum", sum_, f"{text} · press Return to copy", "accessories-calculator-symbolic", lambda sum_=sum_: self.copy(sum_)))
        found = [Row("app:" + (app.get_id() or app.get_name()), app.get_name(), app.get_description() or "", app.get_icon() or "application-x-executable-symbolic", lambda app=app: self.open(app), "App") for app in self.apps]
        found += [Row("tool:" + key, title, "", icon, act, "Hop") for key, title, icon, _, act in self.tools()]
        found += [Row("settings", "Hop Settings", "", "emblem-system-symbolic", lambda: self.go("settings"), "Hop"), Row("lock", "Lock Screen", "", "system-lock-screen-symbolic", self.lock, "Hop"),
                  Row("sleep", "Sleep", "", "weather-clear-night-symbolic", self.sleep, "Hop"), Row("quit", "Quit Hop", "", "application-exit-symbolic", self.get_application().quit, "Hop")]
        found += [Row("device:" + one.id, one.name, one.kind, one.icon, lambda one=one: self.show_device(one), "Device") for one in self.devices or [] if not one.is_me]
        found += [self.base_row(one) for one in self.bases or []]
        found += [self.command_row(one) for one in self.commands] + [self.snippet_row(one) for one in self.snippets]
        rows += search.best(text, found, lambda row: row.title, self.prefs.used)[:12]
        rows += [self.tab_row(one) for one in self.tabs or [] if len(text) > 1 and text.casefold() in f"{one.title} {one.url}".casefold()][:5]
        rows += [self.file_row(path) for path in files.matches(text, self.paths or [])]
        if (link := search.page(text)) and self.eclipse is not None:
            rows.append(Row("eclipse-link", f"Open {link} in Eclipse", "", "web-browser-symbolic", lambda: self.in_eclipse(lambda token: eclipse.open_page(link, token), "Eclipse couldn’t open that")))
        if link:
            rows.append(Row("link", f"Open {link}", "", "web-browser-symbolic", lambda: self.link(link)))
        rows.append(Row("web", f"Search the web for “{text}”", "", "system-search-symbolic", lambda: self.link("https://duckduckgo.com/?q=" + urllib.parse.quote_plus(text))))
        return rows

    def process_rows(self, text):
        found = [one for one in self.processes if text in f"{one.name} {one.user} {one.pid} {one.command}".casefold()]
        return [Row(f"{one.pid}:{one.began}", one.name, " · ".join(part for part in (one.command, one.user, str(one.pid)) if part), None, (lambda one=one: self.ask_to_quit(one)) if one.is_mine else None,
                    f"{one.cpu:.0f}% CPU   {computer.size(one.memory)}",
                    buttons=[("window-close-symbolic", "Quit…", lambda one=one: self.ask_to_quit(one))] if one.is_mine else []) for one in found[:MOST]]

    def service_rows(self, text):
        found = [one for one in self.services or [] if text in f"{one.name} {one.about}".casefold()]
        return [Row(("yours:" if one.is_yours else "") + one.unit, one.name, one.about, None, None, "Yours" if one.is_yours and one.state == "running" else one.state.capitalize(), one.state == "failed",
                    self.changes("service", one.unit, one.name, one.can_stop, one.is_yours), one.state == "running") for one in found[:MOST * 2]]

    def container_rows(self, text):
        found = [one for one in self.containers or [] if text in f"{one.name} {one.image}".casefold()]
        return [Row(one.name, one.name, one.image, None, None, one.status, one.state in ("dead", "restarting"), self.changes("container", one.name, one.name, one.can_stop), one.state == "running") for one in found[:MOST]]

    def base_row(self, one):
        words = [computer.size(one.memory) if one.is_running and one.memory else "", f"restarted {one.restarts} times" if one.restarts else "", one.backup_words()]
        return Row("base:" + one.name, one.title, " · ".join(word for word in words if word), "go-home-symbolic", (lambda: self.link(one.url)) if one.url and one.is_running else None, one.state.capitalize(), not one.is_running or bool(one.backup_problem),
                   ([("text-x-generic-symbolic", "Log", lambda: self.show_log(one))] + self.changes("homebase", one.name, one.title, one.can_stop)) if one.state != "external" else [], one.is_running)

    def command_row(self, one):
        return Row("command:" + one.id, one.name, one.text.replace("\n", " ")[:200], "system-run-symbolic", lambda: self.run_command(one), "Command" if self.page is None else "", buttons=self.saved_buttons("commands", one) if self.page else [])

    def snippet_row(self, one):
        return Row("snippet:" + one.id, one.name, one.text.replace("\n", " ")[:200], "document-edit-symbolic", lambda: self.copy_snippet(one), "Snippet" if self.page is None else "", buttons=self.saved_buttons("snippets", one) if self.page else [])

    def clip_rows(self, text):
        app = self.get_application()
        if not self.prefs["keeps_clipboard"]:
            return [Row("keep", "Keep What You Copy", "The last 50 texts, only until Hop quits. Not what a password manager marks as private", "edit-paste-symbolic", self.keep_clips)]
        rows = [Row(f"clip:{one}", " ".join(one[:300].split()), f"{len(one)} letters, {one.strip().count(chr(10)) + 1} lines" if "\n" in one.strip() else "", "edit-paste-symbolic", lambda one=one: self.copy(one),
                    buttons=[("user-trash-symbolic", "Remove", lambda one=one: (app.clips.remove(one), self.fill()))]) for one in app.clips.items if text in one.casefold()]
        if text:
            return rows
        return rows + [Row("clear", "Clear All", "Forgets these, and leaves what’s copied now", "edit-clear-all-symbolic", self.clear_clips)] if rows else [Row("none", "Nothing yet", "What you copy from now on shows up here", "edit-paste-symbolic", lambda: None)]

    def keep_clips(self):
        self.prefs["keeps_clipboard"] = True
        self.get_application().sync_clipboard()
        self.fill()

    def clear_clips(self):
        self.get_application().clips.items = []
        self.fill()

    def saved_buttons(self, kind, one):
        return [("document-edit-symbolic", "Edit", lambda: self.edit_saved(kind, one)), ("user-trash-symbolic", "Remove…", lambda: self.remove_saved(kind, one))]

    def saved_rows(self, kind, text):
        make = self.command_row if kind == "commands" else self.snippet_row
        rows = [make(one) for one in getattr(self, kind) if text in f"{one.name} {one.text}".casefold()]
        new = ("New Command…", "One you run often. Hop on your Mac can run it here too") if kind == "commands" else ("New Snippet…", "Text to copy. {date}, {time} and {clipboard} are filled in")
        return rows + ([] if text else [Row("new", *new, "list-add-symbolic", lambda: self.edit_saved(kind))])

    def tab_row(self, one):
        return Row("tab:" + one.id, one.title or one.url, one.space or urllib.parse.urlsplit(one.url).netloc, "web-browser-symbolic", lambda: self.show_tab(one), "Tab",
                   buttons=[("window-close-symbolic", "Close Tab", lambda: self.close_tab(one))] if self.page == "eclipse" else [])

    def file_row(self, path):
        folder = os.path.dirname(path).replace(self.home, "~", 1)
        icon = "folder-symbolic" if os.path.isdir(path) else Gio.content_type_get_symbolic_icon(Gio.content_type_guess(path, None)[0])
        buttons = [("document-send-symbolic", "Send to a Device…", lambda: self.pick_device([path]))] if self.targets() and not os.path.isdir(path) else []
        return Row("file:" + path, os.path.basename(path), folder, icon, lambda: self.open_path(path), "", buttons=buttons + [("folder-open-symbolic", "Show in Files", lambda: self.reveal(path))])

    def file_rows(self, text):
        rows = [self.file_row(path) for path in files.matches(text, self.paths or [], MOST)]
        return rows or ([] if text else [Row("downloads", "Downloads", "", "folder-download-symbolic", lambda: self.open_path(self.downloads())), Row("home", "Home", "", "user-home-symbolic", lambda: self.open_path(self.home))])

    def device_list(self, text):
        rows = [Row(one.id, one.name, f"{one.kind} · {one.address}", one.icon, lambda one=one: self.show_device(one), "This Computer" if one.is_me else "On" if one.is_online else "Off", on=one.is_online) for one in self.devices or [] if text in one.name.casefold()]
        return rows + ([] if text else [self.fetch_row()])

    def fetch_row(self):
        receiver = self.get_application().receiver
        if receiver.is_on and not receiver.needs_permission:
            return Row("fetch", "Files Sent Here", "They go into Downloads as they come", "folder-download-symbolic", lambda: self.open_path(self.downloads()))
        return Row("fetch", "Get Files Sent Here", "Into Downloads, from your other devices", "folder-download-symbolic", self.fetch)

    def device_rows(self, text):
        one, rows = self.device, []
        there = " · It’s off" if not one.is_online else ""
        if one.is_me:
            rows.append(self.fetch_row())
        else:
            rows += [Row("send", "Send Files…", f"With Tailscale. You can also drop them here{there}", "document-send-symbolic", lambda: self.pick_files(one)),
                     Row("clip", "Send What You Copied", f"As a small text file{there}", "edit-paste-symbolic", lambda: self.send_copied(one))]
            if one.takes_ssh:
                name = self.prefs["ssh_names"].get(one.host)
                rows.append(Row("ssh", "Open SSH Session", f"As {name}" if name else "Asks which name to sign in with, once", "utilities-terminal-symbolic", lambda: self.ssh(one),
                                buttons=[("document-edit-symbolic", "Change Name", lambda: self.ask_name(one))] if name else []))
            if one.screen and shutil.which("remmina"):
                rows.append(Row("screen", "Show Its Screen", "With Remmina" + (". Screen Sharing has to be on there" if one.system == "macOS" else ". Remote Desktop has to be on there"), "video-display-symbolic", lambda: self.start_program(["remmina", "-c", one.screen], "Remmina")))
            rows.append(Row("ping", "Check the Connection", self.said.get(one.id, "How fast it answers, and whether it’s direct"), "network-transmit-receive-symbolic", lambda: self.ping(one)))
        rows += [Row("name", "Copy Its Name", one.host, "edit-copy-symbolic", lambda: self.copy(one.host)), Row("address", "Copy Its Address", one.address, "edit-copy-symbolic", lambda: self.copy(one.address))]
        return [row for row in rows if text in row.title.casefold()]

    def eclipse_rows(self, text):
        tabs, spaces = self.eclipse or ([], [])
        rows = [Row("space:" + one.id, one.name, "The Space you’re in" if one.is_active else "Go to this Space", "view-grid-symbolic", lambda one=one: self.in_eclipse(lambda _: eclipse.switch(one), "Eclipse couldn’t go there"), "Space", on=one.is_active)
                for one in spaces if text in one.name.casefold()] if len(spaces) > 1 else []
        return rows + [self.tab_row(one) for one in tabs if text in f"{one.title} {one.url} {one.space}".casefold()][:MOST * 2]

    def changes(self, kind, name, title, can_stop, is_yours=False):
        choices = [("view-refresh-symbolic", "restart"), ("media-playback-stop-symbolic", "stop")] if can_stop else [("media-playback-start-symbolic", "start")]
        return [(icon, what.capitalize(), lambda what=what: self.change(kind, what, name, title, is_yours)) for icon, what in choices]

    # MARK: The list

    def fill(self, top=False):
        """Shows what there is now, staying where you were unless `top`."""
        self.is_behind = False
        if self.page in self.PANELS:
            return
        text = self.entry.get_text().strip()
        if self.page is None and not text:
            self.rows, self.shown = [], None
            self.first.fill()
            self.stack.set_visible_child_name("home")
            return
        self.stack.set_visible_child_name("list")
        make = {None: self.everything, "processes": self.process_rows, "services": self.service_rows, "containers": self.container_rows, "homebase": lambda text: [self.base_row(one) for one in self.bases or [] if text in one.title.casefold()],
                "devices": self.device_list, "device": self.device_rows, "files": self.file_rows, "eclipse": self.eclipse_rows, "commands": lambda text: self.saved_rows("commands", text), "snippets": lambda text: self.saved_rows("snippets", text), "clipboard": self.clip_rows}[self.page]
        self.rows = make(text if self.page is None else text.casefold())
        what = {"files": "paths", "homebase": "bases"}.get(self.page, self.page)
        is_waiting = not self.rows and not text and not self.trouble.get(self.page) and what not in self.known
        looks = [row.looks() for row in self.rows], self.trouble.get(self.page), is_waiting
        if looks == self.shown and not top:
            return
        chosen = self.list.get_selected_row()
        key = chosen.key if chosen and not top else None
        place = self.scroll.get_vadjustment().get_value()
        self.shown = looks
        self.list.remove_all()
        for row in self.rows:
            self.list.append(self.draw(row))
        if not self.rows:
            words = "Looking…" if is_waiting else self.trouble.get(self.page) or ("Nothing by that name" if text else "Nothing here")
            line = Gtk.ListBoxRow(selectable=False, activatable=False, child=Gtk.Label(label=words, margin_top=40, wrap=True, css_classes=["dim-label"]))
            line.key = None
            self.list.append(line)
            return
        at = next((i for i, row in enumerate(self.rows) if row.key == key), 0)
        self.list.select_row(self.list.get_row_at_index(at))
        GLib.idle_add(lambda: self.scroll.get_vadjustment().set_value(0 if top else place) and False)

    def draw(self, row):
        inside = look.box(across=True, space=12, margin_top=8, margin_bottom=8, margin_start=10, margin_end=6)
        if row.on is not None:
            inside.append(look.dot(row.on))
        if row.icon is not None:
            picture = look.image(row.icon, 20 if isinstance(row.icon, str) or row.key.startswith("file:") else 32)
            picture.set_size_request(32, 32)
            inside.append(picture)
        words = look.box(look.label(row.title), space=1, hexpand=True, valign=Gtk.Align.CENTER)
        if row.detail:
            words.append(look.label(row.detail, "dim-label", "hop-small", middle=True))
        inside.append(words)
        if row.value:
            inside.append(look.label(row.value, "hop-value", "hop-small", "hop-bad" if row.bad else "dim-label"))
        for icon, what, act in row.buttons:
            inside.append(look.button(what, act, "flat", "circular", icon=icon, tip=f"{what} {row.title}" if len(row.buttons) > 1 else what))
        line = Gtk.ListBoxRow(child=inside, activatable=row.act is not None)
        line.key = row.key
        return line

    def pressed(self, _controller, key, _code, _state):
        """The arrows move through the list while you keep typing."""
        if key == Gdk.KEY_Escape and self.page in self.PANELS:
            self.go_back()
            return True
        if key not in (Gdk.KEY_Down, Gdk.KEY_Up) or not self.rows or self.stack.get_visible_child_name() != "list":
            return False
        now = self.list.get_selected_row()
        at = (now.get_index() if now else -1) + (1 if key == Gdk.KEY_Down else -1)
        row = self.list.get_row_at_index(min(max(at, 0), len(self.rows) - 1))
        self.list.select_row(row)
        found, bounds = row.compute_bounds(self.list)
        if found:
            self.scroll.get_vadjustment().clamp_page(bounds.get_y(), bounds.get_y() + bounds.get_height())
        return True

    def choose(self):
        self.fill()
        row = self.list.get_selected_row()
        if row and self.rows:
            self.act(row.get_index())

    def act(self, index):
        if index < len(self.rows) and self.rows[index].act:
            self.rows[index].act()

    # MARK: Opening things

    def open(self, app):
        try:
            app.launch([], self.get_display().get_app_launch_context())
        except GLib.Error as problem:
            return self.say(f"Couldn’t open {app.get_name()}: {problem.message}")
        self.prefs.opened(app.get_name())
        self.set_visible(False)

    def link(self, address):
        Gio.AppInfo.launch_default_for_uri_async(address, self.get_display().get_app_launch_context(), None, None)
        self.set_visible(False)

    def open_path(self, path):
        self.link(GLib.filename_to_uri(path, None))

    def reveal(self, path):
        Gtk.FileLauncher.new(Gio.File.new_for_path(path)).open_containing_folder(self, None, None)

    # MARK: A newer Hop

    def ask_to_update(self, newer):
        ask = Adw.AlertDialog(heading=f"Get Hop {newer.version}?", body=f"You have {release.VERSION}. Hop downloads it from GitHub and Ubuntu asks for your password to install it. Then Hop starts again by itself.")
        for key, name in (("no", "Not Now"), ("page", "What’s New"), ("yes", "Update")):
            ask.add_response(key, name)
        ask.set_response_appearance("yes", Adw.ResponseAppearance.SUGGESTED)
        ask.set_close_response("no")
        ask.connect("response", lambda _, said: self.update(newer) if said == "yes" else self.link(newer.page) if said == "page" else None)
        ask.present(self)

    def update(self, newer):
        def done(answer):
            path, problem = answer
            if not path:
                self.working -= 1
                return self.say(f"Couldn’t download it: {problem}")
            if not shutil.which("pkexec"):
                self.working -= 1
                return self.in_terminal(release.install(path))
            self.say("Ubuntu asks for your password, then installs it")
            in_background(lambda: self.install(path), lambda code: self.installed(newer, path, code))
        if self.is_working:
            return self.say("Hop is still busy with something you started")
        self.working += 1
        self.say(f"Downloading Hop {newer.version}…")
        in_background(lambda: release.download(newer, self.downloads()), done)

    @staticmethod
    def install(path):
        try:
            return subprocess.run(release.install_here(path), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env={**os.environ, "LC_ALL": "C"}).returncode
        except OSError:
            return release.CANT_ASK

    def installed(self, newer, path, code):
        self.working -= 1
        app = self.get_application()
        if code == release.CANCELED:
            return self.say("Not updated. Hop asks again tomorrow")
        if code:
            # A terminal says why, and can ask for the password by itself.
            self.say("Ubuntu couldn’t install it that way, so a terminal tries")
            return self.in_terminal(release.install(path))
        app.newer = None
        self.first.fill()
        if app.is_busy:
            return self.say(f"Hop {newer.version} is installed. It starts once your timer or Keep Awake is over")
        app.start_again([])

    def downloads(self):
        return GLib.get_user_special_dir(GLib.UserDirectory.DIRECTORY_DOWNLOAD) or self.home

    def start_program(self, command, name):
        try:
            Gio.Subprocess.new(command, Gio.SubprocessFlags.STDOUT_SILENCE | Gio.SubprocessFlags.STDERR_SILENCE)
        except GLib.Error as problem:
            return self.say(f"Couldn’t open {name}: {problem.message}")
        self.set_visible(False)

    def in_terminal(self, command):
        terminal = shutil.which("xdg-terminal-exec")
        # The older ones take what to run after two dashes.
        other = next((found for name in ("ptyxis", "gnome-terminal") if (found := shutil.which(name))), None)
        if not terminal and not other:
            return self.say("There’s no terminal here that Hop knows")
        self.start_program([terminal, *command] if terminal else [other, *(["--", *command] if command else [])], "a terminal")

    def open_updates(self):
        self.start_program(["update-manager"], "Software Updater")

    def show_tab(self, one):
        self.in_eclipse(lambda token: eclipse.show(one, token), "Eclipse couldn’t show that tab")

    def in_eclipse(self, act, wrong):
        token = self.get_display().get_app_launch_context().get_startup_notify_id(None, []) or ""
        in_background(lambda: act(token), lambda worked: self.set_visible(False) if worked else self.say(wrong))

    def close_tab(self, one):
        def done(worked):
            if not worked:
                self.say("Eclipse couldn’t close that tab")
            self.look_for("eclipse", eclipse.look, now=True)
        in_background(lambda: eclipse.close(one), done)

    def copy(self, text):
        self.get_clipboard().set(text)
        self.say("Copied")

    # MARK: What you've saved, and logs

    def show_text(self, title, text, about=""):
        """Something long to read: a log, or what a command said."""
        words = Gtk.TextView(editable=False, cursor_visible=False, monospace=True, wrap_mode=Gtk.WrapMode.WORD_CHAR, left_margin=12, right_margin=12, top_margin=10, bottom_margin=10)
        words.get_buffer().set_text(text)
        scroll = Gtk.ScrolledWindow(child=words, vexpand=True, hscrollbar_policy=Gtk.PolicyType.NEVER)
        bar = Adw.HeaderBar(title_widget=Adw.WindowTitle(title=title, subtitle=about))
        view = Adw.ToolbarView(content=scroll)
        view.add_top_bar(bar)
        sheet = Adw.Dialog(title=title, child=view, content_width=760, content_height=540)
        bar.pack_start(look.button("Copy", lambda: self.copy(text), icon="edit-copy-symbolic"))
        sheet.present(self)
        # The newest is at the end.
        GLib.timeout_add(150, lambda: words.scroll_to_iter(words.get_buffer().get_end_iter(), 0, False, 0, 0) and False)

    def show_log(self, one):
        def done(text):
            if text is None:
                return self.say("homebase didn’t answer")
            self.show_text(f"{one.title} Log", text or "It hasn’t said anything since homebase started", f"Last backup failed: {one.backup_problem}" if one.backup_problem else "")
        in_background(lambda: homebase.logs(one.name), done)

    def run_command(self, one):
        def done(worked, said, problem):
            self.working -= 1
            text = "\n".join(part for part in (said.strip(), problem) if part)
            if not self.get_visible():
                return self.get_application().command_done(one.name, worked)
            self.show_text(one.name, text[-200_000:] or "It said nothing", "Done" if worked else "It didn’t work") if text or not worked else self.say(f"{one.name} is done")
        self.working += 1
        self.say(f"Running {one.name}…")
        run(saved.shell(one.text), done, wait=600, folder=self.home)

    def copy_snippet(self, one):
        if "{clipboard}" not in one.text:
            return self.copy(saved.filled(one.text))

        def done(board, answer):
            try:
                copied = board.read_text_finish(answer) or ""
            except GLib.Error:
                copied = ""
            self.copy(saved.filled(one.text, copied))
        self.get_clipboard().read_text_async(None, done)

    def edit_saved(self, kind, one=None):
        is_command = kind == "commands"
        name = Adw.EntryRow(title="Name", text=one.name if one else "")
        words = Gtk.TextView(monospace=is_command, wrap_mode=Gtk.WrapMode.WORD_CHAR, left_margin=10, right_margin=10, top_margin=8, bottom_margin=8, accepts_tab=False)
        words.get_buffer().set_text(one.text if one else "")
        words.update_property([Gtk.AccessibleProperty.LABEL], ["Command" if is_command else "Text"])
        scroll = Gtk.ScrolledWindow(child=words, height_request=130, width_request=380, css_classes=["card"])
        group = Adw.PreferencesGroup()
        group.add(name)
        ask = Adw.AlertDialog(heading=("Edit " if one else "New ") + ("Command" if is_command else "Snippet"), extra_child=look.box(group, scroll, space=12),
                              body="Runs in your home folder, as if you typed it in a terminal. Don’t put passwords in it." if is_command else "")
        ask.add_response("no", "Cancel")
        ask.add_response("yes", "Save")
        ask.set_response_appearance("yes", Adw.ResponseAppearance.SUGGESTED)
        ask.set_close_response("no")

        def answered(_, said):
            if said != "yes":
                return
            buffer = words.get_buffer()
            if not saved.put(kind, name.get_text(), buffer.get_text(*buffer.get_bounds(), False), one.id if one else None):
                return self.say("It needs a name and something in it")
            setattr(self, kind, saved.load(kind))
            self.fill()
        ask.connect("response", answered)
        ask.present(self)

    def remove_saved(self, kind, one):
        def go():
            saved.remove(kind, one.id)
            setattr(self, kind, saved.load(kind))
            self.fill()
        self.ask(f"Remove {one.name}?", "It can’t be brought back.", "Remove", go)

    # MARK: Your devices

    def targets(self):
        return [one for one in self.devices or [] if not one.is_me and one.is_online]

    def show_device(self, one):
        self.device = one
        self.go("device")

    def dropped(self, paths):
        if not paths:
            return False
        if self.page == "device" and not self.device.is_me:
            self.send(paths, self.device)
        else:
            self.pick_device(paths)
        return True

    def pick_device(self, paths):
        self.ask_which(f"Send {os.path.basename(paths[0])}?" if len(paths) == 1 else f"Send {len(paths)} files?", lambda one: self.send(paths, one))

    def send_page(self, link):
        """Another app, like Eclipse, asked to; you still choose where it goes, or Cancel."""
        self.present()
        self.ask_which("Send this page?", lambda one: self.send_text(link, one), link[:200])

    def ask_which(self, heading, act, about=""):
        targets = self.targets()
        if not targets:
            return self.say("None of your other devices is on")
        ask = Adw.AlertDialog(heading=heading, body=(about + "\n\n" if about else "") + "To which device?")
        ask.add_response("no", "Cancel")
        for one in targets[:8]:
            ask.add_response(one.id, one.name)
        ask.set_close_response("no")
        ask.connect("response", lambda _, said: [act(one) for one in targets if one.id == said])
        ask.present(self)

    def pick_files(self, one):
        def done(dialog, answer):
            try:
                self.send([file.get_path() for file in dialog.open_multiple_finish(answer) if file.get_path()], one)
            except GLib.Error:
                pass  # Cancelled.
        Gtk.FileDialog(title=f"Send to {one.name}").open_multiple(self, None, done)

    def send(self, paths, one):
        if not paths:
            return
        what = os.path.basename(paths[0]) if len(paths) == 1 else f"{len(paths)} files"
        self.say(f"Sending {what} to {one.name}…")
        run(tailnet.send(paths, one), lambda worked, _said, problem: self.say(f"Sent {what} to {one.name}") if worked else self.tailscale_said(f"Couldn’t send {what}", problem), wait=3600)

    def send_copied(self, one):
        def done(board, answer):
            try:
                text = board.read_text_finish(answer)
            except GLib.Error:
                text = None
            if not text:
                return self.say("There’s no text copied")
            self.send_text(text, one)
        self.get_clipboard().read_text_async(None, done)

    def send_text(self, text, one):
        folder = GLib.dir_make_tmp("hop-XXXXXX")
        path = os.path.join(folder, "From " + (self.devices[0].name if self.devices else "Hop").replace("/", "-") + ".txt")
        with open(path, "w", encoding="utf-8") as file:
            file.write(text)

        def sent(worked, _said, problem):
            # What you copied doesn't stay behind.
            shutil.rmtree(folder, ignore_errors=True)
            self.say(f"Sent to {one.name}") if worked else self.tailscale_said("Couldn’t send it", problem)
        run(tailnet.send([path], one), sent)

    def fetch(self):
        folder = self.downloads()

        def done(worked, _said, problem):
            if not worked:
                return self.tailscale_said("Couldn’t get them", problem)
            # It may now, so they can come by themselves again.
            receiver = self.get_application().receiver
            if receiver.needs_permission:
                receiver.stop()
                self.get_application().sync_receiver()
            self.open_path(folder)
        run(tailnet.fetch(folder), done, wait=600)

    def tailscale_said(self, wrong, problem):
        if not tailnet.wants_permission(problem):
            return self.say(f"{wrong}: {problem.splitlines()[-1] if problem else 'Tailscale didn’t say why'}")
        command = "sudo tailscale set --operator=$USER"
        ask = Adw.AlertDialog(heading="Tailscale needs your OK first", body=f"It lets only an administrator send and get files until you say your account may too. Run this once in a terminal:\n\n{command}")
        ask.add_response("no", "Cancel")
        ask.add_response("copy", "Copy Command")
        ask.set_response_appearance("copy", Adw.ResponseAppearance.SUGGESTED)
        ask.set_close_response("no")
        ask.connect("response", lambda _, said: self.copy(command) if said == "copy" else None)
        ask.present(self)

    def ping(self, one):
        self.said[one.id] = "Checking…"
        self.fill()

        def done(_worked, said, _problem):
            self.said[one.id] = (lambda found: f"Answered in {found}" if found else "It didn’t answer")(tailnet.pinged(said))
            if self.page == "device":
                self.fill()
        run(tailnet.ping(one), done, wait=10)

    def ssh(self, one):
        if name := self.prefs["ssh_names"].get(one.host):
            return self.in_terminal(tailnet.ssh(one, name))
        self.ask_name(one)

    def ask_name(self, one):
        field = Gtk.Entry(text=self.prefs["ssh_names"].get(one.host) or GLib.get_user_name(), activates_default=True)
        ask = Adw.AlertDialog(heading=f"Your name on {one.name}", body="What you sign in with there. Its password or key is between you and the terminal.", extra_child=field)
        ask.add_response("no", "Cancel")
        ask.add_response("yes", "Connect")
        ask.set_response_appearance("yes", Adw.ResponseAppearance.SUGGESTED)
        ask.set_default_response("yes")
        ask.set_close_response("no")

        def answered(_, said):
            name = field.get_text().strip()
            if said != "yes":
                return
            if not tailnet.is_name(name):
                return self.say("That isn’t a name you can sign in with")
            self.prefs["ssh_names"] = {**self.prefs["ssh_names"], one.host: name}
            self.in_terminal(tailnet.ssh(one, name))
        ask.connect("response", answered)
        ask.present(self)

    # MARK: Doing things here

    def press(self, what):
        one = self.playing
        if one:
            in_background(lambda: media.press(one, what), lambda _: GLib.timeout_add(250, lambda: self.look_for("playing", media.look)) and None)

    def set_theme(self, theme):
        theme = theme if theme in look.THEMES else "sunset"
        if theme != self.prefs["theme"]:
            self.prefs["theme"] = theme
        self.get_application().set_theme(theme)
        self.first.recolor(theme)

    def set_shortcut(self, on):
        if shortcut.turn(on):
            self.say(f"{shortcut.WORDS} opens Hop" if on else "Hop’s shortcut is off")
        else:
            self.say("GNOME didn’t save that. Try Settings ▸ Keyboard ▸ Custom Shortcuts")
        self.first.fill()

    def put_off_shortcut(self):
        self.prefs["asked_shortcut"] = True
        self.first.fill()
        self.say("It’s in Hop’s Settings when you want it")

    def keep_awake(self, on):
        app = self.get_application()
        if on and not self.awake:
            self.awake = app.inhibit(self, Gtk.ApplicationInhibitFlags.SUSPEND | Gtk.ApplicationInhibitFlags.IDLE, "Keep Awake is on in Hop")
        elif not on and self.awake:
            app.uninhibit(self.awake)
            self.awake = 0

    def notify_done(self, text):
        note = Gio.Notification.new(text)
        note.set_body("Time for a break")
        self.get_application().send_notification("timer", note)

    def lock(self):
        self.set_visible(False)
        run(["loginctl", "lock-session"], self.told("Couldn’t lock the screen"))

    def sleep(self):
        self.set_visible(False)
        run(["systemctl", "suspend"], self.told("Couldn’t go to sleep"))

    def ask_power(self, what):
        name = {"reboot": "Restart", "poweroff": "Shut Down"}[what]
        warning = " You can’t turn it back on from another device." if what == "poweroff" else ""
        self.ask(f"{name} this computer?", "Anything that isn’t saved will be lost, and what it runs for your other devices stops." + warning, name, lambda: run(["systemctl", what], self.told(f"Couldn’t {name.lower()}")))

    def ask(self, heading, body, name, act):
        ask = Adw.AlertDialog(heading=heading, body=body)
        ask.add_response("no", "Cancel")
        ask.add_response("yes", name)
        ask.set_response_appearance("yes", Adw.ResponseAppearance.DESTRUCTIVE)
        ask.set_close_response("no")
        ask.connect("response", lambda _, said: act() if said == "yes" else None)
        ask.present(self)

    def told(self, wrong):
        def done(worked, _said, problem):
            if not worked:
                self.present()
                self.say(f"{wrong}: {problem}" if problem else wrong)
        return done

    def ask_to_quit(self, process):
        ask = Adw.AlertDialog(heading=f"Quit {process.name}?", body=(process.command[:200] + "\n\n" if process.command else "") + "Anything in it that isn’t saved could be lost. Force Quit doesn’t let it finish up first.")
        ask.add_response("no", "Cancel")
        ask.add_response("force", "Force Quit")
        ask.add_response("quit", "Quit")
        ask.set_response_appearance("force", Adw.ResponseAppearance.DESTRUCTIVE)
        ask.set_default_response("quit")
        ask.set_close_response("no")

        def answered(_, what):
            if what == "no":
                return
            try:
                there = self.watcher.quit(process, force=what == "force")
                self.say(f"Asked {process.name} to quit" if there and what == "quit" else f"{process.name} was force quit" if there else f"{process.name} had already quit")
            except OSError as problem:
                self.say(f"Couldn’t quit {process.name}: {problem.strerror}")
        ask.connect("response", answered)
        ask.present(self)

    def change(self, kind, what, name, title, is_yours):
        def done(worked, _said, problem):
            self.say({"start": "Started", "stop": "Stopped", "restart": "Restarted"}[what] + f" {title}" if worked else f"Couldn’t {what} {title}: {problem}")
            if self.page in ("services", "containers"):
                self.reload(self.page)
            elif kind == "homebase":
                # It says yes before it's done.
                for wait in (100, 1500, 5000):
                    GLib.timeout_add(wait, lambda: self.look_for("bases", homebase.look, now=True) and False)

        def go():
            self.say({"start": "Starting", "stop": "Stopping", "restart": "Restarting"}[what] + f" {title}…")
            if kind == "homebase":
                return in_background(lambda: homebase.change(what, name), lambda answer: done(answer[0], "", answer[1]))
            run(computer.change(kind, what, name, is_yours), done, wait=120)
        if what == "start":
            return go()
        # Some of these are what the desktop or the network runs on.
        self.ask(f"{what.capitalize()} {title}?", "Whatever is using it will be cut off." + (" Some services keep the desktop or the network going." if kind == "service" and not is_yours else ""), what.capitalize(), go)
