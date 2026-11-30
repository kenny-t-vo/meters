#!/bin/sh
# swift test; with only the Command Line Tools, SwiftPM does not find their Swift Testing framework, so pass its folder
set -e
cd "$(dirname "$0")/.."
if [ -z "${METERS_STATE_DIR:-}" ]; then
  METERS_STATE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/meters-tests.XXXXXX")
  trap 'rm -rf "$METERS_STATE_DIR"' EXIT
fi
export METERS_STATE_DIR
fw=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
if [ -d "$fw/Testing.framework" ]; then
  # the clt can ship the foundation overlay binary without its swift module
  if [ ! -d "$fw/_Testing_Foundation.framework/Modules" ]; then
    set -- -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays "$@"
  fi
  swift test --disable-xctest -Xswiftc -F -Xswiftc "$fw" -Xlinker -F -Xlinker "$fw" -Xlinker -rpath -Xlinker "$fw" "$@"
else
  swift test "$@"
fi
/usr/bin/python3 -B scripts/test_hooks.py
