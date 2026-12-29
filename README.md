# Hop

[![CI](https://github.com/MasonKimball05/hop/actions/workflows/ci.yml/badge.svg)](https://github.com/MasonKimball05/hop/actions/workflows/ci.yml)

A small keyboard launcher for macOS, in the spirit of Raycast and Spotlight.
Press **⌥ Space**, type, press **Return**.

**[See it in pictures: a walk through Hop](walkthrough.md)**

Hop works on its own. It also works with a few other apps and servers (Daybook, Eclipse,
a shelf library, Job Tracker, homebase, Wort, Sweep, Umbra), and each one's commands appear only when it's on
the Mac: Settings ▸ Integrations lists the ones Hop found, each with an off switch.

The first time it runs, **Welcome to Hop** goes through five steps: what Ask Claude needs
(Claude Code installed and signed in, Screen Recording, Accessibility), optional extras
(the microphone, notifications, folders, the integrations found, automatic updates), your
shortcut and theme, the island and how it works (on a Mac with a camera notch), and a few things to try. It's in the menu bar and the launcher to
open again. To see every setup and update window in every state, use **Setup Screens** in
Hop Dev's menu (`make dev`): they show made-up values and change nothing.

Hop **updates itself** from this repo's GitHub releases: it checks once a day and asks
before installing a new version (Install and Relaunch, Later, Skip This Version), or,
with Settings ▸ Updates ▸ Install updates automatically, installs it and relaunches
once none of its windows are open. It installs only an app signed by the same
Developer ID team as the running one; a copy without a Developer ID, or one that can't
write to its folder, is sent to the release page instead. Check for Updates is in the
menu bar and the launcher.

**Settings ▸ General ▸ Backup** exports your settings, shortcuts, quicklinks, snippets, Ask Claude commands and
extensions to one `.hopsettings` file for a new Mac (not clipboard history or Claude
conversations). Importing one says what it replaces and which servers it points Hop
at, keeps the old files in Application Support, and brings extensions in turned off.

**Something wrong?** Report a Problem (menu bar, or Settings ▸ General) opens a GitHub issue
with Hop's and your Mac's versions filled in, and shows Hop's log
(`~/Library/Logs/Hop/Hop.log`) to attach if you want to. The log records what Hop did
and what failed, never your questions, clipboard, selections or pages. If Hop quit
unexpectedly, it offers to report that the next time it opens.

- **Find files** (`f syllabus`): by name, anywhere in your home folder, from Spotlight's
  index. Recently used files first; dependency folders (node_modules, vendor, .git…) left out.
- **Download a video** (`download <link>`, or paste the link): pick a quality or just the
  sound, and Hop saves it to Downloads (or the folder in Settings ▸ Launcher) with the
  launcher closed. A playlist downloads whole, two at a time, or pick one from it. Under
  Options are MKV, Opus, FLAC and WAV, subtitles (those uploaded, what the site wrote down
  from the sound, and its translations) as .srt files, inside the video or both, and what to
  do when it's done: play it in Media Player, or send a copy to the Homebase library, for
  those who have them. The island's Download page has the same choices. It runs
  your own copy of [yt-dlp](https://github.com/yt-dlp/yt-dlp), so the command shows up once
  that's installed: `brew install yt-dlp ffmpeg`. If links stop working, `brew upgrade yt-dlp`
  is usually the fix.
- **Convert a file** (`convert holiday`, or ⌘K ▸ Convert… on any file): videos to MP4, a
  smaller MP4, GIF or just the sound; sound to M4A, MP3 or WAV; pictures to JPEG, PNG, HEIC or
  a smaller JPEG. The new file goes next to the original, which is never changed, and it
  carries on with the launcher closed. Pictures are converted by macOS, without where they
  were taken; video and sound use your own ffmpeg (`brew install ffmpeg`).
- **Search Menus** (`menu export`): find and choose anything in the menus of the app you
  were using. Needs Accessibility, like Paste into App.
- **Keep Awake** (`awake 2h`): stops the Mac and its screen going to sleep for a while, or
  until downloads, conversions or a focus session finish. Closing a MacBook's lid still puts
  it to sleep.
- **Clean Link** takes the tracking (`utm_…`, `fbclid`, `si`…) out of a link you copied, and
  **Pick Color** copies any color on screen as HEX, RGB, HSL or SwiftUI.
- **Pin**: right-click (or ⌘K) ▸ Pin on an app, command, window layout, quicklink, snippet
  or extension command puts it at the top of the launcher and of Hop's menu bar menu. Hold
  ⌥ in the menu to unpin.
- **Hide commands** you don't use: right-click (or ⌘K) ▸ Hide from Commands moves one out of
  the list the launcher opens with, to Hidden Commands at the bottom. Typing its name still
  finds it, and ⌘K ▸ Show in Commands puts it back.
- **Suggestions**: an empty launcher starts with what you're likely to want, learned from
  which apps you use at what time of day and together. With VS Code in front, that's GitHub
  Desktop, your other editors, Ask Claude and Watch for Coding Errors at first; those guesses
  give way to what you really use. **Related apps** (Settings ▸ Launcher) are groups you set
  yourself: while one is open, the others come first. It's all worked out on this Mac from
  counts (`habits.json` in `~/Library/Application Support/Hop`) that fade over a month or so
  and are never sent to Claude or put in a backup; Settings turns it off or forgets it all.
  [How it works](docs/suggestions.md).
- **Your own ways in**: ⌘K on one of those also gives it an **alias** to type ("ff" for
  Firefox), a **quick key** (⌥ and a letter while the launcher is open, so ⌥Space then C
  without letting go of ⌥) or a **shortcut** that works from any app. Settings ▸ Launcher
  lists them all, and puts the pins in order.
- **⌘1–⌘9** run the first nine results (hold ⌘ to see which is which); **Tab** fills in
  the selected one. Closed the launcher by accident? Opening it within 30 seconds picks up
  where you were.
- **⌘C** copies the selected result's answer, path, link or text; **⌘↩** does its second
  action (Show in Finder, Copy); **↑** in an empty field brings back your last search;
  **⌘Z** right after ⌘⌫ puts a clip or snippet back. **⌘/** lists every key. Drag a file
  or app out of the list into Finder, Mail or a chat. Typos are forgiven ("sfaari").
- **Open on** (Settings ▸ Launcher): the display you're working on, or the one with the
  pointer.
- **Right-click any result, or ⌘K,** for everything else it can do: Show in Finder, Copy Path, Copy
  File, Quit or Force Quit an app, open a repo in its IDE, terminal or GitHub, and **ask
  Claude about a file**. On clipboard entries and snippets, ⌘K has Claude **fix the
  grammar, shorten, summarize, translate or explain** the text; the result opens in Ask
  Claude, ready for Paste into App.
- **The island** (on a Mac with a camera notch; Settings ▸ Island): what's going on sits beside
  the camera in your theme's color, messages drop out of it, and a click or a scroll down opens
  it for search, cards for what's running, and tools. Right-click a tool to give it a shortcut.
  It hides while an app is full screen, and what's beside the camera takes
  only the side of the menu bar that's free. (Seeing other apps' icons needs Accessibility;
  without it, only a symbol shows, on the left. Settings can turn this off.) The arrow
  beside its gear, or swiping up or right on it, tucks it into the notch until you swipe left,
  open it or start something in Hop. Where an app's menus leave it too little room, swiping left
  pulls it out over them until you swipe right or switch apps. With a page open, swiping up or
  right closes the page.
  - **Music**: what's playing in Music, Spotify and (with a version that offers it) Eclipse's
    tabs, with its cover and buttons. macOS asks once for each app, when you first press one.
    Shuffle and repeat are there too, and a star for your favorites in Music.
    Videos in Eclipse and Media Player get buttons to go 10 seconds back or forward (Settings ▸
    Shortcuts can give those keys), and YouTube in an Eclipse that offers them gets Like, captions,
    speed, chapters and (for a tab you're not on) the mini player. The … menu downloads the video in an Eclipse tab, copies its
    link (YouTube's at the time you're at), and has Pause Later: when it ends, or in 15 to 60 minutes.
    **Playlists** there starts a playlist, in order or shuffled, or a recent song, from the music
    app chosen in Settings. Spotify doesn't share either, so add its playlists there by link;
    its recent songs are the ones Hop has seen it play.
    [Media Player](https://github.com/MasonKimball05/Custom-Mac-Media-Player) shows there too, with a
    version that offers it: what it's playing, and under Playlists what you were watching and
    the playlists saved in it. Hop asks it only while it's open, and gets names, never file paths.
  - **Files**: drag a file anywhere and the island opens to keep it, convert it or ask Claude
    about it. Hop remembers where kept files are; it doesn't move or copy them.
  - **Claude Code**: which sessions need you, are working or have finished, from the small status
    files in `~/.claude/sessions`. Click one to open it, or right-click it for
    its folder in Finder or a terminal. Hop doesn't read the conversations.
  - **GitHub** (with [`gh`](https://cli.github.com) installed and signed in): your pull requests by
    what they need, reviews asked of you, and the latest runs of the repos you pushed to last.
    Right-click one for its link, or its folder if it's on this Mac. While your
    checks run it says so beside the camera, and a message tells you when they pass or fail, a
    release is out, or someone wants your review. Hop asks GitHub through `gh` every two minutes,
    every 20 seconds while something runs, and never sees your sign-in. Click a row for a page
    with each of its checks and the step that failed; point at it for a cross that dismisses it
    until something changes (only in Hop). Right-click a row to re-run
    its failed checks (GitHub Actions only) or mark GitHub's notifications about it as read;
    those are the only two things Hop changes there, and it can't merge or comment. Settings ▸ Island turns it off.
    **Tell Claude Code how checks and releases went** (off at first) also sends the news to the Claude
    Code session in that repo, on that branch if there's one, once it's at rest. Each kind has a limit:
    past that much of your Claude plan, 5-hour or weekly, it waits for room or is skipped. If Hop can't
    tell how much is used, it holds everything. The message has the kind, the repo and a link, never a title, and says it's no permission
    to push or publish. Turning it on adds a hook to `~/.claude/settings.json` (and may reorder that
    file); turning it off takes it out. How much is used comes from Claude Code's own `/usage`.
  - **Notifications** (the bell at the top of the open island): the last two days of them, newest first. Other apps' are noticed as
    their banners come up (with Accessibility; ones that arrive silently, as in a Focus, aren't
    seen), and Hop's own are kept as it sends them: Claude Code sessions that finish or need you,
    Ask Claude's answers, GitHub, downloads, focus sessions and low battery. Click one to go to
    it; point at one for a cross that removes it and a menu (or right-click) to copy it, clear
    all from its sender, open that app's notification settings, or stop keeping any from it.
    GitHub's can copy the link, re-run failed checks, be marked as read on GitHub or open the
    repo's folder, and Claude Code's the session's folder,
    and each can leave out just one kind, such as passed checks or finished sessions. News of the
    same pull request or session replaces the last, and "needs you" goes once you've answered.
    None of this changes macOS's own Notification Center. What they say
    is kept only in memory, never written down or logged; Settings ▸ Island lists what you've
    left out, and turns it all off.
  - **Network**: how fast things are moving and which apps are doing it, this Mac's address,
    and a speed test (macOS's own, against Apple's servers, only when you press it).
  - **Battery**: how long is left, how much power the Mac is using and for what, and its health.
    A message drops out of the notch at 20% and 10% (Settings can turn it off).
  - **Mini PC**, in System once Settings ▸ Island has its address (`name@minipc.local`, or a name
    from `~/.ssh/config`): how busy and warm a Linux computer on your network is, its memory and
    free space, and its processes, services and Docker containers. Hop runs one read-only script
    there over SSH every few seconds while the page is open, and every five minutes to say when
    something's wrong (Settings can turn that off). You can start, stop or restart your own services,
    containers and [homebase](https://github.com/MasonKimball05/homebase)'s apps there, read those apps'
    logs and when they were last backed up, and run commands you saved in Hop there. Send it your
    clipboard, or files: drop them on the island and choose **To Mini PC**, and they land in its
    Downloads, never over another file. **Shared Clipboard** (Settings ▸ Island, off at first)
    keeps one SSH connection open so text copied on either can be pasted on the other, except what a
    password manager marks as private. Hop says when it goes offline, and when it's back. Hop asks before it stops or restarts anything. It uses your SSH key, never a
    password, and only goes to a computer you've connected to before: run `ssh name@minipc.local`
    once first. [Setting one up](linux/README.md#from-your-mac) has the steps.
  - **Displays**, in Controls: sliders for the built-in display, the keyboard light, and each
    external monitor that takes its brightness over the cable (DDC/CI, on in most monitors' own
    menus), with its volume when it offers that, and contrast on a right-click. **All Displays** moves
    them together. Night Shift, True Tone and Dark Mode switch there too, and levels can be saved as
    Day, Evening, Night or Focus, with shortcuts, or for focus sessions (right-click one). The
    sliders keep up with the keys, and the brightness keys can change the monitor the pointer is on
    (Settings ▸ Island, off at first; needs Accessibility). The button beside a slider has the
    display's resolution and refresh rate, which go back after 15 seconds unless you keep them.
    macOS has no public way to do this, so an update to it
    could take a slider away until Hop catches up.
  - **Timer, System, Disks and Keep Awake** have pages of their own.
  - **Screen Tools** (copy text, ask about an area, explain text, search menus, pick a color, and
    Move Window, which puts the window you're using in a half, quarter or third of the screen) and
    **Controls** (Displays, Keep Awake, Dark Mode, Mute Mic, Screen Off, Lock) keep the rest together.
    Settings ▸ Island chooses what's in each.
- **Launch apps** with fuzzy search: "vsc" finds Visual Studio Code. Apps you open
  often rise to the top.
- **Ask Claude about your screen** (**⌥⇧ Space**, or `ask how do I export this` in the
  launcher): a small floating window that stays on top while you work. Each question
  goes with a screenshot of the display under the mouse (minus Hop's own windows), and
  follow-ups keep the conversation. It runs through the `claude` CLI, signed in with my
  Claude account, so there's no API key. Advice only: it has no tools, so it can't click,
  run commands or touch files.
- **Eclipse** (when it's installed):
  - **Switch to any tab:** type part of a tab's title, address or Space and matching
    tabs appear with their site icons; Return brings that exact tab up in its Space
    (starting Eclipse if it isn't running). `tab …` lists them all; ⌘K has Copy Link
    and Close Tab.
  - **Spaces:** `space school` switches Eclipse to that Space.
  - **History:** `h swift docs` searches the pages you've visited and opens them in Eclipse.
  - **Pages you've read:** `page diffie hellman` finds pages by what was on them, from
    Eclipse's own index, with the matching text shown.
  - **Ask about the page you're on:** **Ask About Eclipse Page** attaches the whole page's
    text (from Eclipse's index, not a screenshot) to Ask Claude; **Quiz Me** has *On the
    Page in Eclipse*; and **Due Dates to Daybook** with Eclipse in front reads every date on
    the page, including the parts you'd have to scroll to.
  - **Archived tabs and notes:** `archive canvas` brings back a tab Eclipse tidied away, in
    its old Space; `note essay` finds your Eclipse notes by their text.
  - **Focus sessions follow your Spaces:** `focus school` (or one Space set in Settings ▸
    Eclipse) switches Eclipse to that Space, and back when the session ends. A group of apps
    for focus sessions can be named for a Space, and a session started in Eclipse (⌘T ▸
    *Start Focus Session…*) brings up its apps in Hop too. With an Eclipse that takes Hop's
    focus commands, a session started in Hop also has Eclipse keep distracting sites away, and
    ending it in Eclipse ends it in Hop. One you start in Eclipse yourself is left alone.
  - **News in the menu bar:** when a page Eclipse watches changes, or a Live Folder gets new
    items, the hare turns blue and the menu lists them; click one to open it.

  Hop reads Eclipse's `session.json` and `pages.db` (a copy of it) and never writes
  them; passwords, passkeys and addresses aren't touched. Switching and closing tabs
  uses Eclipse's AppleScript commands, so macOS asks once to let Hop control Eclipse.
- **hop:// links**, so other apps can drive Hop: `hop://ask?page=<url>&title=…&q=…`
  (attaches a page to Ask Claude and fills in the question; nothing goes to Claude until you
  press Return), `hop://deadlines?page=<url>`, `hop://focus?minutes=45&label=calc`,
  `hop://open?q=…` and `hop://brief`. Eclipse's ⌘T uses them for *Ask Claude in Hop About This
  Page*, *Due Dates to Daybook with Hop* and *Start a Focus Session in Hop*.
- **Focus timer** (`focus 45m calc`, `study 1h30m chem lab`, or just `focus calc` for 25
  minutes): counts down next to the hare in the menu bar and, when it ends, chimes and
  logs the time to Daybook's time log. End it early from the menu bar or the launcher
  (logged), or cancel it (not logged). A session carries on if Hop restarts.
  - **What you need while focusing** leads the launcher and Hop's menu: choose apps and
    commands in Settings ▸ Launcher ▸ Focus sessions, for every session or ones with a name
    (`calc` is for `focus calc` and `focus calc homework`). During a session, ⌘K ▸ *Pin for
    Calc Sessions* adds a result. Suggestions learn what you use in sessions as well.
    Tick *Open these apps when the session starts* and a group's apps open by themselves,
    behind what you're using.
  - **Breaks**: when a session runs out, Hop offers a 5-minute break, 10 more minutes, or
    the same again, and when the break's over, to go back to it. `break` or `break 10`
    starts one any time. Breaks aren't logged.
  - **Focus Time** (in the launcher) adds up what you've focused on today, this week and
    last week. It counts sessions of 5 minutes or more that Hop timed, with or without
    Daybook, and keeps them for a year in a file on this Mac. ⌘⌫ removes one.
- **Today's brief** (in the launcher or the menu bar): this morning's Daybook brief in
  a floating window, read from the `brief.md` the morning brief task writes.
- **Past conversations** (the clock in Ask Claude, ⌘Y): every conversation is kept when
  a new one starts, searchable, and reopens with Claude still remembering it.
- **Quiz Me**: Claude quizzes you one question at a time on your study notes, a file,
  or the conversation so far, keeps score, and ends with the topics to review.
- **Ask out loud**: hold **⌃⌥ Space**, talk, and let go to send. Speech is turned into
  text on the Mac.
- **Dictate** (**⌃⌥ D**): hold it, talk, and let go, and the words are typed where you're
  typing, in any app; or tap it, and tap again when you're done. Escape gives up. Speech is
  turned into text on the Mac, and your clipboard is left as it was.
- **Paste an answer** where you're typing: **Paste into App** under any answer, or
  **⌃⌥ V** for the latest one. Pasted as plain text, without Markdown symbols.
- **Explain Selection** (**⌃⌥ E**): select text in any app (a paragraph, an error, a
  line of code) and Claude explains it in the Ask Claude window. No screenshot, so it's quick.
- **Copy Text from Screen** (**⌃⌥ C**): drag a box over anything (a PDF, a slide in a
  video, an image) and its text goes to the clipboard, or what a QR code on its own says. Read on the Mac by
  Vision; nothing is sent anywhere.
- **Ask About Area** (**⌃⌥ A**): drag a box over part of the screen (an equation, a
  diagram, one question on a busy page) and it's attached to your next Ask Claude question.
- **Error helper** (menu bar ▸ **Watch for Coding Errors**, off by default): while a
  terminal or IDE is in front, Hop reads its window on the Mac every few seconds. When
  error output appears (`error:`, a traceback, `npm ERR!`, `command not found`…) the
  hare turns orange, and **Explain Error** in its menu has Claude explain it and the
  likely fix. Only developer apps are ever looked at.
- **Calculate and convert**: `(12+8)*1.08`, `sqrt(2)`, `5 km in mi`, `72 f to c`, `1.5 gb in mb`.
- **Dates and times**: `3pm cst in berlin`, `time in tokyo`, `days until may 15 2027`,
  `30 days from now`, `unix`, or paste a Unix timestamp.
- **Translate** on-device with Apple's Translation framework: `de good morning`, `en guten Morgen`.
- **Clipboard history**: search recent copies and paste one. Kept in memory only, and
  anything a password manager marks as secret is never recorded. ⌘K ▸ Pin Clip keeps one
  at the top until Hop quits (still never written to disk). **Paste as Plain Text** pastes
  what you copied without its fonts, colours and links.
- **Snippets**: saved text with `{date}`, `{time}` and `{clipboard}` placeholders. In
  Snippets, type a name and press Return to save what's on the clipboard.
- **Repos** (`repo hop`): the git projects in your projects folder (found by itself, or
  set in Settings) with branch and uncommitted/unpushed counts. Open one in the IDE that fits it (Xcode for Swift,
  GoLand for Go, PyCharm for Python, IntelliJ for Java, VS Code otherwise), your terminal (WezTerm, Umbra or Terminal, chosen in Settings),
  GitHub Desktop, Finder or GitHub. Its actions also show the current branch's pull
  request with its checks, and the latest CI run, through `gh` when it's signed in.
- **Ports** (`port 3000`): what's listening, and quit it.
- **Quicklinks and web search**: `g`, `yt`, `gh`, `w`, `so`, `go`, `pypi`, `mdn`
  keywords, plus bookmarks found by name. Edit them in `quicklinks.json`.
- **System**: Lock Screen, Sleep, Toggle Dark Mode, Empty Trash (Hop asks first), Eject
  Disks, Toggle Microphone, Restart/Shut Down/Log Out (macOS
  confirms), and System Settings panes by name.
- **Window layouts** for the window you were using: Left/Right/Top/Bottom Half, the four
  quarters, thirds and two-thirds, Maximize, Almost Maximize, Center, Move Window to Next
  Display, and Restore Window (back to where it was before Hop moved it). Type part of
  the name (`left half`, `max`, `next display`). Needs Accessibility, like Paste into App.
- **Extensions**: your own commands, as a script in any language. Hop can show what it
  prints in a toast, copy or paste it, or list it as rows you search and act on. Each
  extension stays off until you turn it on in Settings ▸ Extensions, and switches itself
  off if its files change. See [docs/extensions.md](docs/extensions.md) and the
  [examples](Examples/Extensions).
- **Other integrations**, each shown only when it's here (an app installed, or a
  server's address set in Settings ▸ Integrations ▸ Self-hosted servers):
  - **Library** (`play arrival`) searches my desktop's media server
    ([shelf](https://github.com/MasonKimball05/shelf)) and plays in Media Player.
    It uses Media Player's library token from the Keychain; macOS asks once. With Media Player
    here, ⌘K on a video or audio file also has **Play in Media Player**, as does right-clicking
    one kept in the island.
  - **Jobs** shows follow-ups coming due and Radar matches from
    [Job Tracker](https://github.com/MasonKimball05/job-tracker), and searches the board.
    **Add Job** opens its new-job form with the link from the clipboard.
  - **Homebase** starts, stops and restarts the apps on my desktop.
  - **Wort** (my vocabulary app): on a German or English translation (`de house`),
    ⌘K ▸ **Save to Wort** adds the pair to Wort in the background.
  - **Sweep** (my cleanup app) shows what its last scan found, by section, and opens it
    there. Choosing and cleaning are always done in Sweep.
  - **Umbra** (my terminal app, once it's a version that takes links) lists its devices and saved
    workspaces and opens them there; the main search finds them by name. **Repos** has **Open in
    Umbra** too. When Umbra lists your mini PC, the Mini PC page opens homebase's apps in your browser
    through it, and with Umbra as your terminal, the SSH session too. Settings ▸ Integrations can have
    focus sessions open a workspace.
    Umbra's own alerts show on the island, and its snippets by name in the search, each once it's
    turned on in Umbra's Settings; a Claude Code session in Umbra opens at its tab. Hop reads three
    files Umbra writes for it (`links.json`, `tabs-open.json`, `alerts.json`) and writes one,
    `alerts-shown.json`, with the ids of the alerts it showed.
  - **Daybook** ([my calendar app](https://github.com/MasonKimball05/Daybook)) shows today's
    events, tasks due and countdowns; Return on a task checks it off. With nothing typed,
    the next event is at the top. Type `task call mom friday 3pm`, `event coffee thu 2pm`,
    or `log study 10-11pm` (or `log reading 90m`) to send it to Daybook. Daybook writes
    `hop.json` for hop to read and answers `daybook://` links; hop never touches Calendar
    or Reminders itself. **Due Dates to Daybook** has Claude read the deadlines off the
    page you're looking at (a syllabus, an assignment list, or an area picked with ⌃⌥A)
    and lists them in Ask Claude to check over; the ones you keep become Daybook tasks.
  - **`check example.com`** grades a site with my public checkup.

Swift 6 and AppKit/SwiftUI, no dependencies. It lives in the menu bar (the hare),
with no Dock icon.

## On Ubuntu

[Hop for Ubuntu](linux/README.md) is a separate Hop, made for a mini PC: it opens apps and files,
sends things to your other Tailscale devices, and manages processes, services, containers and
homebase's apps. It's a `.deb` with each release.

## Build and install

```bash
make test      # unit tests for the matching, calculator, units, history and clients
make install   # builds Hop.app, copies it to ~/Applications and starts it
make dev       # builds Hop Dev from this checkout, to try changes before they ship
```

Hop Dev (`~/Applications/HopDev.app`) is a separate app: a purple hare, its build and
commit at the top of its menu, and its own settings (copied from Hop's the first time)
and its own Screen Recording and Accessibility permissions. It shares Hop's files in
Application Support, leaves hop:// links to Hop, and never updates itself. The two
use the same shortcuts, so `make dev` quits Hop and `make install` quits Hop Dev. To
start Hop Dev's settings over: `defaults delete com.masonkimball.Hop.dev`.

Requires macOS 26 and Xcode 26 (Swift 6.2+). Builds go to `~/Library/Caches/Hop`
rather than `.build/`: this repo sits in an iCloud-synced folder, and iCloud's
extended attributes make `codesign` refuse the bundle.

`make` signs with your **Apple Development** certificate if you have one (Xcode
creates it when you sign in under Settings ▸ Accounts; no paid membership needed).
macOS ties Hop's Screen Recording and Accessibility permissions to that signature,
which stays the same across rebuilds, so you grant them once. Without the
certificate it signs ad hoc, and each rebuild looks like a new app that needs them
granted again. To pick a certificate yourself: `make install SIGN="<name or SHA-1>"`.
Every build uses the hardened runtime (which notarization requires), with the
entitlements in `Resources/Hop.entitlements`: the microphone for asking out loud, and
Apple Events for Toggle Dark Mode and Restart/Shut Down/Log Out.

Use **Launch at Login** in the menu bar menu to start it automatically.

### CI and releases

GitHub Actions runs `make test` and builds Hop.app on every push to `main` and every
pull request. Besides the unit tests in `HopCoreTests`, `HopTests` runs Ask Claude's
conversation (stopping, watching, New Chat mid-answer, reopening, a cleaned-up
session) against a stand-in for the `claude` CLI, so it needs no Claude usage, screen
or permissions. CI runs on macOS 26 with Xcode 26 (the oldest toolchain Hop supports); the
zipped app is attached to each run for 14 days. Pushing a version tag publishes a
release with Hop.app built at that version:

```bash
git tag v1.3.0 && git push origin v1.3.0
```

`make dist` builds the same zip locally.

What changed in each version is written once, in [CHANGELOG.md](CHANGELOG.md): a short list,
then a section for each feature with what's new, changed and fixed. The short list is what
Hop's What's New window shows after an update, and the release workflow puts it in the GitHub
release, where the window that offers the update reads it. The sections are behind **See
Details**. The top of the file says how to write one; a test fails if the version in
`Resources/Info.plist` has none.

### Version numbers

Up to the end of 2026, Hop's versions are the usual three numbers, like 1.9.0. **From January 1,
2027** they're numbered the same way as Eclipse's: **year.major.weekly.subweekly**, starting at
27.1.0.0.

- **Year:** 27 for 2027. A new year starts again at 1.0.0.
- **Major:** goes up for a big release, and the two after it start again at 0.
- **Weekly:** goes up with the first release of a week. Weeks start on Sunday, and one
  without a release doesn't count: 27.1.3.1 is followed by 27.1.4.0, however long that takes.
- **Subweekly:** goes up with every other release in the same week: 27.1.4.0, then 27.1.4.1.

Hop compares the numbers in order, so 27.1.0.0 is newer than every 1.x and any copy updates to it.

### Signed releases

With a paid Apple Developer membership, releases are signed with a **Developer ID**
certificate and **notarized** by Apple, so a downloaded Hop opens like any other app.
Until the five secrets below are set, releases are signed ad hoc instead and need
Control-click ▸ Open the first time (the release notes say which).

One-time setup:

1. **Developer ID certificate.** Xcode ▸ Settings ▸ Accounts ▸ your team ▸ Manage
   Certificates ▸ + ▸ *Developer ID Application* (needs the Account Holder role).
2. **Export it.** Keychain Access ▸ My Certificates ▸ *Developer ID Application: …* ▸
   right-click ▸ Export, as a `.p12` with a password.
3. **Notarization key.** App Store Connect ▸ Users and Access ▸ Integrations ▸ Team
   Keys ▸ +, with Developer access. Download the `AuthKey_….p8` (it can be downloaded only
   once) and note its Key ID and the Issuer ID shown above the list.
4. **Add the secrets** to the GitHub repo:

   ```bash
   base64 -i path/to/DeveloperID.p12 | gh secret set DEVELOPER_ID_P12
   gh secret set DEVELOPER_ID_P12_PASSWORD      # asks for the .p12's password
   base64 -i path/to/AuthKey_XXXXXXXXXX.p8 | gh secret set NOTARY_KEY
   gh secret set NOTARY_KEY_ID --body XXXXXXXXXX
   gh secret set NOTARY_ISSUER_ID --body 00000000-0000-0000-0000-000000000000
   ```

   Then delete the exported `.p12`; keep the `.p8` somewhere safe.

The release workflow imports the certificate into a temporary keychain, runs
`make dmg` (sign, notarize and staple Hop.app, then the same for a DMG holding it, and
check both with Gatekeeper), publishes **Hop-<version>.dmg** (what people download) and
**Hop-<version>.zip** (what Hop's updater installs), and deletes the keychain afterwards.
To do the same on your Mac, save the key once and pass its name:

```bash
xcrun notarytool store-credentials hop-notary --key path/to/AuthKey_XXXXXXXXXX.p8 --key-id XXXXXXXXXX --issuer <Issuer ID>
make dmg NOTARY_PROFILE=hop-notary     # or make notarized for just the app and zip
```

### Ask Claude

Needs [Claude Code](https://claude.com/claude-code) installed and signed in. Hop
uses its login, so there's no API key:

```bash
brew install --cask claude-code   # or see claude.com/claude-code for other installers
claude                            # then type /login, and /exit when it's done
```

Hop looks for `claude` in `/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin` and
`~/.claude/local`, in that order. The first question asks for **Screen Recording**
permission (System Settings ▸ Privacy & Security ▸ Screen & System Audio Recording).

Answers come back quickly because Hop starts Claude Code when the Ask window opens
and keeps it running for the conversation, so a question goes to a process that's
already up (first words in about a second). It's left running for 15 minutes after the
last question. Answers are laid out with headings, lists, tables, code blocks (with a Copy
button) and math written in Unicode (x², √x, ∫), since the window can't typeset LaTeX.

**Asking again**: **Retry** under the latest answer asks for another, shown below the
first to compare; its menu picks a different Claude for just that answer. ↑ in an empty
field brings back your earlier questions to change and send again.

Ask Claude uses your Claude Code sign-in and default model, but not its coding
instructions, your hooks or your advisor model, which would add waiting and usage.

**Commands**: type `/` at the start of the field for a list that narrows as you type
(`/mod` leaves `/model`). ↑ and ↓ choose, Return runs it, Tab fills it in, Escape
closes the list.

| Command | What it does |
| --- | --- |
| `/model`, `/effort` | Change which Claude answers, or how hard it thinks, from the next question on (kept, as in Settings). `/model` also takes a full model name |
| `/web` | `/web what's new in Swift` searches the web for that question. `/web` on its own turns it on until you turn it off or start a new chat |
| `/retry` | Answer the last question again, with any model |
| `/usage` (or `/cost`), `/context` | How much of your plan you've used; how full this chat's memory is. Free: Claude Code answers these itself |
| `/compact` | Summarize the chat so far to free up room. Uses Claude; add what to keep, like `/compact keep the formulas`. Not on Haiku, which tends to lose the conversation doing it |
| `/clear` (or `/new`), `/resume` | Start a new chat; reopen a past one |
| `/copy`, `/export` | Copy the last answer, or the whole conversation as Markdown |
| `/tutor`, `/watch`, `/screen`, `/notes`, `/guide`, `/quiz` | The same as the buttons and the note menu |
| `/config`, `/help` | Hop's settings; every command |

**Your own commands**: Settings ▸ Ask Claude ▸ Your / commands holds prompts you use
often. `/flashcards` and `/explain-simply` are there to begin with. What you type after
the name goes at the end of the prompt, or where it says `{input}`.

**Searching the web** is off unless you ask for it, as it uses more of your plan. Searching
is all Claude can do then: it can't open pages or run anything. It's told to keep private
things out of its searches, but what it searches for does leave your Mac. Watching the
screen, the error helper and the other buttons never search.

Claude Code's other commands are for working on code with tools, which Ask Claude
doesn't have, so they aren't offered.

The camera button next to the field turns screenshots off for follow-ups that don't
need one. The microphone asks out loud (or hold ⌃⌥Space from anywhere). **Drop a file**
on the window to ask about it: images and scanned PDFs go as pictures; text, code,
CSV, PDFs with text, and Word, RTF and HTML documents go as their text.

**Due Dates to Daybook** remembers what it has added, so reading the same syllabus
again leaves those unticked.

**Explain Selection** (⌃⌥E, or the command in the launcher) reads the selection with
Accessibility, the same permission pasting uses. Apps that don't share their
selection that way get a quick ⌘C instead, and your clipboard is put back afterwards
without the copy landing in clipboard history.

**Tutor mode** (the graduation cap) is for studying: Claude says which idea or method
a question needs and walks you through it a step at a time, checks your work and
points to where it went wrong, but doesn't hand over final answers. It stays on
between conversations and can be switched partway through one.

**Study notes** (the note menu): with **Take Notes** on, each question Claude answers
is added to a Markdown file for the day in `~/Documents/Hop Notes/`. **Make Study
Guide** has Claude turn the whole conversation into a short review sheet (the key idea,
steps and mistakes to watch for, by topic) and adds it to the same file. Put the notes
somewhere else with `defaults write com.masonkimball.Hop notesFolder ~/path/to/folder`.

**Past conversations** (the clock button, or ⌘Y): starting a new chat, or one going
quiet for longer than the memory setting, keeps the old one in
`~/Library/Application Support/Hop/Ask/History/` (the newest 200). Search finds words
anywhere in them; opening one resumes its Claude Code session. Claude Code clears out
old sessions after a while, so a conversation older than that carries on in a new
session with the earlier messages handed over as text.

**Quiz Me** (in the note menu, or the launcher command, which picks today's notes):
Claude asks one question at a time (short answer, multiple choice, problems to work),
waits for your answer, says whether it's right and why, keeps a running score, and
finishes with the topics to review. Say "skip" or "stop" any time. Quizzing on notes
or a file starts a new conversation; on the current conversation it carries on there.

**Watching** (the eye button) is for working through several questions in a row. Hop
looks at the front window of the app you're using every 3 seconds (so notifications or
a video elsewhere don't count, and switching apps does), and once it has settled it reads the window's text
on the Mac (Vision, nothing sent). When a line of text has been replaced by a different
one (the next question, even one worded like the last) it sends the new screenshot by
itself; typing an answer only adds to lines, so it doesn't. Claude helps with any question it hasn't covered yet and stays quiet
otherwise. It keeps watching when you hide the window with Escape: the hare in the menu
bar gets a small ring while it watches, and a dot when Claude has answered something you
haven't seen (**Show Claude's Answer** at the top of its menu opens it). A silent
notification says that Claude answered, never what, and clicking it opens the window. **Watch Screen
Quietly** in the menu bar menu starts watching without opening the window at all. ⌘N,
the eye or that menu item stops it, and it stops by itself after 20 minutes with nothing
new. Each screen change is a turn against your Claude usage. Escape hides the window and keeps the conversation; ⌘N starts a new one.

The conversation is saved in `~/Library/Application Support/Hop/Ask/`, so it survives
Hop quitting or being rebuilt, and Claude still has the earlier questions and
screenshots when you follow up. After 3 hours with nothing asked it starts over on its
own.

#### Settings

**Settings…** in the menu bar menu (or `Hop Settings` in the launcher) has Claude's
model, how long conversations are remembered, when watching stops, tutor mode, the
notes folder, the error helper, and every keyboard shortcut: click one and press new
keys. A shortcut another app already has is marked there.

The same settings from the command line (Hop reads them the next time you ask):

```bash
# Which model answers: sonnet or haiku for speed, opus for harder problems.
defaults write com.masonkimball.Hop claudeModel sonnet

# How long a conversation is remembered with nothing asked (hours, default 3).
defaults write com.masonkimball.Hop askMemoryHours -float 8

# Minutes of watching with nothing new before it stops (default 20).
defaults write com.masonkimball.Hop watchIdleMinutes -int 45

# A specific copy of the CLI, if it isn't in one of the usual places.
defaults write com.masonkimball.Hop claudePath "$(which claude)"

# See what's set, or go back to the default for one.
defaults read com.masonkimball.Hop
defaults delete com.masonkimball.Hop claudeModel
```

#### Troubleshooting

```bash
# "Claude Code isn't signed in": sign in again.
claude    # then /login

# Check the CLI works outside Hop (should print a short reply).
echo "say hi" | claude -p

# What went wrong on the last question, if the error in the window isn't enough.
cat ~/Library/Application\ Support/Hop/Ask/last-error.log

# Forget the current conversation (same as ⌘N).
rm ~/Library/Application\ Support/Hop/Ask/conversation.json

# A permission switched on but not working (after changing how Hop is signed, or
# with ad hoc builds after every rebuild): clear it, then allow it again when asked.
# Quit and reopen Hop after allowing Screen Recording.
tccutil reset ScreenCapture com.masonkimball.Hop
tccutil reset Accessibility com.masonkimball.Hop
```

If you fork Hop, change `CFBundleIdentifier` in `Resources/Info.plist` and use your
identifier in place of `com.masonkimball.Hop` above.

Personal notes and commands with your own paths and hosts can go in a
`*.local.md` file next to this one; those are gitignored.

### Pasting from clipboard history

Pasting into another app means sending it ⌘V, which macOS only allows with
**Accessibility** permission. The first paste shows the system prompt; allow Hop in
System Settings ▸ Privacy & Security ▸ Accessibility. Until then, choosing an entry
still puts it on the clipboard to paste yourself.

With an Apple Development certificate this is a one-time step. Signed ad hoc, each
rebuild looks like a new app to macOS: after `make install`, toggle Hop off and on
again in that Accessibility list.

## How it works

| Piece | Where | Notes |
|---|---|---|
| Global shortcut | `Sources/Hop/HotKey.swift` | Carbon's `RegisterEventHotKey`: no permission needed, and the key press never reaches the frontmost app. |
| The panel | `Sources/Hop/LauncherPanel.swift` | A non-activating `NSPanel`, like Spotlight's: it takes the keyboard without making Hop the active app, so the app you were in stays in front and pastes land there. |
| Results and actions | `Sources/Hop/LauncherModel.swift` | One model for every mode (search, clipboard, homebase, site checkup). Escape clears the query, then goes back a level, then closes. |
| Matching and ranking | `Sources/HopCore/FuzzyMatcher.swift`, `Ranking.swift` | Characters in order, with bonuses for word starts, runs, prefixes and initials. Launch counts add a boost on a log scale, so a favorite rises without burying a much better match. |
| Calculator | `Sources/HopCore/Calculator.swift` | A small recursive-descent parser (`-3^2` is −9, `2^3^2` is 512). It only answers input that looks like math, so app names never show a result. |
| Units | `Sources/HopCore/UnitConversion.swift` | Foundation's `Measurement`, with exact pound and ounce definitions (Foundation's are rounded). |
| App index | `Sources/HopCore/AppIndex.swift` | Scans the standard app folders on every open, in the background. Doesn't use `.skipsHiddenFiles`, which drops `/Applications/Safari.app` (a symlink into a system cryptex on current macOS). |
| Ask Claude | `Sources/Hop/AskModel.swift`, `ClaudeProcess.swift`, `ScreenCapture.swift`, `Sources/HopCore/ClaudeCLI.swift` | ScreenCaptureKit with Hop's windows filtered out, scaled to 1568 px (what Claude reads at) and sent as JPEG. One CLI per conversation stays open with `--input-format stream-json`, taking each question as a line on its input (the image inline) and streaming the answer back with `--include-partial-messages`; a new one starts with `--resume` when tutor mode or the model changes. Auto-memory is off (`--settings`), or "remember this" makes Claude stop to write a memory file. Hop ignores SIGPIPE so a CLI that has exited can't take it down. |
| Answer layout | `Sources/HopCore/Markdown.swift`, `Sources/Hop/MarkdownView.swift` | SwiftUI's Markdown is inline only, so blocks (headings, lists, code, quotes, math) are split out first. LaTeX that slips through becomes Unicode (`\frac{x^3}{3}` → x³⁄3). |
| Shortcuts | `Sources/HopCore/Shortcuts.swift`, `Sources/Hop/SettingsView.swift`, `HotKey.swift` | Stored as only what differs from the defaults. Hop's own shortcuts are unregistered while you record one, or pressing ⌥Space would open Hop instead of reaching the recorder. Hold-to-talk uses Carbon's key-released event. |
| Clipboard | `Sources/Hop/ClipboardMonitor.swift` | Checks the pasteboard's change counter twice a second, the way every clipboard manager does. Skips types listed at nspasteboard.org as concealed or transient. |

The self-hosted servers have no address built in; set them in Settings ▸ Integrations ▸
Self-hosted servers, or:

```bash
defaults write com.masonkimball.Hop homebaseURL http://my-server:8090
defaults write com.masonkimball.Hop shelfURL http://my-server:8095
defaults write com.masonkimball.Hop jobTrackerURL http://my-server:5206
```

To see Hop as someone without any integrations would (no restart needed; `defaults
delete` to undo):

```bash
defaults write com.masonkimball.Hop integrationsHidden -bool YES
```

Bookmarks, search keywords and snippets live in `~/Library/Application Support/Hop/`
as `quicklinks.json` and `snippets.json`, and your Ask Claude commands as
`ask-commands.json`.
