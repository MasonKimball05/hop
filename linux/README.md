# Hop for Ubuntu

A Hop for Ubuntu's own desktop, 24.04 or later. It's a separate app, written for GTK;
the Mac's island, Ask Claude and the rest aren't in it.

- **First page:** how busy, full and warm the computer is, your other devices, what's playing,
  every tool, and the apps you use most.
- **Open apps** by a few of their letters: "vsc" finds Visual Studio Code. The ones you use
  most come first.
- **Work out sums:** `12*1.08`, `(3+4)^2`, `sqrt(2)`. Return copies the answer. Units too: `5 km in miles`, `72 f to c`.
- **Files:** type three letters or more of a name in your home folder. Hidden folders are left out, and the
  list is only kept in memory.
- **Devices:** your own computers and phones on Tailscale. Send files (or drop them on the window) and what
  you copied, open an SSH session or its screen, and check the connection.
- **homebase:** the apps it runs here; open, start, stop or restart one.
- **Eclipse:** its open tabs and Spaces, to search, go to and close, and opening links in it. Only while
  Eclipse is open and shares them, which its own Settings can turn off.
- **Alerts:** a notification when a service or homebase app fails, the disk is almost full, it runs hot, or
  it needs a restart. Once each, also with the window closed. One you stopped yourself isn't news.
- **Updates:** how many are waiting, and how many of them are for security. Ubuntu's own updater installs them.
- **Controls** and **Timer:** volume, Dark Mode, Night Light, Do Not Disturb, Keep Awake, power, and a
  focus timer that tells you when it's over.
- **Processes:** what's running, busiest first. Quit or force quit your own.
- **Services** and **Containers:** what's running and what failed; start, stop or restart one.
  Ubuntu asks for your password itself when a service needs it, and Hop never sees it.
- **Themes:** the same six as on the Mac, in Settings.

## Install

Download `hop-launcher_…_all.deb` from the [latest release](https://github.com/MasonKimball05/hop/releases/latest), then:

    sudo apt install ./hop-launcher_*_all.deb

It fits any processor. Open **Hop** from your apps, then press **Turn On** at the
top, or use Hop's Settings, for Ctrl+Alt+Space to open it from anywhere. GNOME keeps that one, so the keys can be changed in Settings ▸ Keyboard ▸
Custom Shortcuts. Turn it off in Hop before you remove Hop:

    sudo apt remove hop-launcher

Hop asks GitHub once a day whether there's a newer one, and tells you. **Get It** downloads it and
opens a terminal, where `apt` asks for your password. Settings can turn the asking off. A Hop that's
already running changes to the new one the next time you open it. Containers need your account to
be allowed to use Docker.

## Sending files with Tailscale

Tailscale lets only an administrator send and get files until you say your account may too. Run
this once; Hop also offers it when it's needed:

    sudo tailscale set --operator=$USER

Files sent to this computer then go into Downloads as they come, while Hop is running. With **Receive
Files by Themselves** off in Settings they wait in Tailscale until you choose **Devices ▸ Get Files Sent
Here**. Turn on **Open at Login** to have this, and the alerts, without opening Hop first.

## From your Mac

Hop on the Mac can show how this computer is doing, without Hop being installed here.

1. On the mini PC: `sudo apt install openssh-server`
2. On the Mac, if you don't have a key yet: `ssh-keygen -t ed25519`
3. On the Mac: `ssh-copy-id name@minipc.local`, with your name on the mini PC and its own name
   (`hostname` says it). It shows the computer's fingerprint the first time, and asks for your
   password there once. `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on the mini PC shows
   the fingerprint to compare it with.
4. In Hop: Settings ▸ Island ▸ Mini PC, the same `name@minipc.local`. It's in the island under
   All Tools ▸ System.

With Hop open here too, **Send Clipboard** on that page brings over what you copied: a link opens,
and anything else waits in a notification to be copied. Anything that can sign in over SSH can do
the same: `echo hello | ssh mini hop receive`.

## Working on it

    cd linux && python3 -m unittest discover -s tests    # on any computer
    make deb                                             # on the Mac
    linux/check.sh pictures                              # on Ubuntu, once it's installed

`check.sh` goes through the real window on a display that isn't there, and takes pictures. CI
does the same for every pull request.
