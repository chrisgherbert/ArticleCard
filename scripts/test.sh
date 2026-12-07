#!/bin/bash
# Runs the unit tests. With full Xcode this is just `swift test`. With only the Command Line
# Tools installed, the Swift Testing framework is not on the default search path, so add it.
set -euo pipefail
cd "$(dirname "$0")/.."
DEV="$(xcode-select -p)"
if [[ "$DEV" == *CommandLineTools* ]]; then
  FW="$DEV/Library/Developer/Frameworks"
  LIB="$DEV/Library/Developer/usr/lib"
  exec swift test -Xswiftc -F -Xswiftc "$FW" -Xswiftc -I -Xswiftc "$LIB" -Xswiftc -L -Xswiftc "$LIB" \
    -Xlinker -F -Xlinker "$FW" -Xlinker -rpath -Xlinker "$FW" -Xlinker -rpath -Xlinker "$LIB" "$@"
else
  exec swift test "$@"
fi
