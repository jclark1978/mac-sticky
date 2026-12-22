#!/bin/bash
# Builds and installs Peel, a sticky notes app for the Mac menu bar.
# Run it again at any time to rebuild. Your notes are kept.
set -euo pipefail

if [ "$(uname)" != "Darwin" ]; then echo "This only runs on a Mac."; exit 1; fi
if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 13 ]; then echo "Peel needs macOS 13 or later."; exit 1; fi
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple's command line tools are needed first. Opening their installer now."
  echo "When it finishes, run this script again."
  xcode-select --install || true
  exit 1
fi

SRC="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Applications/Peel.app"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
BUILD="$WORK/Peel.app"
mkdir -p "$BUILD/Contents/MacOS" "$HOME/Applications"

cp "$SRC/Info.plist" "$BUILD/Contents/Info.plist"

echo "Building Peel..."
xcrun swiftc -swift-version 5 -parse-as-library -O \
  -target "$(uname -m)-apple-macos13.0" \
  -o "$BUILD/Contents/MacOS/Peel" "$SRC/Peel.swift"
codesign --force --sign - "$BUILD"

# Only replace the installed copy once the new build has succeeded.
pkill -f "$APP/Contents/MacOS/Peel" 2>/dev/null && sleep 1 || true
rm -rf "$APP"
mv "$BUILD" "$APP"
open "$APP"
echo "Done. Look for the note icon in your menu bar, then press it and drag down."
