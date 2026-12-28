#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="${MARKLOOK_BUILD_DIR:-$ROOT_DIR/build}"
VERSION="${MARKLOOK_VERSION:-1.1.0}"
APP_BUNDLE="${1:-$BUILD_DIR/MarkLook.app}"
DMG_PATH="${2:-$BUILD_DIR/MarkLook-${VERSION}.dmg}"
RW_DMG="$BUILD_DIR/MarkLook-rw.dmg"

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "ERROR: App bundle not found at $APP_BUNDLE (run ./macos/build.sh first)" >&2
  exit 1
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE" "$RW_DMG"' EXIT

ditto "$APP_BUNDLE" "$STAGE/MarkLook.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG_PATH" "$RW_DMG"
echo "==> Creating compressed ULMO DMG: $DMG_PATH"
hdiutil create -volname "MarkLook" -srcfolder "$STAGE" -ov -format UDRW "$RW_DMG" >/dev/null
hdiutil convert "$RW_DMG" -format ULMO -o "$DMG_PATH" >/dev/null
hdiutil verify "$DMG_PATH"
ls -lh "$DMG_PATH"
