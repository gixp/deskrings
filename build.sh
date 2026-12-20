#!/bin/zsh
# Builds DeskRings.app into ~/Applications (or $1). Signs ad hoc.
set -e
cd "$(dirname "$0")"
APP="${1:-$HOME/Applications/DeskRings.app}"
mkdir -p build "$APP/Contents/MacOS"
swiftc -O -swift-version 5 -target arm64-apple-macos26.0 Sources/*.swift -o build/DeskRings
cp build/DeskRings "$APP/Contents/MacOS/DeskRings"
cp Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --identifier local.deskrings -s - "$APP"
echo "built $APP"
