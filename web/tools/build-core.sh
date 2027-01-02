#!/bin/bash
# Builds the app's own core for the page and for web/fetcher, with Emscripten, into web/core. Nothing is downloaded once Emscripten has its zlib.
set -euo pipefail
command -v em++ >/dev/null || { echo "Emscripten is needed: no em++ here." >&2; exit 1; }
root="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$root/web/core"
cd "$root/Sources/SaltCore"
em++ -std=c++20 -O2 -msimd128 -Iinclude -I. Field.cpp Layers.cpp Motion.cpp Pack.cpp Stats.cpp \
  -sUSE_ZLIB=1 -sMODULARIZE=1 -sEXPORT_ES6=1 -sENVIRONMENT=worker,node -sFILESYSTEM=0 -sDYNAMIC_EXECUTION=0 \
  -sALLOW_MEMORY_GROWTH=1 -sEXPORTED_RUNTIME_METHODS=HEAPU8 \
  -sEXPORTED_FUNCTIONS=_malloc,_free,_salt_color,_salt_decode,_salt_field_is_valid,_salt_layer_variable,_salt_motion,_salt_pack,_salt_scale_position,_salt_stats_above,_salt_unpack \
  -o "$root/web/core/core.js"
ls -l "$root/web/core" | awk 'NR > 1 { print $NF, $5, "bytes" }'
