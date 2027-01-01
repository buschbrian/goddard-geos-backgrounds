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
mkdir -p "$work/bin" "$HOME"
touch "$CALLS"
cat >"$work/bin/omarchy-shell" <<'S'
#!/bin/bash
[[ $1 != -q ]] || shift
echo "$*" >>"$CALLS"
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
ln -s "$program" "$work/bin/goddard-geos-backgrounds"
chmod +x "$work"/bin/{omarchy-shell,omarchy,systemctl}

# The menu file: whatever a person has in it stays as it was, to the byte.
menu=$HOME/.config/omarchy/extensions/omarchy-menu.jsonc
entries() { perl -0pe 's/^\s*\/\/[^\n]*(\n|$)//gm; s/,(\s*[}\]])/$1/g' "$1" | jq "$2"; }
setup() { bash "$source/setup" "$@" >"$work/setup.log" 2>&1; }
count=$(grep -c '"appearance' "$source/menu.jsonc")
setup on || fail "on, without a menu file"
[[ $(entries "$menu" length) == "$count" && -L $HOME/.config/omarchy/plugins/goddard-geos-backgrounds && -e $ENABLED ]] || fail "on, without a menu file"
setup off && [[ $(entries "$menu" length) == 0 && ! -e $HOME/.config/omarchy/plugins/goddard-geos-backgrounds && ! -e $ENABLED ]] || fail "off"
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
for text in '{"a": ' '[]' '{"items": {"a": {"label": "A"}}}'; do
  printf '%s' "$text" >"$menu"
  setup on && [[ $(<"$menu") == "$text" ]] && grep -q "left alone" "$work/setup.log" || fail "a file it cannot read must be left alone: $text"
  setup off && [[ $(<"$menu") == "$text" ]] || fail "off changed a file it cannot read: $text"
done
mkdir "$work/dotfiles"
printf '{\n}\n' >"$work/dotfiles/menu"
ln -sf "$work/dotfiles/menu" "$menu"
setup on && [[ -L $menu && $(entries "$work/dotfiles/menu" length) == "$count" ]] || fail "a link must stay a link"
setup off
pass "the menu file is left as it was found"

if [[ -n ${OMARCHY_SRC:-} ]]; then
  PATH=$OMARCHY_SRC/bin:$PATH OMARCHY_PATH=$OMARCHY_SRC bash "$OMARCHY_SRC/bin/omarchy-plugin-validate" "$source" || fail "Omarchy's validator"
  setup on
  "$OMARCHY_SRC/shell/services/scan-plugins" "$OMARCHY_SRC/shell/plugins" "$HOME/.config/omarchy/plugins" | grep -q '===thirdparty::.*goddard-geos-backgrounds===' || fail "Omarchy's scanner does not find a linked plugin"
  OMARCHY_PATH=$OMARCHY_SRC bash "$OMARCHY_SRC/bin/omarchy-plugin-catalog" | jq -e 'any(.[]; .id == "goddard-geos-backgrounds" and .kinds == ["service"])' >/dev/null || fail "Omarchy's catalog"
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
# The one that draws, not its watcher, which has the same name.
for one in $(pgrep -x goddard-geos-ba); do grep -qz '^watch$' "/proc/$one/cmdline" || kill -9 "$one"; done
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
until_true '! pgrep -f "goddard-geos-backgrounds watch" >/dev/null' || fail "a watcher outlived its shell"
"$program" status >/dev/null || fail "the program must outlive the shell"
shell
until_true '[[ $(told) == "background setSuspended true" ]]' || fail "a new shell did not hide the background"
pass "goes on over a restart of the shell"
rm "$ENABLED"
qs -p "$work/shell" ipc call test off
until_true '[[ $(told) == "background setSuspended false" ]]' || fail "turning the plugin off did not give the background back"
until_true '! "$program" status >/dev/null 2>&1' || fail "the program runs on without its plugin"
pass "turned off, it gives the background back and stops the program"
