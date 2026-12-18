#!/bin/sh
# Package ~/Applications/KS Cache Cleaner.app into "dist/KS Cache Cleaner <version>.dmg" (run ./build.sh first).
set -e
cd "$(dirname "$0")"
APP="$HOME/Applications/KS Cache Cleaner.app"
DMG="dist/KS Cache Cleaner $(cat VERSION).dmg"
[ -d "$APP" ] || { echo "Run ./build.sh first"; exit 1; }
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"   # drag-to-install target
mkdir -p dist
rm -f "$DMG"
hdiutil create -volname "KS Cache Cleaner" -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null
hdiutil verify "$DMG" >/dev/null 2>&1
shasum -a 256 "$DMG" > "$DMG.sha256"
rm -rf "$STAGE"
echo "OK: $(pwd)/$DMG"
