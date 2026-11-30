#!/bin/sh
# builds Meters, puts it in ~/Applications, links ~/.local/bin/meters to the command inside it, and (re)starts it
# through LaunchServices: started from an agent's shell instead, macOS files its menu bar item under that agent's app
set -e
cd "$(dirname "$0")/.."
scripts/build.sh
pkill -x MetersApp 2>/dev/null || true
mkdir -p "$HOME/Applications" "$HOME/.local/bin"
rm -rf "$HOME/Applications/Meters.app"
cp -R build/Meters.app "$HOME/Applications/Meters.app"
ln -sf "$HOME/Applications/Meters.app/Contents/MacOS/meters" "$HOME/.local/bin/meters"
open "$HOME/Applications/Meters.app"
echo "installed ~/Applications/Meters.app and ~/.local/bin/meters"
