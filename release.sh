#!/bin/bash
# Builds a signed, notarized Habs690.app for a GitHub release.
#
#   ./release.sh    -> build/Habs690-<version>.zip, ready to attach to a release
#
# It builds one app for both Apple silicon and Intel, signs it with your
# Developer ID, sends it to Apple's notary service, staples the ticket, and
# zips it. A Mac that downloads the zip opens the app without a warning.
# One-time setup is in the README, under "Making a release".
#
# Environment overrides:
#   SIGN_IDENTITY   signing certificate (default: "Developer ID Application")
#   NOTARY_PROFILE  notarytool keychain profile (default: "habs690")
set -euo pipefail
cd "$(dirname "$0")"

OUT="build/release"
MIN_MACOS="12.0"   # keep in step with LSMinimumSystemVersion in Info.plist
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
PROFILE="${NOTARY_PROFILE:-habs690}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
APP="$OUT/Habs690.app"
ZIP="build/Habs690-$VERSION.zip"

if ! security find-identity -v -p codesigning | grep -q "$IDENTITY"; then
  echo "No \"$IDENTITY\" certificate in your keychain."
  echo "See \"Making a release\" in the README for the one-time setup."
  exit 1
fi

rm -rf "$OUT"
mkdir -p "$OUT"

echo "Compiling for Apple silicon and Intel…"
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos$MIN_MACOS" Sources/*.swift -o "$OUT/Habs690-$arch"
done
lipo -create "$OUT/Habs690-arm64" "$OUT/Habs690-x86_64" -output "$OUT/Habs690"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$OUT/Habs690" "$APP/Contents/MacOS/Habs690"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# No custom Finder icon here, unlike build.sh: it is an extra file with a
# resource fork, which a signed, notarized app can't carry.

echo "Signing with $IDENTITY…"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "Sending to Apple's notary service (usually a minute or two)…"
ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
RESULT="$(xcrun notarytool submit "$OUT/notarize.zip" --keychain-profile "$PROFILE" --wait --output-format json)"
if ! echo "$RESULT" | grep -Eq '"status" *: *"Accepted"'; then
  echo "Notarization did not succeed:"
  echo "$RESULT"
  ID="$(echo "$RESULT" | sed -nE 's/.*"id" *: *"([^"]+)".*/\1/p')"
  [ -n "$ID" ] && echo "Details: xcrun notarytool log $ID --keychain-profile $PROFILE"
  exit 1
fi

xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"

rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
echo "Ready: $ZIP"
echo "Attach it to a GitHub release."
