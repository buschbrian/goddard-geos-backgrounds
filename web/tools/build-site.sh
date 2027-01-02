#!/bin/bash
# Puts exactly the files the page needs into web/dist, to be served. No data, tools or notes.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f core/core.js ] && [ -f core/core.wasm ] || { echo "The core is not built yet. Run web/tools/build-core.sh first." >&2; exit 1; }
rm -rf dist
mkdir -p dist/js dist/shaders dist/core dist/resources
cp index.html dist/
cp js/*.js dist/js/
cp shaders/*.wgsl dist/shaders/
cp core/core.js core/core.wasm dist/core/
cp resources/black-marble-2016.jpg resources/land-50m.bin resources/borders-50m.bin dist/resources/
find dist -type f -exec wc -c {} + | sort -k 2
