#!/bin/zsh
# Makes the files of a release in build/release/, from a clean checkout of its tag. It pushes and publishes nothing.
# tools/release.sh v0.1.0
# BUILD_APP names another command to build the app than ./make-app.sh, to try this script.
set -euo pipefail
tag=${1:?Usage: tools/release.sh TAG}
version=${tag#v}
cd "${0:A:h}/.."
fail() { print -r -- "$1" >&2; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "Print $1" "$2"; }

[[ $tag == v<->.<->.<-> ]] || fail "$tag is not a tag such as v0.1.0"
changed=$(git status --porcelain)
[[ -z $changed ]] || fail "The tree is not clean:"$'\n'"$changed"
commit=$(git rev-parse --verify -q "refs/tags/$tag^{commit}") || fail "There is no tag $tag"
[[ $(git rev-parse HEAD) == $commit ]] || fail "What is checked out is not $tag"
[[ $(plist CFBundleShortVersionString Resources/Info.plist) == $version ]] || fail "Resources/Info.plist does not say $version"
grep -q "VERSION $version " linux/CMakeLists.txt || fail "linux/CMakeLists.txt does not say $version"
grep -qx "pkgver=$version" linux/packaging/PKGBUILD || fail "linux/packaging/PKGBUILD does not say $version"
grep -qF "\"version\": \"$version\"" linux/omarchy/manifest.json || fail "linux/omarchy/manifest.json does not say $version"

out=build/release
app="build/GEOS Visualization Background.app"
zip=GEOS-Visualization-Background-$version-macos-arm64.zip
# Nothing of an earlier build can end up in the release.
rm -rf "$out" "$app"
${BUILD_APP:-./make-app.sh}

[[ $(plist CFBundleShortVersionString "$app/Contents/Info.plist") == $version ]] || fail "The built app does not say $version"
[[ $(plist CFBundleIdentifier "$app/Contents/Info.plist") == $(plist CFBundleIdentifier Resources/Info.plist) ]] || fail "The built app has another identifier"
codesign --verify --deep --strict "$app" || fail "The built app's signature does not hold"
[[ $(lipo -archs "$app/Contents/MacOS/$(plist CFBundleExecutable "$app/Contents/Info.plist")") == arm64 ]] || fail "The built app is not for Apple silicon alone"
# What is published must not name a folder of the Mac that built it.
if named=$(LC_ALL=C grep -r -a -l "/Users/" "$app"); then fail "These files of the built app name a folder of this Mac:"$'\n'"$named"; fi

mkdir -p $out
# Without the Mac's extra attributes, which another unzipper would lay into the bundle and break its signature.
ditto -c -k --norsrc --noextattr --keepParent "$app" $out/$zip

# The release recipe is the -git one, pinned to the tag's commit and under the plain name.
sed -e "1s/.*/# Release $version. Put this file in an empty folder and run makepkg -si there./" \
    -e "s/^pkgname=.*/pkgname=geos-visualization-background/" \
    -e "/^provides=/d" \
    -e "s/^conflicts=.*/conflicts=(goddard-geos-backgrounds)   # its name from before/" \
    -e "s|^source=.*|source=(\"\$pkgname::git+\$url.git#commit=$commit\")|" \
    -e "/^pkgver() {/,/^}/{" -e "d" -e "}" \
    -e "/^build() {/,\$!b" -e "/# The package's own name/d" -e "/^  mv /d" \
    linux/packaging/PKGBUILD | cat -s > $out/PKGBUILD
# Each change must have taken, should the -git recipe change its shape.
for line in "pkgname=geos-visualization-background" "pkgver=$version" "pkgrel=1" "conflicts=(goddard-geos-backgrounds)   # its name from before" \
    "source=(\"\$pkgname::git+\$url.git#commit=$commit\")"; do
  grep -qxF -- "$line" $out/PKGBUILD || fail "The release PKGBUILD lacks: $line"
done
! grep -qE '^pkgver\(\)|^provides=|^  mv ' $out/PKGBUILD || fail "The release PKGBUILD kept a line of the -git one"
bash -n $out/PKGBUILD

(cd $out && shasum -a 256 $zip PKGBUILD > SHA256SUMS)
print "Made $PWD/$out: $zip, PKGBUILD and SHA256SUMS. Nothing was pushed or published."
