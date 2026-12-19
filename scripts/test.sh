#!/bin/bash
# Runs the tests. Same as `swift test`, plus a workaround: with only the command line tools
# installed, the Swift Testing macros aren't found when the project's path contains a space.
set -euo pipefail
cd "$(dirname "$0")/.."

options=(--scratch-path .build/tests)
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [[ -d "$plugins" ]]; then
  options+=(-Xswiftc -plugin-path -Xswiftc "$plugins")
fi
swift test "${options[@]}" "$@"
