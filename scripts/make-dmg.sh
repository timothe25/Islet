#!/usr/bin/env bash
# Builds the installer disk image: Islet.app next to an Applications shortcut, on a
# background that says what to do. Expects build/Islet.app (run scripts/build.sh first).
#
#   ./scripts/make-dmg.sh            # → dist/Islet-x.y.z.dmg
#
# The window layout is applied through Finder (AppleScript). If macOS doesn't allow it,
# the image is still produced, with Finder's default layout.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP="$ROOT/build/Islet.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
NAME="Islet"
DMG="$ROOT/dist/$NAME-$VERSION.dmg"
# Same signing identity as scripts/build.sh: the local certificate when present.
if [ -z "${SIGN_IDENTITY:-}" ]; then
    if security find-identity -p codesigning 2>/dev/null | grep -q "Islet Local Signing"; then
        SIGN_IDENTITY="Islet Local Signing"
    else
        SIGN_IDENTITY="-"
    fi
fi

[ -d "$APP" ] || { echo "build/Islet.app is missing: run ./scripts/build.sh first." >&2; exit 1; }

WORK="$(mktemp -d)"
MOUNT=""
trap '[ -n "$MOUNT" ] && hdiutil detach "$MOUNT" -quiet 2>/dev/null; rm -rf "$WORK"' EXIT
STAGE="$WORK/stage"
mkdir -p "$STAGE/.background" "$ROOT/dist"

echo "▸ Preparing contents…"
ditto --norsrc --noextattr "$APP" "$STAGE/$NAME.app"
# Finder metadata (added when an app is opened) breaks strict signature checks, which
# Gatekeeper may then report as a "damaged" app: strip it, then verify.
xattr -cr "$STAGE/$NAME.app"
codesign --verify --deep --strict "$STAGE/$NAME.app"
ln -s /Applications "$STAGE/Applications"
swift "$ROOT/scripts/make-dmg-background.swift" "$WORK/bg" >/dev/null
tiffutil -cathidpicheck "$WORK/bg/background.png" "$WORK/bg/background@2x.png" -out "$STAGE/.background/background.tiff" 2>/dev/null

echo "▸ Creating image…"
hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg"
# Mounted under /Volumes (Finder only scripts disks it lists); the actual path may be
# "Islet 1" if another volume already uses the name.
MOUNT="$(hdiutil attach -readwrite -noverify -noautoopen "$WORK/rw.dmg" | awk -F'\t' '/\/Volumes\// {print $NF}')"
DISK="$(basename "$MOUNT")"

echo "▸ Arranging the window…"
if ! osascript <<EOF 2>/dev/null
tell application "Finder"
    tell disk "$DISK"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 840, 520}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 112
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:background.tiff"
        set position of item "$NAME.app" of container window to {170, 200}
        set position of item "Applications" of container window to {470, 200}
        update without registering applications
        delay 1
        close
    end tell
end tell
EOF
then
    echo "  (Finder layout not applied: macOS didn't allow automating Finder. Default layout kept.)"
fi
# Volume icon, added last: hdiutil skips it when creating from a folder, and Finder's
# layout pass drops it.
cp "$ROOT/Resources/AppIcon.icns" "$MOUNT/.VolumeIcon.icns"
SetFile -a C "$MOUNT"
rm -rf "$MOUNT/.fseventsd"
sync
hdiutil detach -quiet "$MOUNT"
# Already detached: the exit trap must not try again (its failure would fail the script).
MOUNT=""

echo "▸ Compressing…"
rm -f "$DMG"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG"
codesign --force --sign "$SIGN_IDENTITY" "$DMG"

(cd "$ROOT/dist" && shasum -a 256 "$(basename "$DMG")" | tee "$(basename "$DMG").sha256")
echo "✓ $DMG"
