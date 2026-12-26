#!/bin/bash
# Builds "Hypathia.app" next to this file and opens it.
set -euo pipefail
cd "$(dirname "$0")"
[ "$(uname)" = Darwin ] || { echo "This needs a Mac."; exit 1; }
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || { echo "This needs macOS 15 or later."; exit 1; }
xcode-select -p >/dev/null 2>&1 || { echo "Installing Apple's build tools. Run this again when that finishes."; xcode-select --install; exit 1; }
swift build -c release
APP="Hypathia.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Hypathia" "$APP/Contents/MacOS/"
cp web/index.html "$APP/Contents/Resources/"
cp Info.plist "$APP/Contents/"
codesign --force --sign - "$APP"
echo "Built $PWD/$APP"
if [ "${1:-}" != --no-open ]; then open "$APP"; fi
