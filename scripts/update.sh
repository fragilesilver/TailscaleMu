#!/bin/sh
# Checks GitHub for a newer TailscaleMu release and installs it in place.
# check: exit 0 and record the tag if newer, 1 if up to date, 2 on error. install: update if newer.
# Based on mja00/muos-tailscale-plugin's updater.

APP_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
APP_NAME=$(basename "$APP_DIR")
REPO="fragilesilver/TailscaleMu"
API_URL="https://api.github.com/repos/$REPO/releases/latest"
DOWNLOAD_URL="https://github.com/$REPO/releases/download"
LATEST_FILE="/tmp/tailscalemu-latest"

CURRENT=$(cat "$APP_DIR/VERSION" 2>/dev/null)
# andromeda or supernova: which package to fetch. Stamped by build.sh.
FLAVOR=$(cat "$APP_DIR/FLAVOR" 2>/dev/null)

FETCH() {
	if command -v curl >/dev/null 2>&1; then
		curl -fsSL --retry 2 --connect-timeout 10 -o "$2" "$1"
	elif command -v wget >/dev/null 2>&1; then
		wget -q -T 10 -O "$2" "$1"
	else
		printf 'Neither curl nor wget is available\n' >&2
		return 1
	fi
}

# BusyBox sort may be built without -V
NEWER() {
	printf '%s %s\n' "${1#v}" "${2#v}" | awk '{
		n = split($1, a, "."); m = split($2, b, ".")
		for (i = 1; i <= (n > m ? n : m); i++) {
			if (a[i] + 0 > b[i] + 0) exit 0
			if (a[i] + 0 < b[i] + 0) exit 1
		}
		exit 1
	}'
}

CHECK() {
	rm -f "$LATEST_FILE"

	# Test builds are not releases, and "updating" them could install an older version
	case "$CURRENT" in
		v[0-9]*) ;;
		*)
			printf 'This is a test build (%s), so it does not update itself\n' "${CURRENT:-unknown}" >&2
			return 1
			;;
	esac
	case "$FLAVOR" in
		andromeda | supernova) ;;
		*)
			printf 'Unknown package flavour "%s"\n' "$FLAVOR" >&2
			return 2
			;;
	esac

	JSON=$(mktemp) || return 2
	if ! FETCH "$API_URL" "$JSON"; then
		rm -f "$JSON"
		printf 'Could not reach GitHub. Check the Wi-Fi connection.\n' >&2
		return 2
	fi
	LATEST=$(tr -d '\n' <"$JSON" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
	rm -f "$JSON"

	case "$LATEST" in
		v[0-9]*) ;;
		*)
			printf 'Unexpected release tag "%s"\n' "$LATEST" >&2
			return 2
			;;
	esac
	case "$LATEST" in *[!v0-9.]*)
		printf 'Unexpected release tag "%s"\n' "$LATEST" >&2
		return 2
		;;
	esac

	NEWER "$LATEST" "$CURRENT" || return 1
	printf '%s\n' "$LATEST" >"$LATEST_FILE"
	printf '%s\n' "$LATEST"
}

INSTALL() {
	CHECK >/dev/null
	case $? in
		1)
			printf 'Already up to date (%s)\n' "${CURRENT:-unknown}"
			return 0
			;;
		2) return 1 ;;
	esac
	LATEST=$(cat "$LATEST_FILE")
	ASSET="TailscaleMu-${LATEST#v}-$FLAVOR.muxapp"

	# Staging next to the app keeps the final swap a rename on the same filesystem
	PARENT=$(dirname "$APP_DIR")
	NEW="$PARENT/.$APP_NAME.new"
	OLD="$PARENT/.$APP_NAME.old"
	WORK=$(mktemp -d) || return 1
	rm -rf "$NEW" "$OLD"

	printf 'Downloading %s...\n' "$LATEST"
	if ! FETCH "$DOWNLOAD_URL/$LATEST/$ASSET" "$WORK/app.zip" ||
		! FETCH "$DOWNLOAD_URL/$LATEST/$ASSET.sha256" "$WORK/app.sha256"; then
		rm -rf "$WORK"
		printf 'Download failed\n'
		return 1
	fi

	EXPECTED=$(cut -d' ' -f1 <"$WORK/app.sha256")
	ACTUAL=$(sha256sum "$WORK/app.zip" | cut -d' ' -f1)
	if [ -z "$EXPECTED" ] || [ "$EXPECTED" != "$ACTUAL" ]; then
		rm -rf "$WORK"
		printf 'Checksum mismatch, update cancelled\n'
		return 1
	fi

	mkdir -p "$NEW"
	if ! unzip -q "$WORK/app.zip" -d "$NEW" || [ ! -f "$NEW/TailscaleMu/scripts/tailscale.sh" ] ||
		[ ! -f "$NEW/TailscaleMu/ts/tailscaled" ]; then
		rm -rf "$WORK" "$NEW"
		printf 'Could not unpack the update\n'
		return 1
	fi
	rm -rf "$WORK"
	chmod 755 "$NEW/TailscaleMu/ts/"tailscale* "$NEW/TailscaleMu/scripts/"*.sh \
		"$NEW/TailscaleMu/mux_launch.sh" "$NEW/TailscaleMu/bin/love" 2>/dev/null

	printf 'Installing...\n'
	WAS_RUNNING=""
	if pidof tailscaled >/dev/null 2>&1; then
		WAS_RUNNING=1
		"$APP_DIR/scripts/tailscale.sh" stop
	fi

	# Login state, the custom control server and settings survive the update
	for KEEP in state login_server save; do
		[ -e "$APP_DIR/$KEEP" ] && mv "$APP_DIR/$KEEP" "$NEW/TailscaleMu/$KEEP"
	done

	if mv "$APP_DIR" "$OLD" && mv "$NEW/TailscaleMu" "$APP_DIR"; then
		rm -rf "$OLD" "$NEW"
	else
		[ -d "$OLD" ] && [ ! -e "$APP_DIR" ] && mv "$OLD" "$APP_DIR"
		for KEEP in state login_server save; do
			[ -e "$NEW/TailscaleMu/$KEEP" ] && mv "$NEW/TailscaleMu/$KEEP" "$APP_DIR/$KEEP"
		done
		rm -rf "$NEW"
		printf 'Could not replace the app, kept %s\n' "$CURRENT"
		[ -n "$WAS_RUNNING" ] && "$APP_DIR/scripts/tailscale.sh" start
		return 1
	fi

	rm -f "$LATEST_FILE"
	[ -n "$WAS_RUNNING" ] && "$APP_DIR/scripts/tailscale.sh" start
	printf 'Updated to %s\n' "$LATEST"
}

case "$1" in
	check) CHECK ;;
	install) INSTALL ;;
	*)
		printf 'Usage: %s {check|install}\n' "$0" >&2
		exit 1
		;;
esac
