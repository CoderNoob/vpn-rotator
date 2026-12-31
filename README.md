<div align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt="VPN Rotator app icon">
  <h1>VPN Rotator</h1>
  <p><strong>A native macOS WireGuard VPN that routes your whole Mac through a new exit IP and a never-reused local UDP port on every Connect.</strong></p>
  <p>
    <a href="https://github.com/CoderNoob/vpn-rotator/releases/latest"><img alt="Download for macOS 12+ Intel" src="https://img.shields.io/badge/Download-macOS%2012%2B%20%C2%B7%20Intel-2f6bff?style=for-the-badge&logo=apple&logoColor=white"></a>
    <img alt="Version 1.0.0" src="https://img.shields.io/badge/version-1.0.0-6f7cff?style=for-the-badge">
    <img alt="MIT License" src="https://img.shields.io/badge/license-MIT-22c55e?style=for-the-badge">
  </p>
</div>

VPN Rotator is a SwiftUI menu-free Mac app that wraps WireGuard with a strict pf kill switch. Press **Connect** and it picks an unused server profile, reserves a brand-new random local UDP port, brings up a full-device tunnel, verifies the exit IP actually changed to an IP you have never used before, and only then reports **Connected & protected**. Press **Disconnect** and it restores your original IP, DNS and network state.

It ships with a free Cloudflare WARP profile so it works immediately, and you can add any WireGuard `.conf` files you like for more exit locations.

---

## Screenshots

| Off — ready to connect | On — connected & protected |
| :---: | :---: |
| <img src="docs/screenshots/02-connect-button.png" alt="Blue Connect button" width="380"> | <img src="docs/screenshots/03-connected.png" alt="Red Disconnect button with green connected ring" width="380"> |
| **Off — main window** | **On — new VPN exit** |
| <img src="docs/screenshots/01-main-window.png" alt="VPN Rotator main window while disconnected" width="380"> | <img src="docs/screenshots/04-vpn-connection.png" alt="VPN CONNECTION card showing the VPN exit IP and location" width="380"> |

### Working — live session details

<img src="docs/screenshots/05-server-details.png" alt="Server, endpoint, local UDP port and session timer details" width="640">

- **Off** — your real connection is shown under *This Mac* (home IP, city and ISP are blurred in the screenshot above for privacy) while *VPN Connection* waits for you to connect.
- **On** — the ring turns green, the button becomes **Disconnect**, and the *VPN Connection* card shows the verified exit IP, location and provider.
- **Working** — while a tunnel is being established the button shows a spinner and `WORKING`; once connected the details card shows the active server, endpoint, the fresh local UDP port marked **never reused**, and a live session timer.

---

## Features

- **Full-device tunnel** — all IPv4/IPv6 traffic is routed through WireGuard (`utun`), not just the browser.
- **Fresh IP on every Connect** — the app remembers every exit IP it has used in `~/.vpnrotator/state.json` and refuses to stay connected on a previously used IP.
- **Never-reused local UDP ports** — each connection reserves a random port from the ephemeral range and persists it before connecting. Ports are never handed out twice.
- **Kill switch** — an anchored `pf` ruleset blocks traffic on the physical interface while connected, allowing only WireGuard endpoint UDP, DHCP, loopback and the tunnel. No leaks if the tunnel drops.
- **Clean disconnect** — tears down the tunnel, removes the pf anchor, restores the previous DNS servers and re-checks your real IP and location.
- **Crash-safe** — on launch or quit, any leftover tunnel, kill-switch rules, DNS override or session is cleaned up.
- **Multiple profiles** — add any number of WireGuard `.conf` files (Mullvad, Proton VPN, NordVPN, self-hosted, …) and the app rotates through them.
- **Built-in GitHub updater** — every installed app checks for a newer GitHub Release and offers to download, verify, install and relaunch it with one administrator authorization.
- **Native SwiftUI** — no Electron, no Xcode project required; builds with the system Swift toolchain.
- **Intel build** — `x86_64`, minimum macOS 12 (Monterey), distributed as a `.dmg`.

---

## Requirements

- macOS 12 Monterey or later (Intel `x86_64`).
- [MacPorts](https://www.macports.org/) with WireGuard tools:

  ```bash
  sudo port install wireguard-tools
  ```

- Only needed to build from source: Xcode Command Line Tools (`xcode-select --install`).

> The app uses the WireGuard tools from `/opt/local/bin` (MacPorts). Homebrew is not required.

---

## Install

1. Open the [latest release](https://github.com/CoderNoob/vpn-rotator/releases/latest).
2. Download **`VPNRotator-<version>.dmg`**.
3. Open the DMG and drag **VPN Rotator** into **Applications**.
4. Launch it. On first Connect, macOS asks for an administrator password so the helper can configure WireGuard, the kill switch and DNS.

> **First launch:** releases are ad-hoc signed (not notarized), so macOS may say it cannot verify the app. Right-click **VPN Rotator** in Applications and choose **Open**, or allow it under **System Settings → Privacy & Security → Open Anyway**.

The release also includes `VPNRotator.zip`, `VPNRotator-<version>.dmg.sha256` and `VPNRotator.zip.sha256` (used by the in-app updater for verification).

---

## Usage

1. **Connect** — verifies your real connection, picks the next unused server profile, picks a never-used local UDP port, enables the kill switch, opens the tunnel and checks that the exit IP is new.
2. **Disconnect** — closes the tunnel, turns off the kill switch, restores DNS and confirms your original IP/location.
3. **Add Configs…** — import one or more WireGuard `.conf` files for additional locations. **Configs Folder** opens `~/.vpnrotator/configs/` where the bundled free `warp.conf` lives.
4. **Updates** / **VPN Rotator → Check for Updates…** — check GitHub for a newer release immediately.

The first launch copies the bundled free Cloudflare WARP profile to `~/.vpnrotator/configs/warp.conf`. Add your own `.conf` files to get country/city diversity; the app rotates through configs and never reuses an exit IP history entry.

---

## Automatic updates

Each installed copy checks the repository's latest GitHub Release shortly after launch and every 6 hours. When a newer version is published, every app shows the same prompt:

> **A New Update Is Available**
> **Download?**
> **Yes** · **No** · **Later**

- **Yes** — downloads `VPNRotator.zip` from the latest GitHub Release, verifies its SHA-256 checksum (when `VPNRotator.zip.sha256` is attached), validates the new bundle and code signature, safely disconnects any active VPN, asks for administrator authorization, replaces the old app in place, and relaunches the new version.
- **No** — skips that version for automatic prompts.
- **Later** — asks again after 24 hours (or immediately if you check manually from the app menu).

If the update fails, the old app is rolled back/left untouched and a message explains why. The download and replacement are performed by the app; the old version is moved aside only after the new copy succeeds.

### Requesting an update for everybody

You publish an update by creating a new GitHub Release with a higher version. The included script does everything (version bump, Intel build, `.dmg`, updater `.zip`, checksums, commit, tag, push and GitHub Release):

```bash
scripts/release.sh 1.1.0 "What's new in 1.1.0"
```

Requirements: `gh auth login` once, and the folder is a clone/push target of the GitHub repo (`origin`).

The release asset names are important:

| Asset | Purpose |
| --- | --- |
| `VPNRotator.zip` | Downloaded and installed by the in-app updater |
| `VPNRotator.zip.sha256` | Optional SHA-256 checksum verified by the updater |
| `VPNRotator-<version>.dmg` | Drag-and-drop installer for people downloading manually |
| `VPNRotator-<version>.dmg.sha256` | Checksum for the DMG |

Apps with a lower `CFBundleShortVersionString` than the release tag (`v1.1.0` → `1.1.0`) will show the update prompt. `VPNUpdateRepository` in `Resources/Info.plist` points the updater at `CoderNoob/vpn-rotator`.

For manual publishing without the script: bump `CFBundleShortVersionString` in `Resources/Info.plist`, run `./build.sh`, create `VPNRotator.zip` with `ditto -c -k --keepParent build/VPNRotator.app build/VPNRotator.zip`, then create a GitHub Release tagged `v<version>` with the assets above.

---

## Build from source

```bash
git clone https://github.com/CoderNoob/vpn-rotator.git
cd vpn-rotator
./build.sh
open build/VPNRotator.app
```

`build.sh` compiles all Swift sources with `swiftc` for `x86_64-apple-macos12.0`, assembles `build/VPNRotator.app`, copies the helper scripts, icon and default WARP config, and ad-hoc signs the bundle.

To prepare a `.dmg` and updater zip without publishing a release, run the build steps from `scripts/release.sh` manually or run `scripts/release.sh` against your own repo.

### Project layout

```
Sources/
  VPNRotatorApp.swift    App entry, menu commands, termination cleanup
  VPNManager.swift       Connection/session state, rotation, IP verification
  HelperBridge.swift     Runs the privileged helper (sudo -n / osascript admin prompt)
  UpdateManager.swift    GitHub Release checks, prompt, download, checksum, install
  ConfigParser.swift     WireGuard .conf parser, tunnel staging, fresh port selection
  IPLookup.swift         Live public IP / geolocation lookup
  Models.swift           State and config models
  Views.swift            SwiftUI interface
Resources/
  Info.plist             Bundle metadata, version, update repo
  vpn-helper.sh          Root helper: WireGuard up/down, pf kill switch, DNS backup/restore
  warp-default.conf      Bundled free Cloudflare WARP WireGuard profile
  AppIcon.icns/.png      App icon
  make_icon.py           Procedural icon generator (Pillow)
scripts/
  release.sh             Build Intel DMG + updater ZIP and publish GitHub Release
docs/screenshots/        README screenshots
```

---

## How it works

- On Connect, `VPNManager` fetches your real IP, selects the next unused WireGuard config, reserves a random unused UDP port, and writes a staged config with `ListenPort` plus resolved endpoint IPs.
- `vpn-helper.sh` (run as root through `sudo -n`, or an `osascript` administrator prompt) configures WireGuard via `wg-quick`/`wireguard-go`, installs the pf anchor `vpnrotator` kill switch, sets DNS to the tunnel's resolvers, and records enough state to restore everything.
- The app then polls the public IP API until traffic leaves through the tunnel, rejects the exit if that IP was used before, and records the verified session.
- On Disconnect or quit, the helper tears down the tunnel, flushes the anchor, restores the prior DNS servers and pf state, and the app verifies your original IP is back.

Public IP lookups use `ipwho.is`, `ipinfo.io` and `api.ipify.org`. Update checks use `api.github.com`. There is no account system, analytics or telemetry.

---

## Privacy

- WireGuard configs and state live locally under `~/.vpnrotator/` with `0700`/`0600` permissions.
- The bundled `warp-default.conf` is a free Cloudflare WARP profile generated with `wgcf`; add your own profile if you prefer a different provider.
- The main-window screenshot in this README has your home IP, city, state and ISP blurred; the VPN exit IP/location card is shown unedited.

---

## Troubleshooting

- **"No usable WireGuard configs"** — make sure `~/.vpnrotator/configs/` contains at least `warp.conf`, or add a `.conf` from your VPN provider with **Add Configs…**.
- **Connect prompts for a password** — expected when `wireguard-tools`/the helper need root. Passwordless `sudo` is used automatically if configured.
- **Updates not configured** — check `VPNUpdateRepository` in `Resources/Info.plist` and that the GitHub repo has a published (non-draft, non-prerelease) Release with `VPNRotator.zip` attached.
- **Kill switch left on after an unclean exit** — relaunch the app; it detects leftover state and runs the helper `down` path. You can also run `sudo /bin/bash /path/to/VPNRotator.app/Contents/Resources/vpn-helper.sh down`.

---

## License

[MIT](LICENSE) © 2026 CoderNoob
