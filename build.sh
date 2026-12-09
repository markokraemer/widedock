#!/bin/bash
# Builds WideDock.app and installs it to ~/Applications. Usage: ./build.sh [--run]
set -euo pipefail
cd "$(dirname "$0")"

APP=build/WideDock.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"

xcrun swiftc -O -swift-version 5 -parse-as-library \
  -target "$(uname -m)-apple-macos14.0" \
  -o "$APP/Contents/MacOS/WideDock" Sources/*.swift

codesign --force --sign - --identifier ai.kortix.widedock "$APP"

pkill -x WideDock 2>/dev/null && sleep 0.5 || true
mkdir -p ~/Applications
rm -rf ~/Applications/WideDock.app
cp -R "$APP" ~/Applications/WideDock.app
echo "Installed ~/Applications/WideDock.app"

if [[ "${1:-}" == "--run" ]]; then open ~/Applications/WideDock.app; fi
