#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1

BUILD="$ROOT/build/mac-release"
APP="$BUILD/WorldClock.app"
DMG_STAGE="$BUILD/dmg-stage"
DMG_OUT="$ROOT/dist/WorldClock-macOS.dmg"
mkdir -p "$BUILD" "$ROOT/dist"

# 1. Generate AppIcon.icns
ICONSET="$BUILD/AppIcon.iconset"
mkdir -p "$ICONSET"
swift macos/make_icon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$BUILD/AppIcon.icns"

# 2. Compile Universal Binary (arm64 + x86_64)
SRCS=(macos/Core.swift macos/ClockViews.swift macos/SettingsView.swift macos/App.swift macos/Tests.swift)
swiftc -O -parse-as-library -target arm64-apple-macosx14.0 "${SRCS[@]}" -o "$BUILD/WorldClock-arm64"
swiftc -O -parse-as-library -target x86_64-apple-macosx14.0 "${SRCS[@]}" -o "$BUILD/WorldClock-x86_64"
lipo -create "$BUILD/WorldClock-arm64" "$BUILD/WorldClock-x86_64" -output "$BUILD/WorldClock"

# 3. Assemble .app bundle
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/WorldClock" "$APP/Contents/MacOS/WorldClock"
cp "$BUILD/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/shared/cities-catalog.json" "$APP/Contents/Resources/cities-catalog.json"

cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.jinhao.worldclock</string>
<key>CFBundleName</key><string>WorldClock</string>
<key>CFBundleDisplayName</key><string>WorldClock</string>
<key>CFBundleExecutable</key><string>WorldClock</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.0</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHumanReadableCopyright</key><string>WorldClock Desktop Widget</string>
</dict></plist>
PL

codesign --force --deep --sign - "$APP"

# 4. Run self-tests on compiled binary
"$APP/Contents/MacOS/WorldClock" --test

# 5. Create distributable DMG
TS="$(date +%Y%m%d-%H%M%S)"
STAGE="$BUILD/dmg-stage-$TS"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/WorldClock.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/README.txt" <<TXT
WorldClock Desktop Widget (macOS 14+, Apple Silicon & Intel)

Install:
1. Drag WorldClock.app into the Applications folder.
2. First launch: Right-click WorldClock.app in Applications -> Open -> click Open.
   (If macOS still blocks it: System Settings -> Privacy & Security -> Open Anyway.)
3. Click the globe icon in the menu bar or right-click the widget to choose cities.
TXT

TMP_DMG="$BUILD/WorldClock-macOS-$TS.dmg"
hdiutil create -volname "WorldClock" -srcfolder "$STAGE" -ov -format UDZO "$TMP_DMG"
mv "$TMP_DMG" "$DMG_OUT"
echo "Built Universal App: $APP"
echo "Built DMG: $DMG_OUT"
lipo -info "$APP/Contents/MacOS/WorldClock"
