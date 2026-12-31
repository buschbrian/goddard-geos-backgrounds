#!/bin/zsh
# Draws Resources/AppIcon.png with the app's own renderer: sea salt over the Atlantic in the Neon colors.
# tools/icon.sh FOLDER, where FOLDER holds sea salt fields, such as ~/Library/Application Support/SeaSaltBackground/fields
# Needed only to change the icon. make-app.sh puts the drawn picture in the app.
set -euo pipefail
fields=${1:?Usage: tools/icon.sh FOLDER}
fields=${fields:A}
cd "${0:A:h}/.."
xcode=/Applications/Xcode.app/Contents/Developer
[[ -d $xcode ]] && export DEVELOPER_DIR=${DEVELOPER_DIR:-$xcode}
swift build -c release --product SeaSaltBackground
"$(swift build -c release --show-bin-path)/SeaSaltBackground" --icon Resources/AppIcon.png 0.5 -30 "$fields" --layer salt --theme dusk --colors neon
