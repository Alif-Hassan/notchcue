#!/bin/zsh
# Packages build/NotchCue.app into build/NotchCue-<version>.dmg with a drag-to-Applications layout.
# Usage: ./make_dmg.sh   (run ./build.sh first)
set -e
cd "$(dirname "$0")"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" build/NotchCue.app/Contents/Info.plist)
DMG="build/NotchCue-$VERSION.dmg"
STAGE=$(mktemp -d)
ditto build/NotchCue.app "$STAGE/NotchCue.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "NotchCue" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
if [[ -n "$SIGN_ID" && "$SIGN_ID" != "-" && "$SIGN_ID" != "NotchCue Local Signing" ]]; then
  codesign --sign "$SIGN_ID" --timestamp "$DMG"
fi
echo "Built $DMG"
