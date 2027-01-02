#!/bin/bash
# Puts exactly the files the page needs into web/dist, to be served. No data, tools or notes.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f core/core.js ] && [ -f core/core.wasm ] || { echo "The core is not built yet. Run web/tools/build-core.sh first." >&2; exit 1; }
rm -rf dist
mkdir -p dist/css dist/shaders dist/core dist/resources
cp index.html dist/
cp css/*.css dist/css/
# The scripts with their folders, without the tests.
find js -type f -name '*.js' ! -name '*.test.*' | while read -r file; do
  mkdir -p "dist/$(dirname "$file")"
  cp "$file" "dist/$file"
done
cp shaders/*.wgsl dist/shaders/
cp core/core.js core/core.wasm dist/core/
cp resources/black-marble-2016.jpg resources/land-50m.bin resources/borders-50m.bin resources/cities.txt dist/resources/
cp js/places/world.txt dist/js/places/
find dist -type f -exec wc -c {} + | sort -k 2
