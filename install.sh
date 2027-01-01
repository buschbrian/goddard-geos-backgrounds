#!/bin/zsh
# Builds Goddard GEOS Backgrounds and puts it in your own Applications folder, or in the folder you name.
# A copy already running from there is asked to quit, replaced and opened again. Settings and downloaded data stay.
set -euo pipefail
folder=${1:-$HOME/Applications}
mkdir -p "$folder"
folder=${folder:A}
cd "${0:A:h}"
name="Goddard GEOS Backgrounds.app"
target="$folder/$name"
id() { /usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$1" 2>/dev/null || true; }
if [[ $folder == "$PWD/build" ]]; then echo "The app is built in that folder. Choose another" >&2; exit 1; fi
if [[ -e $target && $(id "$target/Contents/Info.plist") != $(id Resources/Info.plist) ]]; then
  echo "$target is something else, so it was left alone" >&2
  exit 1
fi
./make-app.sh
# Copied in full before the old one goes, so a full disk leaves the old one alone.
work=$(mktemp -d "$folder/.goddard-geos.XXXXXX")
trap '[[ -e $target || ! -e $work/old ]] || mv "$work/old" "$target"; rm -rf "$work"' EXIT
ditto "build/$name" "$work/new"
state=$("build/$name/Contents/MacOS/SeaSaltBackground" --quit "$target")
[[ ! -e $target ]] || mv "$target" "$work/old"
mv "$work/new" "$target"
echo "Installed $target"
if [[ $state == quit ]]; then open "$target"; else echo "Open it from Spotlight or Finder."; fi
