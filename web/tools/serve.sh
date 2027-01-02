#!/bin/bash
# Serves the page to this computer only. web/tools/serve.sh [PORT]
exec python3 -m http.server --bind 127.0.0.1 --directory "$(cd "$(dirname "$0")/.." && pwd)" "${1:-8791}"
