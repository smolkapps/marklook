#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${MARKLOOK_BUILD_DIR:-$ROOT_DIR/build}"
VERSION="${MARKLOOK_VERSION:-1.1.2}"
APP_BUNDLE="${1:-$BUILD_DIR/MarkLook.app}"
DMG_PATH="${2:-$BUILD_DIR/MarkLook-${VERSION}.dmg}"

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "ERROR: $APP_BUNDLE not found. Run ./macos/build.sh first." >&2
  exit 1
fi

KEYCHAIN_ARGS=()
if [[ -n "${SIGN_KEYCHAIN:-}" && -f "${SIGN_KEYCHAIN}" ]]; then
  KEYCHAIN_ARGS=(--keychain "$SIGN_KEYCHAIN")
fi

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  if [[ ${#KEYCHAIN_ARGS[@]} -gt 0 ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning "$SIGN_KEYCHAIN" 2>/dev/null | awk '/Developer ID Application:/ {print $2; exit}')"
  fi
  if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Developer ID Application:/ {print $2; exit}')"
  fi
fi

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  echo "ERROR: No Developer ID Application signing identity found." >&2
  exit 1
fi

NOTARY_ARGS=()
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  NOTARY_ARGS=(--keychain-profile "$NOTARY_PROFILE")
elif [[ -n "${ASC_API_KEY:-}" && -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" ]]; then
  NOTARY_ARGS=(--key "$ASC_API_KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
else
  echo "ERROR: Set NOTARY_PROFILE or ASC_API_KEY + ASC_KEY_ID + ASC_ISSUER_ID." >&2
  exit 1
fi

PREVIEW_APPEX="$APP_BUNDLE/Contents/PlugIns/MarkLookPreview.appex"
THUMB_APPEX="$APP_BUNDLE/Contents/PlugIns/MarkLookThumbnail.appex"

echo "==> Signing $APP_BUNDLE inside-out with Developer ID ($SIGN_IDENTITY)"
codesign ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} --force --options runtime --timestamp \
  --identifier "org.smolkin.marklook.cli" \
  --sign "$SIGN_IDENTITY" "$APP_BUNDLE/Contents/Resources/marklook-cli"
codesign ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} --force --options runtime --timestamp \
  --entitlements "$BUILD_DIR/ext.entitlements" \
  --sign "$SIGN_IDENTITY" "$PREVIEW_APPEX"
codesign ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} --force --options runtime --timestamp \
  --entitlements "$BUILD_DIR/ext.entitlements" \
  --sign "$SIGN_IDENTITY" "$THUMB_APPEX"
codesign ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} --force --options runtime --timestamp \
  --entitlements "$BUILD_DIR/app.entitlements" \
  --sign "$SIGN_IDENTITY" "$APP_BUNDLE"

codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

for target in \
  "$APP_BUNDLE/Contents/Resources/marklook-cli" \
  "$PREVIEW_APPEX" \
  "$THUMB_APPEX" \
  "$APP_BUNDLE"; do
  req="$(codesign -d -r - "$target" 2>&1)"
  if echo "$req" | grep -qi "cdhash"; then
    echo "ERROR: cdhash requirement detected on $target:" >&2
    echo "$req" >&2
    exit 1
  fi
done

echo "==> Running signed MarkLook --self-test"
"$APP_BUNDLE/Contents/MacOS/MarkLook" --self-test

echo "==> Notarizing & stapling MarkLook.app"
APP_ZIP_BASE="$(mktemp /private/tmp/MarkLook-app.XXXXXX)"
rm -f "$APP_ZIP_BASE"
APP_ZIP="${APP_ZIP_BASE}.zip"
trap 'rm -f "$APP_ZIP"' EXIT
ditto -c -k --keepParent "$APP_BUNDLE" "$APP_ZIP"
xcrun notarytool submit "$APP_ZIP" "${NOTARY_ARGS[@]}" --wait
rm -f "$APP_ZIP"

xcrun stapler staple "$APP_BUNDLE"
xcrun stapler validate "$APP_BUNDLE"
spctl -a -vvv -t exec "$APP_BUNDLE"

echo "==> Packaging & signing DMG: $DMG_PATH"
"$ROOT_DIR/macos/package_dmg.sh" "$APP_BUNDLE" "$DMG_PATH"
codesign ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"

echo "==> Notarizing & stapling $DMG_PATH"
xcrun notarytool submit "$DMG_PATH" "${NOTARY_ARGS[@]}" --wait
xcrun stapler staple "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"
spctl -a -vvv -t open --context context:primary-signature "$DMG_PATH"

echo "==> Computing SHA-256"
(cd "$(dirname "$DMG_PATH")" && shasum -a 256 "$(basename "$DMG_PATH")" | tee SHA256SUMS.txt)
ls -lh "$DMG_PATH"
