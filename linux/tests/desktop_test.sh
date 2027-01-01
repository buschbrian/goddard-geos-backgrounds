#!/bin/bash
# Runs the program under a headless sway, as a person would have it: desktop_test.sh PROGRAM
# GEOS_DATA may name a data folder to show. PICTURES may name a folder to leave pictures in.
set -euo pipefail
program=$(realpath "$1")
for tool in sway swaymsg grim jq; do command -v $tool >/dev/null || { echo "needs $tool"; exit 77; }; done
work=$(mktemp -d)
trap 'kill $(jobs -p) 2>/dev/null || true; wait 2>/dev/null || true; rm -rf "$work"' EXIT
source "$(dirname "$0")/headless.sh"
export XDG_DATA_HOME=${GEOS_DATA:-$work/data}
pictures=${PICTURES:-$work/pictures}
mkdir -p "$pictures"

fail() { echo "FAILED: $*" >&2; "$program" status --json >&2 || true; cat "$work/program.log" >&2; exit 1; }
geos() { "$program" "$@"; }
status() { geos status --json | jq -r "$1"; }
ticks() { awk '{ print $14 + $15 }' "/proc/$pid/stat"; }
# CPU over two seconds, in clock ticks of 10 ms.
spent() { local a; a=$(ticks); pause 2; echo $(($(ticks) - a)); }
layer() {
  swaymsg -rt get_outputs | jq -r --arg o "$1" '.[] | select(.name == $o) | .layer_shell_surfaces[] | select(.namespace == "goddard-geos-backgrounds")
    | "\(.layer) \(.extent.width)x\(.extent.height)+\(.extent.x)+\(.extent.y)"'
}
run() { "$program" >"$work/program.log" 2>&1 & pid=$!; }

start_sway || { echo "sway did not start"; exit 1; }
if geos status 2>/dev/null; then fail "a command without a program must fail"; fi
geos watch >"$work/watch.log" &
run
until_true 'grep -qx drawing "$work/watch.log"' || fail "nothing was drawn"
pass "draws, and says so"

[[ $(layer HEADLESS-1) == "background 1920x1080+0+0" ]] || fail "the surface is $(layer HEADLESS-1)"
[[ $(status '.screens[0] | "\(.width)x\(.height)@\(.scale)"') == 1920x1080@1 ]] || fail "size at scale 1"
pause 3
grim -o HEADLESS-1 "$pictures/scale-1.png"
pass "fills the background layer at scale 1"

"$program" 2>"$work/second.log" || fail "a second copy must leave quietly"
grep -q "already running" "$work/second.log" || fail "a second copy must say why it leaves"
[[ $(swaymsg -rt get_outputs | jq '[.[].layer_shell_surfaces[]] | length') == 1 ]] || fail "a second copy changed the first"
pass "one copy"

swaymsg -q output HEADLESS-1 scale 1.5
until_true '[[ $(status ".screens[0] | \"\(.width)x\(.height)@\(.scale)\"") == 1280x720@1.5 ]]' || fail "size at scale 1.5"
[[ $(layer HEADLESS-1) == "background 1280x720+0+0" ]] || fail "the surface at 1.5 is $(layer HEADLESS-1)"
pause 1
grim -o HEADLESS-1 "$pictures/scale-1.5.png"
pass "fills it at scale 1.5"

swaymsg -q create_output
until_true '[[ $(status ".screens | length") == 2 ]]' || fail "a new output has no background"
until_true '[[ $(layer HEADLESS-2) == background* ]]' || fail "the surface on the new output is $(layer HEADLESS-2)"
swaymsg -q output HEADLESS-2 unplug
until_true '[[ $(status ".screens | length") == 1 ]]' || fail "a removed output is still there"
before=$(status '.screens[0].frames')
until_true '(( $(status ".screens[0].frames") > before + 5 ))' || fail "the first screen stopped"
pass "an output came and went"
swaymsg -q output HEADLESS-1 unplug
until_true '[[ $(status ".screens | length") == 0 ]]' || fail "screens without an output"
swaymsg -q create_output
until_true '[[ $(status ".screens | length") == 1 ]] && (( $(status ".screens[0].frames") > 5 ))' || fail "nothing after all outputs were gone"
pass "survives having no output at all"

geos layer dust; geos theme day; geos colors neon; geos globe outlines; geos from north; geos places off; geos borders off; geos speed fast
[[ $(status '"\(.layer) \(.theme) \(.colors) \(.globe) \(.from) \(.places) \(.borders) \(.secondsPerDay)"') == "dust day neon outlines north false false 2" ]] || fail "commands"
pause 3
grim "$pictures/day.png"
if geos layer cheese 2>/dev/null; then fail "a wrong name must fail"; fi
pass "obeys commands"

echo "CPU in 2 seconds, in 10 ms: moving $(spent)"
geos pause
pause 1
paused=$(spent)
echo "paused $paused"
((paused <= 1)) || fail "it works while paused"
geos theme night
pause 1
grim "$pictures/paused-night.png"
geos resume
if command -v foot >/dev/null; then
  foot -o colors-dark.alpha=1 sleep 1000 >/dev/null 2>&1 &
  window=$!
  until_true '[[ $(swaymsg -rt get_tree | jq "[.. | objects | select(.app_id? == \"foot\")] | length") == 1 ]]' || fail "no window to cover it with"
  pause 2
  covered=$(spent)
  echo "covered $covered"
  ((covered <= 1)) || fail "it works while covered"
  [[ $(status '.screens[0].drawing') == false ]] || fail "covered, it says that it draws"
  before=$(status '.screens[0].frames')
  kill $window
  until_true '(( $(status ".screens[0].frames") > before + 5 ))' || fail "it did not go on"
  pass "rests while paused and while covered, and goes on"
fi

kill -9 "$pid"
until_true '[[ $(tail -n 1 "$work/watch.log") == gone ]]' || fail "a crash was not noticed"
run
until_true '[[ $(tail -n 1 "$work/watch.log") == drawing ]]' || fail "it did not come back after a crash"
[[ $(status .layer) == dust ]] || fail "the settings were not kept"
geos quit
wait "$pid" || fail "it quit with $?"
until_true '[[ $(tail -n 1 "$work/watch.log") == gone ]]' || fail "quitting was not noticed"
pass "a crash and a quit are noticed"
if grep -iE "warning|error|critical" "$work/program.log"; then fail "its log has complaints"; fi
