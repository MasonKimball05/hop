#!/bin/sh
# On Ubuntu, with the .deb installed: tests Hop, then goes through its window on a display
# that isn't there. check.sh FOLDER-FOR-PICTURES
set -e
cd "$(dirname "$0")"
mkdir -p "$1"
python3 -B -m unittest discover -s tests
desktop-file-validate com.masonkimball.Hop.desktop
# From what was installed, not from here.
export PYTHONPATH=/usr/share/hop GSK_RENDERER=cairo GDK_BACKEND=x11 NO_AT_BRIDGE=1 GTK_A11Y=none GDK_DEBUG=no-portals
cp tests/window.py "$1/window.py"
G_DEBUG= dbus-run-session -- xvfb-run -a -s "-screen 0 1000x800x24" python3 -B "$1/window.py" "$1" 2>"$1/errors.txt" || { cat "$1/errors.txt"; exit 1; }
rm "$1/window.py"
cat "$1/errors.txt"
# What GTK grumbles about is a mistake in the window, even if it still shows.
if grep -E "Traceback|TypeError|^\\((python3|hop|Hop|window\\.py):[0-9]+\\): .*(CRITICAL|WARNING)" "$1/errors.txt"; then exit 1; fi
