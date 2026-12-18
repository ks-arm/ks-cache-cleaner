#!/bin/sh
# Build KS Cache Cleaner.app into ~/Applications and launch it.
set -e
cd "$(dirname "$0")"
APP="$HOME/Applications/KS Cache Cleaner.app"
VERSION=$(cat VERSION)
mkdir -p "$APP/Contents/MacOS"
# universal binary, runs on macOS 14+ (Apple Silicon + Intel)
for a in arm64 x86_64; do
  swiftc -O -parse-as-library -target $a-apple-macos14.0 *.swift -o "/tmp/cc-$a"
done
lipo -create /tmp/cc-arm64 /tmp/cc-x86_64 -output "$APP/Contents/MacOS/CacheCleaner"
mkdir -p "$APP/Contents/Resources"
cp AppIcon.icns "$APP/Contents/Resources/"   # made from icon-1024.png via iconutil
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.cachecleaner</string>
  <key>CFBundleName</key><string>KS Cache Cleaner</string>
  <key>CFBundleDisplayName</key><string>KS Cache Cleaner</string>
  <key>CFBundleExecutable</key><string>CacheCleaner</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>NSAppleEventsUsageDescription</key><string>Used to empty the Trash via Finder.</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
EOF
codesign --force -s - "$APP"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# Start at login (LaunchAgent; remove the plist to disable)
AGENT="$HOME/Library/LaunchAgents/local.cachecleaner.plist"
mkdir -p "$(dirname "$AGENT")"
cat > "$AGENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.cachecleaner</string>
  <key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-a</string><string>$APP</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
EOF
plutil -lint "$AGENT" >/dev/null

pkill -x CacheCleaner || true
open "$APP"
echo "OK: $APP"
