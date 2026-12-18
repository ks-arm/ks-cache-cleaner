#!/bin/sh
# Package ~/Applications/KS Cache Cleaner.app into "dist/KS-Cache-Cleaner-<version>.dmg" (run ./build.sh first).
set -e
cd "$(dirname "$0")"
APP="${APP:-$HOME/Applications/KS Cache Cleaner.app}"
DMG="dist/KS-Cache-Cleaner-$(cat VERSION).dmg"   # no spaces: GitHub renames them
[ -d "$APP" ] || { echo "Run ./build.sh first"; exit 1; }
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"   # drag-to-install target
mkdir -p dist
rm -f "$DMG"
hdiutil create -volname "KS Cache Cleaner" -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null
hdiutil verify "$DMG" >/dev/null 2>&1
(cd dist && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")   # bare name so -c works after download
rm -rf "$STAGE"
echo "OK: $(pwd)/$DMG"
