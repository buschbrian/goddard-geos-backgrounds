#!/bin/bash
# Puts exactly the files the page needs into web/dist, to be served. No data, tools or notes.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f core/core.js ] && [ -f core/core.wasm ] || { echo "The core is not built yet. Run web/tools/build-core.sh first." >&2; exit 1; }
# DATA_BASE=https://host/data/ says where the data are when they are not beside the page, as on GitHub Pages. A bad one stops here, with the last site untouched.
[ -z "${DATA_BASE:-}" ] || [[ $DATA_BASE =~ ^https://[A-Za-z0-9.-]+(/[A-Za-z0-9._~/-]*)?/$ ]] || { echo "DATA_BASE must be an https address that ends with /" >&2; exit 1; }
[ -z "${DATA_BASE:-}" ] || grep -qF '<meta name="data-base" content="data/">' index.html || { echo "index.html has no data-base line to change" >&2; exit 1; }
rm -rf dist
mkdir -p dist/js dist/shaders dist/core dist/resources
cp index.html dist/
if [ -n "${DATA_BASE:-}" ]; then
  sed 's|<meta name="data-base" content="data/">|<meta name="data-base" content="'"$DATA_BASE"'">|' index.html > dist/index.html
fi
cp js/*.js dist/js/
cp shaders/*.wgsl dist/shaders/
cp core/core.js core/core.wasm dist/core/
cp resources/black-marble-2016.jpg resources/land-50m.bin resources/borders-50m.bin dist/resources/
find dist -type f -exec wc -c {} + | sort -k 2
