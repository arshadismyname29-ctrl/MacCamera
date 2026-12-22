#!/bin/bash
# Builds build/Camera.app. Needs only Apple's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Camera.app
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macosx14.0 Sources/*.swift -o "$APP/Contents/MacOS/Camera" &
COMPILE=$!
# The icon is only redrawn when its script changes.
if [ ! -f build/AppIcon.icns ] || [ make-icon.swift -nt build/AppIcon.icns ]; then
  mkdir -p build/AppIcon.iconset
  swift make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
wait $COMPILE
cp build/AppIcon.icns "$APP/Contents/Resources/"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $APP"
