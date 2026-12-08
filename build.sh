#!/bin/sh
# Builds the TailscaleMu packages with the official static arm64 Tailscale binaries:
#   dist/TailscaleMu-<version>-andromeda.muxapp   MustardOS 2606.0 Andromeda
#   dist/TailscaleMu-<version>-supernova.muxapp   MustardOS 2612 Supernova
# plus a .sha256 next to each (the in-app updater checks it).
#
#   APP_VERSION=v2.0.0 ./build.sh      release build (updates itself from GitHub releases)
#   ./build.sh                         test build, marked "dev", never updates itself
#
# The two packages carry the same code; FLAVOR only tells the updater which one to fetch.
# The service script detects the OS itself (init scripts on Andromeda, hooks on Supernova).
set -eu

TS_VERSION="${TS_VERSION:-1.106.4}"
TS_SHA256="${TS_SHA256:-60f9338104b1fef6cb1a9bfc2343ada46af245f31ec725851df267b8fa4d987d}"
TS_TARBALL="tailscale_${TS_VERSION}_arm64.tgz"
TS_URL="https://pkgs.tailscale.com/stable/$TS_TARBALL"
APP_VERSION="${APP_VERSION:-dev}"
APP="TailscaleMu"
FLAVORS="${FLAVORS:-andromeda supernova}"

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
BUILD="$ROOT/build"
DIST="$ROOT/dist"

mkdir -p "$BUILD" "$DIST"

SHA256() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | cut -d' ' -f1
	else
		shasum -a 256 "$1" | cut -d' ' -f1
	fi
}

if [ ! -f "$BUILD/$TS_TARBALL" ]; then
	curl -fL --retry 3 -o "$BUILD/$TS_TARBALL.part" "$TS_URL"
	mv "$BUILD/$TS_TARBALL.part" "$BUILD/$TS_TARBALL"
fi

ACTUAL=$(SHA256 "$BUILD/$TS_TARBALL")
if [ "$ACTUAL" != "$TS_SHA256" ]; then
	printf 'Checksum mismatch for %s\n  expected %s\n  got      %s\n' "$TS_TARBALL" "$TS_SHA256" "$ACTUAL" >&2
	exit 1
fi

if [ ! -f "$BUILD/LICENSE.tailscale-$TS_VERSION" ]; then
	# BSD-3 requires the licence to travel with redistributed binaries
	curl -fsSL --retry 3 -o "$BUILD/LICENSE.tailscale-$TS_VERSION" \
		"https://raw.githubusercontent.com/tailscale/tailscale/v${TS_VERSION}/LICENSE"
fi

for FLAVOR in $FLAVORS; do
	STAGE="$BUILD/stage-$FLAVOR"
	rm -rf "$STAGE"
	mkdir -p "$STAGE/$APP"

	# The app folder sits at the root of the archive: Archive Manager extracts it into MUOS/application
	for ITEM in main.lua conf.lua mux_launch.sh mux_lang.ini lib fskit bin scripts glyph; do
		cp -R "$ROOT/$ITEM" "$STAGE/$APP/"
	done
	cp "$ROOT/LICENSE" "$STAGE/$APP/LICENSE"
	printf '%s\n' "$APP_VERSION" >"$STAGE/$APP/VERSION"
	printf '%s\n' "$FLAVOR" >"$STAGE/$APP/FLAVOR"

	mkdir -p "$STAGE/$APP/ts"
	tar -xzf "$BUILD/$TS_TARBALL" -C "$STAGE/$APP/ts" --strip-components=1 \
		"tailscale_${TS_VERSION}_arm64/tailscale" "tailscale_${TS_VERSION}_arm64/tailscaled"
	cp "$BUILD/LICENSE.tailscale-$TS_VERSION" "$STAGE/$APP/ts/LICENSE.tailscale"
	chmod 755 "$STAGE/$APP/ts/tailscale" "$STAGE/$APP/ts/tailscaled" "$STAGE/$APP/bin/love" \
		"$STAGE/$APP/mux_launch.sh" "$STAGE/$APP/scripts/"*.sh

	OUT="$DIST/$APP-${APP_VERSION#v}-$FLAVOR.muxapp"
	rm -f "$OUT" "$OUT.sha256"
	if ! (cd "$STAGE" && zip -qr -X "$OUT" "$APP" -x '*.DS_Store') 2>/dev/null; then
		# Some Windows shells ship a zip that cannot run; Python writes the same archive, with unix modes
		rm -f "$OUT"
		PY=""
		for CANDIDATE in python3 python; do
			if "$CANDIDATE" -c 'import zipfile' >/dev/null 2>&1; then
				PY=$CANDIDATE
				break
			fi
		done
		[ -n "$PY" ] || { printf 'Need a working zip or Python to write %s\n' "$OUT" >&2; exit 1; }
		"$PY" - "$STAGE" "$APP" "$OUT" <<'EOF'
import os, sys, zipfile
stage, app, out = sys.argv[1:4]
EXEC = ("ts/tailscale", "ts/tailscaled", "bin/love", "mux_launch.sh", "scripts/tailscale.sh", "scripts/update.sh")
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for dirpath, dirs, files in os.walk(os.path.join(stage, app)):
        dirs.sort()
        for name in sorted(files):
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, stage).replace(os.sep, "/")
            info = zipfile.ZipInfo.from_file(full, rel)
            mode = 0o755 if rel.split("/", 1)[1] in EXEC else 0o644
            info.external_attr = (0o100000 | mode) << 16
            info.create_system = 3
            info.compress_type = zipfile.ZIP_DEFLATED
            with open(full, "rb") as f:
                z.writestr(info, f.read())
EOF
	fi
	printf '%s  %s\n' "$(SHA256 "$OUT")" "$(basename "$OUT")" >"$OUT.sha256"
	printf 'Built %s (Tailscale %s)\n' "$OUT" "$TS_VERSION"
done
