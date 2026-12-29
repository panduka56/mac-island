<p align="center">
  <img src="docs/assets/hero-mac-island.png" alt="Mac Island — Native macOS Dynamic Island hub" width="100%" />
</p>

<h1 align="center">Mac Island</h1>

<p align="center">
  <strong>Put your builds, AI coding agents, progress rings &amp; focus timers inside Apple’s real Dynamic Island.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-27.3%2B-0b0f1b?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 27.3+" />
  <img src="https://img.shields.io/badge/Swift-6.0-f05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/ActivityKit-Native-4ade80?style=for-the-badge" alt="Native ActivityKit" />
  <img src="https://img.shields.io/badge/Background_Server-None-60a5fa?style=for-the-badge" alt="Zero Background Server" />
  <img src="https://img.shields.io/badge/License-MIT-a78bfa?style=for-the-badge" alt="MIT License" />
</p>

---

**Mac Island** is a tiny native menu bar app for macOS 27.3+ built directly on Apple’s `ActivityKit` and `WidgetKit`. Unlike fake-notch overlay apps that draw a black window on top of your menu bar, Mac Island renders natively inside your MacBook Pro’s actual Dynamic Island — with **zero Dock icon**, **zero Accessibility hacks**, and **zero open local ports**.

Anything that can write a small JSON file or run a one-line CLI command can drive live cards, circular progress rings, timers, and silent expansions right beside your camera.

<p align="center">
  <img src="docs/assets/states-showcase.png" alt="Mac Island resting states, hero card mode, and CLI" width="100%" />
</p>

---

## Why Mac Island?

| | **Mac Island** | Fake Notch Overlays |
| :--- | :--- | :--- |
| **Rendering** | Native Apple `ActivityKit` + `WidgetKit` | Floating borderless overlay window |
| **Menu bar & fullscreen** | Seamless system integration | Fights menu bar items & spaces |
| **Permissions needed** | None (no Accessibility / Screen Recording) | Accessibility / Screen Recording |
| **Resource footprint** | Pure Swift 6 menu bar app, zero HTTP server | Persistent Electron / daemon overhead |
| **Dock & focus** | `LSUIElement` — zero Dock icon bounce | Often steals focus or shows in Dock |
| **Extensibility** | Universal CLI + JSON drop folder + agent hooks | Closed built-in widgets only |

---

## Highlights

- **Apple-native calm motion** — Silently blooms open (`Silence.wav`) only when something genuinely needs your call, finishes, or fails — then smoothly settles back into the resting pill. No random popups.
- **Bigger, playful, below-webcam layout** — Rounded typography, glowing gradient project icon tiles, live native stopwatches, Apple-style circular progress rings (`0–100%`), and 1-tap silent dismiss (`✕`).
- **Wrap any shell command (`mac-island run`)** — Prefix any build, deploy, test suite, or Docker command to get a live stopwatch and an automatic Done/Failed card with duration and preserved exit code.
- **Native Focus countdowns (`mac-island focus`)** — Start a crisp countdown timer beside your camera with one command.
- **AI coding agent hooks** — Plug directly into **Claude Code**, **Codex**, or **T3 Code** (optional built-in watcher) so you know the instant an agent needs input or finishes a run.
- **Optional Handy Voice integration** — Toggle **Handy Voice Island** in the menu bar for zero-permission CoreAudio live mic detection (`Listening → Transcribing → Snippet`) with [Handy](https://handy.computer).

---

## Quick Start (30 Seconds)

**Requirements:** macOS 27.3+ on a Mac with Dynamic Island, Xcode (macOS 27.3 SDK), Python 3, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/panduka56/mac-island.git
cd mac-island
./build.sh
```

`build.sh` compiles the app, signs it locally for your Mac, installs `~/Applications/MacIsland.app`, links `~/.local/bin/mac-island`, and starts it automatically at login.

---

## Command Line

```sh
# 1. Wrap any build, test, or deploy command (preserves exact exit code)
mac-island run --project "Website" -- npm run build

# 2. Start a native Focus countdown timer
mac-island focus 25 --title "Write release notes"

# 3. Push a live card with an Apple-style circular progress ring
mac-island push --source deploy --project "Release" --title "Uploading archive" --progress 68 --icon shippingbox.fill --color sky

# 4. Notify when something needs your input or finishes
mac-island push --source bot --project "Inbox" --status needs --title "Draft ready for review" --url "https://example.com"
mac-island push --source render --project "Video" --status done --title "Export finished" --ttl 120

# 5. Inspect or tidy up
mac-island list
mac-island clear --source deploy
mac-island clear
```

**Options:**
- `--status`: `working` · `needs` · `failed` · `done` · `focus`
- `--icon`: Any macOS SF Symbol name (e.g. `sparkles`, `hammer.fill`, `shippingbox.fill`, `flame.fill`, `crown.fill`)
- `--color`: `mint` · `aqua` · `sky` · `indigo` · `lavender` · `pink` · `rose` · `coral` · `peach` · `amber` · `gold`
- `--progress`: `0`–`100` (or `0.0`–`1.0`) to render a glowing circular progress ring + bar

> **Security note:** `mac-island run` displays only the program and subcommand as the default title so secret CLI flags or tokens never appear on screen. Pass `--title` to customise it.

---

## Plug Into Your Coding Agents

### Claude Code
Add to `~/.claude/settings.json` to expand the Dynamic Island whenever Claude waits for approval or finishes a task:

```json
{
  "hooks": {
    "Notification": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "mac-island push --source claude --project \"$(basename \"$PWD\")\" --status needs --title 'Claude is waiting for you' --ttl 600"
          }
        ]
      }
    ],
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "mac-island push --source claude --project \"$(basename \"$PWD\")\" --status done --title 'Claude has finished' --ttl 60"
          }
        ]
      }
    ]
  }
}
```

### Codex
Add to `~/.codex/config.toml`:

```toml
notify = ["sh", "-c", "mac-island push --source codex --project \"$(basename \"$PWD\")\" --status done --title 'Codex has finished' --ttl 60"]
```

### T3 Code & Handy
- **T3 Code:** Auto-detected when `~/.t3/userdata/statev2.sqlite` exists (toggleable in the menu bar).
- **Handy Voice:** Optional toggle (**Handy Voice Island**, off by default) in the menu bar.

---

## Custom Project Icons & Colours

Give each of your projects its own glowing icon tile by creating `~/.mac-island/projects.json`:

```json
[
  { "match": ["website", "docs"], "icon": "globe", "color": "sky" },
  { "match": ["mobile", "ios"], "icon": "iphone", "color": "lavender" },
  { "match": ["deploy", "infra"], "icon": "paperplane.fill", "color": "aqua" }
]
```

Rules match whole words case-insensitively (first match wins). Explicit `--icon` and `--color` flags always take priority.

---

## Direct JSON API (Zero Server)

Any language or tool can drop an atomic JSON file into `~/.mac-island/sources/<id>.json` (write to `.tmp` and rename):

```json
{
  "id": "nightly-backup",
  "source": "backup",
  "status": "working",
  "project": "Photos",
  "title": "Syncing archive",
  "updatedAt": 1798540000,
  "progress": 0.42
}
```

Required fields: `id`, `source`, `status`, `project`, `title`, `updatedAt`.
Optional fields: `subtitle`, `url`, `startedAt`, `expiresAt`, `alert`, `icon`, `color`, `progress`, `countdownEnd`.

---

## Privacy & Licence

Everything runs 100% locally on your Mac — zero telemetry, zero network calls, zero microphone recording.
Released under the [MIT Licence](LICENSE).
