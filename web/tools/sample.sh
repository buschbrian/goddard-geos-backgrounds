#!/bin/bash
# Copies the newest fields of one or more layers into web/data, for the page in this folder. Nothing is changed where they come from.
# web/tools/sample.sh FOLDER LAYER... [--count N]
# FOLDER holds a folder of fields for each layer, as ~/Library/Application Support/SeaSaltBackground does.
# LAYER is salt, dust, vapor, carbon, sulfate-nitrate, all-aerosols or rain. N is 24, three days, unless given.
set -euo pipefail

size=1661184 count=24 folder="" layers=()
fail() { echo "$1" >&2; exit 1; }
while [ $# -gt 0 ]; do
  case "$1" in
    --count) count="${2:-}"; shift 2 || fail "--count needs a number" ;;
    salt|dust|vapor|carbon|sulfate-nitrate|all-aerosols|rain) layers+=("$1"); shift ;;
    *) [ -z "$folder" ] || fail "Not a layer: $1"; folder="$1"; shift ;;
  esac
done
[ -d "$folder" ] && [ ${#layers[@]} -gt 0 ] || fail "Usage: $0 FOLDER LAYER... [--count N]"
[[ "$count" =~ ^[0-9]+$ ]] && [ "$count" -ge 2 ] || fail "--count needs a number, 2 or more"

data="$(cd "$(dirname "$0")/.." && pwd)/data"
mkdir -p "$data"
for layer in "${layers[@]}"; do
  # Salt keeps the folder it had before there were other layers.
  from="$folder/$layer"
  [ "$layer" != salt ] || from="$folder/fields"
  [ -d "$from" ] || fail "No folder $from"
  # Only fields at the top of the folder: a forecast is in a folder inside it, and is never copied.
  # Plain or compressed (.f16z). Of both at one time, the plain one.
  names=$(cd "$from" && ls | grep -E '^[0-9]{8}_[0-9]{4}\.f16z?$' | sort -t . -k 1,1 -u | tail -n "$count" || true)
  [ -n "$names" ] || fail "No fields in $from"

  new="$data/.$layer.new"
  rm -rf "$new"
  mkdir "$new"
  list="" copied=0
  while read -r name; do
    cp "$from/$name" "$new/$name"
    bytes=$(stat -f %z "$new/$name" 2>/dev/null || stat -c %s "$new/$name")
    case "$name" in *z) [ "$bytes" -gt 17 ] && [ "$bytes" -lt "$size" ] ;; *) [ "$bytes" = "$size" ] ;; esac || { echo "Left out $name: not a whole field" >&2; rm "$new/$name"; continue; }
    list+="${list:+,
}  \"$name\"" copied=$((copied + 1))
  done <<<"$names"
  printf '[\n%s\n]\n' "$list" > "$new/index.json"
  rm -rf "${data:?}/$layer"
  mv "$new" "$data/$layer"
  echo "$layer: $copied fields, $(head -1 <<<"$names") to $(tail -1 <<<"$names")"
done

# The layers that are here, in the order of the app's menu.
here=""
for layer in salt dust carbon sulfate-nitrate all-aerosols vapor rain; do
  [ ! -f "$data/$layer/index.json" ] || here+="${here:+, }\"$layer\""
done
echo "[$here]" > "$data/index.json"
