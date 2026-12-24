#!/bin/sh
# Build KS Cache Cleaner.app into ~/Applications (or $APP) and launch it. CI=1: build only.
set -e
cd "$(dirname "$0")"
APP="${APP:-$HOME/Applications/KS Cache Cleaner.app}"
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
  <key>NSRemovableVolumesUsageDescription</key><string>Used to measure and clear temp folders that were moved to another disk.</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
EOF
codesign --force -s - "$APP"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# Open-at-login is now SMAppService inside the app; remove the old LaunchAgent so it doesn't start twice.
OLD="$HOME/Library/LaunchAgents/local.cachecleaner.plist"
[ -f "$OLD" ] && { launchctl bootout "gui/$(id -u)/local.cachecleaner" 2>/dev/null || true; rm -f "$OLD"; }

[ -n "$CI" ] && { echo "OK: $APP"; exit 0; }   # CI: build only
pkill -x CacheCleaner || true
open "$APP"
echo "OK: $APP"
