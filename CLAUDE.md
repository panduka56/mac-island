# Mac-Island — Claude / Agent Operating Brief

- **Purpose:** Standalone native macOS 27.3+ `ActivityKit` + `WidgetKit` Dynamic Island hub for MacBook Pro.
- **Stack:** Pure Swift 6 + SwiftUI + `ActivityKit` + `WidgetKit` + `SQLite3`, generated via `xcodegen` (`project.yml`), built with Xcode `macosx27.3` SDK.
- **Key constraints:**
  - Never run a persistent HTTP server or polling loop; use kernel `DispatchSource` watchers on `~/.t3/userdata` (read-only SQLite) and `~/.mac-island/sources/` (pluggable JSON drops).
  - Keep `.leading` / `.trailing` in `DynamicIsland` compact (icon + count only) so nothing ever gets clipped by the MacBook Pro XDR webcam cutout or top corners; put all readable text and multi-item cards in `.bottom` below the webcam.
  - Ad-hoc local signing (`CODE_SIGN_IDENTITY="-"`) works on macOS 27.3.1 when `Activity.request()` briefly activates foreground, then returns to `.accessory` background mode; subsequent `activity.update()` calls run silently in the background.
  - Never write secrets or private personal figures into `~/.mac-island/sources/*.json` or logs.
- **Build & deploy:** `./build.sh` compiles, installs `~/Applications/MacIsland.app`, installs `~/.local/bin/mac-island`, and refreshes `~/Library/LaunchAgents/io.github.macisland.plist`.
