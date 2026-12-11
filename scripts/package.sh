#!/usr/bin/env bash
# Produces the release files: an installer disk image (.dmg) and a zip, each with a
# SHA-256 checksum.
#
# For a release that opens without Gatekeeper warnings, sign with a Developer ID
# and notarize (requires an Apple Developer account):
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
#   NOTARY_PROFILE="islet-notary" ./scripts/package.sh
# (create the profile once with: xcrun notarytool store-credentials islet-notary)
set -euo pipefail

cd "$(dirname "$0")/.."
"./scripts/build.sh"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
mkdir -p dist
ZIP="dist/Islet-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --norsrc --noextattr --keepParent build/Islet.app "$ZIP"

if [ -n "${NOTARY_PROFILE:-}" ]; then
    echo "▸ Notarizing…"
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple build/Islet.app
    rm -f "$ZIP"
    ditto -c -k --norsrc --noextattr --keepParent build/Islet.app "$ZIP"
fi

# Checksum file names the zip without its folder, so `shasum -c` works next to the download.
(cd dist && shasum -a 256 "$(basename "$ZIP")" | tee "$(basename "$ZIP").sha256")
echo "✓ $ZIP"

"./scripts/make-dmg.sh"
if [ -n "${NOTARY_PROFILE:-}" ]; then
    DMG="dist/Islet-$VERSION.dmg"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    (cd dist && shasum -a 256 "$(basename "$DMG")" | tee "$(basename "$DMG").sha256")
fi
