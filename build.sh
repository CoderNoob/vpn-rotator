#!/bin/bash
# Builds VPNRotator.app with the system Swift toolchain (no Xcode project needed).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/VPNRotator.app"
ARCH="$(uname -m)"
SDK="$(xcrun --show-sdk-path)"

echo "==> Compiling Swift sources ($ARCH, SDK $SDK)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc \
    -O \
    -target "${ARCH}-apple-macos12.0" \
    -sdk "$SDK" \
    -framework SwiftUI \
    -framework AppKit \
    -framework Foundation \
    -o "$APP/Contents/MacOS/VPNRotator" \
    "$ROOT"/Sources/*.swift

echo "==> Assembling app bundle"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/vpn-helper.sh" "$APP/Contents/Resources/vpn-helper.sh"
chmod 755 "$APP/Contents/Resources/vpn-helper.sh"
cp "$ROOT/Resources/warp-default.conf" "$APP/Contents/Resources/warp-default.conf"
chmod 644 "$APP/Contents/Resources/warp-default.conf"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    chmod 644 "$APP/Contents/Resources/AppIcon.icns"
else
    echo "    (warning: Resources/AppIcon.icns missing — run /usr/bin/python3 Resources/make_icon.py)"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Ad-hoc code signing"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || echo "    (ad-hoc signing skipped)"

echo "==> Built $APP"
