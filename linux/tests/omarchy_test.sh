#!/bin/bash
# The Omarchy plugin against a stand-in for omarchy-shell: omarchy_test.sh PROGRAM
# The plugin itself runs in a real Quickshell if there is one. OMARCHY_SRC may name Omarchy's source, for its own validator and menu reader.
set -euo pipefail
program=$(realpath "$1")
source=$(cd "$(dirname "$0")/../omarchy" && pwd)
for tool in jq perl awk; do command -v $tool >/dev/null || { echo "needs $tool"; exit 77; }; done
work=$(mktemp -d)
trap 'pkill -f "qs -p $work/shell"; kill $(jobs -p) 2>/dev/null || true; wait 2>/dev/null || true; rm -rf "$work"' EXIT
source "$(dirname "$0")/headless.sh"
export HOME=$work/home XDG_DATA_HOME=$work/data CALLS=$work/calls ENABLED=$work/enabled
export PATH=$work/bin:$PATH
fail() { echo "FAILED: $*" >&2; cat "$CALLS" "$work"/*.log >&2 2>/dev/null || true; exit 1; }
# What pgrep finds of this run of the test only, told by the runtime folder it was started with. A person may have the program running.
ours() {
  local one
  for one in $(pgrep "$@"); do ! grep -qzxF "XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR" "/proc/$one/environ" 2>/dev/null || echo "$one"; done
}
mkdir -p "$work/bin" "$HOME"
touch "$CALLS"
cat >"$work/bin/omarchy-shell" <<'S'
#!/bin/bash
[[ $1 != -q ]] || shift
echo "$*" >>"$CALLS"
[[ -z ${NO_SHELL:-} ]] || exit 1
if [[ $* == "shell listPlugins" ]]; then
  [[ -e $ENABLED ]] && on=true || on=false
  for m in "$HOME"/.config/omarchy/plugins/*/manifest.json; do jq --argjson on $on '{id, enabled: $on}' "$m"; done 2>/dev/null | jq -s .
fi
S
cat >"$work/bin/omarchy" <<'S'
#!/bin/bash
case $2 in enable) touch "$ENABLED" ;; disable) rm -f "$ENABLED" ;; esac
S
printf '#!/bin/sh\nexit 1\n' >"$work/bin/systemctl"
ln -s "$program" "$work/bin/geos-visualization-background"
chmod +x "$work"/bin/{omarchy-shell,omarchy,systemctl}

# The menu file: whatever a person has in it stays as it was, to the byte.
menu=$HOME/.config/omarchy/extensions/omarchy-menu.jsonc
entries() { perl -0pe 's/^\s*\/\/[^\n]*(\n|$)//gm; s/,(\s*[}\]])/$1/g' "$1" | jq "$2"; }
setup() { bash "$source/setup" "$@" >"$work/setup.log" 2>&1; }
count=$(grep -c '"appearance' "$source/menu.jsonc")
setup on || fail "on, without a menu file"
[[ $(entries "$menu" length) == "$count" && -L $HOME/.config/omarchy/plugins/geos-visualization-background && -e $ENABLED ]] || fail "on, without a menu file"
setup off && [[ ! -e $menu && ! -e $HOME/.config/omarchy/plugins/geos-visualization-background && ! -e $ENABLED ]] || fail "off"
try() {
  local own
  printf "$2" >"$menu"
  cp "$menu" "$work/own"
  own=$(entries "$menu" length)
  setup on && setup on && [[ $(entries "$menu" length) == $((own + count)) ]] || fail "$1: entries were not added once"
  setup off && cmp "$menu" "$work/own" || fail "$1: the file changed"
}
try "one line" '{"a": {"label": "A"}}'
try "no comma at the end" '// Mine {\n{\n  // "x": {"label": "{"},\n  "a": {"label": "A // b"}\n}\n'
try "comma at the end" '{\n  "a": {"label": "A"},\n  "b": {"label": "B"},\n}'
try "only comments inside" '{\n  // "a": {"label": "A"},\n}\n'
# What a shell pattern would read as something else.
try "brackets" '{"a": {"label": "A", "aliases": ["notes"]}}'
try "brackets in a word" '{\n  "a": {"label": "Notes [old]"}\n}\n'
try "a backslash" '{\n  "a": {"label": "A", "action": "echo \\"q\\""}\n}\n'
# Without an object of its own, every byte is as before afterwards.
for text in '' '\n\n' '// mine\n// too\n' '// no end of line'; do
  try "no object: $text" "$text"
done
rm -f "$menu"
setup on && setup on && [[ $(entries "$menu" length) == "$count" ]] && setup off && [[ ! -e $menu ]] || fail "no file before, none after"
printf '// mine\n' >"$menu"
setup on && sed -i 's|^  // <<< geos-visualization-background$|&\n  "z": {"label": "Z"}|' "$menu"
setup off && [[ $(entries "$menu" length) == 1 ]] || fail "an entry added after ours must stay"
for text in '{"a": ' '[]' '{"items": {"a": {"label": "A"}}}' $'\xef\xbb\xbf{\n  "a": {"label": "A"}\n}'; do
  printf '%s' "$text" >"$menu"
  setup on && [[ $(<"$menu") == "$text" ]] && grep -q "left alone" "$work/setup.log" && ! grep -q "^On\." "$work/setup.log" || fail "a file it cannot read must be left alone, and said: $text"
  setup off && [[ $(<"$menu") == "$text" ]] || fail "off changed a file it cannot read: $text"
done
mkdir "$work/dotfiles"
printf '{\n}\n' >"$work/dotfiles/menu"
ln -sf "$work/dotfiles/menu" "$menu"
setup on && [[ -L $menu && $(entries "$work/dotfiles/menu" length) == "$count" ]] || fail "a link must stay a link"
setup off
# A section that is not whole, or holds something of a person's own, is not cut out.
start='  // >>> geos-visualization-background: added by "geos-visualization-background omarchy on", taken out by "omarchy off"'
untouched() { cp "$menu" "$work/own"; setup "$1" && cmp "$menu" "$work/own" && grep -q "left alone" "$work/setup.log"; }
rm -f "$menu"
printf '{\n%s\n  "a": {"label": "A"}\n}\n' "$start" >"$menu"
untouched on && untouched off || fail "a damaged section"
printf '{\n  "a": {"label": "A"}\n}\n' >"$menu"
setup on
sed -i 's|^  // <<< geos-visualization-background$|  "z": {"label": "Z"},\n&|' "$menu"
untouched off && untouched on || fail "an entry of someone's own inside the section"
printf '// nothing of ours\n' >"$menu"
cp "$menu" "$work/own"
setup off && cmp "$menu" "$work/own" || fail "off changed a file that never had the entries"
pass "leaves a damaged menu file alone"

# Replaced in one step, never emptied and filled again.
printf '{\n}\n' >"$menu"
chmod 600 "$menu"
before=$(stat -c %i "$menu")
setup on && [[ $(stat -c %i "$menu") != "$before" && $(stat -c %a "$menu") == 600 ]] || fail "the menu must be replaced, with its permissions"
setup off
[[ $(ls "$(dirname "$menu")") == omarchy-menu.jsonc ]] || fail "something was left beside the menu"
pass "replaces the menu file in one step"

# Saved by an editor while "off" is at work, when all that is there is ours.
rm -f "$menu"
setup on
mkdir "$work/editor"
printf '#!/bin/bash\n[[ -e %q ]] || { touch %q; printf "%%s" "{\\"mine\\": {\\"label\\": \\"Mine\\"}}" >%q; }\nexec %q "$@"\n' "$work/edited" "$work/edited" "$menu" "$(command -v jq)" >"$work/editor/jq"
chmod +x "$work/editor/jq"
if PATH=$work/editor:$PATH setup off; then fail "off did not notice an edit"; fi
[[ -e $work/edited && $(entries "$menu" '.mine.label') == '"Mine"' ]] && grep -q "changed while" "$work/setup.log" || fail "off lost what an editor had just saved"
rm -f "$menu"
# Another copy has the file, and lets go of it.
if command -v flock >/dev/null; then
  flock "$source/menu.jsonc" sleep 1 &
  until_true '! flock -n "$source/menu.jsonc" true' || fail "no other copy"
  setup on && flock -n "$source/menu.jsonc" true && [[ $(entries "$menu" length) == "$count" ]] || fail "on did not wait for another copy"
  setup off
fi
printf '{\n}\n' >"$menu"
pass "keeps what an editor saves meanwhile, and works one at a time"

# A link of the same name that leads elsewhere is not ours to change.
plugin=$HOME/.config/omarchy/plugins/geos-visualization-background
ln -sfn "$work/dotfiles" "$plugin"
if setup on; then fail "on took over another installation's plugin"; fi
setup off && [[ $(readlink "$plugin") == "$work/dotfiles" ]] || fail "off removed another installation's plugin"
rm "$plugin"
pass "leaves another installation's plugin alone"

# Turned on under the program's former name, by a package that is gone now.
former=$HOME/.config/omarchy/plugins/goddard-geos-backgrounds
turned_on_before() {
  printf '{\n  "a": {"label": "A"}\n}\n' >"$menu"
  cp "$menu" "$work/own"
  setup on
  sed -i 's/geos-visualization-background/goddard-geos-backgrounds/g' "$menu"
  rm "$plugin"
  ln -s "$work/gone" "$former"
}
turned_on_before
setup on && [[ ! -L $former && -L $plugin && -e $ENABLED && $(entries "$menu" length) == $((count + 1)) ]] && ! grep -q goddard "$menu" && grep -q "^On\." "$work/setup.log" || fail "on did not take the place of the former name"
setup off && cmp "$menu" "$work/own" || fail "off after the former name"
turned_on_before
setup off && [[ ! -L $former ]] && cmp "$menu" "$work/own" || fail "off left what the former name had"
ln -sfn "$work/dotfiles" "$former"
setup on && setup off && [[ -L $former ]] || fail "a link of the former name that leads elsewhere was removed"
rm "$former"
printf '{\n}\n' >"$menu"
pass "takes the place of what the former name left"

setup on && NO_SHELL=1 setup off && [[ $(entries "$menu" length) == 0 && ! -e $plugin ]] || fail "off without a running shell"
pass "turns off without a running shell"

mkdir "$work/noperl"
for tool in bash jq dirname mkdir ln rm mktemp cp grep cmp readlink chmod mv touch cat sleep; do ln -s "$(command -v $tool)" "$work/noperl/$tool"; done
if PATH=$work/bin:$work/noperl setup on; then fail "on without perl"; fi
[[ ! -e $ENABLED && ! -e $plugin ]] || fail "without perl it was half turned on"
pass "does nothing without perl"

if [[ -n ${OMARCHY_SRC:-} ]]; then
  PATH=$OMARCHY_SRC/bin:$PATH OMARCHY_PATH=$OMARCHY_SRC bash "$OMARCHY_SRC/bin/omarchy-plugin-validate" "$source" || fail "Omarchy's validator"
  setup on
  "$OMARCHY_SRC/shell/services/scan-plugins" "$OMARCHY_SRC/shell/plugins" "$HOME/.config/omarchy/plugins" | grep -q '===thirdparty::.*geos-visualization-background===' || fail "Omarchy's scanner does not find a linked plugin"
  OMARCHY_PATH=$OMARCHY_SRC bash "$OMARCHY_SRC/bin/omarchy-plugin-catalog" | jq -e 'any(.[]; .id == "geos-visualization-background" and .kinds == ["service"])' >/dev/null || fail "Omarchy's catalog"
  if command -v node >/dev/null; then
    node -e '
      const m = require(process.argv[1] + "/shell/plugins/menu/MenuModel.js"), fs = require("fs")
      const rows = m.parseMenuJsonc(fs.readFileSync(process.argv[2], "utf8"))
      if (rows.length != process.argv[3] || rows.some(r => !r.label || (r.kind == "action") != !!r.action)) process.exit(1)
    ' "$OMARCHY_SRC" "$menu" "$count" || fail "Omarchy's menu reader"
  fi
  setup off
  pass "Omarchy's own validator, scanner, catalog and menu reader accept it"
fi

command -v sway >/dev/null && command -v qs >/dev/null || { echo "without sway and Quickshell the plugin itself is not run"; exit 0; }
start_sway
# The service as the shell makes it: created while it is on, destroyed when it is off.
mkdir "$work/shell"
cp "$source/Service.qml" "$work/shell/"
cat >"$work/shell/shell.qml" <<'Q'
import QtQuick
import Quickshell
import Quickshell.Io
ShellRoot {
  Loader { id: service; source: "Service.qml" }
  IpcHandler {
    target: "test"
    function off(): void { service.active = false }
  }
}
Q
told() { grep '^background setSuspended' "$CALLS" | tail -n 1; }
shell() { : >"$CALLS"; qs -p "$work/shell" >"$work/qs.log" 2>&1 & }
touch "$ENABLED"
setup on
shell
until_true '[[ $(told) == "background setSuspended true" ]]' 20 || fail "Omarchy's background was not hidden"
[[ $(grep -c setSuspended "$CALLS") == 1 ]] || fail "it was told more than once"
pass "starts the program and hides Omarchy's background"
# Someone else's program of the same name, and its watcher, which this must leave alone.
mkdir "$work/other"
cp "$(command -v bash)" "$work/other/geos-visualization-background"
XDG_RUNTIME_DIR=$work/other "$work/other/geos-visualization-background" -c 'read -rt 1000 <> <(:)' "geos-visualization-background watch" &
bystander() { [[ -n $(XDG_RUNTIME_DIR=$work/other ours -x geos-visualizat) ]]; }
until_true bystander || fail "no bystander"
# The one that draws, not its watcher, which has the same name.
for one in $(ours -x geos-visualizat); do grep -qz '^watch$' "/proc/$one/cmdline" || kill -9 "$one"; done
until_true '[[ $(told) == "background setSuspended false" ]]' || fail "a crash did not give the background back"
pass "gives it back after a crash"
"$program" >"$work/program.log" 2>&1 &
until_true '[[ $(told) == "background setSuspended true" ]]' || fail "the next start was not noticed"
"$program" quit
until_true '[[ $(told) == "background setSuspended false" ]]' || fail "quitting did not give the background back"
pass "gives it back after quitting, and notices the next start"
"$program" >"$work/program.log" 2>&1 &
until_true '[[ $(told) == "background setSuspended true" ]]' || fail "the next start was not noticed"
pkill -9 -f "qs -p $work/shell"   # it has a process of its own
until_true '[[ -z $(ours -f "geos-visualization-background watch") ]]' || fail "a watcher outlived its shell"
"$program" status >/dev/null || fail "the program must outlive the shell"
shell
until_true '[[ $(told) == "background setSuspended true" ]]' || fail "a new shell did not hide the background"
pass "goes on over a restart of the shell"
rm "$ENABLED"
qs -p "$work/shell" ipc call test off
until_true '[[ $(told) == "background setSuspended false" ]]' || fail "turning the plugin off did not give the background back"
until_true '! "$program" status >/dev/null 2>&1' || fail "the program runs on without its plugin"
pass "turned off, it gives the background back and stops the program"
bystander || fail "someone else's program of the same name was stopped"
pass "leaves other programs of the same name alone"
