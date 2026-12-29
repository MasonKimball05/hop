import hashlib
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from hop import alerts, clip, computer, eclipse, files, homebase, media, prefs, receive, receiver, release, saved, search, shortcut, startup, tailnet, units  # noqa: E402


class Search(unittest.TestCase):
    def test_finds_by_letters(self):
        apps = ["Files", "Firefox", "Visual Studio Code", "Text Editor", "Disk Usage Analyzer"]
        find = lambda text, used=None: search.best(text, apps, lambda one: one, used)
        self.assertEqual(find("vsc"), ["Visual Studio Code"])
        self.assertEqual(find("fi")[:2], ["Files", "Firefox"])
        self.assertEqual(find("fi", {"Firefox": 3})[0], "Firefox")
        self.assertEqual(find("usage"), ["Disk Usage Analyzer"])
        self.assertEqual(find("zzz"), [])
        self.assertEqual(len(find("")), 5)

    def test_works_out_sums(self):
        for text, said in {"12*1.08": "12.96", "(3+4)^2": "49", "sqrt(2)": "1.414213562", "7/2": "3.5", "10 % 4": "2", "2×3": "6", "-3^2": "-9", "0.1+0.2": "0.3"}.items():
            self.assertEqual(search.answer(text), said, text)

    def test_only_works_out_sums(self):
        for text in ["", "5", "-5", "firefox", "1/0", "9^9^9^9", "__import__('os')", "(1).real", "[1]*3", "'a'*3", "1 if 1 else 2", "sqrt(-1)", "(-8)^0.5", "round(1, 2)", "(" * 150 + "1"]:
            self.assertIsNone(search.answer(text), text)


SERVICES = """\
cron.service loaded active running Regular background program processing daemon
backup.service loaded failed failed Nightly backup
apparmor.service loaded active exited Load AppArmor profiles
gone.service not-found inactive dead gone.service
"""


class Computer(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.proc, self.sys = os.path.join(folder.name, "proc"), os.path.join(folder.name, "sys")
        self.write("proc", "stat", "cpu  1000 0 500 8000 100 0 0 0 0 0\ncpu0 1 1 1 1\n")
        self.write("proc", "meminfo", "MemTotal:  16000000 kB\nMemFree: 1 kB\nMemAvailable:   12000000 kB\n")
        self.write("proc", "uptime", "273120.55 1\n")
        self.process(1, "systemd", 0, 100, 5)
        self.process(2, "kthreadd", 0, 0, 0)
        self.process(9, "kworker/0:1", 2, 0, 0)
        self.process(700, "odd) (name", 1, 100, 2000)
        self.root = folder.name
        self.watcher = computer.Watcher(self.proc, self.sys, tick=100, page=4096)

    def write(self, *path_and_text):
        *path, text = path_and_text
        base = os.path.join(os.path.dirname(self.proc), *path)
        os.makedirs(os.path.dirname(base), exist_ok=True)
        with open(base, "w") as file:
            file.write(text)

    def process(self, pid, name, parent, ticks, pages, began=50):
        fields = ["S", str(parent)] + ["0"] * 9 + [str(ticks), "0"] + ["0"] * 6 + [str(began), "0", str(pages)] + ["0"] * 5
        self.write("proc", str(pid), "stat", f"{pid} ({name}) " + " ".join(fields) + "\n")

    def test_reads_how_busy_it_is(self):
        self.assertIsNone(self.watcher.busy())
        self.write("proc", "stat", "cpu  1060 0 540 8290 110 0 0 0 0 0\n")
        self.assertAlmostEqual(self.watcher.busy(), 0.25)
        self.assertEqual(self.watcher.memory(), (0.25, 16_384_000_000))
        self.assertEqual(computer.length(self.watcher.uptime()), "3 days")

    def test_lists_processes(self):
        first = self.watcher.processes(10)
        # The system's own threads aren't yours to do anything about.
        self.assertEqual([one.name for one in first], ["odd) (name", "systemd"])
        self.write("proc", "700", "cmdline", "python3\0-m\0web\0")
        self.assertEqual(self.watcher.processes(11)[0].command, "python3 -m web")
        self.assertEqual((first[0].cpu, first[0].memory), (0, 2000 * 4096))
        self.process(1, "systemd", 0, 300, 5)
        again = self.watcher.processes(13)
        self.assertEqual((again[0].name, again[0].cpu), ("systemd", 100))

    def test_quits_only_the_one_you_saw(self):
        odd = self.watcher.processes(10)[0]
        with mock.patch("os.kill") as kill:
            self.assertTrue(self.watcher.quit(odd))
            kill.assert_called_once_with(700, computer.signal.SIGTERM)
            # Its number has gone to another one since.
            self.process(700, "another", 1, 0, 1, began=99)
            self.assertFalse(self.watcher.quit(odd, force=True))
            self.assertEqual(kill.call_count, 1)

    def test_finds_the_processors_own_sensor(self):
        self.assertIsNone(self.watcher.temperature())
        self.write("sys", "class", "hwmon", "hwmon0", "name", "nvme\n")
        self.write("sys", "class", "hwmon", "hwmon0", "temp1_input", "38850\n")
        self.assertIsNone(self.watcher.temperature())
        self.write("sys", "class", "thermal", "thermal_zone0", "type", "acpitz\n")
        self.write("sys", "class", "thermal", "thermal_zone0", "temp", "27800\n")
        self.write("sys", "class", "hwmon", "hwmon1", "name", "k10temp\n")
        self.write("sys", "class", "hwmon", "hwmon1", "temp1_input", "51000\n")
        self.assertEqual(self.watcher.temperature(), 51)

    def test_reads_services_and_containers(self):
        found = computer.services(SERVICES)
        self.assertEqual([one.name for one in found], ["backup", "cron", "apparmor"])
        self.assertEqual(found[0].about, "Nightly backup")
        yours = "homebase.service loaded active running homebase: supervises\npipewire.service loaded active running PipeWire\nbroken.service loaded failed failed Broken\n"
        found = computer.services(SERVICES, yours, {"homebase.service"})
        self.assertEqual([(one.name, one.is_yours) for one in found], [("backup", False), ("broken", True), ("homebase", True), ("cron", False), ("apparmor", False)])
        both = computer.containers("old|exited|Exited (0) 2 days ago|alpine\nweb|running|Up 3 hours|nginx:latest\n\n")
        self.assertEqual([one.name for one in both], ["web", "old"])

    def test_changes_only_what_it_says(self):
        self.assertEqual(computer.change("service", "restart", "cron.service"), ["systemctl", "restart", "--", "cron.service"])
        self.assertEqual(computer.change("container", "stop", "web"), ["docker", "stop", "--", "web"])
        self.assertEqual(computer.change("service", "stop", "homebase.service", is_yours=True), ["systemctl", "--user", "stop", "--", "homebase.service"])
        for kind, what, name in [("service", "disable", "cron.service"), ("container", "rm", "web"), ("service", "stop", "--all"), ("service", "stop", "")]:
            with self.assertRaises(ValueError):
                computer.change(kind, what, name)

    def test_words(self):
        self.assertEqual([computer.size(n) for n in (12, 812_000_000, 2_340_000_000, 300e9)], ["12 bytes", "812 MB", "2.3 GB", "300 GB"])
        self.assertEqual([computer.length(n) for n in (59, 3600, 18_720)], ["0 min", "1 h", "5 h 12 min"])


class Shortcut(unittest.TestCase):
    def test_keeps_the_ones_you_have(self):
        yours = [shortcut.BASE + "custom0/"]
        self.assertEqual(shortcut.adding(yours), yours + [shortcut.PATH])
        self.assertEqual(shortcut.adding(yours + [shortcut.PATH]), yours + [shortcut.PATH])
        self.assertEqual(shortcut.without(yours + [shortcut.PATH]), yours)


STATUS = {
    "BackendState": "Running",
    "Self": {"ID": "1", "UserID": 7, "HostName": "mini", "DNSName": "mini.tail.ts.net.", "OS": "linux", "Online": True, "TailscaleIPs": ["100.64.0.1", "fd7a::1"]},
    "Peer": {
        "a": {"ID": "2", "UserID": 7, "HostName": "localhost", "DNSName": "my-phone.tail.ts.net.", "OS": "iOS", "Online": False, "TailscaleIPs": ["100.64.0.2"]},
        "b": {"ID": "3", "UserID": 7, "HostName": "My MacBook", "DNSName": "my-macbook.tail.ts.net.", "OS": "macOS", "Online": True, "TailscaleIPs": ["100.64.0.3"]},
        "c": {"ID": "4", "UserID": 9, "HostName": "theirs", "DNSName": "theirs.other.ts.net.", "OS": "linux", "Online": True, "TailscaleIPs": ["100.64.0.4"]},
        "d": {"ID": "5", "UserID": 7, "HostName": "odd", "DNSName": "-oProxyCommand=x.tail.ts.net.", "OS": "linux", "Online": True, "TailscaleIPs": ["100.64.0.5"]},
    },
}


class Tailnet(unittest.TestCase):
    def setUp(self):
        self.found = tailnet.devices(json.dumps(STATUS))

    def test_lists_your_own(self):
        self.assertEqual([one.name for one in self.found], ["mini", "My MacBook", "my-phone"])
        self.assertEqual([one.is_online for one in self.found], [True, True, False])
        self.assertTrue(self.found[0].is_me)
        self.assertEqual((self.found[1].host, self.found[1].address, self.found[1].kind), ("my-macbook", "100.64.0.3", "Mac"))
        for text in ("", "[]", "{}", json.dumps({**STATUS, "BackendState": "Stopped"})):
            self.assertIsNone(tailnet.devices(text), text)

    def test_only_makes_safe_commands(self):
        mac, phone = self.found[1], self.found[2]
        self.assertEqual(tailnet.send(["/home/me/-x"], mac), ["tailscale", "file", "cp", "/home/me/-x", "my-macbook:"])
        self.assertEqual(tailnet.ssh(mac, "me"), ["ssh", "--", "me@my-macbook"])
        for wrong in (["-x"], []):
            with self.assertRaises(ValueError):
                tailnet.send(wrong, mac)
        with self.assertRaises(ValueError):
            tailnet.ssh(mac, "-oProxyCommand=x")
        self.assertEqual((mac.screen, phone.screen, phone.takes_ssh), ("vnc://my-macbook", None, False))

    def test_reads_what_it_says(self):
        self.assertEqual(tailnet.pinged("pong from my-macbook (100.64.0.3) via 192.168.1.4:41641 in 6ms"), "6ms, directly")
        self.assertEqual(tailnet.pinged("pong from pc (100.64.0.9) via DERP(ord) in 40ms"), "40ms, through a relay")
        self.assertIsNone(tailnet.pinged("no reply"))
        self.assertTrue(tailnet.wants_permission("Access denied: file access denied"))
        self.assertFalse(tailnet.wants_permission("no such host"))


class Rest(unittest.TestCase):
    def test_homebase(self):
        found = homebase.apps(json.dumps({"apps": [{"name": "web", "title": "Web", "state": "running", "url": "http://mini:1/", "memory_bytes": 5}, {"name": "b", "state": "stopped", "url": "javascript:1"}, {"name": "../x", "state": "running"}]}))
        self.assertEqual([(one.title, one.is_running, one.url) for one in found], [("b", False, ""), ("Web", True, "http://mini:1/")])
        self.assertIsNone(homebase.apps(b"<html>"))
        asked = homebase.request("restart", "web")
        self.assertEqual((asked.full_url, asked.get_method(), asked.headers), (homebase.BASE + "/api/apps/web/restart", "POST", {"X-homebase": "1"}))
        for what, name in (("delete", "web"), ("stop", "../x")):
            with self.assertRaises(ValueError):
                homebase.request(what, name)

    def test_homebase_backups_and_logs(self):
        found = homebase.apps(json.dumps({"apps": [{"name": "a", "state": "running"}, {"name": "b", "state": "running"}, {"name": "c", "state": "running"}, {"name": "d", "state": "running"}],
                                          "extra": {"backups": {"apps": {"a": {"last_good": "2026-12-26T03:30:00.123456789-06:00"}, "b": {"last_good": "0001-01-01T00:00:00Z", "error": "disk full"}, "c": {"last_good": "0001-01-01T00:00:00Z"}}}}}))
        now = found[0].backed_up + 5 * 3600
        self.assertEqual([one.backup_words(now) for one in found], ["backed up 5 h ago", "backup failed", "not backed up yet", ""])
        self.assertEqual([one.id for one in alerts.problems([], found, None, 0, None, False)], ["backup:b"])
        self.assertTrue(homebase.lines('[{"seq": 1, "time": "2026-12-26T03:30:00.123456789Z", "stream": "out", "text": "hello"}]').endswith(":30:00  hello"))
        self.assertEqual([homebase.lines(text) for text in ("null", "<html>", '[{"text": 1}]')], ["", None, None])
        self.assertIsNone(homebase.logs("../x"))

    def test_saves_commands(self):
        with tempfile.TemporaryDirectory() as folder:
            self.assertEqual(saved.load("commands", folder), [])
            self.assertTrue(saved.put("commands", " Say it ", "echo said $HOME\nexit 3\n", folder=folder) and saved.put("commands", "Another", "true", folder=folder))
            self.assertFalse(saved.put("commands", "", "true", folder=folder) or saved.put("commands", "Nothing", " \n", folder=folder))
            other, one = saved.load("commands", folder)
            self.assertEqual((one.name, one.text, saved.is_id(one.id)), ("Say it", "echo said $HOME\nexit 3", True))
            self.assertEqual(os.stat(os.path.join(folder, "commands.json")).st_mode & 0o777, 0o600)
            self.assertEqual((saved.run_here(one.id, folder), saved.run_here(other.id, folder)), (3, 0))
            # Only what's saved: never a command by itself.
            self.assertEqual([saved.run_here(text, folder) for text in ("echo hi", "", "0" * 12)], [1, 1, 1])
            saved.put("commands", "Changed", "true", one.id, folder)
            saved.remove("commands", other.id, folder)
            self.assertEqual([(found.id, found.name) for found in saved.load("commands", folder)], [(one.id, "Changed")])
            with open(os.path.join(folder, "snippets.json"), "w") as file:
                file.write('[{"id": "../../x", "name": "a", "text": "b"}]')
            self.assertEqual(saved.load("snippets", folder), [])

    def test_fills_in_snippets(self):
        at = time.mktime((2026, 1, 5, 0, 7, 0, 0, 0, -1))
        self.assertEqual(saved.filled("{date} {time} {isodate} [{clipboard}]", "x", at), "Jan 5, 2026 12:07 AM 2026-01-05 [x]")

    def test_clipboard(self):
        self.assertEqual(clip.text_of(clip.line("a\n’\u2028b")), "a\n’\u2028b")
        self.assertEqual(clip.line("a\nb").count("\n"), 1)
        self.assertEqual([clip.text_of(said) for said in ("", "x", "[]", '{"text": 1}', '{"text": " "}', clip.line("a" * (clip.MOST + 1)))], [None] * 6)
        self.assertEqual([clip.is_private(kinds) for kinds in (["text/plain", "x-kde-passwordManagerHint"], ["text/plain"], [])], [True, False, False])
        history = clip.History()
        for text in [str(n) for n in range(60)] + ["55"]:
            history.add(text)
        history.remove("58")
        self.assertEqual((len(history.items), history.items[:3]), (49, ["55", "59", "57"]))

    def test_clipboard_helper_chooses_x11_before_gtk(self):
        # A stand-in for GTK, which says what it would have opened when it's first loaded.
        with tempfile.TemporaryDirectory() as folder:
            with open(os.path.join(folder, "gi.py"), "w") as file:
                file.write("import os, sys\nprint(os.environ.get('GDK_BACKEND'))\nsys.exit()\n")
            env = {**os.environ, "DISPLAY": ":99", "WAYLAND_DISPLAY": "wayland-0", "PYTHONPATH": os.pathsep.join([folder, *sys.path])}
            env.pop("GDK_BACKEND", None)
            for asked, wanted in (("clipboard", "x11"), ("background", "None")):
                ran = subprocess.run([sys.executable, "-B", "-m", "hop", asked], env=env, capture_output=True, text=True, timeout=30)
                self.assertEqual(ran.stdout.strip(), wanted, ran.stderr)

    def test_watches_the_clipboard(self):
        found, came = [], threading.Event()
        # Says one thing, nonsense, then another, and waits to be told to stop.
        says = 'import sys; print(\'{"text": "one"}\\nwhat\\n{"text": "two"}\', flush=True); sys.stdin.read()'
        watcher = clip.Watcher([sys.executable, "-c", says], lambda text: (found.append(text), len(found) == 2 and came.set()))
        watcher.start()
        self.assertTrue(came.wait(10))
        process = watcher.process
        watcher.stop()
        process.wait(10)
        self.assertEqual((found, watcher.is_on), (["one", "two"], False))
        process.stdin.close()
        process.stdout.close()

    def test_files(self):
        with tempfile.TemporaryDirectory() as home:
            for path in ("Documents/essay draft.odt", "Documents/essay.pdf", ".secret/essay.txt", "app/node_modules/essay.js"):
                os.makedirs(os.path.dirname(os.path.join(home, path)), exist_ok=True)
                open(os.path.join(home, path), "w").close()
            found = files.find(home)
            self.assertEqual([os.path.basename(one) for one in files.matches("essay", found)], ["essay.pdf", "essay draft.odt"])
            self.assertEqual(len(files.matches("draft essay", found)), 1)
            self.assertEqual(files.matches("es", found), [])
            self.assertEqual(len(files.find(home, most=2)), 2)

    def test_units(self):
        for text, said in {"5 km in miles": "3.10686 mi", "72 f to c": "22.2222 °C", "1.5 gb in mb": "1500 mb", "2 hours in min": "120 min", "0 c to k": "273.15 K"}.items():
            self.assertEqual(units.convert(text), said)
        for text in ("5 km in kg", "5 km", "firefox in space", ""):
            self.assertIsNone(units.convert(text))

    def test_says_what_is_wrong_once(self):
        failed = computer.services("a.service loaded failed failed Backup\nb.service loaded active running Fine\n")
        apps = [homebase.App("x", "X", "crashed", "", 0, 0), homebase.App("y", "Y", "stopped", "", 0, 0)]
        found = alerts.problems(failed, apps, 0.95, 5e9, 95, True)
        self.assertEqual([one.id for one in found], ["service:a.service", "homebase:x", "disk", "heat", "restart"])
        self.assertEqual(alerts.problems([], None, 0.5, 5e9, None, False), [])
        news, (service, app, _, heat, _) = alerts.News(), found
        ids = lambda answer: ([one.id for one in answer[0]], answer[1])
        self.assertEqual(ids(news.look([service], 0)), ([], []))
        self.assertEqual(ids(news.look([service, app, heat], 60)), (["homebase:x"], []))
        self.assertEqual(ids(news.look([service, app, heat], 120)), (["heat"], []))
        self.assertEqual(ids(news.look([service], 180)), ([], ["homebase:x", "heat"]))
        # Back so soon isn't news, but an hour later it is.
        self.assertEqual(ids(news.look([service, app], 240)), ([], []))
        news.look([service], 300)
        news.look([service], 5000)
        self.assertEqual(ids(news.look([service, app], 5060)), (["homebase:x"], []))

    def test_updates(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "updates")
            for text, said in {"\n467 updates can be applied immediately.\n342 of these updates are standard security updates.\n\n3 additional security updates can be applied with ESM Apps.\n": (467, 342),
                               "1 update can be applied immediately.\n1 of these updates is a standard security update.\n": (1, 1), "0 updates can be applied immediately.\n": (0, 0), "\n": (0, 0)}.items():
                with open(path, "w") as file:
                    file.write(text)
                self.assertEqual(alerts.updates(path), said)
            self.assertIsNone(alerts.updates(os.path.join(folder, "none")))

    def test_receives_files(self):
        self.assertEqual(receiver.names("wrote a (1).pdf as /home/me/Downloads/a (1).pdf (12 bytes)\nmoved 1/1 files\n"), ["a (1).pdf"])
        self.assertEqual(receiver.names("waiting for file...wrote b.txt as /d/b.txt (3 bytes)\n"), ["b.txt"])
        came, done = [], threading.Event()
        with tempfile.TemporaryDirectory() as folder:
            # A stand-in for tailscale: one file, whose name mustn't be read as a refusal, one it
            # says in other words, and then it's no longer allowed.
            script = os.path.join(folder, "t")
            with open(script, "w") as file:
                file.write(f"if [ -e {folder}/2 ]; then echo Access denied; exit 1; fi; if [ -e {folder}/1 ]; then touch {folder}/2; echo Got one; exit 0; fi; touch {folder}/1; echo 'wrote operator.txt as /d/operator.txt (3 bytes)'")
            old, tailnet.wait_for_files = tailnet.wait_for_files, lambda _: ["sh", script]
            pause, receiver.Receiver.PAUSE = receiver.Receiver.PAUSE, 0.05
            try:
                one = receiver.Receiver("/d", lambda names: (came.append(names), done.set()))
                one.start()
                self.assertTrue(done.wait(5))
                for _ in range(100):
                    if one.needs_permission:
                        break
                    time.sleep(0.05)
                self.assertTrue(one.needs_permission and came == [["operator.txt"], []], came)
                one.stop()
            finally:
                tailnet.wait_for_files, receiver.Receiver.PAUSE = old, pause

    def test_finds_a_newer_hop(self):
        self.assertTrue(release.is_newer("1.10.0", "1.9.0") and release.is_newer("1.9.1", "1.9.0") and release.is_newer("2.0", "1.9.9"))
        self.assertTrue(release.is_newer("27.1.0.0", "1.9.0") and release.is_newer("27.1.10.0", "27.1.9.2"))
        self.assertFalse(release.is_newer("1.9.0", "1.9.0") or release.is_newer("1.8.1", "1.9.0"))
        good = {"tag_name": "v1.10.0", "draft": False, "prerelease": False, "assets": [{"name": "Hop-1.10.0.dmg"}, {
            "name": "hop-launcher_1.10.0_all.deb", "digest": "sha256:" + "a" * 64, "browser_download_url": "https://github.com/MasonKimball05/hop/releases/download/v1.10.0/hop-launcher_1.10.0_all.deb"}]}
        good["assets"][0].update(digest=None, browser_download_url="https://example.com")
        found = release.newer(json.dumps(good), "1.9.0")
        self.assertEqual((found.version, found.digest, found.page), ("1.10.0", "a" * 64, "https://github.com/MasonKimball05/hop/releases/tag/v1.10.0"))
        self.assertIsNone(release.newer(json.dumps(good), "1.10.0"))
        package = good["assets"][1]
        # Not a release for Ubuntu, not ready, from somewhere else, or nothing to check it by.
        for bad in ({"assets": good["assets"][:1]}, {"draft": True}, {"prerelease": True}, {"tag_name": "v1.10.0; rm"}, {"assets": [{**package, "digest": None}]},
                    {"assets": [{**package, "browser_download_url": "https://example.com/hop-launcher_1.10.0_all.deb"}]}, {"assets": None}):
            self.assertIsNone(release.newer(json.dumps({**good, **bad}), "1.9.0"), bad)
        for text in ("", "[]", "{}", "<html>"):
            self.assertIsNone(release.newer(text, "1.9.0"))

    def test_downloads_only_what_github_has(self):
        with tempfile.TemporaryDirectory() as folder:
            one = release.Release("1.10.0", "https://example.com", hashlib.sha256(b"package").hexdigest())
            with mock.patch.object(release, "_get", return_value=b"package"):
                path, problem = release.download(one, folder)
            self.assertEqual((os.path.basename(path), problem, os.listdir(folder)), (one.file, "", [one.file]))
            os.remove(path)
            with mock.patch.object(release, "_get", return_value=b"something else"):
                self.assertIsNone(release.download(one, folder)[0])
            with mock.patch.object(release, "_get", side_effect=OSError("offline")):
                self.assertEqual(release.download(one, folder), (None, "offline"))
            self.assertEqual(os.listdir(folder), [])
        self.assertEqual(release.install("/d/a b.deb")[-1], "/d/a b.deb")
        self.assertEqual((release.install_here("/d/a b.deb")[0], release.install_here("/d/a b.deb")[-1]), ("pkexec", "/d/a b.deb"))

    def test_stops_what_keeps_crashing(self):
        self.assertTrue(homebase.App("a", "A", "backoff", "", 0, 3).can_stop and computer.Container("a", "restarting", "", "").can_stop and computer.Service("a.service", "", "auto-restart").can_stop)
        self.assertFalse(homebase.App("a", "A", "external", "", 0, 0).can_stop or computer.Container("a", "exited", "", "").can_stop or computer.Service("a.service", "", "dead").can_stop)

    def test_media(self):
        song = {"PlaybackStatus": "Playing", "CanGoNext": True, "Metadata": {"xesam:title": "Song", "xesam:artist": ["One", "Two"]}}
        found = media.playing("bus", "Player", song)
        self.assertEqual((found.title, found.artist, found.is_playing, found.can_next, found.can_previous), ("Song", "One, Two", True, True, False))
        self.assertIsNone(media.playing("bus", "Player", {"PlaybackStatus": "Stopped"}))
        self.assertEqual(media.volume("Volume: 0.45 [MUTED]\n"), (0.45, True))
        self.assertIsNone(media.volume(""))
        self.assertEqual(media.set_volume(3)[-1], "1.00")

    def test_receives(self):
        self.assertEqual(receive.page("https://example.com/a?b=c"), "https://example.com/a?b=c")
        for text in ("javascript:alert(1)", "file:///etc/passwd", "https://", "see https://example.com", "hello"):
            self.assertIsNone(receive.page(text), text)

    def test_knows_a_web_address(self):
        for text, link in {"example.com": "https://example.com", "a.example.com/x?y=1": "https://a.example.com/x?y=1", "http://mini:8090/": "http://mini:8090/"}.items():
            self.assertEqual(search.page(text), link)
        for text in ("12.5*3", "x.[", "hello", "see example.com", "file:///etc", "javascript:1", "1.5"):
            self.assertIsNone(search.page(text), text)

    def test_opens_at_login(self):
        with tempfile.TemporaryDirectory() as folder:
            old = os.environ.get("XDG_CONFIG_HOME")
            os.environ["XDG_CONFIG_HOME"] = folder
            try:
                self.assertFalse(startup.is_on())
                self.assertTrue(startup.turn(True) and startup.is_on())
                self.assertTrue(startup.turn(False) and not startup.is_on())
            finally:
                os.environ.pop("XDG_CONFIG_HOME")
                if old:
                    os.environ["XDG_CONFIG_HOME"] = old

    def test_eclipse(self):
        self.assertEqual(eclipse.read('[{"id": 5, "title": "News", "url": "https://a.b", "space": null}]'), [eclipse.Tab("5", "News", "https://a.b", "Favorites")])
        self.assertEqual(eclipse.read_spaces('[{"id": "a", "name": "School", "active": true}]'), [eclipse.Space("a", "School", True)])
        self.assertEqual([eclipse.read(text) for text in ("", "{}", "[1]")], [[], [], []])

    def test_remembers(self):
        with tempfile.TemporaryDirectory() as folder:
            mine = prefs.Prefs(folder)
            self.assertEqual(mine["theme"], "sunset")
            mine["theme"] = "ocean"
            mine.opened("Files")
            again = prefs.Prefs(folder)
            self.assertEqual((again["theme"], again.used), ("ocean", {"Files": 1}))
            with open(os.path.join(folder, "settings.json"), "w") as file:
                file.write('{"theme": 5, "ssh_names": {"a": 1, "b": "me"}}')
            self.assertEqual((prefs.Prefs(folder)["theme"], prefs.Prefs(folder)["ssh_names"]), ("sunset", {"b": "me"}))


if __name__ == "__main__":
    unittest.main()
