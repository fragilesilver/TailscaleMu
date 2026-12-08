# Changelog

All notable changes to TailscaleMu are documented here.
Format based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
this project follows [Semantic Versioning](https://semver.org/).

## [Unreleased]

Forked from [mja00/muos-tailscale-plugin](https://github.com/mja00/muos-tailscale-plugin) v1.0.3 (Tailscale 1.106.4).

### Added
- **fskit UI** (LÖVE 11.5, fskit 0.3.1) in place of the Mustard Terminal menu: status cards (status, address, MagicDNS name), a state-aware menu, the shared footer, dialogs and ten themes (SELECT).
- **QR login on screen**: the half-block QR code from `tailscale up --qr` is parsed and drawn as a real, scannable image, next to the login URL. The screen closes itself once the device is approved.
- **Device list**: peers sorted online-first, with IP and OS.
- **Supernova (2612) support**: Start on Boot uses Supernova's `network_connect` hook; Andromeda keeps the init script. The service script picks the right one on the device.
- **Two packages per release**: `-andromeda` and `-supernova`; the updater fetches the one that matches.
- **Moving over from mja00's app**: the old app's node state is copied on first start, and its boot script is removed when Start on Boot changes.
- `test/parsers.lua`: runs the app's JSON and QR parsers on real CLI output in CI.

### Changed
- App folder is `MUOS/application/TailscaleMu`; Tailscale binaries live in `ts/`, scripts in `scripts/`.
- No `jq` dependency: status JSON is parsed in Lua and the release tag with `sed`.
- Every CLI call runs as a background job, so the UI never freezes waiting for Tailscale or the network.
- The updater points at `fragilesilver/TailscaleMu` releases.

### Removed
- `menu.sh` and the Mustard Terminal launcher.
