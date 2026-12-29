#!/bin/zsh -f
set -eu
umask 077
ROOT="${0:A:h}"
cd "$ROOT"

echo "=== 1. Generating Xcode project ==="
# Live Activity alerts need a sound and ActivityKit has no silent one. Must exist before xcodegen
# runs so that it is bundled with the app.
python3 -I -c 'import sys, wave
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(8000); w.writeframes(bytes(1600))' "$ROOT/App/Silence.wav"
xcodegen generate >/dev/null

echo "=== 2. Building MacIsland.app (macOS 27.3 SDK) ==="
xcodebuild -project MacIsland.xcodeproj -scheme MacIsland -configuration Release -derivedDataPath build CODE_SIGN_IDENTITY="-" CODE_SIGNING_ALLOWED=YES build >/tmp/mac-island-build.log 2>&1 || {
  tail -n 40 /tmp/mac-island-build.log
  exit 1
}

echo "=== 3. Installing ~/Applications/MacIsland.app & ~/.local/bin/mac-island ==="
APP="$HOME/Applications/MacIsland.app"
mkdir -p "$HOME/Applications" "$HOME/.local/bin" "$HOME/.mac-island/sources"

# Stop previous MacIsland gracefully so it ends its Live Activity before bundle replacement
pkill -TERM -x MacIsland 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8 9 10; do
  pgrep -x MacIsland >/dev/null 2>&1 || break
  sleep 0.2
done
pkill -KILL -x MacIsland 2>/dev/null || true

# Remove login agents left by builds that used a different bundle identifier
for OLD_PLIST in "$HOME"/Library/LaunchAgents/*.mac-island.plist(N); do
  launchctl bootout "gui/$(id -u)" "$OLD_PLIST" 2>/dev/null || true
  rm -f "$OLD_PLIST"
done

rm -rf "$APP" ~/Library/Logs/MacIsland.log
cp -R "$ROOT/build/Build/Products/Release/MacIsland.app" "$APP"
pkill -x MacIslandWidget 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R "$APP"

chmod +x "$ROOT/cli/mac-island"
ln -sf "$ROOT/cli/mac-island" "$HOME/.local/bin/mac-island"

echo "=== 4. Installing Login LaunchAgent ==="
PLIST="$HOME/Library/LaunchAgents/io.github.macisland.plist"
mkdir -p "$HOME/Library/LaunchAgents"
cat <<EOF > "$PLIST"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>io.github.macisland</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/open</string>
    <string>-a</string>
    <string>$HOME/Applications/MacIsland.app</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
EOF
launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
sleep 2

echo "=== 5. Live status ==="
cat ~/Library/Logs/MacIsland.log 2>/dev/null || echo "(waiting for first active item)"
echo "Installed $APP and $HOME/.local/bin/mac-island"
