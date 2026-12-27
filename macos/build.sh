#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CORE_DIR="$ROOT_DIR/core"
MACOS_DIR="$ROOT_DIR/macos"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/MarkLook.app"
PREVIEW_APPEX="$APP_BUNDLE/Contents/PlugIns/MarkLookPreview.appex"
THUMB_APPEX="$APP_BUNDLE/Contents/PlugIns/MarkLookThumbnail.appex"

ARCH="$(uname -m)"
TARGET_TRIPLE="${ARCH}-apple-macos14.0"
SDK_PATH="$(xcrun --show-sdk-path --sdk macosx)"
SIGN_IDENTITY="${SIGN_IDENTITY:-Apple Development: Michael Smolkin (9W5VT46WK4)}"

echo "==> Building Rust core (release)"
(cd "$CORE_DIR" && cargo build --release)

echo "==> Preparing bundle directories"
rm -rf "$APP_BUNDLE"
mkdir -p \
  "$APP_BUNDLE/Contents/MacOS" \
  "$APP_BUNDLE/Contents/Resources" \
  "$PREVIEW_APPEX/Contents/MacOS" \
  "$THUMB_APPEX/Contents/MacOS"

echo -n "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"
echo -n "XPC!????" > "$PREVIEW_APPEX/Contents/PkgInfo"
echo -n "XPC!????" > "$THUMB_APPEX/Contents/PkgInfo"

COMMON_SWIFT_FLAGS=(
  -O
  -target "$TARGET_TRIPLE"
  -sdk "$SDK_PATH"
  -import-objc-header "$CORE_DIR/include/marklook.h"
  -L "$CORE_DIR/target/release"
  -lmarklook_core
)

echo "==> Compiling MarkLook host app"
swiftc "${COMMON_SWIFT_FLAGS[@]}" \
  -framework AppKit -framework SwiftUI -framework WebKit -framework Foundation \
  "$MACOS_DIR/Shared/MarkLookBridge.swift" \
  "$MACOS_DIR/App/MarkLookApp.swift" \
  -o "$APP_BUNDLE/Contents/MacOS/MarkLook"

echo "==> Compiling MarkLookPreview.appex"
swiftc "${COMMON_SWIFT_FLAGS[@]}" \
  -parse-as-library \
  -application-extension \
  -framework AppKit -framework QuickLookUI -framework UniformTypeIdentifiers -framework Foundation \
  -Xlinker -e -Xlinker _NSExtensionMain \
  "$MACOS_DIR/Shared/MarkLookBridge.swift" \
  "$MACOS_DIR/PreviewExtension/PreviewProvider.swift" \
  -o "$PREVIEW_APPEX/Contents/MacOS/MarkLookPreview"

echo "==> Compiling MarkLookThumbnail.appex"
swiftc "${COMMON_SWIFT_FLAGS[@]}" \
  -parse-as-library \
  -application-extension \
  -framework AppKit -framework CoreGraphics -framework QuickLookThumbnailing -framework Foundation \
  -Xlinker -e -Xlinker _NSExtensionMain \
  "$MACOS_DIR/ThumbnailExtension/ThumbnailProvider.swift" \
  -o "$THUMB_APPEX/Contents/MacOS/MarkLookThumbnail"

cp "$CORE_DIR/target/release/marklook-cli" "$APP_BUNDLE/Contents/Resources/marklook-cli"
chmod +x "$APP_BUNDLE/Contents/Resources/marklook-cli"

echo "==> Writing Info.plist files"
cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>MarkLook</string>
  <key>CFBundleIdentifier</key>
  <string>org.smolkin.marklook</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>MarkLook</string>
  <key>CFBundleDisplayName</key>
  <string>MarkLook</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.developer-tools</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHumanReadableCopyright</key>
  <string>Copyright © 2026 SmolkApps. All rights reserved.</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

SUPPORTED_UTIS='      <string>net.daringfireball.markdown</string>
      <string>public.markdown</string>
      <string>com.unknown.md</string>
      <string>io.typora.markdown</string>
      <string>net.ia.markdown</string>
      <string>com.rstudio.rmarkdown</string>
      <string>org.quarto.qmarkdown</string>
      <string>org.apiblueprint.file</string>
      <string>dyn.ah62d4rv4ge8043a</string>'

cat > "$PREVIEW_APPEX/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>MarkLook Preview</string>
  <key>CFBundleExecutable</key>
  <string>MarkLookPreview</string>
  <key>CFBundleIdentifier</key>
  <string>org.smolkin.marklook.preview</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>MarkLookPreview</string>
  <key>CFBundlePackageType</key>
  <string>XPC!</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSExtension</key>
  <dict>
    <key>NSExtensionAttributes</key>
    <dict>
      <key>QLIsDataBasedPreview</key>
      <true/>
      <key>QLSupportedContentTypes</key>
      <array>
$SUPPORTED_UTIS
      </array>
    </dict>
    <key>NSExtensionPointIdentifier</key>
    <string>com.apple.quicklook.preview</string>
    <key>NSExtensionPrincipalClass</key>
    <string>PreviewProvider</string>
  </dict>
</dict>
</plist>
PLIST

cat > "$THUMB_APPEX/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>MarkLook Thumbnail</string>
  <key>CFBundleExecutable</key>
  <string>MarkLookThumbnail</string>
  <key>CFBundleIdentifier</key>
  <string>org.smolkin.marklook.thumbnail</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>MarkLookThumbnail</string>
  <key>CFBundlePackageType</key>
  <string>XPC!</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSExtension</key>
  <dict>
    <key>NSExtensionAttributes</key>
    <dict>
      <key>QLSupportedContentTypes</key>
      <array>
$SUPPORTED_UTIS
      </array>
      <key>QLThumbnailMinimumDimension</key>
      <integer>16</integer>
    </dict>
    <key>NSExtensionPointIdentifier</key>
    <string>com.apple.quicklook.thumbnail</string>
    <key>NSExtensionPrincipalClass</key>
    <string>ThumbnailProvider</string>
  </dict>
</dict>
</plist>
PLIST

echo "==> Writing entitlements & signing ($SIGN_IDENTITY)"
cat > "$BUILD_DIR/app.entitlements" <<'ENT'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.app-sandbox</key>
  <true/>
  <key>com.apple.security.application-groups</key>
  <array>
    <string>4R42A425CK.org.smolkin.marklook</string>
  </array>
</dict>
</plist>
ENT

cat > "$BUILD_DIR/ext.entitlements" <<'ENT'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.app-sandbox</key>
  <true/>
  <key>com.apple.security.application-groups</key>
  <array>
    <string>4R42A425CK.org.smolkin.marklook</string>
  </array>
  <key>com.apple.security.files.user-selected.read-only</key>
  <true/>
</dict>
</plist>
ENT

codesign --force --options runtime --sign "$SIGN_IDENTITY" "$APP_BUNDLE/Contents/Resources/marklook-cli"
codesign --force --options runtime --entitlements "$BUILD_DIR/ext.entitlements" --sign "$SIGN_IDENTITY" "$PREVIEW_APPEX"
codesign --force --options runtime --entitlements "$BUILD_DIR/ext.entitlements" --sign "$SIGN_IDENTITY" "$THUMB_APPEX"
codesign --force --options runtime --entitlements "$BUILD_DIR/app.entitlements" --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Built successfully:"
du -sh "$APP_BUNDLE" "$PREVIEW_APPEX" "$THUMB_APPEX"
