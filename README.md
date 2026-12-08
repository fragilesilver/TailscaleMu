# TailscaleMu

Tailscale for **[MustardOS](https://muos.dev/)** on the **Anbernic RG35XX family** (Allwinner H700), with a controller UI built on **[fskit](https://github.com/fragilesilver/fskit)**, the LÖVE2D kit behind BatteryMu, ClockMu, JarMu, SwapMu and ScrapMu.

A fork of [mja00/muos-tailscale-plugin](https://github.com/mja00/muos-tailscale-plugin), which brought Tailscale back after MustardOS 2606.0 removed the bundled service. TailscaleMu keeps its daemon handling and updater and replaces the Mustard Terminal text menu with a full-screen fskit app. It also supports Supernova.

> **muOS releases:** each release has two packages, built from the same code:
> - `TailscaleMu-<version>-andromeda.muxapp`: MustardOS **2606.0 Andromeda**
> - `TailscaleMu-<version>-supernova.muxapp`: MustardOS **2612 Supernova**

## Install

1. Download the package for your MustardOS release from [Releases](https://github.com/fragilesilver/TailscaleMu/releases).
2. Copy it to the `ARCHIVE` folder on SD1.
3. Open **Applications → Archive Manager** and install it.
4. Open **Applications → Tailscale**.

**Coming from mja00's Tailscale app?** Stop Tailscale in the old app first. TailscaleMu installs alongside it as `MUOS/application/TailscaleMu` and copies the old app's `state` on first start, so the device keeps its identity and you don't need to log in again. Then remove the old `Tailscale` app. If you turned on **Start on Boot** in the old app, turn it off there before removing it, or turn it on in TailscaleMu, which removes the old app's boot script.

## Use

| Button | Action |
|--------|--------|
| **D-pad** | Move |
| **A** / **START** | Select |
| **SELECT** | Theme |
| **B** | Back (asks before quitting) |
| **L1 / R1** | Page (device list, output) |

The top cards show the connection status, the device's tailnet IPv4 address and its MagicDNS name. The menu changes with the state:

- **Start Tailscale** starts the daemon.
- **Log In** shows a QR code and the login URL. Scan it with your phone and approve the device; the screen closes on its own once you're in. B cancels.
- **Show Devices** lists the other devices on your tailnet: online first, with IP and OS.
- **Disconnect**, **Log Out** (asks first) and **Stop Tailscale** do what they say.
- **Start on Boot** starts Tailscale automatically and turns on **Advanced → User Init Scripts**, which muOS needs for this:
  - On **Andromeda** it adds an init script (`MUOS/init/tailscalemu.sh`) that waits up to 2 minutes for Wi-Fi.
  - On **Supernova** it adds a `network_connect` hook (`MUOS/hook/network_connect/tailscalemu.sh`), so Tailscale starts each time Wi-Fi connects.
- **Check for Updates** / **Update to vX.Y.Z** downloads the matching package from this repo's releases, checks its SHA-256 and swaps the app in place. Your login and theme are kept, and Tailscale restarts if it was running.
- **Ten themes** (fskit): press SELECT.

Quitting the app leaves Tailscale running. Once the daemon is up, `tailscale` is linked into `/usr/bin`, so the CLI works over SSH:

```sh
tailscale status
tailscale ip -4
```

## Details

- Node state: `MUOS/application/TailscaleMu/state`. On first start it is copied from mja00's app (`application/Tailscale/state`) or from muOS 2601's `/opt/muos/config/tailscale`, whichever exists.
- The daemon uses the kernel TUN device when available, otherwise userspace networking. In userspace mode other devices can still reach this one (SSH, SFTP, Syncthing), but outbound traffic from the device doesn't go through the tailnet.
- Headscale or another control server: put its URL on the first line of `MUOS/application/TailscaleMu/login_server`.
- Logs: app `TailscaleMu/tailscalemu.log`, daemon `/tmp/tailscaled.log`.

### Layout

| Path | What |
|------|------|
| `main.lua`, `conf.lua` | the fskit UI |
| `lib/job.lua` | runs shell commands in the background so the UI never blocks |
| `lib/json.lua` | reads `tailscale status --json` (no `jq` needed) |
| `lib/login.lua` | reads the login URL and the half-block QR code from `tailscale up --qr` |
| `scripts/tailscale.sh` | starts and stops the daemon, handles autostart (from mja00's app) |
| `scripts/update.sh` | in-app updater (from mja00's app) |
| `fskit/` | vendored fskit 0.3.1 |
| `bin/` | LÖVE 11.5 for aarch64 |
| `ts/` | the Tailscale binaries, added by `build.sh` |

## Build

```sh
./build.sh                       # dist/TailscaleMu-dev-{andromeda,supernova}.muxapp (test build, never self-updates)
APP_VERSION=v2.0.0 ./build.sh    # release build
```

Downloads the pinned Tailscale release from `pkgs.tailscale.com` and checks its SHA-256. To change the version, override both `TS_VERSION` and `TS_SHA256`.

## Releases

A daily workflow checks `pkgs.tailscale.com` and opens a `chore: bump tailscale to X.Y.Z` PR when a new stable version ships. Each build smoke-tests both packages on an arm64 runner with `test/smoke.sh`: it unpacks the package, starts the daemon, switches autostart on and off, and feeds real `status --json` and `up --qr` output through the app's Lua parsers (`test/parsers.lua`). It can't cover the device kernel or MustardOS. Push a `vX.Y.Z` tag to build and publish both packages.

## Licence

MIT for this project (see `LICENSE`, from the upstream project). The vendored **fskit** is GPL-3.0 with a non-commercial exception (see the [fskit repo](https://github.com/fragilesilver/fskit)); its fonts are SIL OFL 1.1. The bundled Tailscale binaries are BSD-3-Clause; their licence ships as `ts/LICENSE.tailscale`. Tailscale is a trademark of Tailscale Inc.; this project is not affiliated with Tailscale or MustardOS.
