#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

ARCH="$(uname -m)"
MIN_MACOS="12.0"
APP="$ROOT/build/MizuVM.app"
COMPAT_UI="false"

while [ $# -gt 0 ]; do
  case "$1" in
    --arch)
      ARCH="$2"; shift 2 ;;
    --min-macos)
      MIN_MACOS="$2"; shift 2 ;;
    --out)
      APP="$2"; shift 2 ;;
    --compat-ui)
      COMPAT_UI="true"; shift ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1 ;;
  esac
done

case "$APP" in
  /*) ;;
  *) APP="$ROOT/$APP" ;;
esac

SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || echo "15.0")"
SDK_BUILD="$(xcrun --show-sdk-build-version 2>/dev/null || echo "")"

LAST_SLICE_BIN=""
LAST_BIN_DIR=""

build_slice() {
  local target_arch="$1"
  echo "==> Building MizuVM (release, arch=${target_arch}, min-macos=${MIN_MACOS})..."
  swift build -c release --arch "$target_arch" --product MizuVM
  local bin_dir
  bin_dir="$(swift build -c release --arch "$target_arch" --show-bin-path)"
  local bin_path="$bin_dir/MizuVM"
  if [ ! -x "$bin_path" ]; then
    echo "ERROR: Release binary not found at $bin_path" >&2
    exit 1
  fi
  local staged="$ROOT/build/.slice-${target_arch}-MizuVM"
  mkdir -p "$ROOT/build"
  cp -f "$bin_path" "$staged"
  chmod +x "$staged"
  if command -v vtool >/dev/null 2>&1; then
    vtool -set-build-version macos "$MIN_MACOS" "$SDK_VERSION" -replace \
      -output "$staged" "$staged"
  fi
  LAST_SLICE_BIN="$staged"
  LAST_BIN_DIR="$bin_dir"
}

mkdir -p "$ROOT/build"
rm -rf "$ROOT/build/mizuVM.app" "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

BUNDLE_RES_DIR=""
if [ "$ARCH" = "universal" ]; then
  build_slice arm64
  ARM_BIN="$LAST_SLICE_BIN"
  BUNDLE_RES_DIR="$LAST_BIN_DIR"
  build_slice x86_64
  X64_BIN="$LAST_SLICE_BIN"
  echo "==> Creating Universal macOS binary (arm64 + x86_64) via lipo..."
  lipo -create "$ARM_BIN" "$X64_BIN" -output "$APP/Contents/MacOS/MizuVM"
  rm -f "$ARM_BIN" "$X64_BIN"
else
  build_slice "$ARCH"
  BUNDLE_RES_DIR="$LAST_BIN_DIR"
  mv -f "$LAST_SLICE_BIN" "$APP/Contents/MacOS/MizuVM"
fi
chmod +x "$APP/Contents/MacOS/MizuVM"

echo "==> Building libMizuQemuNoDock.dylib (keeps QEMU off Dock)..."
mkdir -p "$APP/Contents/Frameworks"
NODOCK_ARCH_FLAGS=()
if [ "$ARCH" = "universal" ]; then
  NODOCK_ARCH_FLAGS=(-arch arm64 -arch x86_64)
elif [ "$ARCH" = "x86_64" ]; then
  NODOCK_ARCH_FLAGS=(-arch x86_64)
else
  # Include x86_64 alongside arm64 when CLT SDK supports it so Rosetta x86_64 QEMU works too
  if clang -arch arm64 -arch x86_64 -mmacosx-version-min="$MIN_MACOS" -shared -fobjc-arc \
      -framework Cocoa -framework ApplicationServices "$ROOT/scripts/qemu-nodock.m" \
      -o "$APP/Contents/Frameworks/libMizuQemuNoDock.dylib" 2>/dev/null; then
    NODOCK_ARCH_FLAGS=()
  else
    NODOCK_ARCH_FLAGS=(-arch "$ARCH")
  fi
fi
if [ ${#NODOCK_ARCH_FLAGS[@]} -gt 0 ]; then
  clang "${NODOCK_ARCH_FLAGS[@]}" -mmacosx-version-min="$MIN_MACOS" -shared -fobjc-arc \
    -framework Cocoa -framework ApplicationServices "$ROOT/scripts/qemu-nodock.m" \
    -o "$APP/Contents/Frameworks/libMizuQemuNoDock.dylib"
fi

echo "==> Copying bundled OS icons..."
mkdir -p "$APP/Contents/Resources/OSIcons"
cp -f "$ROOT/Sources/MizuApp/Resources/OSIcons/"*.png "$APP/Contents/Resources/OSIcons/"
if [ -n "$BUNDLE_RES_DIR" ] && [ -d "$BUNDLE_RES_DIR/mizuvm_MizuApp.bundle" ]; then
  cp -R "$BUNDLE_RES_DIR/mizuvm_MizuApp.bundle" "$APP/Contents/Resources/"
fi

echo "==> Installing macOS AppIcon.icns..."
if [ -f "$ROOT/icons/AppIcon.icns" ]; then
  cp -f "$ROOT/icons/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
else
  ICONSET="$ROOT/build/AppIcon.iconset"
  rm -rf "$ICONSET"
  swift "$ROOT/scripts/make-icon.swift" "$ICONSET"
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  rm -rf "$ICONSET"
fi

UI_COMPAT_TAG="<false/>"
if [ "$COMPAT_UI" = "true" ]; then
  UI_COMPAT_TAG="<true/>"
fi

cat > "$APP/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>MizuVM</string>
    <key>CFBundleExecutable</key>
    <string>MizuVM</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>dev.resonaura.mizuvm</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MizuVM</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>DTPlatformName</key>
    <string>macosx</string>
    <key>DTPlatformVersion</key>
    <string>${SDK_VERSION}</string>
    <key>DTSDKBuild</key>
    <string>${SDK_BUILD}</string>
    <key>DTSDKName</key>
    <string>macosx${SDK_VERSION}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>UIDesignRequiresCompatibility</key>
    ${UI_COMPAT_TAG}
</dict>
</plist>
EOF

echo "==> Ad-hoc codesigning $(basename "$APP")..."
codesign --force --deep --sign - "$APP"

echo "==> Built: $APP"
lipo -info "$APP/Contents/MacOS/MizuVM"
ls -lh "$APP/Contents/MacOS/MizuVM" "$APP/Contents/Resources/AppIcon.icns"
