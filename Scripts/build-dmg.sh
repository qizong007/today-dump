#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Today Dump"
VERSION="${TODAY_DUMP_VERSION:-0.1.0}"
DIST_DIR="$ROOT_DIR/dist"
APP_SRC="$DIST_DIR/${APP_NAME}.app"
BG_PNG="$ROOT_DIR/Resources/DMGBackground.png"
ICON_ICNS="$ROOT_DIR/Resources/AppIcon.icns"

STAGING_DIR="$DIST_DIR/dmg-staging"
RW_DMG="$DIST_DIR/Today-Dump-${VERSION}-rw.dmg"
FINAL_DMG="$DIST_DIR/Today-Dump-${VERSION}-macOS-arm64.dmg"
VOL_NAME="$APP_NAME"

if [[ ! -d "$APP_SRC" ]]; then
  echo "Error: $APP_SRC not found. Run ./Scripts/package-app.sh first." >&2
  exit 1
fi

echo "==> Generating Retina DMG installer background..."
swift "$ROOT_DIR/Scripts/generate-dmg-background.swift" "$BG_PNG"

echo "==> Preparing DMG staging directory..."
if [[ -d "/Volumes/$VOL_NAME" ]]; then
  hdiutil detach "/Volumes/$VOL_NAME" -force || true
fi
rm -rf "$STAGING_DIR" "$RW_DMG" "$FINAL_DMG"
mkdir -p "$STAGING_DIR/.background"
cp -R "$APP_SRC" "$STAGING_DIR/"
ln -s /Applications "$STAGING_DIR/Applications"
cp "$BG_PNG" "$STAGING_DIR/.background/background.png"

if [[ -f "$ICON_ICNS" ]]; then
  cp "$ICON_ICNS" "$STAGING_DIR/.VolumeIcon.icns"
fi

echo "==> Creating read-write disk image..."
hdiutil create \
  -srcfolder "$STAGING_DIR" \
  -volname "$VOL_NAME" \
  -fs HFS+ \
  -fsargs "-c c=64,a=16,e=16" \
  -format UDRW \
  -size 40m \
  "$RW_DMG"

echo "==> Mounting read-write image to style Finder layout..."
ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
DEVICE="$(echo "$ATTACH_OUT" | awk '/^\/dev\// {print $1; exit}')"
MOUNT_DIR="$(echo "$ATTACH_OUT" | sed -n 's/^.*\(\/Volumes\/.*\)$/\1/p' | head -n 1)"

if [[ -z "$MOUNT_DIR" ]]; then
  echo "Error: Failed to locate mounted volume path." >&2
  exit 1
fi

# Enable custom volume icon bit if SetFile is present
if command -v SetFile >/dev/null 2>&1 && [[ -f "$MOUNT_DIR/.VolumeIcon.icns" ]]; then
  SetFile -a C "$MOUNT_DIR" || true
fi

# Hide dotfiles cleanly
if command -v SetFile >/dev/null 2>&1; then
  SetFile -a V "$MOUNT_DIR/.background" || true
fi

sleep 1

# Style the Finder installer window cleanly via AppleScript
osascript <<APPLESCRIPT
tell application "Finder"
  tell disk "$VOL_NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    try
      set sidebar width of container window to 0
    end try
    set the bounds of container window to {240, 160, 900, 588}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 104
    set text size of viewOptions to 12
    set background picture of viewOptions to (POSIX file "${MOUNT_DIR}/.background/background.png" as alias)
    set position of item "${APP_NAME}.app" of container window to {185, 198}
    set position of item "Applications" of container window to {475, 198}
    close
    open
    update without registering applications
    delay 2
    close
  end tell
end tell
APPLESCRIPT

sync
sleep 1

echo "==> Detaching $DEVICE..."
hdiutil detach "$DEVICE" -quiet || hdiutil detach "$DEVICE" -force

echo "==> Compressing final release DMG..."
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$FINAL_DMG"

rm -rf "$STAGING_DIR" "$RW_DMG"

SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" && "${ALLOW_ADHOC:-0}" != "1" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application:/ {print $2; exit}')"
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "==> Signing DMG with Developer ID: $SIGN_IDENTITY..."
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$FINAL_DMG"
  codesign --verify --verbose=2 "$FINAL_DMG"
else
  echo "Warning: No 'Developer ID Application' certificate found; DMG is unsigned." >&2
fi

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  if [[ -z "$SIGN_IDENTITY" ]]; then
    echo "Error: NOTARY_PROFILE is set, but no Developer ID Application certificate was found to sign the DMG." >&2
    exit 1
  fi
  echo "==> Submitting DMG for Apple notarization (profile: $NOTARY_PROFILE)..."
  xcrun notarytool submit "$FINAL_DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  echo "==> Stapling notarization ticket to DMG..."
  xcrun stapler staple "$FINAL_DMG"
  xcrun stapler validate "$FINAL_DMG"
  echo "==> Verifying Gatekeeper acceptance for DMG..."
  spctl -a -t open --context context:primary-signature -v "$FINAL_DMG"
fi

echo "==> Built styled DMG: $FINAL_DMG"
ls -lh "$FINAL_DMG"
shasum -a 256 "$FINAL_DMG"
