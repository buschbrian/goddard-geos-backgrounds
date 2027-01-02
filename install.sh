#!/bin/zsh
# Builds GEOS Visualization Background and puts it in your own Applications folder, or in the folder you name.
# A copy already running from there is asked to quit, replaced and opened again. Settings and downloaded data stay.
# A copy there under the app's former name is asked to quit too, and goes to the Trash once the new one is in place.
set -euo pipefail
folder=${1:-$HOME/Applications}
mkdir -p "$folder"
folder=${folder:A}
cd "${0:A:h}"
name="GEOS Visualization Background.app"
target="$folder/$name"
former="$folder/Goddard GEOS Backgrounds.app"
id() { /usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$1" 2>/dev/null || true; }
if [[ $folder == "$PWD/build" ]]; then echo "The app is built in that folder. Choose another" >&2; exit 1; fi
if [[ -e $target && $(id "$target/Contents/Info.plist") != $(id Resources/Info.plist) ]]; then
  echo "$target is something else, so it was left alone" >&2
  exit 1
fi
[[ $(id "$former/Contents/Info.plist") == io.github.buschbrian.goddard-geos-backgrounds ]] || former=
./make-app.sh
# Copied in full before the old one goes, so a full disk leaves the old one alone.
work=$(mktemp -d "$folder/.geos-visualization.XXXXXX")
before=
finish() {
  local code=$?
  { [[ -e $target || ! -e $work/old ]] || mv "$work/old" "$target"; } && rm -rf "$work" || true
  [[ $code != 0 && -n $before && -e $former ]] || return 0
  # Someone had it running, so a failure does not leave them without it.
  if [[ $before == asked ]]; then
    echo "$former was asked to quit. If it has closed, open it again yourself" >&2
  elif [[ $before == quit ]]; then
    if open "$former"; then echo "The installation failed, so $former was opened again" >&2
    else echo "The installation failed after $former had quit. Open it again yourself" >&2; fi
  fi
}
trap finish EXIT
# Without this, zsh ends on Ctrl-C and leaves out the above.
trap 'exit 130' INT TERM HUP
ditto "build/$name" "$work/new"
# On lines of their own, so that one that does not quit ends this here.
if [[ -n $former ]]; then
  before=asked
  state=$("build/$name/Contents/MacOS/SeaSaltBackground" --quit "$former")
  before=$state
fi
state=$("build/$name/Contents/MacOS/SeaSaltBackground" --quit "$target")
[[ ! -e $target ]] || mv "$target" "$work/old"
mv "$work/new" "$target"
echo "Installed $target"
if [[ -n $former ]]; then
  # macOS has this command from version 15 on.
  if [[ -x /usr/bin/trash ]] && /usr/bin/trash -s "$former" && [[ ! -e $former ]]; then
    echo "Moved $former to the Trash. It is the same app under its former name"
  else
    echo "Delete $former yourself. It is the same app under its former name, and could not be moved to the Trash" >&2
  fi
  echo "Its settings are copied when the new one first opens. If it opened at login, choose Open at Login again in the new one's menu"
fi
if [[ $state == quit || $before == quit ]]; then open "$target"; else echo "Open it from Spotlight or Finder."; fi
