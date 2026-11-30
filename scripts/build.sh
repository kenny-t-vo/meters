#!/bin/sh
# builds build/Meters.app: the menu bar app, with the meters command beside it in Contents/MacOS, ad-hoc signed
set -e
cd "$(dirname "$0")/.."
swift build -c release --product MetersApp
swift build -c release --product meters
rm -rf build/Meters.app
mkdir -p build/Meters.app/Contents/MacOS
cp .build/release/MetersApp .build/release/meters build/Meters.app/Contents/MacOS/
cp Resources/Info.plist build/Meters.app/Contents/Info.plist
codesign --force --sign - build/Meters.app
echo "built build/Meters.app"
