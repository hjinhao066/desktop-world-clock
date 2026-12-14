#!/bin/bash
set -euo pipefail
DMG_URL="https://github.com/hjinhao066/desktop-world-clock/releases/latest/download/WorldClock-macOS.dmg"
TMP_DMG="/tmp/WorldClock-macOS-$$.dmg"
MOUNT="/tmp/WorldClock-mount-$$"

echo "Downloading WorldClock for macOS..."
curl -fL "$DMG_URL" -o "$TMP_DMG"
hdiutil attach "$TMP_DMG" -nobrowse -readonly -mountpoint "$MOUNT" >/dev/null
pkill -x WorldClock 2>/dev/null || true
if [ -d "/Applications/WorldClock.app" ]; then
  mv "/Applications/WorldClock.app" "/tmp/WorldClock.app.old-$$"
fi
cp -R "$MOUNT/WorldClock.app" "/Applications/WorldClock.app"
hdiutil detach "$MOUNT" >/dev/null || true
rm -f "$TMP_DMG"
xattr -cr "/Applications/WorldClock.app" 2>/dev/null || true
open "/Applications/WorldClock.app"
echo "Installed to /Applications/WorldClock.app and launched."
