#!/bin/zsh
# Builds build/Sea Salt Background.app
set -euo pipefail
cd "${0:A:h}"
xcode=/Applications/Xcode.app/Contents/Developer
[[ -d $xcode ]] && export DEVELOPER_DIR=${DEVELOPER_DIR:-$xcode}
swift build -c release --product SeaSaltBackground
app="build/Sea Salt Background.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/SeaSaltBackground" "$app/Contents/MacOS/"
cp Resources/black-marble-2016.jpg "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/"
codesign --force --sign - "$app"
echo "Built $PWD/$app"
