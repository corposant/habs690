#!/bin/bash
# Builds "Habs690.app" from Sources/, tests the score logic, and installs it
# into ~/Applications.
#
#   ./build.sh              build, test, install and launch
#   ./build.sh --no-install build and test only (output stays in build/)
set -euo pipefail
cd "$(dirname "$0")"

APP="$HOME/Applications/Habs690.app"
OUT="build"
INSTALL=yes
[ "${1:-}" = "--no-install" ] && INSTALL=no

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Swift compiler not found. Install Apple's Command Line Tools first:"
  echo "    xcode-select --install"
  exit 1
fi

mkdir -p "$OUT"
echo "Compiling…"
swiftc -O Sources/*.swift -o "$OUT/Habs690"

# Test the score logic (wording, which game is shown, refresh timing, feed
# fallback) against built-in sample data, then ask the real NHL feeds once.
echo
echo "Self-test:"
SELFTEST=passed
"$OUT/Habs690" --selftest || SELFTEST=FAILED
echo
echo "Live feed check (what the display would show right now):"
LIVECHECK=passed
"$OUT/Habs690" --livecheck || LIVECHECK=FAILED
echo
echo "Self-test $SELFTEST, live feed check $LIVECHECK."

if [ "$INSTALL" = no ]; then
  [ "$SELFTEST" = passed ]   # exit status reflects the self-test
  exit
fi

pkill -x Habs690 2>/dev/null || true
pkill -x TSN690 2>/dev/null || true   # the gadget under its old name
mkdir -p "$APP/Contents/MacOS"
cp "$OUT/Habs690" "$APP/Contents/MacOS/Habs690"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

echo "Installed: $APP"
open "$APP"
