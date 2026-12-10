#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> Building MizuVM (release)..."
swift build -c release

BIN="$ROOT/.build/release/MizuVM"
if [ ! -x "$BIN" ]; then
  echo "ERROR: Release binary not found at $BIN" >&2
  exit 1
fi

APP="$ROOT/build/MizuVM.app"
rm -rf "$ROOT/build/mizuVM.app" "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/MizuVM"
chmod +x "$APP/Contents/MacOS/MizuVM"

SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || echo "15.0")"
SDK_BUILD="$(xcrun --show-sdk-build-version 2>/dev/null || echo "")"
if command -v vtool >/dev/null 2>&1; then
  echo "==> Stamping Mach-O LC_BUILD_VERSION SDK=${SDK_VERSION} (enables native macOS window chrome & traffic lights)..."
  vtool -set-build-version macos 14.0 "$SDK_VERSION" -replace \
    -output "$APP/Contents/MacOS/MizuVM" "$APP/Contents/MacOS/MizuVM"
fi

echo "==> Copying bundled OS icons..."
mkdir -p "$APP/Contents/Resources/OSIcons"
cp -f "$ROOT/Sources/MizuApp/Resources/OSIcons/"*.png "$APP/Contents/Resources/OSIcons/"
if [ -d "$ROOT/.build/release/mizuvm_MizuApp.bundle" ]; then
  cp -R "$ROOT/.build/release/mizuvm_MizuApp.bundle" "$APP/Contents/Resources/"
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
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>UIDesignRequiresCompatibility</key>
    <false/>
</dict>
</plist>
EOF

echo "==> Ad-hoc codesigning MizuVM.app..."
codesign --force --deep --sign - "$APP"

echo "==> Built: $APP"
ls -lh "$APP/Contents/MacOS/MizuVM" "$APP/Contents/Resources/AppIcon.icns"
