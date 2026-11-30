#!/bin/sh
# screenshots of the real panel, light and dark, into DIR; further arguments go to the app (--demo for the sample
# numbers, --backdrop for a plain background); needs an unlocked screen and screen-recording access for the shell
set -e
dir="${1:?usage: scripts/shots.sh DIR [app arguments]}"
shift
mkdir -p "$dir"
cd "$(dirname "$0")/.."
for mode in light dark; do
  pkill -x MetersApp 2>/dev/null || true
  sleep 1
  log="$dir/.open-$mode.log"
  : > "$log"
  open -n build/Meters.app --stdout "$log" --args --open --appearance "$mode" "$@"
  i=0
  until grep -q panel-rect "$log" || [ $i -ge 60 ]; do sleep 0.5; i=$((i + 1)); done
  sleep 6   # the first read of every plan takes about 4 s
  rect=$(grep panel-rect "$log" | tail -1 | cut -d' ' -f2)
  clean=$(grep panel-clean "$log" | tail -1 | cut -d' ' -f2)
  item=$(grep status-item "$log" | tail -1 | cut -d' ' -f2)
  screencapture -x -R "$rect" "$dir/panel-$mode.png"
  screencapture -x -R "$clean" "$dir/panel-$mode-clean.png"
  [ -n "$item" ] && screencapture -x -R "$item" "$dir/menubar-$mode.png"
  rm -f "$log"
done
pkill -x MetersApp 2>/dev/null || true
if [ -d "$HOME/Applications/Meters.app" ]; then open "$HOME/Applications/Meters.app"; else open -n build/Meters.app; fi
echo "screenshots in $dir"
