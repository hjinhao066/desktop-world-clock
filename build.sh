#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")" || exit 1

bash macos/build-mac.sh

APP="$HOME/Applications/WorldClock.app"
BACKUP=".backup/WorldClock.app.bak-$(date +%Y%m%d-%H%M%S)"
if [ -d "$APP" ]; then
  mkdir -p .backup
  mv "$APP" "$BACKUP"
fi

cp -R "build/mac-release/WorldClock.app" "$APP"
codesign --force --deep --sign - "$APP"

PLIST="$HOME/Library/LaunchAgents/com.jinhao.worldclock.plist"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.jinhao.worldclock</string>
<key>ProgramArguments</key><array><string>$APP/Contents/MacOS/WorldClock</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>ProcessType</key><string>Interactive</string>
</dict></plist>
PL

DOMAIN="gui/$(id -u)"
launchctl bootout "$DOMAIN/com.jinhao.worldclock" 2>/dev/null || true
pkill -x WorldClock 2>/dev/null || true
for i in 1 2 3 4 5 6 7 8 9 10; do
  launchctl bootstrap "$DOMAIN" "$PLIST" 2>/dev/null && break
  sleep 0.5
done
launchctl print "$DOMAIN/com.jinhao.worldclock" >/dev/null
echo "Updated and restarted $APP"
