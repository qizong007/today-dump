#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Today Dump"
VERSION="${TODAY_DUMP_VERSION:-0.1.0}"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/${APP_NAME}.app"
FINAL_ZIP="$DIST_DIR/Today-Dump-${VERSION}-macOS-arm64.zip"
FINAL_DMG="$DIST_DIR/Today-Dump-${VERSION}-macOS-arm64.dmg"
NOTARY_PROFILE="${NOTARY_PROFILE:-today-dump-notary}"

SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application:/ {print $2; exit}')"
fi

if [[ -z "$SIGN_IDENTITY" ]]; then
  echo "Error: 未在钥匙串中找到 'Developer ID Application' 证书。" >&2
  echo "请先在 Xcode -> Settings -> Accounts -> Manage Certificates 中点击 '+' 创建 'Developer ID Application'。" >&2
  exit 1
fi

echo "==> Using Developer ID: $SIGN_IDENTITY"
echo "==> Checking notarytool keychain profile: $NOTARY_PROFILE..."
if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
  echo "Error: 未找到可用的 notarytool 钥匙串配置 '$NOTARY_PROFILE'。" >&2
  echo "请先执行一次：" >&2
  echo "  xcrun notarytool store-credentials \"$NOTARY_PROFILE\" --apple-id \"YOUR_APPLE_ID\" --team-id \"YOUR_TEAM_ID\" --password \"APP_SPECIFIC_PASSWORD\"" >&2
  exit 1
fi

echo "==> [1/4] Building & signing ${APP_NAME}.app..."
CODESIGN_IDENTITY="$SIGN_IDENTITY" \
REQUIRE_DEVELOPER_ID=1 \
TODAY_DUMP_VERSION="$VERSION" \
  "$ROOT_DIR/Scripts/package-app.sh"

echo "==> [2/4] Notarizing & stapling ${APP_NAME}.app..."
TEMP_ZIP="$(mktemp -t today-dump-notary).zip"
trap 'rm -f "$TEMP_ZIP"' EXIT
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$TEMP_ZIP"

xcrun notarytool submit "$TEMP_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP_DIR"
xcrun stapler validate "$APP_DIR"
spctl -a -vvv -t exec "$APP_DIR"

echo "==> [3/4] Packaging notarized ZIP..."
rm -f "$FINAL_ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$FINAL_ZIP"

echo "==> [4/4] Building, signing, notarizing & stapling DMG..."
CODESIGN_IDENTITY="$SIGN_IDENTITY" \
NOTARY_PROFILE="$NOTARY_PROFILE" \
TODAY_DUMP_VERSION="$VERSION" \
  "$ROOT_DIR/Scripts/build-dmg.sh"

echo ""
echo "==> Release complete! Both artifacts are Developer ID signed, Apple notarized, and stapled:"
ls -lh "$FINAL_DMG" "$FINAL_ZIP"
shasum -a 256 "$FINAL_DMG" "$FINAL_ZIP"
