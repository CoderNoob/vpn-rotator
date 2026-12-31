#!/bin/bash
# Builds VPNRotator.app (Intel x86_64, macOS 12+), packages a DMG for humans
# and a ZIP for the in-app updater, then publishes a GitHub Release.
#
# Usage:
#   scripts/release.sh X.Y.Z ["What's new in X.Y.Z"]
#
# Requirements: gh (authenticated with `gh auth login`), git, hdiutil.
set -euo pipefail

VERSION="${1:-}"
NOTES="${2:-}"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Usage: $0 X.Y.Z [\"Release notes\"]" >&2
    exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if ! command -v gh >/dev/null 2>&1; then
    echo "error: GitHub CLI ('gh') is required. Install it and run: gh auth login" >&2
    exit 1
fi
if ! gh auth status >/dev/null 2>&1; then
    echo "error: gh is not logged in. Run: gh auth login" >&2
    exit 1
fi
if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "error: $ROOT is not a git repository." >&2
    exit 1
fi

REPO="$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)"
if [ -z "$REPO" ]; then
    echo "error: no GitHub repository found for this folder." >&2
    echo "       Create it first, e.g.: gh repo create CoderNoob/vpn-rotator --public --source=. --remote=origin --push" >&2
    exit 1
fi

TAG="v$VERSION"
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null 2>&1; then
    echo "error: tag $TAG already exists locally. Bump the version instead." >&2
    exit 1
fi
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    echo "error: release $TAG already exists on GitHub. Bump the version instead." >&2
    exit 1
fi

echo "==> Releasing VPN Rotator $VERSION to $REPO"

# Stamp the version into Info.plist and point the updater at this repository.
set_plist() {
    local key="$1" value="$2"
    if /usr/libexec/PlistBuddy -c "Print :$key" Resources/Info.plist >/dev/null 2>&1; then
        if [ "$(/usr/libexec/PlistBuddy -c "Print :$key" Resources/Info.plist)" != "$value" ]; then
            /usr/libexec/PlistBuddy -c "Set :$key $value" Resources/Info.plist
        fi
    else
        /usr/libexec/PlistBuddy -c "Add :$key string $value" Resources/Info.plist
    fi
}
set_plist CFBundleShortVersionString "$VERSION"
set_plist CFBundleVersion "$VERSION"
set_plist VPNUpdateRepository "$REPO"

# Build the Intel x86_64 / macOS 12+ app bundle.
./build.sh
ARCHS="$(/usr/bin/lipo -archs build/VPNRotator.app/Contents/MacOS/VPNRotator)"
echo "==> Built architectures: $ARCHS"
if [[ "$ARCHS" != *"x86_64"* ]]; then
    echo "error: build did not produce an x86_64 binary (got: $ARCHS)" >&2
    exit 1
fi

# ZIP for the in-app updater (must be named VPNRotator.zip).
ZIP="$ROOT/build/VPNRotator.zip"
rm -f "$ZIP" "$ZIP.sha256"
/usr/bin/ditto -c -k --keepParent "$ROOT/build/VPNRotator.app" "$ZIP"

# DMG for people downloading from the Releases page.
DMG="$ROOT/build/VPNRotator-$VERSION.dmg"
STAGE="$ROOT/build/dmg-stage"
rm -rf "$STAGE" "$DMG" "$DMG.sha256"
mkdir -p "$STAGE"
/usr/bin/ditto "$ROOT/build/VPNRotator.app" "$STAGE/VPNRotator.app"
ln -s /Applications "$STAGE/Applications"
/usr/bin/hdiutil create -volname "VPN Rotator $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"

(
    cd "$ROOT/build"
    /usr/bin/shasum -a 256 VPNRotator.zip > VPNRotator.zip.sha256
    /usr/bin/shasum -a 256 "VPNRotator-$VERSION.dmg" > "VPNRotator-$VERSION.dmg.sha256"
)

# Commit the release changes, tag it, and push.
git add -A
if ! git diff --cached --quiet; then
    git commit -m "Release $TAG"
fi
git tag -a "$TAG" -m "VPN Rotator $VERSION"
CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
git push -u origin "$CURRENT_BRANCH"
git push origin "$TAG"

if [ -z "$NOTES" ]; then
    NOTES="VPN Rotator $VERSION for macOS 12+ (Intel)."
fi

echo "==> Publishing GitHub Release $TAG"
gh release create "$TAG" \
    "$ZIP" "$ZIP.sha256" \
    "$DMG" "$DMG.sha256" \
    --repo "$REPO" \
    --title "VPN Rotator $VERSION" \
    --notes "$NOTES"

echo "==> Released $TAG"
echo "    DMG:  $DMG"
echo "    ZIP:  $ZIP (used by the in-app updater)"
