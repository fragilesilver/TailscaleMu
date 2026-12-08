#!/bin/sh
# HELP: Connect this device to your Tailscale network
# ICON: tailscale
# GRID: Tailscale

# shellcheck source=/dev/null
. /opt/muos/script/var/func.sh

APP_NAME="TailscaleMu"

# The frontend runs us as "$RUN_APP"/mux_launch.sh "$RUN_APP" (Andromeda 2606.0 and Supernova 2612
# alike), so $1 is our own folder. Trust it, then our own location, then the storage bind paths.
APP_SUBPATH="application/$APP_NAME"
APP_DIR="${1:-}"
[ -n "$APP_DIR" ] && [ -f "$APP_DIR/mux_launch.sh" ] || APP_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
# shellcheck disable=SC2153 # MUOS_SHARE_DIR comes from func.sh
[ -n "$APP_DIR" ] && [ -f "$APP_DIR/mux_launch.sh" ] || APP_DIR="$MUOS_SHARE_DIR/$APP_SUBPATH"
[ -d "$APP_DIR" ] || APP_DIR="$MUOS_STORE_DIR/$APP_SUBPATH"
[ -d "$APP_DIR" ] || APP_DIR="$(GET_VAR "device" "storage/rom/mount")/MUOS/$APP_SUBPATH"

BIN_DIR="$APP_DIR/bin"
LOVE_BIN="$BIN_DIR/love"
LOG_FILE="$APP_DIR/tailscalemu.log"

# Theme setting, written from Lua with plain io (fskit.muos.dataDir("TailscaleMu"))
DATA_DIR="$APP_DIR/save"
mkdir -p "$DATA_DIR"
export TAILSCALEMU_DATA="$DATA_DIR"
export TAILSCALEMU_DIR="$APP_DIR"
# Hands MUOS_STORE_DIR to scripts/tailscale.sh for the autostart path
export MUOS_STORE_DIR

# Render target: the panel's native size; fskit picks its layout from it
SCREEN_W="$(GET_VAR device mux/width)"
SCREEN_H="$(GET_VAR device mux/height)"
SCREEN_RES="${SCREEN_W:-640}x${SCREEN_H:-480}"

SET_ENV() {
	export HOME="$APP_DIR"
	export XDG_DATA_HOME="$APP_DIR/.local/share"
	export XDG_CONFIG_HOME="$APP_DIR/.local/config"
	export SDL_GAMECONTROLLERCONFIG_FILE="/usr/lib/gamecontrollerdb.txt"
	export LD_LIBRARY_PATH="$BIN_DIR/libs.aarch64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
}

command -v STOP_MUSIC >/dev/null 2>&1 && STOP_MUSIC
killall -q playbgm.sh mpg123 2>/dev/null || true

echo app >/tmp/act_go

chmod +x "$LOVE_BIN" "$APP_DIR/ts/tailscale" "$APP_DIR/ts/tailscaled" "$APP_DIR/scripts/"*.sh 2>/dev/null || true
cd "$APP_DIR" || exit 1

SET_ENV
SET_VAR "system" "foreground_process" "love"
"$LOVE_BIN" . "$SCREEN_RES" >"$LOG_FILE" 2>&1
