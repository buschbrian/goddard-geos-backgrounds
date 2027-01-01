#!/bin/sh
# Runs a command on a headless sway desktop of its own.
command -v sway >/dev/null || exit 77
run=$(mktemp -d)
trap 'kill $desktop 2>/dev/null; rm -rf "$run"' EXIT
export XDG_RUNTIME_DIR="$run"
# A copy has none of the file's extra rights, which a container may refuse.
cp "$(command -v sway)" "$run/sway"
echo "output HEADLESS-1 resolution 1280x800" >"$run/config"
WLR_BACKENDS=headless WLR_RENDERER=pixman "$run/sway" -c "$run/config" >"$run/log" 2>&1 &
desktop=$!
tries=0
until WAYLAND_DISPLAY=$(ls "$run" | grep -m1 -x 'wayland-[0-9]*'); do
    tries=$((tries + 1))
    [ $tries -lt 100 ] || { cat "$run/log"; exit 1; }
    sleep 0.1
done
export WAYLAND_DISPLAY
"$@"
