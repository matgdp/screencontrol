#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
CONFIGURATION="${1:-debug}"
ARCHITECTURE="${2:-native}"
OUTPUT_DIR="${SCREENCONTROL_OUTPUT_DIR:-$ROOT_DIR/dist}"
APP_NAME="ScreenControl"
DISPLAY_NAME="ScreenControl"
BUNDLE_ID="com.matwebapps.ScreenControl"
ACTION_SCHEME="screencontrol"
if [[ "$CONFIGURATION" == "debug" ]]; then
  APP_NAME="ScreenControlDev"
  DISPLAY_NAME="ScreenControl Dev"
  BUNDLE_ID="com.matwebapps.ScreenControl.development"
  ACTION_SCHEME="screencontrol-dev"
fi
APP_BUNDLE="$OUTPUT_DIR/$APP_NAME.app"
export CLANG_MODULE_CACHE_PATH="$ROOT_DIR/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$ROOT_DIR/.build/ModuleCache"
BUILD_ARGS=(--disable-sandbox --cache-path "$ROOT_DIR/.build/cache" --config-path "$ROOT_DIR/.build/config" --security-path "$ROOT_DIR/.build/security" -c "$CONFIGURATION")
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
if [[ "$ARCHITECTURE" == "universal" ]]; then
  # Build each slice with SwiftPM, including on Macs with Command Line Tools only.
  swift build "${BUILD_ARGS[@]}" --arch arm64
  ARM_BIN="$(swift build "${BUILD_ARGS[@]}" --arch arm64 --show-bin-path)/ScreenControl"
  swift build "${BUILD_ARGS[@]}" --arch x86_64
  INTEL_BIN="$(swift build "${BUILD_ARGS[@]}" --arch x86_64 --show-bin-path)/ScreenControl"
  /usr/bin/lipo -create "$ARM_BIN" "$INTEL_BIN" -output "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
else
  swift build "${BUILD_ARGS[@]}"
  BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
  cp "$BIN_DIR/ScreenControl" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
fi
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Assets/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$DISPLAY_NAME</string>
  <key>CFBundleDisplayName</key><string>$DISPLAY_NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.4.0</string>
  <key>CFBundleVersion</key><string>10</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>ScreenControl reads Chrome window and tab titles and URLs to save workspaces, and restores saved tabs in the Chrome profiles you select.</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>ScreenControl Action</string>
    <key>CFBundleURLSchemes</key><array><string>$ACTION_SCHEME</string></array>
  </dict></array>
</dict></plist>
PLIST
/usr/bin/codesign --force --sign - "$APP_BUNDLE"
echo "Built $APP_BUNDLE"
