#!/bin/zsh
# Tests the optimized build, which is what ships.
set -euo pipefail
cd "${0:A:h}"
xcode=/Applications/Xcode.app/Contents/Developer
[[ -d $xcode ]] && export DEVELOPER_DIR=${DEVELOPER_DIR:-$xcode}
swift test -c release -Xswiftc -enable-testing --scratch-path .build/tests
