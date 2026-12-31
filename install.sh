#!/bin/zsh
# Builds Goddard GEOS Backgrounds and puts it in your own Applications folder, or in the folder you name.
# A copy already running from there is asked to quit, replaced and opened again. Settings and downloaded data stay.
set -euo pipefail
folder=${1:-$HOME/Applications}
mkdir -p "$folder"
folder=${folder:A}
cd "${0:A:h}"
name="Goddard GEOS Backgrounds.app"
./make-app.sh
target="$folder/$name"
# Copied in full before the old one goes, so a full disk leaves the old one alone.
new="$folder/.$name.new"
trap 'rm -rf "$new"' EXIT
rm -rf "$new"
ditto "build/$name" "$new"
state=$("build/$name/Contents/MacOS/SeaSaltBackground" --quit "$target")
rm -rf "$target"
mv "$new" "$target"
echo "Installed $target"
if [[ $state == quit ]]; then open "$target"; else echo "Open it from Spotlight or Finder."; fi
