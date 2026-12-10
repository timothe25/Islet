#!/usr/bin/env bash
# Builds Islet.app into ./build
#
#   ./scripts/build.sh                 # release build, ad-hoc signed
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" ./scripts/build.sh
#
# Requires the Xcode Command Line Tools (Swift 6+). Full Xcode is not needed.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP_NAME="Islet"
CONFIG="${CONFIG:-release}"
# Default: the local certificate from scripts/setup-signing.sh if present (keeps macOS
# permissions across rebuilds), otherwise ad hoc.
if [ -z "${SIGN_IDENTITY:-}" ]; then
    if security find-identity -p codesigning 2>/dev/null | grep -q "Islet Local Signing"; then
        SIGN_IDENTITY="Islet Local Signing"
    else
        SIGN_IDENTITY="-"
    fi
fi
APP="$ROOT/build/$APP_NAME.app"

echo "▸ Compiling ($CONFIG)…"
swift build -c "$CONFIG" --product "$APP_NAME"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
    echo "▸ Generating icon…"
    ICONSET="$(mktemp -d)/AppIcon.iconset"
    swift "$ROOT/scripts/make-icon.swift" "$ICONSET"
    iconutil -c icns "$ICONSET" -o "$ROOT/Resources/AppIcon.icns"
fi

echo "▸ Assembling bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▸ Signing (hardened runtime, identity: $SIGN_IDENTITY)…"
SIGN_FLAGS=(--force --options runtime --entitlements "$ROOT/Resources/Islet.entitlements" --sign "$SIGN_IDENTITY")
if [ "$SIGN_IDENTITY" != "-" ] && [ "$SIGN_IDENTITY" != "Islet Local Signing" ]; then SIGN_FLAGS+=(--timestamp); fi
codesign "${SIGN_FLAGS[@]}" "$APP"
codesign --verify --strict --verbose=1 "$APP"

echo "✓ $APP"
