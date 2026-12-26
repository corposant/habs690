#!/bin/bash
# Builds a signed, notarized Just 690.app for a GitHub release.
#
#   ./release.sh    -> build/Just690-<version>.zip, ready to attach to a release
#
# It builds one app for both Apple silicon and Intel, signs it with your
# Developer ID, sends it to Apple's notary service, staples the ticket, and
# zips it. A Mac that downloads the zip opens the app without a warning.
# One-time setup is in the README, under "Making a release".
#
# Keep a ${braces} around any variable followed by a non-ASCII character such
# as "…": macOS's bash 3.2 otherwise reads that byte as part of the name.
#
# Environment overrides:
#   SIGN_IDENTITY   signing certificate (default: "Developer ID Application")
#   NOTARY_PROFILE  notarytool keychain profile (default: "just690")
set -euo pipefail
cd "$(dirname "$0")"

OUT="build/release"
MIN_MACOS="12.0"   # keep in step with LSMinimumSystemVersion in Info.plist
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
PROFILE="${NOTARY_PROFILE:-just690}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
APP="$OUT/Just 690.app"
ZIP="build/Just690-$VERSION.zip"

# Captured first: with pipefail, grep -q closing the pipe early can make
# security fail with SIGPIPE and look like a missing certificate.
IDENTITIES="$(security find-identity -v -p codesigning)"
if ! grep -qF "$IDENTITY" <<<"$IDENTITIES"; then
  echo "No \"$IDENTITY\" certificate in your keychain."
  echo "See \"Making a release\" in the README for the one-time setup."
  exit 1
fi

rm -rf "$OUT"
mkdir -p "$OUT"

echo "Compiling for Apple silicon and Intel…"
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos$MIN_MACOS" Sources/*.swift -o "$OUT/Just690-$arch"
done
lipo -create "$OUT/Just690-arm64" "$OUT/Just690-x86_64" -output "$OUT/Just690"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$OUT/Just690" "$APP/Contents/MacOS/Just690"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

echo "Signing with ${IDENTITY}…"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "Sending to Apple's notary service (usually a minute or two)…"
ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
RESULT="$(xcrun notarytool submit "$OUT/notarize.zip" --keychain-profile "$PROFILE" --wait --output-format json)" || true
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
