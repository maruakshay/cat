#!/bin/sh
# Builds "Maitry.app" in this folder. Needs only Apple's Command Line Tools.
set -e
cd "$(dirname "$0")"
APP="Maitry.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx14.0" Sources/*.swift -o "$APP/Contents/MacOS/DesktopCat"
codesign --force --sign - "$APP"
echo "Built $APP"
