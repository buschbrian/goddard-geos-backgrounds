#!/bin/zsh
# Tests the optimized build, which is what ships.
set -euo pipefail
cd "${0:A:h}"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
swift test -c release -Xswiftc -enable-testing --scratch-path .build/tests
