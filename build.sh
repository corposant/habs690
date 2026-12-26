#!/bin/bash
# Builds Just 690.app from Sources/ and installs it into ~/Applications.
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
swiftc -O -target "$(uname -m)-apple-macos$MIN_MACOS" Sources/*.swift -o "$OUT/Just690"

[ "$MODE" = "--no-install" ] && { echo "Built: $OUT/Just690"; exit; }
[ "$MODE" = "--test" ] && exec "$OUT/Just690" --selftest

APP="$HOME/Applications/Just 690.app"
pkill -x Just690 2>/dev/null || true

# The app used to be called Habs690. Quit it and move it to the Trash, so
# there aren't two gadgets. Just 690 picks up its settings on first launch.
OLD="$HOME/Applications/Habs690.app"
if [ -d "$OLD" ]; then
  pkill -x Habs690 2>/dev/null || true
  if mv "$OLD" "$HOME/.Trash/Habs690 $(date +%Y-%m-%d-%H%M%S).app"; then
    echo "Moved the old Habs690.app to the Trash."
  else
    echo "Could not move $OLD to the Trash. Please delete it yourself."
  fi
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$OUT/Just690" "$APP/Contents/MacOS/Just690"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
touch "$APP"   # nudge Finder to pick up a changed icon

echo "Installed: $APP"
open "$APP"
