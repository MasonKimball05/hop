"""Goes through Hop's real window and takes pictures of it. Needs GTK and a display, so CI
runs it under Xvfb: window.py FOLDER-FOR-PICTURES. It opens and changes nothing: what it
shows of other devices and apps is made up."""

import os
import shutil
import sys
import time
import traceback

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from hop import app as hop, computer, eclipse, homebase, media, release, saved, tailnet  # noqa: E402
from gi.repository import GLib, Graphene, Gsk, Gtk  # noqa: E402

FOLDER = sys.argv[1]
failed = []
DEVICES = [tailnet.Device("1", "mini", "mini", "100.64.0.1", "linux", True, True), tailnet.Device("2", "My MacBook", "my-macbook", "100.64.0.2", "macOS", True),
           tailnet.Device("3", "Desktop", "desktop", "100.64.0.3", "windows", False), tailnet.Device("4", "my-phone", "my-phone", "100.64.0.4", "iOS", True)]
APPS = [homebase.App("web", "Web", "running", "http://mini:1/", 120_000_000, 0), homebase.App("history", "Repo History", "stopped", "", 0, 2)]
SONG = media.Playing("x", "Music", "A Song", "Someone", True, True, True)
TABS = [eclipse.Tab("1", "Example Domain", "https://example.com/", "School"), eclipse.Tab("2", "Another Page", "https://example.org/", "Home")]

NEWER = release.Release("9.0", "https://example.com", "0" * 64)
SPACES = [eclipse.Space("s1", "School", True), eclipse.Space("s2", "Home", False)]


def picture(window, name):
    """Drawn again by GTK itself, so it's the same whatever the display is."""
    width, height = window.get_width(), window.get_height()
    # There's nothing to draw while it's being laid out, which takes longer on a busy computer.
    until = time.monotonic() + 3
    while True:
        snapshot = Gtk.Snapshot()
        Gtk.WidgetPaintable(widget=window).snapshot(snapshot, width, height)
        node = snapshot.to_node()
        if node or time.monotonic() > until:
            break
        GLib.MainContext.default().iteration(False)
        time.sleep(0.01)
    assert node, f"Nothing was drawn for {name}"
    drawing = Gsk.CairoRenderer()
    drawing.realize(None)
    try:
        drawing.render_texture(node, Graphene.Rect().init(0, 0, width, height)).save_to_png(os.path.join(FOLDER, name + ".png"))
    finally:
        drawing.unrealize()


def steps(app):
    window = app.window
    titles = lambda: [row.title for row in window.rows]
    yield 4500
    window.devices, window.bases, window.eclipse, window.playing = DEVICES, APPS, (TABS, SPACES), SONG
    window.fill()
    yield 2500
    assert window.stack.get_visible_child_name() == "home"
    assert "%" in window.first.memory.value.get_text()
    picture(window, "home")
    hop.Adw.StyleManager.get_default().set_color_scheme(hop.Adw.ColorScheme.FORCE_DARK)
    yield 600
    picture(window, "dark")
    hop.Adw.StyleManager.get_default().set_color_scheme(hop.Adw.ColorScheme.DEFAULT)
    for text, first in (("12*1.08", "12.96"), ("5 km in miles", "3.10686 mi"), ("proc", "Processes"), ("macb", "My MacBook"), ("repo h", "Repo History"), ("another", "Another Page")):
        window.entry.set_text(text)
        yield 250
        assert titles()[0] == first, (text, titles())
    picture(window, "search")
    window.entry.set_text("proc")
    yield 250
    window.choose()
    yield 2600
    assert window.page == "processes" and len(window.rows) > 1, titles()
    mine = next(one for one in window.processes if one.pid == os.getpid())
    picture(window, "processes")
    window.ask_to_quit(mine)
    yield 600
    picture(window, "quit")
    window.get_visible_dialog().close()
    yield 400
    window.go("services")
    yield 1200
    window.services = computer.services("cron.service loaded active running Regular background program processing daemon\nbackup.service loaded failed failed Nightly backup\n")
    window.trouble["services"] = ""
    window.fill()
    yield 250
    assert titles() == ["backup", "cron"], titles()
    assert [len(row.buttons) for row in window.rows] == [1, 2]
    window.go("homebase")
    yield 250
    assert titles() == ["Web", "Repo History"], titles()
    picture(window, "homebase")
    # What you did shows even with the pointer on the list, and the rest once it leaves.
    pointer, window.pointer = window.pointer, type("Pointer", (), {"contains_pointer": lambda self: True})()
    stopped = [homebase.App("web", "Web", "stopped", "", 0, 0), APPS[1]]
    look_for(window, "bases", lambda: stopped)
    yield 300
    assert window.is_behind and window.rows[0].value == "Running", [row.value for row in window.rows]
    look_for(window, "bases", lambda: stopped, now=True)
    yield 300
    assert not window.is_behind and window.rows[0].value == "Stopped", [row.value for row in window.rows]
    window.bases, window.pointer = APPS, pointer
    window.show_text("Web Log", "12:00:00  Listening on port 1\n12:00:05  GET /", "")
    yield 700
    picture(window, "log")
    window.get_visible_dialog().close()
    yield 400
    # In this test's own folder.
    saved.put("commands", "Say Hello", "echo hello")
    window.go("commands")
    yield 250
    assert titles() == ["Say Hello", "New Command…"], titles()
    picture(window, "commands")
    shown = []
    real, window.show_text = window.show_text, lambda *words: shown.append(words)
    window.act(0)
    yield 1500
    window.show_text = real
    assert shown == [("Say Hello", "hello", "Done")] and not window.is_working, shown
    window.edit_saved("commands", window.commands[0])
    yield 600
    picture(window, "edit")
    window.get_visible_dialog().close()
    yield 400
    saved.put("snippets", "Shrug", "¯\\_(ツ)_/¯")
    window.go("snippets")
    yield 250
    window.act(0)
    assert titles() == ["Shrug", "New Snippet…"], titles()
    window.go("clipboard")
    yield 250
    # Off until you turn it on. Added by hand: this desktop's clipboard is left alone.
    assert titles() == ["Keep What You Copy"] and not app.clip_watcher.is_on, titles()
    window.prefs["keeps_clipboard"] = True
    app.copied("one")
    app.copied("two\nlines")
    yield 250
    assert titles() == ["two lines", "one", "Clear All"], titles()
    picture(window, "clipboard")
    window.act(2)
    yield 250
    assert titles() == ["Nothing yet"], titles()
    window.prefs["keeps_clipboard"] = False
    app.sync_clipboard()
    # Updating, without downloading or installing anything: canceled, refused, then done.
    newer = release.Release("99.0", "https://example.com/hop.deb", "")
    started, terminals = [], []
    kept = (release.download, app.start_again, window.in_terminal)
    release.download = lambda newer, folder: (os.path.join(folder, "hop.deb"), "")
    app.start_again, window.in_terminal = started.append, terminals.append
    for code in (release.CANCELED, release.CANT_ASK, 0):
        window.install = lambda path, code=code: code
        window.update(newer)
        yield 600
        assert not window.is_working, code
    if shutil.which("pkexec"):
        assert len(terminals) == 1 and started == [[]], (terminals, started)
    release.download, app.start_again, window.in_terminal = kept
    del window.install
    window.go("eclipse")
    yield 250
    assert titles() == ["School", "Home", "Example Domain", "Another Page"], titles()
    picture(window, "eclipse")
    window.go("devices")
    yield 250
    assert titles() == ["mini", "My MacBook", "Desktop", "my-phone", "Get Files Sent Here"], titles()
    window.show_device(DEVICES[1])
    yield 250
    assert "Open SSH Session" in titles() and window.heading.get_title() == "My MacBook", titles()
    picture(window, "device")
    window.show_device(DEVICES[3])
    yield 250
    assert "Open SSH Session" not in titles()
    window.tailscale_said("Couldn’t send it", "Access denied")
    yield 500
    assert window.get_visible_dialog() is not None
    window.get_visible_dialog().close()
    yield 400
    for page in ("controls", "timer", "settings"):
        window.go(page)
        yield 600
        assert window.stack.get_visible_child_name() == page
        picture(window, page)
    app.newer = NEWER
    window.go(None)
    yield 400
    picture(window, "newer")
    app.offer_update()
    yield 500
    assert window.get_visible_dialog().get_heading() == "Get Hop 9.0?"
    picture(window, "update")
    window.get_visible_dialog().close()
    app.newer = None
    yield 400
    window.go("timer")
    window.panels["timer"].start(25)
    assert window.panels["timer"].words() == "25:00"
    window.panels["timer"].stop()
    window.set_theme("ocean")
    window.go(None)
    window.entry.set_text("zzzz")
    yield 250
    assert titles() == ["Search the web for “zzzz”"], titles()
    window.leave()
    yield 400
    assert window.page is None and window.get_visible()
    picture(window, "ocean")
    window.leave()
    yield 200
    assert not window.get_visible(), "Esc on the first page puts Hop away"
    app.activate()
    yield 500
    assert window.get_visible(), "Opening it again brings the same window back"


look_for = hop.Window.look_for


def main():
    # Before there's a window: nothing real is asked but for the files' names.
    real = hop.Window.look_for
    hop.Window.look_for = lambda self, what, work, now=False: None if what in ("devices", "bases", "eclipse", "playing") else real(self, what, work, now)
    # Nor waits for real files, tells about the real computer, or asks GitHub.
    hop.Hop.look_for_newer = lambda self, done=None: None
    hop.Hop.sync_receiver = hop.Hop.look_around = lambda self: True
    app = hop.Hop()

    def begin(_):
        if app.began:
            return
        app.began = True
        going = steps(app)

        def next_step():
            try:
                GLib.timeout_add(next(going), next_step)
            except StopIteration:
                app.quit()
            except BaseException:
                failed.append(traceback.format_exc())
                app.quit()
            return False
        next_step()
    app.began = False
    app.connect_after("activate", begin)
    GLib.timeout_add_seconds(50, lambda: failed.append("It took too long") or app.quit())
    app.run([])
    print("\n".join(failed) or "The window works")
    return bool(failed)


sys.exit(main())
