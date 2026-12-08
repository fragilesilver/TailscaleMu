#!/bin/sh
# Installs a TailscaleMu package into a temp dir and drives the daemon the way the app does, then feeds
# the CLI's real output through the app's Lua parsers (lib/json.lua, lib/login.lua).
# Needs root, arm64 Linux, network access, unzip and luajit.
#   sudo ./test/smoke.sh [dist/TailscaleMu-...-andromeda.muxapp]
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
TS_VERSION=$(sed -n 's/^TS_VERSION=.*:-\([^}]*\)}.*/\1/p' "$ROOT/build.sh")
PKG="${1:-$(find "$ROOT/dist" -name 'TailscaleMu-*-andromeda.muxapp' | head -n 1)}"
WORK=$(mktemp -d)
APP="$WORK/TailscaleMu"

FAIL() {
	printf 'FAIL: %s\n' "$1" >&2
	[ -f /tmp/tailscaled.log ] && sed 's/^/  tailscaled: /' /tmp/tailscaled.log >&2
	exit 1
}

CLEANUP() {
	"$APP/scripts/tailscale.sh" stop >/dev/null 2>&1 || true
	rm -rf "$WORK"
}
trap CLEANUP EXIT

unzip -q "$PKG" -d "$WORK"
# Info-ZIP on some hosts drops modes; the launcher chmods these on the device too
chmod +x "$APP/ts/"tailscale* "$APP/scripts/"*.sh "$APP/mux_launch.sh" "$APP/bin/love"

for f in main.lua conf.lua mux_launch.sh mux_lang.ini VERSION FLAVOR fskit/init.lua lib/json.lua lib/job.lua \
	lib/login.lua scripts/tailscale.sh scripts/update.sh ts/tailscale ts/tailscaled ts/LICENSE.tailscale bin/love; do
	[ -e "$APP/$f" ] || FAIL "$f missing from the archive"
done
# Archive Manager wants everything inside the app folder
[ "$(unzip -Z1 "$PKG" | grep -cv '^TailscaleMu/')" -eq 0 ] || FAIL "archive has entries outside TailscaleMu/"
printf 'ok: package layout (%s)\n' "$(cat "$APP/FLAVOR")"

ACTUAL_VERSION=$("$APP/ts/tailscale" version | head -n 1)
[ "$ACTUAL_VERSION" = "$TS_VERSION" ] || FAIL "tailscale version is $ACTUAL_VERSION, expected $TS_VERSION"
printf 'ok: bundled tailscale %s\n' "$ACTUAL_VERSION"

"$APP/scripts/tailscale.sh" start || FAIL "tailscale.sh start did not create the socket"
pidof tailscaled >/dev/null || FAIL "tailscaled is not running"
[ "$(readlink /usr/bin/tailscale)" = "$APP/ts/tailscale" ] || FAIL "/usr/bin/tailscale is not linked to the bundled CLI"
printf 'ok: daemon started\n'

# Autostart writes and removes the right file for the OS (no hook.sh here, so Andromeda's init dir)
export MUOS_STORE_DIR="$WORK/store"
mkdir -p /opt/muos/script/var
[ -f /opt/muos/script/var/config.sh ] || printf 'GET_VAR() { printf 1; }\nSET_VAR() { :; }\n' >/opt/muos/script/var/config.sh
"$APP/scripts/tailscale.sh" autostart on || FAIL "autostart on failed"
[ -f "$MUOS_STORE_DIR/init/tailscalemu.sh" ] || FAIL "autostart did not write init/tailscalemu.sh"
"$APP/scripts/tailscale.sh" autostart || FAIL "autostart does not report on"
"$APP/scripts/tailscale.sh" autostart off
"$APP/scripts/tailscale.sh" autostart && FAIL "autostart still on after off"
printf 'ok: autostart on/off\n'

tailscale status --json >"$WORK/status.json" || true
timeout 20 tailscale up --qr --qr-format=small >"$WORK/login.txt" 2>&1 || true

luajit "$ROOT/test/parsers.lua" "$APP" "$WORK/status.json" "$WORK/login.txt" || FAIL "Lua parsers rejected the CLI output"

"$APP/scripts/tailscale.sh" stop
pidof tailscaled >/dev/null && FAIL "tailscaled still running after stop"
printf 'ok: daemon stopped\n'
