#!/bin/bash
# Builds NotchCue.app (universal: Apple Silicon + Intel) into ./build.
# Usage: ./build.sh [--install]
# SWIFT_FLAGS="-D NOTCHCUE_TEST" adds the test hooks (notchcue://set, notchcue://dump).
#
# Signing: SIGN_ID picks the identity. Unset, it uses a local identity named
# "NotchCue Local Signing" if one exists (keeps the microphone permission across
# rebuilds), otherwise ad hoc. For a Developer ID build:
#   SIGN_ID="Developer ID Application: Your Name (TEAMID)" ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

APP="build/NotchCue.app"
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" Info.plist)
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/NotchCue.iconset

echo "Compiling…"
for ARCH in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -parse-as-library ${SWIFT_FLAGS:-} \
    -target "$ARCH-apple-macos14.0" \
    Sources/*.swift \
    -o "build/NotchCue-$ARCH"
done
lipo -create build/NotchCue-arm64 build/NotchCue-x86_64 -output "$APP/Contents/MacOS/NotchCue"
rm build/NotchCue-arm64 build/NotchCue-x86_64

cp Info.plist "$APP/Contents/Info.plist"

echo "Drawing icon…"
xcrun swiftc -O Tools/MakeIcon.swift -o build/makeicon
build/makeicon build/icon_1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon_1024.png --out "build/NotchCue.iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d build/icon_1024.png --out "build/NotchCue.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns build/NotchCue.iconset -o "$APP/Contents/Resources/NotchCue.icns"
rm -rf build/NotchCue.iconset build/makeicon

LOCAL_ID="NotchCue Local Signing"
if [[ -z "${SIGN_ID:-}" ]]; then
  if security find-identity -v -p codesigning | grep -q "\"$LOCAL_ID\""; then
    SIGN_ID="$LOCAL_ID"
  else
    SIGN_ID="-"
  fi
fi
if [[ "$SIGN_ID" == "-" ]]; then
  echo "Signing (ad hoc)…"
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
elif [[ "$SIGN_ID" == "$LOCAL_ID" ]]; then
  echo "Signing with $LOCAL_ID…"
  codesign --force --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$APP"
else
  echo "Signing with $SIGN_ID (hardened runtime)…"
  codesign --force --options runtime --timestamp --entitlements NotchCue.entitlements \
    --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$APP"
fi

if [[ "${1:-}" == "--install" ]]; then
  pkill -x NotchCue 2>/dev/null || true
  rm -rf /Applications/NotchCue.app
  ditto "$APP" /Applications/NotchCue.app
  open /Applications/NotchCue.app
  echo "Installed to /Applications/NotchCue.app"
fi
echo "Built $APP"
