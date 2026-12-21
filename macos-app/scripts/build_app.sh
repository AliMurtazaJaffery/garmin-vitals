#!/usr/bin/env bash
# build_app.sh — build a release GarminVitalsBar executable and package it as
# a proper macOS .app bundle (LSUIElement menu bar app) with icon + ad-hoc signature.
#
# Usage:
#   macos-app/scripts/build_app.sh            # -> macos-app/build/GarminVitalsBar.app
#   macos-app/scripts/build_app.sh --install  # also install to /Applications
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$MACOS_DIR/build"
APP_NAME="GarminVitalsBar"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
BUNDLE_ID="com.garminvitals.menubar"
VERSION="1.0.0"
INSTALL=0

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    -h|--help)
      sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) echo "Unknown argument: $arg" >&2; exit 1 ;;
  esac
done

# ---------------------------------------------------------------------------
# 1. Pick a working SDK
#    Full Xcode ships the SwiftUIMacros plugin; Command Line Tools on newer
#    macOS versions does not, so SwiftUI's @State/@Environment macros fail to
#    expand against the newest SDK. Fall back to an installed older SDK that
#    still uses property-wrapper SwiftUI (15.2 verified) when the plugin is
#    missing.
# ---------------------------------------------------------------------------
if [ -z "${SDKROOT:-}" ]; then
  DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
  PLUGIN_FOUND=0
  for candidate_plugin in \
    "$DEV_DIR/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" \
    "$DEV_DIR/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" \
    "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib"; do
    if [ -f "$candidate_plugin" ]; then PLUGIN_FOUND=1; break; fi
  done
  if [ "$PLUGIN_FOUND" = "0" ]; then
    for sdk in \
      /Library/Developer/CommandLineTools/SDKs/MacOSX15.2.sdk \
      /Library/Developer/CommandLineTools/SDKs/MacOSX15.sdk \
      /Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk \
      /Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk \
      /Library/Developer/CommandLineTools/SDKs/MacOSX14.5.sdk; do
      if [ -d "$sdk" ]; then
        export SDKROOT="$sdk"
        echo "note: SwiftUIMacros plugin missing from default toolchain — building against $SDKROOT"
        break
      fi
    done
  fi
fi

# ---------------------------------------------------------------------------
# 2. Release build
# ---------------------------------------------------------------------------
cd "$MACOS_DIR"
echo "==> swift build -c release"
swift build -c release --product "$APP_NAME"
BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
if [ ! -x "$BIN_PATH" ]; then
  echo "error: release binary not found at $BIN_PATH" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# 3. Assemble GarminVitalsBar.app
# ---------------------------------------------------------------------------
echo "==> assembling $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod 755 "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

# Icon: render master PNG with AppKit, downscale with sips, pack with iconutil.
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
MASTER_ICON="$BUILD_DIR/icon_master.png"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"
if swift "$SCRIPT_DIR/make_icon.swift" "$MASTER_ICON" >/dev/null; then
  for spec in \
    "16 icon_16x16.png" \
    "32 icon_16x16@2x.png" \
    "32 icon_32x32.png" \
    "64 icon_32x32@2x.png" \
    "128 icon_128x128.png" \
    "256 icon_128x128@2x.png" \
    "256 icon_256x256.png" \
    "512 icon_256x256@2x.png" \
    "512 icon_512x512.png" \
    "1024 icon_512x512@2x.png"; do
    px="${spec%% *}"
    name="${spec#* }"
    sips -z "$px" "$px" "$MASTER_ICON" --out "$ICONSET_DIR/$name" >/dev/null
  done
  if iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns" 2>/dev/null; then
    echo "    icon packed: AppIcon.icns"
  else
    echo "    warning: iconutil failed; continuing without custom icon" >&2
  fi
else
  echo "    warning: icon generation failed; continuing without custom icon" >&2
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Garmin Vitals</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.healthcare-fitness</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

plutil -lint "$APP_BUNDLE/Contents/Info.plist" >/dev/null

# Ad-hoc signature (enough for a locally built app, required for stable identity).
echo "==> codesign (ad-hoc)"
codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_BUNDLE" >/dev/null 2>&1
codesign --verify --deep --strict "$APP_BUNDLE"
echo "    built: $APP_BUNDLE"

# ---------------------------------------------------------------------------
# 4. Optional install to /Applications
# ---------------------------------------------------------------------------
if [ "$INSTALL" = "1" ]; then
  DEST="/Applications/$APP_NAME.app"
  if [ ! -w /Applications ]; then
    echo "error: /Applications is not writable by $(whoami)" >&2
    exit 1
  fi
  echo "==> installing to $DEST"
  rm -rf "$DEST"
  ditto "$APP_BUNDLE" "$DEST"
  codesign --verify --deep --strict "$DEST"
  echo "    installed: $DEST"
fi
