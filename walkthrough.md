# A walk through Hop

Hop is a keyboard launcher for the Mac, with an island around the camera notch that keeps
what you're doing in view. Press **⌥ Space**, type a few letters and press **Return**.
Whatever is running, like a focus session, a song, a download or a Claude Code session,
sits beside the camera until you need it.

The pictures below use made-up songs, sessions and pull requests, in the Sunset theme.

## About Hop

Hop started as a fast way to open apps and grew into the place everything else on the
Mac gets started. Here's what it's built around:

- **One shortcut for everything.** Apps, files, commands, math, unit conversions, your
  clipboard history and snippets are all one search away.
- **Claude where you're working.** Ask Claude about what's on your screen, explain
  selected text, or watch your Claude Code sessions from the island. Hop uses your
  Claude Code sign-in, so there's no API key to set up.
- **Your other apps, together.** Hop works on its own. When Daybook, Eclipse, Media
  Player, Sweep, homebase, Wort or Job Tracker are on the Mac, their commands appear in
  Hop. When they aren't, nothing of them shows.
- **Private by default.** Hop's log records what it did and what failed, never your
  questions, clipboard or pages. Hop reads only the small status files that Claude Code
  and GitHub's `gh` already keep, never your conversations or sign-ins.
- **Built for macOS 26.** It uses Liquid Glass, follows your theme's colors, and updates
  itself from signed GitHub releases.

## The launcher

Press **⌥ Space** anywhere. Results rank by what you use most, and **⌘K** opens the
actions for any row.

![The launcher searching for "focus", with Focus for 25 minutes, Focus Time and Focus Timer](docs/walkthrough/launcher-focus.jpg)

Type math or a conversion and the answer is the first row. **Return** copies it.

![The launcher answering 1920 / 16 * 9 with 1080](docs/walkthrough/launcher-math.jpg)

Commands sit next to your apps, so "conv" finds Convert File as quickly as an app.

![The launcher searching for "conv", with Convert File first](docs/walkthrough/launcher-convert.jpg)

## The island

On a Mac with a camera notch, Hop's island grows out of it.

### Beside the camera

What's running sits beside the camera in your theme's color. Here, a focus session has
18 minutes left.

![A focus timer beside the camera notch](docs/walkthrough/island-beside.jpg)

### Messages

When something finishes, a message drops out of the notch. It has buttons when there's
something to do next.

![A message saying focus is done, with 5 min Break and 10 More Minutes buttons](docs/walkthrough/island-message.jpg)

### Open it

Click the island or scroll down on it to open it. You get search, a card for everything
that's running, and your favorite tools.

![The open island with search, a focus session, a song and a download](docs/walkthrough/island-home.jpg)

**All Tools** groups the rest. Right-click any tool to give it a keyboard shortcut.

![All Tools: Timer, Music, Files, System, Ask Claude, Claude Code, GitHub, Dictate, Screen Tools, Clipboard, Snippets, Controls](docs/walkthrough/island-tools.jpg)

### Music

Music shows what's playing in Music, Spotify, Media Player or Eclipse's tabs, with its
cover, the buttons, shuffle and repeat. **Playlists** starts one of yours, in order or
shuffled.

![The Music page with the cover, a progress bar, and play, skip, shuffle and repeat](docs/walkthrough/island-music.jpg)

### Claude Code

Claude Code shows every session on the Mac, grouped by whether it needs you, is working
or has finished. Click one to go straight to it.

![Claude Code sessions grouped into Needs you, Working and Finished](docs/walkthrough/island-claude.jpg)

### GitHub

With `gh` signed in, the GitHub page shows your pull requests grouped by what they need,
plus the reviews you've been asked for. While checks run, it says so beside the camera,
and a message tells you when they pass or fail. Click a row to see each
of its checks, or dismiss it until something changes. Right-click a row to re-run
its failed checks or mark it as read. Those are the only things Hop changes on GitHub: it
can't merge or comment.

![GitHub pull requests grouped into Needs you, Checks running and Ready to merge](docs/walkthrough/island-github.jpg)

### Download a video

Copy a link and paste it on the Download page. Pick the format, quality and subtitles,
choose the folder, and decide what happens when it's done: just save it, play it in
Media Player, or send it to your library. It uses your own copy of
[yt-dlp](https://github.com/yt-dlp/yt-dlp).

![The Download page with Save As, Quality, Subtitles, Folder and When Done](docs/walkthrough/island-download.jpg)

### System

System shows how busy the processor and memory are, along with the battery, free space
and network. Each box opens a page with more detail.

![System with Processor, Memory, Battery, Free Space and Network](docs/walkthrough/island-system.jpg)

## More that Hop does

- **Find files** by name with `f syllabus`.
- **Convert** videos, sound and pictures with `convert holiday`.
- **Dictate anywhere** and the words are typed where you're working.
- **Focus sessions**, with breaks, are logged to Daybook.
- **Move Window** puts a window into a half, quarter or third of the screen.
- **Search Menus** finds anything in the menus of the app you were using.
- **Keep Awake** stops the Mac from sleeping for a set time, or until your work is done.
- **Extensions** let you add your own commands as scripts, in any language.

The [README](README.md) covers all of it in detail.

## Get Hop

Download the latest version from
[Releases](https://github.com/MasonKimball05/hop/releases), open it, and drag Hop to
Applications. The first time it opens, **Welcome to Hop** walks you through setup. Hop
needs macOS 26.

To build it yourself instead, run `make install`. [Build and
install](README.md#build-and-install) in the README has the details.
