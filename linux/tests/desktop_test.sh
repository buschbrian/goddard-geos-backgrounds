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
run() { "$program" >"$work/program.log" 2>&1 & pid=$!; }

start_sway || { echo "sway did not start"; exit 1; }
# So deep that there is room for the former name and not for the new one.
deep=$work
while ((${#deep} < 3900)); do deep+=/$(printf 'd%.0s' {1..150}); done
deep+=/$(head -c $((4068 - ${#deep} - 1)) /dev/zero | tr '\0' d)
mkdir -p "$deep/goddard-geos-backgrounds"
code=0
XDG_DATA_HOME=$deep timeout -s KILL 45 "$program" 2>"$work/deep.log" || code=$?
[[ $code == 73 ]] && grep -q "Cannot rename $deep/goddard-geos-backgrounds to $deep/geos-visualization-background: " "$work/deep.log" || fail "a folder that cannot be renamed ended it with $code"
pass "a folder of the former name that cannot be renamed has an exit code of its own"
# What it asks of the compositor, once, as the log of every message would count as its own work later.
WAYLAND_DEBUG=client "$program" >"$work/wire.log" 2>&1 & pid=$!
until_true 'grep -q "zwlr_layer_surface_v1.*ack_configure" "$work/wire.log"' || fail "no layer surface"
geos quit
wait "$pid"
wire() { grep -qE "$1" "$work/wire.log" || { grep -E "layer_s|region" "$work/wire.log" | head -20; fail "$2"; }; }
# Layer 0 is the background. Every edge is 15, no keyboard is 0, and an input region without a rectangle lets all clicks through.
wire 'get_layer_surface\(.*, 0, "geos-visualization-background"\)' "it is not on the background layer"
wire 'set_exclusive_zone\(-1\)' "it makes room for bars"
wire 'set_anchor\(15\)' "it is not held by every edge"
wire 'zwlr_layer_surface_v1.*configure\([0-9]+, 1920, 1080\)' "it does not fill the screen"
# A region that nothing was added to, or clicks would stop at it.
awk 'match($0, /new id wl_region[#@][0-9]+/) { id = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", id); added[id] = 0 }
     match($0, /wl_region[#@][0-9]+\.add\(/) { id = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", id); added[id]++ }
     match($0, /set_input_region\(wl_region[#@][0-9]+/) { id = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", id); told++; if (!(id in added) || added[id]) bad = 1 }
     END { exit bad || !told }' "$work/wire.log" || fail "its input region is not empty"
if grep -qE 'set_keyboard_interactivity\([12]\)' "$work/wire.log"; then fail "it takes the keyboard"; fi
wire 'set_input_region\(wl_region' "it takes clicks"
pass "asks for the background layer, the whole screen, no keys and no clicks"

if geos status 2>/dev/null; then fail "a command without a program must fail"; fi
geos watch >"$work/watch.log" &
run
until_true 'grep -qx drawing "$work/watch.log"' || fail "nothing was drawn"
pass "draws, and says so"

[[ $(status '.screens[0] | "\(.width)x\(.height)@\(.scale)"') == 1920x1080@1 ]] || fail "size at scale 1"
pause 3
grim -o HEADLESS-1 "$pictures/scale-1.png"
pass "fills the screen at scale 1"

"$program" 2>"$work/second.log" || fail "a second copy must leave quietly"
grep -q "already running" "$work/second.log" || fail "a second copy must say why it leaves"
[[ $(status '.screens | length') == 1 ]] || fail "a second copy changed the first"
pass "one copy"

swaymsg -q -- output HEADLESS-1 mode --custom 1920x1080@144Hz
until_true '[[ $(status ".screens[0].framesPerSecond | round") == 144 ]]' || fail "a faster refresh rate was not noticed"
swaymsg -q -- output HEADLESS-1 mode --custom 1920x1080@60Hz
until_true '[[ $(status ".screens[0].framesPerSecond | round") == 60 ]]' || fail "a slower refresh rate was not noticed"
pass "follows the screen's refresh rate"

swaymsg -q output HEADLESS-1 scale 1.5
until_true '[[ $(status ".screens[0] | \"\(.width)x\(.height)@\(.scale)\"") == 1280x720@1.5 ]]' || fail "size at scale 1.5"
pause 1
grim -o HEADLESS-1 "$pictures/scale-1.5.png"
pass "fills it at scale 1.5"

swaymsg -q create_output
until_true '[[ $(status ".screens | length") == 2 ]]' || fail "a new output has no background"
until_true '(( $(status ".screens[1].frames") > 2 ))' || fail "the new output stays empty"
pause 2
grim "$pictures/two.png"
swaymsg -q output HEADLESS-2 unplug
until_true '[[ $(status ".screens | length") == 1 ]]' || fail "a removed output is still there"
before=$(status '.screens[0].frames')
until_true '(( $(status ".screens[0].frames") > before + 5 ))' || fail "the first screen stopped"
pass "an output came and went"
# Gone again before anything was drawn for it, several times over. sway numbers its outputs on from the last.
for n in 3 4 5 6 7 8; do swaymsg -q "create_output; output HEADLESS-$n unplug"; pause 0.02; done
pause 1
[[ $(status '[.screens[].name] | join(" ")') == HEADLESS-1 ]] || fail "a screen that came and went at once left a background behind"
for n in 9 10 11 12; do swaymsg -q create_output; pause 0.03; swaymsg -q output HEADLESS-$n unplug; pause 0.03; done
pause 1
[[ $(status '[.screens[].name] | join(" ")') == HEADLESS-1 ]] || fail "a screen that came and went quickly left a background behind"
pass "outputs that flicker leave one background each"
if geos margins 600 1000 600 1000 2>"$work/margins.log"; then fail "bars wider than half the screen must be refused"; fi
grep -q "no room" "$work/margins.log" || fail "the refusal must say why"
swaymsg -q output HEADLESS-1 disable
until_true '[[ $(status ".screens | length") == 0 ]]' || fail "screens without an output"
until_true '[[ $(tail -n 1 "$work/watch.log") == gone ]]' || fail "with no screen it still says that it draws"
swaymsg -q output HEADLESS-1 enable
until_true '[[ $(status ".screens | length") == 1 ]] && (( $(status ".screens[0].frames") > 5 ))' || fail "nothing after all outputs were gone"
until_true '[[ $(tail -n 1 "$work/watch.log") == drawing ]]' || fail "the globe came back without saying so"
pass "survives having no output at all"

# On an upright screen nothing stands beside the globe to swap.
conf=$XDG_CONFIG_HOME/geos-visualization-background/settings.conf
swaymsg -q output HEADLESS-1 resolution 1080x1920 scale 1
until_true 'grep -q "^unavailable=.*swap-middle" "$conf"' || fail "the menu keeps a swap that changes nothing"
if geos swap middle 2>"$work/refused.log"; then fail "a swap that changes nothing must be refused"; fi
grep -q "beside the globe" "$work/refused.log" || fail "the refusal must say why"
swaymsg -q output HEADLESS-1 resolution 1920x1080
until_true '! grep -q "^unavailable=.*swap-middle" "$conf"' || fail "the swap did not come back"
geos swap middle; geos text large; geos globe-size small; geos cities most
[[ $(status '"\(.textSize) \(.globeSize) \(.cities) \(.swappedPanels[0])"') == "large small most middle" ]] || fail "sizes"
pause 2
grim -o HEADLESS-1 "$pictures/sizes.png"
geos panels reset; geos cities standard
pass "leaves out what changes nothing, and takes sizes"

geos layer dust; geos theme day; geos colors neon; geos globe outlines; geos from north; geos places off; geos borders off; geos speed fast; geos panel legend off; geos swap top; geos city add "Null Island" 0 0
[[ $(status '"\(.layer) \(.theme) \(.colors) \(.globe) \(.from) \(.places) \(.borders) \(.secondsPerDay) \(.hiddenPanels[0]) \(.swappedPanels[0]) \(has("ownCities"))"') == "dust day neon outlines north true false 2 legend top false" && $(geos city list) == "Null Island  0, 0" ]] || fail "commands"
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
geos home set Millcreek 40.69 -111.88
pause 1
before=$(status '.screens[0].frames')
geos fly home
pause 5
grim "$pictures/visit.png"
(( $(status '.screens[0].frames') > before + 5 )) || fail "it does not fly while paused"
geos fly back
until_true '[[ $(status ".screens[0].drawing") == false ]]' || fail "it does not rest after a visit"
pause 1
paused=$(spent)
((paused <= 1)) || fail "it works while paused after a visit"
pass "flies to a city and back while paused"
geos home off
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
for one in scale-1 scale-1.5 two sizes day paused-night visit; do [[ -s $pictures/$one.png ]] || fail "no picture $one"; done
# Nothing was fetched, or it would be here. A folder of fields that was handed in has its own.
[[ -n ${GEOS_DATA:-} || -z $(find "$work" -name '*.f16' -print -quit) ]] || fail "it downloaded from NASA"
# A copy of the former name that never answers, in a session of its own. Last, as a program that waits does not answer the compositor either.
mkdir -m 700 "$work/stuck"
# Qt takes a lock for left behind unless the process it names has the name beside it, so this one names the shell.
printf '%s\n%s\n%s\n' $$ "$(basename "$(readlink /proc/$$/exe)")" "$(uname -n)" >"$work/stuck/goddard-geos-backgrounds.sock.lock"
stuck() { XDG_RUNTIME_DIR=$work/stuck WAYLAND_DISPLAY=$work/run/$WAYLAND_DISPLAY XDG_CONFIG_HOME=$work/stuck/config XDG_DATA_HOME=$work/stuck/data timeout -s KILL 45 "$program"; }
stuck 2>"$work/stuck.log" & waiting=$!
until_true '[[ -e $work/stuck/geos-visualization-background.sock.lock ]]' || fail "it does not take its own lock first"
stuck 2>"$work/stuck-second.log" || fail "a second copy must leave quietly while the first waits for the former one"
grep -q "already running" "$work/stuck-second.log" || fail "a second copy must say why it leaves while the first waits"
kill -0 "$waiting" || fail "it does not wait for a copy of the former name"
code=0
wait "$waiting" || code=$?
[[ $code == 1 ]] && grep -q "still runs and did not quit within 30 seconds" "$work/stuck.log" || { cat "$work/stuck.log" >&2; fail "a former copy that stays ended it with $code"; }
pass "waits 30 seconds for a former copy, then fails"
if grep -iE "warning|error|critical" "$work/program.log"; then fail "its log has complaints"; fi
