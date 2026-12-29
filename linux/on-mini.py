#!/usr/bin/env python3
"""Tests the Hop that's installed on another computer, over SSH: on-mini.py SSH-NAME VERSION
Or the one here, there, without installing it: on-mini.py SSH-NAME checkout

`make mini-test` runs it. It goes through Hop's window in a desktop nobody sees, with settings
of its own, and only looks at what's really there. It leaves nothing behind.
"""

import filecmp
import io
import os
import signal
import re
import subprocess
import sys
import tarfile
import textwrap
import time

HERE = os.path.dirname(os.path.abspath(__file__))
# Or what was sent, when that's what is tried.
INSTALLED = "/usr/share/hop"
# What the other computer starts with: puts what it's sent in a folder of its own, for as long as it runs.
START = """import subprocess, sys, tarfile, tempfile
with tempfile.TemporaryDirectory(prefix="hop-test.") as folder:
    tarfile.open(fileobj=sys.stdin.buffer, mode="r|gz").extractall(folder, filter="data")
    sys.exit(subprocess.call([sys.executable, "-B", folder + "/on-mini.py", "--here", sys.argv[1]], cwd=folder))
"""
failed = []


def say(worked, name, more=""):
    """`worked` is None for what's worth knowing but isn't a failure."""
    print(f"  {'–' if worked is None else '✓' if worked else '✗'} {name}{': ' + str(more) if more != '' else ''}", flush=True)
    if worked is False:
        failed.append(name)


def output(*command):
    try:
        ran = subprocess.run(command, capture_output=True, text=True, timeout=20)
        return ran.returncode, (ran.stdout + ran.stderr).strip()
    except (OSError, subprocess.TimeoutExpired) as problem:
        return -1, str(problem)


def look_at_installed(version):
    code, found = output("dpkg-query", "-W", "-f", "${Version} ${db:Status-Status}", "hop-launcher")
    say(code == 0 and found == f"{version} installed", "Installed", found)
    code, changed = output("dpkg", "-V", "hop-launcher")
    say(code == 0 and not changed, "Its files are as they were packaged", changed)
    theirs, ours = os.path.join(INSTALLED, "hop"), "from-mac/hop"
    names = {name for folder in (theirs, ours) if os.path.isdir(folder) for name in os.listdir(folder) if name.endswith(".py")} - {"version.py"}
    _, different, missing = filecmp.cmpfiles(theirs, ours, names, shallow=False)
    say(not different and not missing, "The same Hop as on the Mac", ", ".join(sorted(different + missing)) + " differ: run make mini" if different or missing else "")
    code, _ = output("pgrep", "-u", str(os.getuid()), "-f", "python3 .*(-m hop|/bin/hop)( |$)")
    say(True if code == 0 else None, "Hop is open" if code == 0 else "Hop isn’t open, so it sends no alerts and gets no files")


def look_at_real():
    """What Hop would show, by how many: only looks."""
    sys.path.insert(0, INSTALLED)
    from hop import eclipse, homebase, release, tailnet
    try:
        answered, newer = release.look() if release.VERSION else (None, None)
        say(None, "GitHub", "not asked, as this isn’t from a package") if answered is None else say(True if answered else None, "GitHub", "didn’t answer" if not answered else f"{newer.version} is out" if newer else "nothing newer")
        apps = homebase.look()
        say(True if apps is not None else None, "homebase", "didn’t answer" if apps is None else f"{sum(app.is_running for app in apps)} of {len(apps)} apps running")
        code, text = output("tailscale", "status", "--json")
        devices = tailnet.devices(text) if code == 0 else []
        say(True if devices else None, "Tailscale", f"{sum(device.is_online for device in devices)} of {len(devices)} devices on" if devices else "didn’t answer")
        found = eclipse.look()
        say(True if found else None, "Eclipse", "answers" if found else "didn’t answer, so it may not be open")
    except Exception as problem:
        say(False, "What Hop reads", f"{type(problem).__name__}: {problem}")


def for_a_mac(env):
    """What Hop on a Mac asks for over SSH, in this test's own folders."""
    home = os.path.abspath("home")
    os.makedirs(home)
    env = dict(env, HOME=home, XDG_DATA_HOME=os.path.join(home, "data"))
    sys.path.insert(0, INSTALLED)
    from hop import saved
    folder = os.path.join(env["XDG_DATA_HOME"], "hop")
    saved.put("commands", "Say", "echo said by $((40 + 2)); exit 3", folder=folder)
    run = [sys.executable, "-B", "-m", "hop", "run"] if INSTALLED != "/usr/share/hop" else ["/usr/bin/hop", "run"]
    ran = subprocess.run([*run, saved.load("commands", folder)[0].id], env=env, capture_output=True, text=True, timeout=30)
    say((ran.returncode, ran.stdout.strip()) == (3, "said by 42"), "Runs a saved command", "" if ran.returncode == 3 else (ran.stdout + ran.stderr)[-300:])
    with open("taking.py", encoding="utf-8") as file:
        taking = file.read()
    # Through a shell, as it is there.
    for size in (5, 5, 9):
        took = subprocess.run(["sh", "-c", f"exec python3 -c '{taking}' {'it’s $(a).txt'.encode().hex()} {size}"], env=env, input=b"hello", capture_output=True, timeout=30)
    there = sorted(os.listdir(os.path.join(home, "Downloads")))
    say(there == ["it’s $(a) 2.txt", "it’s $(a).txt"] and took.returncode != 0, "Takes a file from a Mac", "" if len(there) == 2 else there)


def environment():
    """Settings of its own, so yours aren't read or changed."""
    env = dict(os.environ, PYTHONPATH=INSTALLED, GTK_A11Y="none", GDK_DEBUG="no-portals")
    for name in ("DATA_HOME", "CONFIG_HOME", "CACHE_HOME", "STATE_HOME", "RUNTIME_DIR"):
        env["XDG_" + name] = os.path.abspath(os.path.join("data", name.lower()))
        os.makedirs(env["XDG_" + name], mode=0o700)
    return env


def go_through_window(env):
    """Run inside dbus-run-session, so it isn't told apart by a Hop that's already open."""
    with open("shell.txt", "w") as said:
        shell = subprocess.Popen(["gnome-shell", "--headless", "--no-x11", "--wayland-display=hop-test", "--virtual-monitor", "1200x900"], stdout=said, stderr=said)
    try:
        for _ in range(60):
            if os.path.exists(os.path.join(env["XDG_RUNTIME_DIR"], "hop-test")):
                break
            time.sleep(0.25)
        time.sleep(2)
        os.mkdir("pictures")
        # Apart from what the desktop around it says, which is a lot.
        with open("window.txt", "w") as said:
            return subprocess.run([sys.executable, "-B", "tests/window.py", "pictures"], env=dict(env, WAYLAND_DISPLAY="hop-test", GDK_BACKEND="wayland"), stdout=said, stderr=said, timeout=60).returncode
    finally:
        shell.terminate()
        try:
            shell.wait(10)
        except subprocess.TimeoutExpired:
            shell.kill()


def here(version):
    global INSTALLED
    if is_checkout := version == "checkout":
        INSTALLED = os.path.abspath("from-mac")
    env = environment()
    # The slow one goes on while the others run. A group of its own, to stop all of it.
    window = subprocess.Popen(["dbus-run-session", "--", sys.executable, "-B", "on-mini.py", "--window"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    if not is_checkout:
        print("Installed", flush=True)
        look_at_installed(version)
    print("What it reads", flush=True)
    look_at_real()
    print("For your Mac", flush=True)
    for_a_mac(env)
    print("Tests", flush=True)
    tests = subprocess.run([sys.executable, "-B", "-m", "unittest", "discover", "-s", "tests"], env=env, capture_output=True, text=True)
    lines = tests.stderr.strip().splitlines()
    say(tests.returncode == 0, "Unit tests", next((line for line in lines if line.startswith("Ran ")), ""))
    if tests.returncode:
        print(tests.stderr)
    try:
        window.wait(90)
    except subprocess.TimeoutExpired:
        os.killpg(window.pid, signal.SIGKILL)
        window.wait()
    say(window.returncode == 0, "Going through its window")
    if window.returncode:
        # Without the window's own words, the desktop never started.
        for name in ("window.txt", "shell.txt"):
            if os.path.exists(name) and (said := open(name).read().strip()):
                print(said[-3000:])
                break
    print("\n" + (f"Failed: {', '.join(failed)}" if failed else "It all works"))
    return bool(failed)


def there(name, version):
    sent = io.BytesIO()
    # The one place it's written.
    with open(os.path.join(HERE, "../Sources/HopCore/MiniPC.swift"), encoding="utf-8") as file:
        taking = textwrap.dedent(re.search(r'static let taking = """\n(.*?)\n    """', file.read(), re.S)[1]).encode()
    skip = lambda info: None if "__pycache__" in info.name else info
    with tarfile.open(fileobj=sent, mode="w:gz") as tar:
        tar.add(os.path.join(HERE, "on-mini.py"), "on-mini.py")
        info = tarfile.TarInfo("taking.py")
        info.size = len(taking)
        tar.addfile(info, io.BytesIO(taking))
        tar.add(os.path.join(HERE, "tests"), "tests", filter=skip)
        tar.add(os.path.join(HERE, "hop"), "from-mac/hop", filter=skip)
    return subprocess.run(["ssh", name, f"python3 -c '{START}' {version}"], input=sent.getvalue()).returncode


if __name__ == "__main__":
    if sys.argv[1:] == ["--window"]:
        sys.exit(go_through_window(dict(os.environ)))
    if len(sys.argv) != 3:
        sys.exit("on-mini.py SSH-NAME VERSION")
    sys.exit(here(sys.argv[2]) if sys.argv[1] == "--here" else there(*sys.argv[1:]))
