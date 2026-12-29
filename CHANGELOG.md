# What’s new in Hop

<!--
Hop reads this file for its What’s New windows, and the release workflow for GitHub’s notes.
A new version goes at the top, the same as CFBundleShortVersionString in Resources/Info.plist:

  ## 1.8.0

  - The short list: what the first window shows, and the one that offers the update

  ### Notifications
  A sentence or two about it, if it needs one.

  - New: What it does now
  - Changed: What’s different
  - Fixed: What went wrong before

A section named like one of the island’s tools or a tab in Settings gets its symbol and a
Settings button. From January 1, 2027 versions are year.major.week.release (README: Version numbers).
Bullets can wrap onto more lines, and have **bold** and `code` in them.
A version needs only the short list; the sections are for See Details.
-->

## 27.1.0.0

- Umbra’s alerts on the island: a command finished or failed, or something needs you
- Click a Claude Code session that’s in Umbra to go to its tab
- Find Umbra’s snippets in Hop’s search
- Claude Code sessions can hear when their repo’s checks fail or a release is out, within plan limits you set
- New version numbers, the same kind as Eclipse’s: the year, a major number, the week and the release

### Claude Code

Off until you turn it on in Settings ▸ Island, under GitHub, as each message uses some of your Claude plan.

- New: When checks or a release on GitHub finish, the Claude Code session in that repo gets a message and starts on it. Choose which: failed checks, failed releases, releases and passed checks
- New: Each kind has its own limit. Once that much of your plan is used, 5-hour or weekly, it waits until there’s room or is skipped. What waited is sent only if it’s still true
- New: Leave out single repos

### Integrations

These need Umbra 0.6.0 or later.

- New: Umbra’s alerts show on the island, by the tab’s name. Click one to go to that tab. It goes once you’ve looked there. Turn on Show Alerts in Hop in Umbra’s Settings; whatever Hop can’t show, such as in full screen, Umbra still does
- New: Clicking a Claude Code session goes to its tab, when it runs in Umbra on this Mac
- New: Umbra’s snippets are in Hop’s search and on the Umbra page, by name. One opens in Umbra, to copy or run. Turn on List Snippets in Hop there

## 1.10.0

- Mini PC: send it files, read its apps’ logs, run commands you saved there, and hear when it goes offline
- One clipboard on your Mac and mini PC, if you turn it on
- Displays: brightness keys for your monitor, and resolution and refresh rate
- Hop for Ubuntu updates in one click and starts again by itself, and keeps commands, snippets and what you copy

### Mini PC

- New: Drop files on the island and choose To Mini PC, or press Send Files… on its page. They land in Downloads there, whole, and never replace a file with the same name
- New: Hop says when your mini PC goes offline, and when it’s back. Not when it’s this Mac that lost its network or was asleep
- New: homebase’s apps show when they were last backed up, and Hop says when a backup fails
- New: Read what one of homebase’s apps has said lately, to see why it crashed
- New: Run the commands you saved in Hop on the mini PC, and read what they said. This Mac only ever sends which one to run
- New: Shared Clipboard: text you copy on this Mac can be pasted on the mini PC, and the other way. Off until you turn it on in Settings ▸ Island. It goes over your SSH connection, and leaves out what password managers mark as private

### Displays

- New: The brightness keys can change the monitor the pointer is on. Turn it on in Settings ▸ Island; macOS asks for Accessibility
- New: Change a display’s resolution and refresh rate, from the button beside its slider. It goes back by itself after 15 seconds unless you keep it

### Integrations

- New: Umbra: open a project in it from Repos, and find its devices and workspaces in the search. A focus session can open a workspace, and the Mini PC page can open the mini’s web apps, and its SSH session if Umbra is your terminal. For a version of Umbra that takes links
- New: Choose which terminal Hop opens folders in, in Settings: WezTerm, Umbra or Terminal

### Hop for Ubuntu

- New: Update installs a new version in one click. Ubuntu’s own window asks for your password, with no terminal
- New: Hop starts again by itself once it’s updated, however that was done
- New: Commands: save the ones you run often, and run them with a click here or from your Mac
- New: Snippets: text to copy, with the date, the time or what you copied filled in
- New: Clipboard: the last 50 texts you copied, once you turn it on. Kept only until Hop quits, without what password managers mark as private
- New: The log of each of homebase’s apps, when it was last backed up, and a notification when a backup fails

## 1.9.0

- Mini PC, in System: how a Linux computer on your network is doing, and what’s running on it
- Hop for Ubuntu: a Hop for the mini PC itself, with your apps, files and other devices, and what it’s running
- From January 1, 2027, versions are numbered by year, like Eclipse’s: 27.1.0.0 comes after 1.9

### System

- New: Add your mini PC’s address in Settings ▸ Island for a page about it: how busy and warm it is, its memory and free space, and its processes, services and Docker containers, with any service that failed first
- New: Open SSH Session goes to it in your terminal
- New: Hop looks over SSH with this Mac’s key. It never asks for a password. When it can’t connect it says why, and what to do
- New: Start, stop or restart your own services there, its containers, and the apps homebase runs on it. Hop asks before it stops or restarts anything, and leaves Ubuntu’s own services alone
- New: Hop says when something’s wrong there: a service failed, a homebase app crashed, the disk is almost full, it’s running hot, or it needs a restart. It looks every five minutes, and you can turn that off in Settings ▸ Island
- New: The page shows how many updates are waiting there, security ones first
- New: Send Clipboard on that page gives what you copied to Hop on the mini PC. A link opens there; anything else waits to be copied

### Version Numbers

- Changed: From January 1, 2027, Hop’s versions are numbered the same way as Eclipse’s: year, major version, week, and release within the week. The first is 27.1.0.0. The week’s number goes up on Sundays, and only for weeks with a release. Updates work as before, and there’s nothing for you to do

### Hop for Ubuntu

- New: A `.deb` with each release, for Ubuntu 24.04 or later. Type to open an app or file, work out a sum, change units or search the web
- New: A first page with the processor, memory and temperature over the last two minutes, free space, what’s playing, and the apps you use most, in Hop’s themes
- New: Your other Tailscale devices: which are on, sending them files or what you copied, SSH, their screen with Remmina, and how good the connection is
- New: Files your devices send go into Downloads as they come, with a notification
- New: Notifications when a service or homebase app fails, the disk is almost full, it’s running hot, or it needs a restart, even with Hop’s window closed
- New: How many updates are waiting and how many are for security; Ubuntu’s own updater installs them
- New: Hop says when there’s a newer version, and downloads it when you choose to. Your password installs it, in a terminal
- New: The apps homebase runs, to open, start, stop or restart
- New: Eclipse’s tabs and Spaces: search them, go to one, close a tab, or open a link there. Private windows are never shown. Needs an Eclipse that shares its tabs with other apps
- New: Volume, Dark Mode, Night Light, Do Not Disturb, Keep Awake, a focus timer, and restarting or shutting down
- New: See this computer’s processes and quit one, and start, stop or restart its services and containers
- New: Open it from anywhere with Ctrl+Alt+Space, once you turn that on in Hop, and have it ready from login

## 1.8.1

- News from an Eclipse GitHub folder says which section it’s in, not just the folder’s name
- The hare in the menu bar shows its color again: blue for Eclipse news, orange for a coding error

### Eclipse

- Fixed: New notifications in a GitHub folder named “Pull Requests” were called new pull requests, even for an issue or something already merged. Hop now says “5 new in GitHub Notifications”, or names the repo
- Fixed: Reading some of a folder’s new items in Eclipse no longer brings up another note about the rest

### Menu Bar

- Fixed: The hare could turn solid black instead of blue or orange

## 1.8.0

- Click something on the island’s GitHub page to see each of its checks, with a button to open it
- Dismiss what you’re done with there; it comes back when something changes
- Displays, in Controls: brightness for your Mac, monitors and keyboard, with levels to save
- More for videos on the Music page: jump 10 seconds, download it, or copy a link to this moment
- Pause Later stops your music or video when it ends, or in up to an hour

### GitHub

- New: Clicking a pull request or a repo’s runs opens a page about it: its branch, its size and what a review said, and each check, with the step that failed. Click a check to go to it, or Open on GitHub for the whole thing
- New: Dismiss takes a row off the list: point at it for a cross, or use its menu or its page. It’s back once something changes, like a new commit or run, and Show Again at the end of the list brings them all back. Nothing changes on GitHub

### Displays

- New: Displays, in Controls, has a slider for the built-in display and one for the keyboard light, which keep up with the brightness keys
- New: External monitors get one too, if they take their brightness from a Mac. One that can’t says so. With a second display, All Displays moves them together and keeps their differences
- New: Volume for monitors that offer it, and contrast in a monitor’s right-click menu
- New: Switches for Night Shift, True Tone and Dark Mode
- New: Save your levels as Day, Evening, Night or Focus and go back to them with a click, or with keys you choose in Settings ▸ Shortcuts. Right-click one to use it in focus sessions; your levels come back after

### Music and Video

- New: Buttons that go 10 seconds back or forward, for videos in Eclipse and Media Player. Settings ▸ Shortcuts can give them keys that work in any app
- New: The … menu downloads the video in an Eclipse tab, or copies its link, on YouTube at the time you’re at
- New: Pause Later, in the same menu: when this ends, or in 15, 30 or 60 minutes. A moon shows while it’s set
- New: Like, captions, speed, chapters and the mini player for YouTube, with a version of Eclipse that offers them

## 1.7.0

- Notifications in the island, behind the bell: other apps’ and Hop’s own, from the last two days
- Clear them one at a time or by sender, and choose which aren’t kept
- Re-run failed GitHub checks, or mark something as read there, from its menu
- Swipe left to pull the island out where an app’s menus leave it no room
- What’s New has a longer look at each update, by feature: See Details
- Fixed: a finished download could stay at its last percent

### Notifications

The bell at the top of the open island keeps the last two days of notifications while Hop is open. What they say is never written down.

- New: Other apps’ notifications are kept as their banners come up. This needs Accessibility, which Hop asks for already
- New: Hop’s own are there too: a Claude Code session that finished or needs you, an answer from Ask Claude, GitHub, downloads, focus sessions and low battery. Click one to go to it
- New: Point at one for a cross that removes it and a menu to copy it, or clear all from its sender
- New: Don’t Keep leaves out a sender, or just one kind, like passed checks or finished sessions. They still show when they come up, and Settings ▸ Island lists what you’ve left out
- New: News of the same pull request or session replaces the last, and “needs you” goes once you’ve answered

### GitHub

These two are the only things Hop changes on GitHub, and only when you pick them. They’re in the menus on the GitHub page, and on notifications from it.

- New: Re-run Failed Checks starts just the jobs that failed again, for GitHub Actions
- New: Mark as Read on GitHub marks what’s unread there about that pull request, workflow or release

### Island

- New: In an app with a lot of menus, where there’s no room beside the camera, swipe left on the island to pull it out over them. Swipe right, or switch apps, and it goes back

### What’s New

- New: This window, with more about each update by feature, and the versions before it. The short list still comes first
- Changed: The window that offers an update shows the same short list

### Download

- Fixed: A download or conversion that had finished could sometimes stay at its last percent, and hold up the next one

## 1.6.0

- GitHub in the island: your pull requests, reviews asked of you and the latest runs
- Media Player in the island: what it’s playing, its buttons and what you were watching
- Download has its own page in the island, with more formats and subtitles
- The island hides for full screen apps and videos on macOS 27 too
- Fixed: Download Video always offers the next one

### GitHub

It uses the `gh` command’s sign-in. Without `gh` it isn’t there.

- New: Your pull requests by what they need, reviews asked of you, and the latest runs
- New: While your checks run it says so beside the camera
- New: A message drops out of the notch when checks pass or fail, a release is out, or someone wants your review. Change what it says in Settings ▸ Island

### Media Player

This needs Media Player 1.5.0 or later.

- New: What it’s playing with a picture from it, the buttons, shuffle and repeat
- New: What you were watching, and your saved playlists, under Playlists

### Download

- New: Its own page in the island: copy a link, paste it there, and pick the format, quality and subtitles, or which of a playlist’s videos to get
- New: MKV up to the sharpest there is, and sound as Opus, FLAC or WAV
- New: Subtitles as separate files, inside the video or both
- New: Hop can play it in Media Player or send a copy to your library when it’s done
- Fixed: Download Video always offers the next one, and a link you copied already can be downloaded again another way

### Island

- Changed: Move Window is in Screen Tools now, to make room
- Fixed: The island hides for full screen apps and videos on macOS 27 too

## 1.5.0

- Hop’s island, around the camera notch: what’s going on sits beside the camera, and messages drop out of it. Click it or scroll down on it for search, what’s running and your tools
- Music: see what’s playing in Music or Spotify, with its cover, and play, pause, skip, shuffle, repeat or move along in it. A star makes a song in Music a favorite. Eclipse’s tabs show too, with a version of Eclipse that can
- Playlists on the Music page starts one of yours, in order or shuffled, or a song you played lately. Choose Music or Spotify for it in Settings, under Island
- Files: drag one anywhere and the island opens to keep it at hand, convert it or ask Claude about it. Kept files stay where they are, and drag out again
- Claude Code: which sessions are working, which have finished and which need you, and a word when a long one is done. Click one to go to it, or right-click it for its folder
- A timer, Keep Awake, your disks, and how busy the processor and memory are
- Network: how fast it’s going, which apps are using it, and a speed test. Battery: how long is left, what’s using it and its health, and a word when it gets down to 20% and 10%
- Move Window puts the window you’re using in a half, quarter or third of the screen
- Screen Tools copies text off the screen, picks a color and more; Controls has Dark Mode, Mute Mic, Lock and others. Right-click a tool for a shortcut that opens it from any app
- Choose what it shows, how it opens and which tools it has in Settings ▸ Island, or turn it off there
- What sits beside the camera keeps clear of the menus and icons there (with Accessibility allowed). To see more of the menu bar, tuck it into the notch: swipe up or right on it, or click the arrow beside its gear. Swipe left to bring it back
- Focus sessions and Eclipse keep in step: ending Hop’s session in Eclipse ends it in Hop, one you started in Eclipse yourself is left alone, and Eclipse joins in if you open it partway through. This needs the next version of Eclipse

## 1.4.0

- Dictate anywhere: hold ⌃⌥D, talk, and let go; the words go where you’re typing, in any app. Tap it instead to keep going until you tap again. Change the keys in Settings ▸ Shortcuts
- Convert File: videos to MP4, GIF or just the sound, pictures to JPEG, PNG or HEIC, and smaller copies to send. ⌘K ▸ Convert… on a file works too. Video and sound need ffmpeg (brew install ffmpeg)
- Search Menus: type “menu export” to find and choose anything in the menus of the app you’re using
- Keep Awake: “awake 2h”, or until downloads or a focus session finish
- Clean Link takes the tracking out of a link you copied, and Pick Color copies any color on the screen
- Copy Text from Screen reads a QR code when you drag over just the code
- Empty Trash, Eject Disks and Toggle Microphone
- With Sweep installed, see what there is to clean up and go straight to it

## 1.3.0

- Download Video: paste a link to a video or a playlist, pick a quality or just the sound, and Hop saves it while you get on with something else. It shows up once yt-dlp is installed (brew install yt-dlp ffmpeg)
- Choose where they’re saved in Settings ▸ Launcher ▸ Downloaded videos

## 1.2.0

- Keep apps and commands at hand for focus sessions: choose them in Settings ▸ Launcher ▸ Focus sessions, for every session or just ones called “calc”, and they lead the launcher and Hop’s menu while you focus
- A group’s apps can open by themselves when its session starts
- When a session runs out, take a 5-minute break, add 10 minutes or go again. Type “break” for one any time
- Focus Time adds up what you’ve focused on today, this week and last week
- During a session, ⌘K on any result pins it for sessions like that one
- Suggestions learn what you use while you focus
- With Eclipse, name a group after a Space; focus sessions you start in Eclipse count too
- Make your own / commands for Ask Claude in Settings ▸ Ask Claude; /flashcards and /explain-simply are there to start
- Type /web and a question to have Claude search the web for it
- Commands that need something typed, like Check Site, Focus Timer and Search Files, open a page of their own that says what to type
- Commands you don’t use can go: right-click (or ⌘K) ▸ Hide from Commands moves one to the bottom of the launcher, and typing still finds it

## 1.1.0

- Right-click any result for everything it can do, the same list as ⌘K
- Hop suggests what you’re likely to want: it learns which apps you use at what time of day and together. With VS Code in front, that’s GitHub Desktop, your other editors, Ask Claude and Watch for Coding Errors to begin with
- Say which apps go together in Settings ▸ Launcher ▸ Related apps, and they’re suggested while one of them is open
- What it learns is counts kept on this Mac, never sent anywhere; turn it off or make it forget in Settings ▸ Launcher ▸ Suggestions
- Pinned results now lead the launcher too, not just the menu bar menu
- Watch for Coding Errors can be turned on and off from the launcher
- Type / in Ask Claude for commands, many of them Claude Code’s own: /model and /effort to change who answers and how hard they think, /usage, /context, /compact, /clear and more. The list narrows as you type
- Ask Claude shows tables as tables
- Retry asks for an answer again, with another Claude if you like, and ↑ brings back your earlier questions
- Ask Claude no longer picks up Claude Code’s coding instructions, or your hooks and advisor, so each question uses less and it won’t say it’s only here for software

## 1.0.1

- Asking Claude out loud no longer makes Hop quit
- Setup has an Extras step: the microphone, notifications, your projects and notes folders, what Hop works with, and automatic updates
- Setup checks that Claude Code is signed in, not just installed, and can relaunch Hop after you allow Screen Recording, then picks up where it was
- Setup wears the theme you choose in it
- Ask Claude says what’s missing before you ask, with a button to set it up
- Leaving setup or closing Settings while recording a shortcut no longer leaves Hop’s shortcuts paused
- Reset to Defaults says when a result has to give its shortcut back to Hop, instead of it quietly stopping
- Using a pin or a result’s shortcut no longer makes the launcher forget where you left off
- Quick keys stay out of the way while you type an alias

## 1.0.0

- Pin apps, commands, window layouts, quicklinks, snippets and extensions to the top of the menu bar menu: ⌘K ▸ Pin to Menu Bar
- Give any of them an alias to type (“ff” for Firefox), a quick key (⌥ and a letter while the launcher is open) or a shortcut that works anywhere, from ⌘K
- ⌘1–⌘9 run the first nine results (hold ⌘ to see the numbers), and Tab fills in the selected one
- ⌘C copies a result, ⌘↩ does its second action, ↑ brings back your last search, ⌘Z undoes a delete, and ⌘/ lists every key
- Drag files and apps out of the launcher; typos are forgiven; the launcher opens on the display you’re working on
- Settings has tabs, and wears your theme and glass, so you see a change as you make it
- Make your own themes: Settings ▸ General ▸ New, with a name and your own gradient and highlight colors; save as many as you like
- The launcher reopens where you left it if you closed it in the last 30 seconds without choosing anything
- Pin clips in clipboard history so they stay at the top, and Paste as Plain Text drops a copy’s formatting
- Setup in three steps: what Ask Claude needs, then your shortcut, theme and glass, then a few things to try
- Use ⌘Space for Hop: setup shows whether Spotlight still has it and how to hand it over
- Moving to a new Mac? Settings ▸ General ▸ Backup exports your settings, shortcuts, quicklinks, snippets and extensions to one file, and setup can import it
- Report a Problem (menu bar, or Settings ▸ General) opens a GitHub issue with the versions filled in; Hop offers it after an unexpected quit
- Hop keeps a log of what went wrong (never what you asked or copied) at ~/Library/Logs/Hop
- VoiceOver reads launcher results as you move through them
- The launcher opens more smoothly, and Hop wakes the Mac less often
- This window, after each update

## 0.8.2

- “Watching” in the Ask Claude header no longer wraps in a narrow window

## 0.8.1

- A Live Folder pinned in several Eclipse Spaces shows once in the menu, not once per Space

## 0.8.0

- A new app icon
- Themes and a glass setting, from clear to solid, in Settings ▸ Appearance
- Window layouts: halves, quarters, thirds, maximize, center, next display, restore
- Extensions: your own commands as scripts, off until you turn them on
