#!/bin/sh
# Controls the bundled Tailscale daemon. Based on mja00/muos-tailscale-plugin, which mirrors the
# service script MustardOS shipped before 2606.0.
#   start | stop | restart | boot | autostart [on|off]

APP_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)

TS_DAEMON="$APP_DIR/ts/tailscaled"
TS_CLI="$APP_DIR/ts/tailscale"
TS_STATEDIR="$APP_DIR/state"
# Earlier homes of the node identity, newest first: mja00's Tailscale app, then muOS 2601's service
TS_LEGACY_STATEDIRS="$(dirname "$APP_DIR")/Tailscale/state /opt/muos/config/tailscale"
# The CLI defaults to this socket, so a plain `tailscale` over SSH reaches the daemon without flags
TS_RUNDIR="/var/run/tailscale"
TS_SOCKET="$TS_RUNDIR/tailscaled.sock"
TS_LOG="/tmp/tailscaled.log"
TS_CLI_LINK="/usr/bin/tailscale"

MUOS_STORE_DIR="${MUOS_STORE_DIR:-/run/muos/storage}"
HOOK_SCRIPT="/opt/muos/script/system/hook.sh"
# Supernova (2612) runs event hooks; Andromeda (2606.0) runs init scripts once at boot.
# Both are gated on Advanced > User Init Scripts.
if [ -f "$HOOK_SCRIPT" ]; then
	AUTOSTART_FILE="$MUOS_STORE_DIR/hook/network_connect/tailscalemu.sh"
else
	AUTOSTART_FILE="$MUOS_STORE_DIR/init/tailscalemu.sh"
fi
# Files older builds may have left behind; removed when autostart is turned off
AUTOSTART_OLD="$MUOS_STORE_DIR/init/tailscale.sh $MUOS_STORE_DIR/init/tailscalemu.sh $MUOS_STORE_DIR/hook/network_connect/tailscalemu.sh"

TS_PIDS() {
	pidof tailscaled 2>/dev/null
}

TS_RUNNING() {
	[ -n "$(TS_PIDS)" ]
}

# An update replaces the binaries but leaves the previous daemon running, and the CLI rejects a mismatched daemon
DAEMON_STALE() {
	VERSIONS=$("$TS_CLI" version --daemon --json 2>/dev/null) || return 1
	CLIENT=$(printf '%s' "$VERSIONS" | sed -n 's/.*"long": "\([^"]*\)".*/\1/p')
	DAEMON=$(printf '%s' "$VERSIONS" | sed -n 's/.*"daemonLong": "\([^"]*\)".*/\1/p')
	[ -n "$DAEMON" ] && [ "$CLIENT" != "$DAEMON" ]
}

# Keeps the device's node identity when moving from an older Tailscale app instead of re-authenticating
MIGRATE_LEGACY_STATE() {
	[ -f "$TS_STATEDIR/tailscaled.state" ] && return 0
	for DIR in $TS_LEGACY_STATEDIRS; do
		if [ -f "$DIR/tailscaled.state" ]; then
			cp -a "$DIR/." "$TS_STATEDIR/"
			return 0
		fi
	done
}

TUN_MODE() {
	if [ ! -c /dev/net/tun ]; then
		modprobe tun >/dev/null 2>&1
	fi

	if [ -c /dev/net/tun ]; then
		printf 'tailscale0'
	else
		printf 'userspace-networking'
	fi
}

START() {
	if TS_RUNNING; then
		DAEMON_STALE || return 0
		STOP
	fi

	mkdir -p "$TS_STATEDIR" "$TS_RUNDIR"
	MIGRATE_LEGACY_STATE
	rm -f "$TS_SOCKET"

	# setsid keeps the daemon alive after the app that launched it exits
	setsid "$TS_DAEMON" \
		--statedir="$TS_STATEDIR" \
		--socket="$TS_SOCKET" \
		--tun="$(TUN_MODE)" \
		>"$TS_LOG" 2>&1 </dev/null &

	i=0
	while [ ! -S "$TS_SOCKET" ] && [ "$i" -lt 20 ]; do
		sleep 0.5
		i=$((i + 1))
	done

	ln -sf "$TS_CLI" "$TS_CLI_LINK" 2>/dev/null

	if [ -S "$TS_SOCKET" ]; then
		return 0
	fi
	printf 'tailscaled did not start. See %s\n' "$TS_LOG" >&2
	return 1
}

STOP() {
	PIDS=$(TS_PIDS)
	[ -n "$PIDS" ] || return 0

	# shellcheck disable=SC2086
	kill $PIDS 2>/dev/null

	i=0
	while TS_RUNNING && [ "$i" -lt 20 ]; do
		sleep 0.25
		i=$((i + 1))
	done

	if TS_RUNNING; then
		# shellcheck disable=SC2046
		kill -9 $(TS_PIDS) 2>/dev/null
	fi

	rm -f "$TS_SOCKET"
}

AUTOSTART_ENABLED() {
	[ -f "$AUTOSTART_FILE" ]
}

# Andromeda runs init scripts before Wi-Fi is up, and starting without IPv4 leaves tailscaled stuck in
# backoff, so boot waits up to 2 minutes. Supernova's network_connect hook fires once Wi-Fi is up.
BOOT() {
	i=0
	while ! ip -4 route show default | grep -q . && [ "$i" -lt 120 ]; do
		sleep 1
		i=$((i + 1))
	done

	START
}

AUTOSTART_ON() {
	AUTOSTART_OFF
	mkdir -p "$(dirname "$AUTOSTART_FILE")" || return 1
	printf '#!/bin/sh\n# Installed by TailscaleMu\n"%s/scripts/tailscale.sh" boot\n' "$APP_DIR" >"$AUTOSTART_FILE" || return 1

	# Init scripts and hooks only run when this advanced setting is on
	# shellcheck source=/dev/null
	. /opt/muos/script/var/config.sh
	if [ "$(GET_VAR "config" "settings/advanced/user_init")" != "1" ]; then
		SET_VAR "config" "settings/advanced/user_init" "1"
		printf 'Turned on Advanced > User Init Scripts\n'
	fi
}

AUTOSTART_OFF() {
	for F in $AUTOSTART_OLD; do
		# Only remove a file this app (or mja00's) wrote
		if [ -f "$F" ] && grep -q 'Installed by \(TailscaleMu\|the Tailscale application\)' "$F"; then
			rm -f "$F"
		fi
	done
}

case "$1" in
	start) START ;;
	stop) STOP ;;
	boot) BOOT ;;
	restart)
		STOP
		START
		;;
	autostart)
		case "$2" in
			on) AUTOSTART_ON ;;
			off) AUTOSTART_OFF ;;
			*) AUTOSTART_ENABLED ;;
		esac
		;;
	*)
		printf 'Usage: %s {start|stop|boot|restart|autostart [on|off]}\n' "$0" >&2
		exit 1
		;;
esac
