#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CORE_DIR="$ROOT_DIR/core"
MACOS_DIR="$ROOT_DIR/macos"
BUILD_DIR="${MARKLOOK_BUILD_DIR:-$ROOT_DIR/build}"
CARGO_TARGET_ROOT="${CARGO_TARGET_DIR:-$CORE_DIR/target}"
APP_BUNDLE="$BUILD_DIR/MarkLook.app"
PREVIEW_APPEX="$APP_BUNDLE/Contents/PlugIns/MarkLookPreview.appex"
THUMB_APPEX="$APP_BUNDLE/Contents/PlugIns/MarkLookThumbnail.appex"

VERSION="${MARKLOOK_VERSION:-1.1.5}"
BUILD_NUM="${MARKLOOK_BUILD:-8}"
UNIVERSAL="${UNIVERSAL:-1}"
MAS="${MAS:-0}"
SKIP_SIGN="${SKIP_SIGN:-0}"
CARGO_JOBS="${CARGO_BUILD_JOBS:-2}"

SDK_PATH="$(xcrun --show-sdk-path --sdk macosx)"
SDK_VER="$(xcrun --show-sdk-version --sdk macosx)"
SDK_BUILD="$(xcrun --show-sdk-build-version --sdk macosx)"
OS_BUILD="$(sw_vers -buildVersion)"
XCODE_VER_RAW="$(xcodebuild -version 2>/dev/null | awk '/^Xcode / && !s {print $2; s=1}')"
XCODE_BUILD="$(xcodebuild -version 2>/dev/null | awk '/^Build version / && !s {print $3; s=1}')"
XCODE_NUM="$(python3 -c 'import sys; p=(sys.argv[1].split(".")+["0","0"]); print(f"{int(p[0]):02d}{int(p[1])}{int(p[2])}")' "${XCODE_VER_RAW:-27.3}")"

DT_PLIST_KEYS=""
if [[ "$MAS" == "1" ]]; then
  DT_PLIST_KEYS="  <key>BuildMachineOSBuild</key>
  <string>${OS_BUILD}</string>
  <key>DTCompiler</key>
  <string>com.apple.compilers.llvm.clang.1_0</string>
  <key>DTPlatformBuild</key>
  <string>${SDK_BUILD}</string>
  <key>DTPlatformName</key>
  <string>macosx</string>
  <key>DTPlatformVersion</key>
  <string>${SDK_VER}</string>
  <key>DTSDKBuild</key>
  <string>${SDK_BUILD}</string>
  <key>DTSDKName</key>
  <string>macosx${SDK_VER}</string>
  <key>DTXcode</key>
  <string>${XCODE_NUM}</string>
  <key>DTXcodeBuild</key>
  <string>${XCODE_BUILD}</string>"
fi

if [[ "$UNIVERSAL" == "1" ]]; then
  ARCHS=(arm64 x86_64)
else
  ARCHS=("$(uname -m)")
fi

rust_target_for_arch() {
  case "$1" in
    arm64) echo "aarch64-apple-darwin" ;;
    x86_64) echo "x86_64-apple-darwin" ;;
    *) echo "Unsupported architecture: $1" >&2; exit 1 ;;
  esac
}

if [[ ! -f "$MACOS_DIR/Resources/AppIcon.icns" ]]; then
  echo "==> Generating AppIcon.icns"
  swift "$MACOS_DIR/generate_icon.swift"
  rm -f "$MACOS_DIR/Resources/AppIcon-preview-"*.png
fi

ENCODED_REMAP="$(printf '%s\x1f%s' "--remap-path-prefix=$HOME=/build" "--remap-path-prefix=$ROOT_DIR=/src")"

echo "==> Preparing bundle directories ($BUILD_DIR)"
rm -rf "$APP_BUNDLE" "$BUILD_DIR/slices"
mkdir -p \
  "$BUILD_DIR/slices" \
  "$APP_BUNDLE/Contents/MacOS" \
  "$APP_BUNDLE/Contents/Resources" \
  "$PREVIEW_APPEX/Contents/MacOS" \
  "$PREVIEW_APPEX/Contents/Resources" \
  "$THUMB_APPEX/Contents/MacOS" \
  "$THUMB_APPEX/Contents/Resources"

echo -n "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"
echo -n "XPC!????" > "$PREVIEW_APPEX/Contents/PkgInfo"
echo -n "XPC!????" > "$THUMB_APPEX/Contents/PkgInfo"

APP_SLICES=()
PREVIEW_SLICES=()
THUMB_SLICES=()
CLI_SLICES=()

for ARCH in "${ARCHS[@]}"; do
  RUST_TARGET="$(rust_target_for_arch "$ARCH")"
  SWIFT_TARGET="${ARCH}-apple-macos14.0"

  echo "==> Building Rust core ($RUST_TARGET, release, MAS=$MAS)"
  (
    cd "$CORE_DIR"
    CARGO_EXTRA=()
    if [[ "$MAS" == "1" ]]; then
      CARGO_EXTRA=(--lib --features mas)
    fi
    CARGO_TARGET_DIR="$CARGO_TARGET_ROOT" \
    MACOSX_DEPLOYMENT_TARGET=14.0 \
    CARGO_ENCODED_RUSTFLAGS="$ENCODED_REMAP" \
    cargo build --release --target "$RUST_TARGET" --jobs "$CARGO_JOBS" ${CARGO_EXTRA[@]+"${CARGO_EXTRA[@]}"}
  )

  RUST_LIB_DIR="$CARGO_TARGET_ROOT/$RUST_TARGET/release"
  if [[ "$MAS" != "1" ]]; then
    CLI_SLICE="$BUILD_DIR/slices/marklook-cli-$ARCH"
    cp "$RUST_LIB_DIR/marklook-cli" "$CLI_SLICE"
    strip -S -x "$CLI_SLICE"
    CLI_SLICES+=("$CLI_SLICE")
  fi

  COMMON_SWIFT_FLAGS=(
    -O
    -target "$SWIFT_TARGET"
    -sdk "$SDK_PATH"
    -import-objc-header "$CORE_DIR/include/marklook.h"
    -L "$RUST_LIB_DIR"
    -lmarklook_core
  )
  APP_SWIFT_SOURCES=(
    "$MACOS_DIR/Shared/MarkLookSettings.swift"
    "$MACOS_DIR/Shared/MarkLookBridge.swift"
    "$MACOS_DIR/Shared/SafeFileReader.swift"
    "$MACOS_DIR/App/MarkLookApp.swift"
  )
  if [[ "$MAS" == "1" ]]; then
    COMMON_SWIFT_FLAGS+=(-DMARKLOOK_MAS)
  else
    APP_SWIFT_SOURCES+=("$MACOS_DIR/Shared/VersionPolicy.swift")
  fi

  APP_SLICE="$BUILD_DIR/slices/MarkLook-$ARCH"
  echo "==> Compiling MarkLook host app ($ARCH, MAS=$MAS)"
  swiftc "${COMMON_SWIFT_FLAGS[@]}" \
    -framework AppKit -framework SwiftUI -framework WebKit -framework UniformTypeIdentifiers -framework Foundation \
    "${APP_SWIFT_SOURCES[@]}" \
    -o "$APP_SLICE"
  strip -S -x "$APP_SLICE"
  APP_SLICES+=("$APP_SLICE")

  PREVIEW_SLICE="$BUILD_DIR/slices/MarkLookPreview-$ARCH"
  echo "==> Compiling MarkLookPreview.appex ($ARCH)"
  swiftc "${COMMON_SWIFT_FLAGS[@]}" \
    -parse-as-library \
    -application-extension \
    -framework AppKit -framework QuickLookUI -framework UniformTypeIdentifiers -framework Foundation \
    -Xlinker -e -Xlinker _NSExtensionMain \
    "$MACOS_DIR/Shared/MarkLookSettings.swift" \
    "$MACOS_DIR/Shared/MarkLookBridge.swift" \
    "$MACOS_DIR/Shared/SafeFileReader.swift" \
    "$MACOS_DIR/PreviewExtension/PreviewProvider.swift" \
    -o "$PREVIEW_SLICE"
  strip -S -x "$PREVIEW_SLICE"
  PREVIEW_SLICES+=("$PREVIEW_SLICE")

  THUMB_SLICE="$BUILD_DIR/slices/MarkLookThumbnail-$ARCH"
  echo "==> Compiling MarkLookThumbnail.appex ($ARCH)"
  swiftc -O \
    -target "$SWIFT_TARGET" \
    -sdk "$SDK_PATH" \
    -parse-as-library \
    -application-extension \
    -framework AppKit -framework CoreGraphics -framework QuickLookThumbnailing -framework Foundation \
    -Xlinker -e -Xlinker _NSExtensionMain \
    "$MACOS_DIR/Shared/MarkLookSettings.swift" \
    "$MACOS_DIR/Shared/SafeFileReader.swift" \
    "$MACOS_DIR/ThumbnailExtension/ThumbnailProvider.swift" \
    -o "$THUMB_SLICE"
  strip -S -x "$THUMB_SLICE"
  THUMB_SLICES+=("$THUMB_SLICE")
done

assemble_binary() {
  local out="$1"
  shift
  if [[ $# -gt 1 ]]; then
    lipo -create "$@" -output "$out"
  else
    cp "$1" "$out"
  fi
  chmod +x "$out"
}

echo "==> Assembling bundle binaries"
assemble_binary "$APP_BUNDLE/Contents/MacOS/MarkLook" "${APP_SLICES[@]}"
assemble_binary "$PREVIEW_APPEX/Contents/MacOS/MarkLookPreview" "${PREVIEW_SLICES[@]}"
assemble_binary "$THUMB_APPEX/Contents/MacOS/MarkLookThumbnail" "${THUMB_SLICES[@]}"
if [[ "$MAS" != "1" ]]; then
  assemble_binary "$APP_BUNDLE/Contents/Resources/marklook-cli" "${CLI_SLICES[@]}"
fi
rm -rf "$BUILD_DIR/slices"

cp "$MACOS_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$MACOS_DIR/Resources/AppIcon.icns" "$PREVIEW_APPEX/Contents/Resources/AppIcon.icns"
cp "$MACOS_DIR/Resources/AppIcon.icns" "$THUMB_APPEX/Contents/Resources/AppIcon.icns"

if [[ "$MAS" == "1" ]]; then
  if [[ -n "${MAS_APP_PROFILE:-}" && -f "${MAS_APP_PROFILE}" ]]; then
    cp "$MAS_APP_PROFILE" "$APP_BUNDLE/Contents/embedded.provisionprofile"
  fi
  if [[ -n "${MAS_PREVIEW_PROFILE:-}" && -f "${MAS_PREVIEW_PROFILE}" ]]; then
    cp "$MAS_PREVIEW_PROFILE" "$PREVIEW_APPEX/Contents/embedded.provisionprofile"
  fi
  if [[ -n "${MAS_THUMB_PROFILE:-}" && -f "${MAS_THUMB_PROFILE}" ]]; then
    cp "$MAS_THUMB_PROFILE" "$THUMB_APPEX/Contents/embedded.provisionprofile"
  fi
fi

echo "==> Writing Info.plist files"
cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>MarkLook</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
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
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUM}</string>
  <key>ITSAppUsesNonExemptEncryption</key>
  <false/>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.developer-tools</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSMultipleInstancesProhibited</key>
  <true/>
  <key>NSHumanReadableCopyright</key>
  <string>Copyright © 2025 Smolk Apps. All rights reserved.</string>
  <key>NSHighResolutionCapable</key>
  <true/>
${DT_PLIST_KEYS}
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key>
      <string>Markdown Document</string>
      <key>CFBundleTypeRole</key>
      <string>Viewer</string>
      <key>LSHandlerRank</key>
      <string>Alternate</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>net.daringfireball.markdown</string>
        <string>public.markdown</string>
        <string>com.mdxjs.mdx</string>
        <string>com.rstudio.rmarkdown</string>
        <string>org.quarto.qmarkdown</string>
        <string>com.cursor.mdc</string>
      </array>
    </dict>
  </array>
  <key>UTImportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>net.daringfireball.markdown</string>
      <key>UTTypeDescription</key>
      <string>Markdown Document</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>public.plain-text</string>
      </array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array>
          <string>md</string>
          <string>markdown</string>
          <string>mdown</string>
          <string>mkd</string>
          <string>mkdn</string>
        </array>
        <key>public.mime-type</key>
        <array>
          <string>text/markdown</string>
          <string>text/x-markdown</string>
        </array>
      </dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>com.mdxjs.mdx</string>
      <key>UTTypeDescription</key>
      <string>MDX Document</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>net.daringfireball.markdown</string>
        <string>public.plain-text</string>
      </array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array>
          <string>mdx</string>
        </array>
        <key>public.mime-type</key>
        <array>
          <string>text/mdx</string>
        </array>
      </dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>com.rstudio.rmarkdown</string>
      <key>UTTypeDescription</key>
      <string>R Markdown Document</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>net.daringfireball.markdown</string>
        <string>public.plain-text</string>
      </array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array>
          <string>rmd</string>
          <string>Rmd</string>
        </array>
      </dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>org.quarto.qmarkdown</string>
      <key>UTTypeDescription</key>
      <string>Quarto Markdown Document</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>net.daringfireball.markdown</string>
        <string>public.plain-text</string>
      </array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array>
          <string>qmd</string>
        </array>
      </dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>com.cursor.mdc</string>
      <key>UTTypeDescription</key>
      <string>Cursor Rules Markdown Document</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>net.daringfireball.markdown</string>
        <string>public.plain-text</string>
      </array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array>
          <string>mdc</string>
        </array>
      </dict>
    </dict>
  </array>
</dict>
</plist>
PLIST

SUPPORTED_UTIS='      <string>net.daringfireball.markdown</string>
      <string>public.markdown</string>
      <string>com.unknown.md</string>
      <string>io.typora.markdown</string>
      <string>net.ia.markdown</string>
      <string>com.mdxjs.mdx</string>
      <string>com.rstudio.rmarkdown</string>
      <string>org.quarto.qmarkdown</string>
      <string>com.cursor.mdc</string>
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
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>org.smolkin.marklook.preview</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>MarkLookPreview</string>
  <key>CFBundlePackageType</key>
  <string>XPC!</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUM}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHumanReadableCopyright</key>
  <string>Copyright © 2025 Smolk Apps. All rights reserved.</string>
${DT_PLIST_KEYS}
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
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>org.smolkin.marklook.thumbnail</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>MarkLookThumbnail</string>
  <key>CFBundlePackageType</key>
  <string>XPC!</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUM}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHumanReadableCopyright</key>
  <string>Copyright © 2025 Smolk Apps. All rights reserved.</string>
${DT_PLIST_KEYS}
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

if [[ "$MAS" == "1" ]]; then
  cat > "$BUILD_DIR/app.entitlements" <<'ENT'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.application-identifier</key>
  <string>4R42A425CK.org.smolkin.marklook</string>
  <key>com.apple.developer.team-identifier</key>
  <string>4R42A425CK</string>
  <key>com.apple.security.app-sandbox</key>
  <true/>
  <key>com.apple.security.files.user-selected.read-only</key>
  <true/>
  <key>com.apple.security.application-groups</key>
  <array>
    <string>4R42A425CK.org.smolkin.marklook</string>
  </array>
</dict>
</plist>
ENT

  cat > "$BUILD_DIR/preview.entitlements" <<'ENT'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.application-identifier</key>
  <string>4R42A425CK.org.smolkin.marklook.preview</string>
  <key>com.apple.developer.team-identifier</key>
  <string>4R42A425CK</string>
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

  cat > "$BUILD_DIR/thumbnail.entitlements" <<'ENT'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.application-identifier</key>
  <string>4R42A425CK.org.smolkin.marklook.thumbnail</string>
  <key>com.apple.developer.team-identifier</key>
  <string>4R42A425CK</string>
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
else
  cat > "$BUILD_DIR/app.entitlements" <<'ENT'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.app-sandbox</key>
  <true/>
  <key>com.apple.security.network.client</key>
  <true/>
  <key>com.apple.security.files.user-selected.read-only</key>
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
fi

if [[ "$SKIP_SIGN" == "1" ]]; then
  echo "==> Skipping codesign (SKIP_SIGN=1)"
else
  if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    if [[ "$MAS" == "1" ]]; then
      SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Distribution:[^"]*\)".*/\1/p' | head -n1)"
    else
      SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -n1)"
    fi
  fi
  if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -n1)"
  fi
  SIGN_IDENTITY="${SIGN_IDENTITY:--}"

  SIGN_FLAGS=(--force)
  if [[ "$SIGN_IDENTITY" != "-" ]]; then
    if [[ "$MAS" == "1" ]]; then
      SIGN_FLAGS+=(--timestamp)
    else
      SIGN_FLAGS+=(--options runtime)
      if [[ "$SIGN_IDENTITY" == *"Developer ID"* || "$SIGN_IDENTITY" =~ ^[0-9A-Fa-f]{40}$ ]]; then
        SIGN_FLAGS+=(--timestamp)
      fi
    fi
  fi

  echo "==> Signing bundle inside-out ($SIGN_IDENTITY, MAS=$MAS)"
  if [[ "$MAS" == "1" ]]; then
    codesign "${SIGN_FLAGS[@]}" --entitlements "$BUILD_DIR/preview.entitlements" --sign "$SIGN_IDENTITY" "$PREVIEW_APPEX"
    codesign "${SIGN_FLAGS[@]}" --entitlements "$BUILD_DIR/thumbnail.entitlements" --sign "$SIGN_IDENTITY" "$THUMB_APPEX"
    codesign "${SIGN_FLAGS[@]}" --entitlements "$BUILD_DIR/app.entitlements" --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
  else
    codesign "${SIGN_FLAGS[@]}" --sign "$SIGN_IDENTITY" "$APP_BUNDLE/Contents/Resources/marklook-cli"
    codesign "${SIGN_FLAGS[@]}" --entitlements "$BUILD_DIR/ext.entitlements" --sign "$SIGN_IDENTITY" "$PREVIEW_APPEX"
    codesign "${SIGN_FLAGS[@]}" --entitlements "$BUILD_DIR/ext.entitlements" --sign "$SIGN_IDENTITY" "$THUMB_APPEX"
    codesign "${SIGN_FLAGS[@]}" --entitlements "$BUILD_DIR/app.entitlements" --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
  fi
  codesign --verify --deep --strict "$APP_BUNDLE"
fi

echo "==> Verifying architectures & bundle sizes:"
if [[ "$MAS" == "1" ]]; then
  lipo -info \
    "$APP_BUNDLE/Contents/MacOS/MarkLook" \
    "$PREVIEW_APPEX/Contents/MacOS/MarkLookPreview" \
    "$THUMB_APPEX/Contents/MacOS/MarkLookThumbnail"
  du -sh "$APP_BUNDLE" "$PREVIEW_APPEX" "$THUMB_APPEX"
else
  lipo -info \
    "$APP_BUNDLE/Contents/MacOS/MarkLook" \
    "$PREVIEW_APPEX/Contents/MacOS/MarkLookPreview" \
    "$THUMB_APPEX/Contents/MacOS/MarkLookThumbnail" \
    "$APP_BUNDLE/Contents/Resources/marklook-cli"
  du -sh "$APP_BUNDLE" "$PREVIEW_APPEX" "$THUMB_APPEX" "$APP_BUNDLE/Contents/Resources/marklook-cli"
fi
