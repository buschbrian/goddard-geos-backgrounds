#!/bin/bash
# One run for .github/workflows/fields.yml: reads the bucket's indexes, places.bin files and list of events, runs the program, and copies what it wrote to the bucket.
# web/fetcher/publish.sh FOLDER, with R2_BUCKET, R2_ACCOUNT_ID and the AWS tool's own variables set. FOLDER must be new.
set -euo pipefail
work="${1:?A folder for the work is needed}"
: "${R2_BUCKET:?The variable R2_BUCKET is not set}" "${R2_ACCOUNT_ID:?The secret R2_ACCOUNT_ID is not set}"
here="$(cd "$(dirname "$0")" && pwd)"
before="$work/before" out="$work/out" bucket="s3://$R2_BUCKET/data/v1"
mkdir "$work"
r2() { aws s3 "$@" --only-show-errors --endpoint-url "https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com"; }

# From the bucket itself and not its public address, where an index may be five minutes old.
r2 cp "$bucket/" "$before/data/v1/" --recursive --exclude "*" --include "index.json" --include "*/index.json" --include "*/places.bin" --include "events.json"

options=()
[ "${NEW_BUCKET:-}" != true ] || options+=(--new)
code=0
node "$here/fetch.mjs" --server https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/ --bucket "$before" --out "$out" --events "https://eonet.gsfc.nasa.gov/api/v3/events?status=all&days=33&category=severeStorms,wildfires" ${options[@]+"${options[@]}"} || code=$?
case $code in
  0) ;;
  75) echo "::warning::The run stopped early. What it has is published, and the next run goes on from there." ;;
  *) exit "$code" ;;
esac

forever="public, max-age=31536000, immutable" short="public, max-age=300"
# The list of events stands alone: it may be new when no field is, and the other way around.
[ ! -f "$out/data/v1/events.json" ] || r2 cp "$out/data/v1/events.json" "$bucket/events.json" --content-type application/json --cache-control "$short"
[ -f "$out/data/v1/index.json" ] || { echo "Nothing to publish"; exit 0; }

# An index never lists a file that is not there: the fields, then the cities' values, then each layer's index, then the first index, and only then the old files go.
r2 cp "$out/data/v1/" "$bucket/" --recursive --exclude "*" --include "*.f16z" --content-type application/octet-stream --cache-control "$forever"
r2 cp "$out/data/v1/" "$bucket/" --recursive --exclude "*" --include "*/places.bin" --content-type application/octet-stream --cache-control "$short"
r2 cp "$out/data/v1/" "$bucket/" --recursive --exclude "*" --include "*/index.json" --content-type application/json --cache-control "$short"
r2 cp "$out/data/v1/index.json" "$bucket/index.json" --content-type application/json --cache-control "$short"
[ -f "$out/delete.txt" ] || exit 0
while read -r path; do
  [[ "$path" =~ ^data/v1/[a-z-]+/[0-9]{8}_[0-9]{4}\.f16z$ ]] || { echo "Not a field: $path" >&2; exit 1; }
  r2 rm "s3://$R2_BUCKET/$path" </dev/null
done < "$out/delete.txt"
