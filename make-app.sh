#!/bin/zsh
# Builds build/GEOS Visualization Background.app
set -euo pipefail
cd "${0:A:h}"
xcode=/Applications/Xcode.app/Contents/Developer
[[ -d $xcode ]] && export DEVELOPER_DIR=${DEVELOPER_DIR:-$xcode}
swift build -c release --product SeaSaltBackground
app="build/GEOS Visualization Background.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/SeaSaltBackground" "$app/Contents/MacOS/"
cp Resources/black-marble-2016.jpg Resources/borders-50m.bin Resources/land-50m.bin Resources/cities.txt Resources/satellites.json "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/"
cp LICENSE NOTICE "$app/Contents/Resources/"
cp vendor/metal-cpp/LICENSE.txt "$app/Contents/Resources/metal-cpp-LICENSE.txt"
# Every size Finder and Spotlight ask for, from one picture.
icons=$(mktemp -d)/AppIcon.iconset
trap 'rm -rf "${icons:h}"' EXIT
mkdir "$icons"
for size in 16 32 128 256 512; do
  sips -z $size $size Resources/AppIcon.png --out "$icons/icon_${size}x$size.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out "$icons/icon_${size}x$size@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
# Without the debugging entries, which name the folders of the Mac that built it.
strip -S "$app/Contents/MacOS/SeaSaltBackground"
codesign --force --sign - "$app"
echo "Built $PWD/$app"
