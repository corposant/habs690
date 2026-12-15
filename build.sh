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
rm -f "$APP/Icon"$'\r'   # a custom icon from an earlier build would block signing
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

# Stamp the bare logo on as a custom icon, so Finder and the Dock show it in
# its own shape instead of on a rounded-square plate. Done after signing,
# because the custom icon is an extra file in the bundle.
"$OUT/Habs690" --seticon Resources/AppIcon.png "$APP" || true
touch "$APP"   # nudge Finder to pick up a changed icon

echo "Installed: $APP"
open "$APP"
