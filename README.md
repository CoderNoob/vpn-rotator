<div align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt="VPN Rotator app icon">
  <h1>VPN Rotator</h1>
  <p><strong>A native macOS WireGuard VPN that routes your whole Mac through a new exit IP and a never-reused local UDP port on every Connect.</strong></p>
  <p>
    <a href="https://github.com/CoderNoob/vpn-rotator/releases/latest"><img alt="Download for macOS 12+ Intel" src="https://img.shields.io/badge/Download-macOS%2012%2B%20%C2%B7%20Intel-2f6bff?style=for-the-badge&logo=apple&logoColor=white"></a>
    <img alt="Version 1.1.0" src="https://img.shields.io/badge/version-1.1.0-6f7cff?style=for-the-badge">
    <img alt="MIT License" src="https://img.shields.io/badge/license-MIT-22c55e?style=for-the-badge">
  </p>
</div>

VPN Rotator is a native SwiftUI macOS app that wraps WireGuard with a strict `pf` kill switch. Press **Connect** and it picks an unused server profile, reserves a brand-new random local UDP port, brings up a full-device tunnel, verifies the exit IP actually changed to an IP you have never used before, and only then reports **Connected & protected**. Press **Disconnect** and it restores your original IP, DNS and network state.

It ships with a free Cloudflare WARP profile so it works immediately, and you can add any WireGuard `.conf` files you like for more exit locations.

---

## Screenshots

| Off — ready to connect | On — connected & protected |
| :---: | :---: |
| <img src="docs/screenshots/off-connect.png" alt="Blue Connect button" width="400"> | <img src="docs/screenshots/on-connected.png" alt="Red Disconnect button with green connected ring" width="400"> |

<p align="center">
  <img src="docs/screenshots/off-main-window.png" alt="VPN Rotator main window while disconnected" width="380">
</p>
<p align="center"><sub><b>Off — main window.</b> Your real connection is shown under <i>This Mac</i> (blurred here for privacy) while <i>VPN Connection</i> waits for a Connect.</sub></p>

| On — new VPN exit | Working — live session details |
| :---: | :---: |
| <img src="docs/screenshots/on-vpn-connection.png" alt="VPN Connection card showing the verified exit IP, location and provider" width="400"> | <img src="docs/screenshots/on-session-details.png" alt="Server, endpoint, local UDP port and session timer details" width="400"> |

- **Off** — the ring is blue, the kill switch is off, and the app shows your real connection next to the waiting VPN card.
- **On** — the ring turns green, the button becomes **Disconnect**, and the *VPN Connection* card shows the verified exit IP, location and provider.
- **Working** — while a tunnel is being established the button shows a spinner and `WORKING`; once connected, the details card shows the active server, endpoint, the fresh local UDP port marked **never reused**, and a live session timer.

---

## Features

- **Full-device tunnel** — all IPv4/IPv6 traffic is routed through WireGuard (`utun`), not just the browser.
- **Fresh IP on every Connect** — the app remembers every exit IP it has used in `~/.vpnrotator/state.json` and refuses to stay connected on a previously used IP.
- **Never-reused local UDP ports** — each connection reserves a random port from the ephemeral range and persists it before connecting. Ports are never handed out twice.
- **Kill switch** — an anchored `pf` ruleset blocks traffic on the physical interface while connected, allowing only WireGuard endpoint UDP, DHCP, loopback and the tunnel. No leaks if the tunnel drops.
- **Clean disconnect** — tears down the tunnel, removes the pf anchor, restores the previous DNS servers and re-checks your real IP and location.
- **Crash-safe** — on launch or quit, any leftover tunnel, kill-switch rules, DNS override or session is cleaned up.
- **Multiple profiles** — add any number of WireGuard `.conf` files (Mullvad, Proton VPN, NordVPN, self-hosted, …) and the app rotates through them.
- **Built-in GitHub updater** — the app checks for newer releases, shows a styled update prompt with release notes, tracks download and install progress, verifies the download, installs it with one administrator authorization and relaunches.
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

---

## Usage

1. **Connect** — verifies your real connection, picks the next unused server profile, picks a never-used local UDP port, enables the kill switch, opens the tunnel and checks that the exit IP is new.
2. **Disconnect** — closes the tunnel, turns off the kill switch, restores DNS and confirms your original IP/location.
3. **Add Configs…** — import one or more WireGuard `.conf` files for additional locations. **Configs Folder** opens `~/.vpnrotator/configs/` where the bundled free `warp.conf` lives.
4. **Updates** / **VPN Rotator → Check for Updates…** — check GitHub for a newer release.

The first launch copies the bundled free Cloudflare WARP profile to `~/.vpnrotator/configs/warp.conf`. Add your own `.conf` files to get country/city diversity; the app rotates through configs and never reuses an exit IP history entry.

---

## Build from source

```bash
git clone https://github.com/CoderNoob/vpn-rotator.git
cd vpn-rotator
./build.sh
open build/VPNRotator.app
```

`build.sh` compiles all Swift sources with `swiftc` for `x86_64-apple-macos12.0`, assembles `build/VPNRotator.app`, copies the helper script, icon and default WARP config, and ad-hoc signs the bundle.

### Project layout

```
Sources/
  VPNRotatorApp.swift    App entry, menu commands, termination cleanup
  VPNManager.swift       Connection/session state, rotation, IP verification
  HelperBridge.swift     Runs the privileged helper (sudo -n / osascript admin prompt)
  UpdateManager.swift    GitHub Release checks, download, checksum, install
  UpdateUI.swift         Styled update prompt, progress and result dialogs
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
- The main-window screenshot has the real-connection details blurred for privacy; the VPN exit IP and location card is shown unedited.

---

## Troubleshooting

- **"No usable WireGuard configs"** — make sure `~/.vpnrotator/configs/` contains at least `warp.conf`, or add a `.conf` from your VPN provider with **Add Configs…**.
- **Connect prompts for a password** — expected when `wireguard-tools`/the helper need root. Passwordless `sudo` is used automatically if configured.
- **Kill switch left on after an unclean exit** — relaunch the app; it detects leftover state and runs the helper `down` path. You can also run `sudo /bin/bash /path/to/VPNRotator.app/Contents/Resources/vpn-helper.sh down`.

---

## License

[MIT](LICENSE) © 2026 CoderNoob
