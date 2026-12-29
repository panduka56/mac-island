# Mac Island

Put your builds, coding agents, focus timers and dictation into the Dynamic Island on your Mac.

Mac Island is a small native menu bar app for macOS 27.3 and later. It uses Apple's own `ActivityKit` and `WidgetKit`, so your cards appear in the real Dynamic Island. There is no imitation notch drawn over your screen and no background server listening on a port. The app watches a folder of small JSON files, and anything that can write a file or run a command can post a card.

## What it does

**Voice, with [Handy](https://handy.computer) (optional).** Turn on **Handy Voice Island** in the menu bar; it is off by default so it stays out of the way of Handy's own overlay. When you start dictating, the Island shows that it is listening and counts the seconds. It then shows that it is transcribing, and finally holds a snippet of the text for a few seconds (open the Island to read it). Mac Island asks CoreAudio whether Handy is using the microphone, so it never records audio itself and needs no microphone permission. It reads Handy's history database strictly read-only.

**Any command.** Put `mac-island run --` in front of a build or a deploy. You get a live stopwatch while it works, then a finished or failed card with the duration.

**Focus sessions.** `mac-island focus 25` starts a countdown beside the camera.

**Progress.** Send a percentage and the Island draws a progress ring.

**T3 Code, if you use it.** An optional watcher shows running, waiting and finished threads.

Handy and T3 Code each have a switch in the menu bar. Mac Island runs purely in the menu bar, with no Dock icon and no window.

The Island stays quiet while work ticks along. It expands, silently, only when something needs you, finishes or fails, or when a card asks for it with `--alert`.

## Install

You need macOS 27.3 or later, a Mac that shows the Dynamic Island, Xcode with the macOS 27.3 SDK, Python 3 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/panduka56/mac-island.git mac-island
cd mac-island
./build.sh
```

The script builds the app, installs it to `~/Applications/MacIsland.app`, links the `mac-island` command into `~/.local/bin` and starts the app when you log in. Keep the cloned folder, because the command is a link into it. The app is signed locally for your own Mac.

## Command line

```sh
# Wrap a command. Mac Island exits with the same exit code.
mac-island run --project "Website" -- npm run build

# Focus timer
mac-island focus 25 --title "Write the release notes"

# Post or update a card
mac-island push --source deploy --project "Website" --title "Deploying" --progress 40
mac-island push --source render --project "Video" --status done --title "Export finished" --ttl 120
mac-island push --source bot --project "Inbox" --status needs --title "Draft ready" --url "https://example.com"

# Look and tidy up
mac-island list
mac-island clear --source deploy
mac-island clear
```

Statuses are `working`, `needs`, `failed`, `done` and `focus`. `--icon` takes any SF Symbol name, and `--color` takes `mint`, `aqua`, `sky`, `indigo`, `lavender`, `pink`, `rose`, `coral`, `peach`, `amber` or `gold`.

`run` shows only the program and subcommand as the title, because command arguments often contain passwords or tokens. Use `--title` if you want something more descriptive.

### Claude Code

Add this to `~/.claude/settings.json` to see when Claude is waiting for you and when it has finished.

```json
{
  "hooks": {
    "Notification": [
      { "hooks": [{ "type": "command", "command": "mac-island push --source claude --project \"$(basename \"$PWD\")\" --status needs --title 'Claude is waiting for you' --ttl 600" }] }
    ],
    "Stop": [
      { "hooks": [{ "type": "command", "command": "mac-island push --source claude --project \"$(basename \"$PWD\")\" --status done --title 'Claude has finished' --ttl 60" }] }
    ]
  }
}
```

### Codex

Add this to `~/.codex/config.toml`.

```toml
notify = ["sh", "-c", "mac-island push --source codex --project \"$(basename \"$PWD\")\" --status done --title 'Codex has finished' --ttl 60"]
```

## Your own icons and colours

Create `~/.mac-island/projects.json` to give your projects their own look. A rule matches whole words in the project or tool name, ignoring case, and the first matching rule wins.

```json
[
  { "match": ["website", "blog"], "icon": "globe", "color": "sky" },
  { "match": ["mobile app"], "icon": "iphone", "color": "lavender" }
]
```

An `--icon` or `--color` on the command line takes priority over this file. Projects without a rule use a built-in preset (for names such as `deploy`, `docker` or `render`) or a colour picked from the name.

## Writing cards directly

You can also write a file into `~/.mac-island/sources/`. Write to a temporary file first and rename it, so the app never reads half a card.

```json
{
  "id": "nightly-backup",
  "source": "backup",
  "status": "working",
  "project": "Photos",
  "title": "Copying to the archive",
  "updatedAt": 1798540000,
  "progress": 0.4
}
```

`id`, `source`, `status`, `project`, `title` and `updatedAt` are required. The optional fields are `subtitle`, `url`, `startedAt`, `expiresAt`, `alert`, `icon`, `color`, `progress` (0 to 1, or 0 to 100) and `countdownEnd`. Times are in seconds since 1970. Keep passwords and private figures out of these files.

## Privacy

Everything stays on your Mac. Cards, including dictated snippets, are visible to anyone who can see your screen. Leave **Handy Voice Island** off if you dictate sensitive text.

## Licence

[MIT](LICENSE)
