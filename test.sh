#!/bin/zsh
# Tests the optimized build, which is what ships. Builds once, then runs a few tests in each of several processes,
# because most need the main thread and would wait for one another.
# ./test.sh --filter NAME runs only those, in one process.
set -euo pipefail
cd "${0:A:h}"
xcode=/Applications/Xcode.app/Contents/Developer
[[ -d $xcode ]] && export DEVELOPER_DIR=${DEVELOPER_DIR:-$xcode}
how=(-c release -Xswiftc -enable-testing --scratch-path .build/tests)
(( $# )) && exec swift test $how "$@"

swift build --build-tests $how
tests=(${(f)"$(swift test list --skip-build $how)"})
logs=$(mktemp -d)
trap 'rm -rf $logs' EXIT
print -l ${tests%%\(*} | xargs -n 4 -P 8 zsh -c '
  log=$(mktemp $0/XXXXXX)
  names=${(j:|:)@#*.}
  swift test --skip-build --ignore-lock '"$how"' --filter "\\.($names)\\(" >$log 2>&1 || { cat $log; touch $0/failed; }
' $logs || touch $logs/failed

# Every test must have run, whatever the processes said.
ran=$(cat /dev/null $logs/*(.N) | sed -nE 's/.*Test run with ([0-9]+) tests? .* passed .*/\1/p' | awk '{ n += $1 } END { print n + 0 }')
# Tests that need NASA's server or a measurement are skipped unless asked for, and the total above counts them.
skipped=$(cat /dev/null $logs/*(.N) | grep -cE "Test .*\\(\\) skipped" || true)
print "$((ran - skipped)) of $#tests tests passed, $skipped skipped"
[[ ! -e $logs/failed && $#tests -gt 0 && $ran -eq $#tests ]]
