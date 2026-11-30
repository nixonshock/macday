#!/bin/bash
# Builds "Day Planner.app" and installs it into /Applications.
# Usage:  ./install.sh            build + install + launch
#         ./install.sh --no-install   just build into ./build
set -euo pipefail
cd "$(dirname "$0")"

if ! xcrun --find swift >/dev/null 2>&1; then
  echo "Swift isn't installed. Run this first, then re-run ./install.sh:"
  echo "    xcode-select --install"
  exit 1
fi

echo "▸ Compiling (first build takes a minute)…"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="build/Day Planner.app"
echo "▸ Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/DayPlanner" "$APP/Contents/MacOS/DayPlanner"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▸ Signing (local, ad-hoc)"
codesign --force --deep --sign - "$APP"

if [[ "${1:-}" == "--no-install" ]]; then
  echo "✓ Built: $APP"
  exit 0
fi

DEST="/Applications"
if [[ ! -w "$DEST" ]]; then
  DEST="$HOME/Applications"
  mkdir -p "$DEST"
fi
pkill -x DayPlanner 2>/dev/null || true
rm -rf "$DEST/Day Planner.app"
ditto "$APP" "$DEST/Day Planner.app"
echo "✓ Installed to $DEST/Day Planner.app"
open "$DEST/Day Planner.app"
