# Writing Hop extensions

An extension adds your own commands to Hop's launcher. A command is a script in any
language: Bash, Python, Ruby, Swift, Node, anything with a `#!` line. Hop runs the
script and shows what it prints: as a toast, on the clipboard, pasted where you were
typing, in a window, or as a list of rows you can search and act on.

Extensions live in:

```
~/Library/Application Support/Hop/Extensions/
```

**Settings ▸ Extensions ▸ Open Extensions Folder** opens it, and **New Extension…**
writes a small working extension there to start from. The
[examples](../Examples/Extensions) are ready to copy in.

## Turning extensions on

A new extension does nothing until you turn it on in **Settings ▸ Extensions**. That
screen lists its name, author, commands and the files it runs, and any problems (a
manifest that doesn't parse, a missing script, a script that isn't executable).

When you turn one on, Hop saves a fingerprint (SHA-256) of its manifest and every
script it names. If any of those files change afterwards, Hop treats the extension as
off and marks it **Changed since you turned it on** until you turn it on again, so
an edit (yours or anyone else's) never runs before you've looked at it. While writing
an extension, flip it off and on after each edit.

Extensions run with your permissions, like any app you install. Only turn on ones you
trust.

## One-file extensions

The simplest extension is one executable script directly in the Extensions folder,
described by `@hop.` comments near its top:

```bash
#!/bin/bash
# @hop.name Say Hello
# @hop.subtitle Greets you, or whoever you name
# @hop.symbol hand.wave.fill
# @hop.color orange
# @hop.optionalArgument name
# @hop.output toast

echo "Hello, ${1:-there}!"
```

Make it executable (`chmod +x hello.sh`), turn it on in Settings, and type "say hello"
in Hop. Any comment style works (`#`, `//`, `--`); Hop reads the first 8 KB.

| Line | Meaning |
| --- | --- |
| `@hop.name` | The command's name, as found in the launcher. Required. |
| `@hop.subtitle` | The line under the name. |
| `@hop.symbol` | An [SF Symbol](https://developer.apple.com/sf-symbols/) name for its icon. |
| `@hop.color` | The icon tile's colour (see below). |
| `@hop.keyword` | A short word to type before the argument ("wx paris"). |
| `@hop.argument` | Takes typed text, and needs it; the value is the placeholder ("city"). |
| `@hop.optionalArgument` | Takes typed text, but runs without it too. |
| `@hop.output` | What to do with what it prints (see Output). Default `toast`. |
| `@hop.timeout` | Seconds before it's stopped. Default 10, at most 120. |
| `@hop.description`, `@hop.author`, `@hop.version` | Shown in Settings. |

## Folder extensions

For more than one command, or scripts with helper files, make a folder with an
`extension.json`:

```
Weather/
  extension.json
  forecast.sh
```

```json
{
  "name": "Weather",
  "description": "Current weather for any city, from wttr.in",
  "author": "You",
  "version": "1.0",
  "commands": [
    {
      "name": "Weather",
      "subtitle": "Type “wx paris”",
      "symbol": "cloud.sun.fill",
      "color": "blue",
      "keyword": "wx",
      "run": "forecast.sh",
      "argument": { "placeholder": "city", "required": true },
      "output": "list",
      "timeout": 15
    }
  ]
}
```

Each command has the same fields as the `@hop.` lines, plus `run`: the script's path
inside the folder (it can be in a subfolder, but not outside the extension's folder).
`argument.required` defaults to `true`.

Colours: `red`, `orange`, `yellow`, `green`, `mint`, `teal`, `cyan`, `blue`, `indigo`,
`purple`, `pink`, `brown`, `gray`. Without one, the tile follows Hop's theme.

## Typing text for a command

A command with an argument is run by typing its keyword or name, a space, then the
text: "wx paris" or "weather paris". Hop shows a row like **Weather: paris**; Return
runs it. Choosing a command that needs text without typing any fills in its keyword
so you can type the rest.

## How scripts run

- From the extension's folder (for a one-file extension, the Extensions folder).
- With the typed text as the first argument (`$1`), and no input on stdin.
- With these environment variables:

| Variable | Value |
| --- | --- |
| `HOP_ARGUMENT` | The typed text (empty when there is none). |
| `HOP_EXTENSION_DIR` | The extension's folder. |
| `HOP_DATA_DIR` | A folder of its own for caches and settings, under `~/Library/Application Support/Hop/ExtensionData/`. Use it rather than the extension's folder. |
| `HOP_VERSION` | Hop's version. |

- `PATH` starts with `/opt/homebrew/bin:/usr/local/bin`, so Homebrew's tools are found.
  (Apps opened from the Dock otherwise get only the system's folders.)
- After the timeout (10 seconds unless set) the script is stopped, and Hop says so.
- Up to 1 MB of output is kept.
- If it exits with a status other than 0, the last line it printed to stderr (or
  stdout) is shown as the error. Print your own messages to stderr: `echo "No such city" >&2; exit 1`.

## Output

| `output` | What Hop does with what the script prints |
| --- | --- |
| `toast` | Shows the first line in a toast. The default. |
| `copy` | Copies it to the clipboard. |
| `paste` | Pastes it into the app you were using (needs Accessibility, like Hop's other paste commands). |
| `window` | Shows it in a window, where it can be selected and copied. |
| `silent` | Nothing, unless it fails. |
| `list` | Rows in the launcher, from JSON (below). |

For every output but `list`, the launcher closes as the script starts.

## Lists

A command with `"output": "list"` prints JSON:

```json
{
  "items": [
    {
      "title": "+44°F, Mist",
      "subtitle": "Paris",
      "icon": "thermometer.medium",
      "accessory": "now",
      "actions": [
        { "title": "Open Forecast", "open": "https://wttr.in/paris" },
        { "title": "Copy", "copy": "Paris: +44°F, Mist" }
      ]
    }
  ],
  "filter": "hop"
}
```

- `title` is required; `subtitle`, `icon`, `accessory` and `actions` aren't.
- `icon` is an SF Symbol name, or an image: a full path, or a path inside the
  extension's folder (`"icons/sun.png"`).
- The first action is what Return does; the rest are in ⌘K. Each action has an
  optional `title` and one of:
  - `"open"`: a URL, or a file path, to open.
  - `"copy"`: text to copy.
  - `"paste"`: text to paste into the app you were using.
  - `"run"`: runs the command's script again with this as its argument. If that
    prints a list, the list is shown (for drilling down); otherwise its first line is
    shown in a toast (for an action like "Mark Done").
- `filter`:
  - `"hop"` (the default): Hop filters the items as you type.
  - `"script"`: Hop runs the script again with what you type (after a short pause),
    for a live search. The first run gets the command's argument.

Keep lists to a few hundred items; Hop shows up to 500 matches.

## Examples

[Examples/Extensions](../Examples/Extensions) has three, using only Bash and the tools
every Mac has:

- **hello.sh**: a one-file command that shows a toast, with optional text.
- **Emoji**: a list Hop filters; Return pastes the emoji, ⌘K copies it.
- **Weather**: takes a city ("wx paris") and shows the weather as a live list.

To try them, copy them into the Extensions folder:

```bash
cp -R Examples/Extensions/ ~/Library/Application\ Support/Hop/Extensions/
```

Then turn them on in Settings ▸ Extensions.
