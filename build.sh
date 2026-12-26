#!/bin/bash
# Builds Habs690.app from Sources/ and installs it into ~/Applications.
#
#   ./build.sh              build, install and launch
#   ./build.sh --no-install build only (the binary stays in build/)
#   ./build.sh --test       build, then check the game clock against real past games
set -euo pipefail
cd "$(dirname "$0")"

OUT="build"
MIN_MACOS="12.0"   # keep in step with LSMinimumSystemVersion in Info.plist
MODE="${1:-}"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Swift compiler not found. Install Apple's Command Line Tools first:"
  echo "    xcode-select --install"
  exit 1
fi

mkdir -p "$OUT"
echo "Compiling…"
swiftc -O -target "$(uname -m)-apple-macos$MIN_MACOS" Sources/*.swift -o "$OUT/Habs690"

[ "$MODE" = "--no-install" ] && { echo "Built: $OUT/Habs690"; exit; }
[ "$MODE" = "--test" ] && exec "$OUT/Habs690" --selftest

APP="$HOME/Applications/Habs690.app"
pkill -x Habs690 2>/dev/null || true
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$OUT/Habs690" "$APP/Contents/MacOS/Habs690"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Earlier builds stamped a custom icon on the app. Remove it and its Finder
# flag, or it would hide the bundled icon and block signing.
rm -f "$APP/Icon"$'\r'
xattr -d com.apple.FinderInfo "$APP" 2>/dev/null || true
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
touch "$APP"   # nudge Finder to pick up a changed icon

echo "Installed: $APP"
open "$APP"
