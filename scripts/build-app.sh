#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="${HUSH_APP_NAME:-Hush}"
BUNDLE_ID="${HUSH_BUNDLE_ID:-com.hush.player}"
EXECUTABLE_NAME="Hush"
VERSION="0.1.0"
BUILD_NUMBER="1"

ICONSET_DIR="$ROOT_DIR/Resources/AppIcon.iconset"
ICNS_PATH="$ROOT_DIR/Resources/AppIcon.icns"
PREVIEW_PNG="$ROOT_DIR/Resources/AppIcon-1024.png"
APP_BUNDLE="$ROOT_DIR/build/${APP_NAME}.app"

echo "==> 1/4 Building macOS AppIcon (.iconset + .icns)..."
mkdir -p "$ROOT_DIR/Resources" "$ROOT_DIR/build"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

if [[ -f "$PREVIEW_PNG" ]]; then
  echo "Using custom master icon: $PREVIEW_PNG"
  sips -z 16 16     "$PREVIEW_PNG" --out "$ICONSET_DIR/icon_16x16.png"      >/dev/null
  sips -z 32 32     "$PREVIEW_PNG" --out "$ICONSET_DIR/icon_16x16@2x.png"   >/dev/null
  sips -z 32 32     "$PREVIEW_PNG" --out "$ICONSET_DIR/icon_32x32.png"      >/dev/null
  sips -z 64 64     "$PREVIEW_PNG" --out "$ICONSET_DIR/icon_32x32@2x.png"   >/dev/null
  sips -z 128 128   "$PREVIEW_PNG" --out "$ICONSET_DIR/icon_128x128.png"    >/dev/null
  sips -z 256 256   "$PREVIEW_PNG" --out "$ICONSET_DIR/icon_128x128@2x.png" >/dev/null
  sips -z 256 256   "$PREVIEW_PNG" --out "$ICONSET_DIR/icon_256x256.png"    >/dev/null
  sips -z 512 512   "$PREVIEW_PNG" --out "$ICONSET_DIR/icon_256x256@2x.png" >/dev/null
  sips -z 512 512   "$PREVIEW_PNG" --out "$ICONSET_DIR/icon_512x512.png"    >/dev/null
  cp "$PREVIEW_PNG" "$ICONSET_DIR/icon_512x512@2x.png"
else
  swiftc -parse-as-library -O -target arm64-apple-macos15.0 "$ROOT_DIR/scripts/generate-icon.swift" -o "$ROOT_DIR/build/generate-icon"
  "$ROOT_DIR/build/generate-icon" "$ICONSET_DIR"
  cp "$ICONSET_DIR/icon_512x512@2x.png" "$PREVIEW_PNG"
  rm -f "$ROOT_DIR/build/generate-icon"
fi

iconutil -c icns "$ICONSET_DIR" -o "$ICNS_PATH"

echo "==> 2/4 Building Release binary (swift build -c release)..."
swift build -c release
RELEASE_BIN_DIR="$(swift build -c release --show-bin-path)"
RELEASE_BIN="${RELEASE_BIN_DIR}/${EXECUTABLE_NAME}"
if [[ ! -f "$RELEASE_BIN" ]]; then
  echo "Error: Release binary not found at $RELEASE_BIN" >&2
  exit 1
fi

echo "==> 3/4 Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$RELEASE_BIN" "$APP_BUNDLE/Contents/MacOS/${EXECUTABLE_NAME}"
chmod +x "$APP_BUNDLE/Contents/MacOS/${EXECUTABLE_NAME}"
cp "$ICNS_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

# Copy any SwiftPM resource bundles (e.g., swift-transformers_Hub.bundle, swift-crypto_Crypto.bundle)
shopt -s nullglob
for bundle in "$RELEASE_BIN_DIR"/*.bundle; do
  cp -R "$bundle" "$APP_BUNDLE/Contents/Resources/"
done
shopt -u nullglob

printf "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${EXECUTABLE_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.music</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> 4/4 Ad-hoc signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo ""
echo "Built successfully: $APP_BUNDLE"
echo "Icon:               $ICNS_PATH"
