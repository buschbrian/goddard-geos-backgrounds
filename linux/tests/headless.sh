# A headless sway and a few words for the tests that run under one. Sourced, with $work made by the caller.
export XDG_RUNTIME_DIR=$work/run XDG_CONFIG_HOME=$work/config
mkdir -p "$XDG_RUNTIME_DIR" "$XDG_CONFIG_HOME"
chmod 700 "$XDG_RUNTIME_DIR"
unset WAYLAND_DISPLAY DISPLAY HYPRLAND_INSTANCE_SIGNATURE SWAYSOCK QT_QPA_PLATFORM
# No network: the tests never ask NASA.
export https_proxy=http://127.0.0.1:9 http_proxy=http://127.0.0.1:9

pass() { echo "ok: $*"; }
pause() { read -rt "$1" <> <(:) || true; }
# Up to 10 seconds, or $2, for something to become true.
until_true() {
  local end=$((SECONDS + ${2:-10}))
  while ((SECONDS <= end)); do if eval "$1"; then return 0; fi; pause 0.1; done
  return 1
}

start_sway() {
  printf 'output HEADLESS-1 resolution 1920x1080 scale 1\ndefault_border none\n' >"$work/sway.conf"
  # A copy has none of the file's extra rights, which a container may refuse.
  cp "$(command -v sway)" "$work/sway"
  WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 WLR_RENDERER=${WLR_RENDERER:-pixman} "$work/sway" -c "$work/sway.conf" >"$work/sway.log" 2>&1 &
  until_true 'compgen -G "$work/run/wayland-*[0-9]" >/dev/null && compgen -G "$work/run/sway-ipc.*" >/dev/null' || { cat "$work/sway.log"; return 1; }
  WAYLAND_DISPLAY=$(basename "$(compgen -G "$work/run/wayland-*[0-9]")")
  SWAYSOCK=$(compgen -G "$work/run/sway-ipc.*")
  export WAYLAND_DISPLAY SWAYSOCK
}
