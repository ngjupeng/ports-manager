#!/bin/bash
# Builds PortsManager.app into ./build and optionally installs to /Applications.
set -euo pipefail

cd "$(dirname "$0")"

# Bundle and binary stay one word so shell commands never need quoting.
# DISPLAY_NAME is what Finder, Spotlight and Login Items actually show.
APP_NAME="PortsManager"
DISPLAY_NAME="Ports Manager"
BUNDLE_ID="com.ngjupeng.portsmanager"
VERSION="1.0.0"

BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
MACOS_DIR="$APP/Contents/MacOS"
RES_DIR="$APP/Contents/Resources"

rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"

# Build both slices and lipo them together. Hardcoding arm64 produced a
# binary that could not run at all on an Intel Mac, since Rosetta only
# translates the other direction.
echo "==> Compiling (universal: arm64 + x86_64)"
SLICES=()
for ARCH in arm64 x86_64; do
  echo "    $ARCH"
  swiftc -O \
    -target "${ARCH}-apple-macos13.0" \
    -framework AppKit \
    -framework ServiceManagement \
    -o "$BUILD_DIR/$APP_NAME-$ARCH" \
    Sources/*.swift
  SLICES+=("$BUILD_DIR/$APP_NAME-$ARCH")
done
lipo -create -output "$MACOS_DIR/$APP_NAME" "${SLICES[@]}"
rm -f "${SLICES[@]}"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$DISPLAY_NAME</string>
    <key>CFBundleDisplayName</key><string>$DISPLAY_NAME</string>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHumanReadableCopyright</key><string>Ng Ju Peng</string>
</dict>
</plist>
PLIST

echo "==> Signing (ad-hoc)"
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1 || \
  echo "    (ad-hoc signing skipped)"

echo "==> Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  echo "==> Installing to /Applications"
  pkill -x "$APP_NAME" 2>/dev/null || true
  sleep 1
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" "/Applications/$APP_NAME.app"
  open "/Applications/$APP_NAME.app"
  echo "==> Running. Look for the icon in your menu bar."
fi
