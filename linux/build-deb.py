#!/usr/bin/env python3
"""Packs Hop for Ubuntu as a .deb: build-deb.py VERSION ICON.png WHERE

A .deb is an `ar` archive of two tar files, so this needs nothing from Debian and gives the
same file on a Mac as on Ubuntu. It's only Python, so one package fits every processor.
"""

import gzip
import hashlib
import io
import os
import re
import sys
import tarfile

HERE = os.path.dirname(os.path.abspath(__file__))
# Not from the folder it's started in (-P): a random.py there isn't Python's. Nothing is left in
# the environment either, as the apps Hop opens get it too.
START = """#!/usr/bin/python3 -PB
import sys

sys.path.insert(0, "/usr/share/hop")
from hop.app import main  # noqa: E402

sys.exit(main())
"""


def read(*path):
    with open(os.path.join(HERE, *path), "rb") as file:
        return file.read()


def pack(files):
    """`files` as {path: (contents, mode)}, with the folders they're in, owned by root."""
    out, folders = io.BytesIO(), set()
    with tarfile.open(fileobj=out, mode="w", format=tarfile.GNU_FORMAT) as tar:
        def add(name, mode, contents=None):
            info = tarfile.TarInfo(name)
            info.mode, info.uname, info.gname = mode, "root", "root"
            if contents is None:
                info.type = tarfile.DIRTYPE
                return tar.addfile(info)
            info.size = len(contents)
            tar.addfile(info, io.BytesIO(contents))
        add("./", 0o755)
        for path, (contents, mode) in sorted(files.items()):
            parts = path.split("/")[:-1]
            for i in range(1, len(parts) + 1):
                folder = "/".join(parts[:i])
                if folder not in folders:
                    folders.add(folder)
                    add(f"./{folder}/", 0o755)
            add("./" + path, mode, contents)
    return gzip.compress(out.getvalue(), mtime=0)


def main(version, icon, where):
    if not re.fullmatch(r"\d+(\.\d+)*(~[a-z0-9.]+)?", version):
        sys.exit(f"{version} isn't a version")
    with open(icon, "rb") as file:
        picture = file.read()
    if picture[:8] != b"\x89PNG\r\n\x1a\n":
        sys.exit("The icon has to be a PNG")
    files = {
        "usr/bin/hop": (START.encode(), 0o755),
        "usr/share/applications/com.masonkimball.Hop.desktop": (read("com.masonkimball.Hop.desktop"), 0o644),
        "usr/share/icons/hicolor/256x256/apps/com.masonkimball.Hop.png": (picture, 0o644),
        "usr/share/doc/hop-launcher/copyright": (read("..", "LICENSE"), 0o644),
    }
    for name in sorted(os.listdir(os.path.join(HERE, "hop"))):
        if name.endswith(".py"):
            files["usr/share/hop/hop/" + name] = (read("hop", name), 0o644)
    files["usr/share/hop/hop/version.py"] = (f'VERSION = "{version}"\n'.encode(), 0o644)
    control = f"""Package: hop-launcher
Version: {version}
Architecture: all
Maintainer: MasonKimball05 <MasonKimball05@users.noreply.github.com>
Installed-Size: {sum(len(c) for c, _ in files.values()) // 1024 + 1}
Depends: python3 (>= 3.12), python3-gi, gir1.2-gtk-4.0 (>= 4.14), gir1.2-adw-1 (>= 1.5)
Section: utils
Priority: optional
Homepage: https://github.com/MasonKimball05/hop
Description: Launcher for apps, sums and what's running
 Hop finds apps by a few letters, works out sums, and shows this computer's
 processes, services and Docker containers, to quit, start or stop them.
"""
    sums = "".join(f"{hashlib.md5(contents).hexdigest()}  {path}\n" for path, (contents, _) in sorted(files.items()))
    members = [("debian-binary", b"2.0\n"), ("control.tar.gz", pack({"control": (control.encode(), 0o644), "md5sums": (sums.encode(), 0o644)})), ("data.tar.gz", pack(files))]
    path = os.path.join(where, f"hop-launcher_{version}_all.deb")
    with open(path, "wb") as out:
        out.write(b"!<arch>\n")
        for name, contents in members:
            out.write(f"{name:<16}{0:<12}{0:<6}{0:<6}{'100644':<8}{len(contents):<10}`\n".encode())
            out.write(contents + (b"\n" if len(contents) % 2 else b""))
    print(path)


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
