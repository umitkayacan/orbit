#!/bin/zsh
# Builds the Orbit.app bundle.  Usage:  scripts/build-app.sh [--install] [--dmg]
#   --install  → copies it to /Applications and launches it
#   --dmg      → also creates build/Orbit-<version>.dmg (drag-to-Applications installer)
set -euo pipefail
cd "$(dirname "$0")/.."

INSTALL=0
DMG=0
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --dmg) DMG=1 ;;
    *) echo "Unknown option: $arg (use --install and/or --dmg)" >&2; exit 1 ;;
  esac
done

APP=build/Orbit.app
VERSION=1.0.0

echo "▸ Building (release)…"
swift build -c release --product Orbit
swift build -c release --product orbit-cli
BIN=$(swift build -c release --show-bin-path)

echo "▸ Assembling bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Orbit" "$APP/Contents/MacOS/Orbit"
cp "$BIN/orbit-cli" "$APP/Contents/Resources/orbit"

# Icon
ICONSET=$(mktemp -d)/AppIcon.iconset
mkdir -p "$ICONSET"
"$APP/Contents/MacOS/Orbit" --render-icon "$ICONSET/icon_512x512@2x.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Orbit</string>
  <key>CFBundleDisplayName</key><string>Orbit</string>
  <key>CFBundleIdentifier</key><string>local.orbit.app</string>
  <key>CFBundleExecutable</key><string>Orbit</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>Orbit reads Finder's current folder so new files are created in the open window.</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP" >/dev/null
echo "✓ $APP"

if (( DMG )); then
  echo "▸ Creating disk image…"
  DMG_PATH="build/Orbit-$VERSION.dmg"
  STAGE=$(mktemp -d)/Orbit
  mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"   # drag-to-install target
  rm -f "$DMG_PATH"
  hdiutil create -volname "Orbit $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO \
    -imagekey zlib-level=9 -ov "$DMG_PATH" >/dev/null
  rm -rf "$(dirname "$STAGE")"
  hdiutil verify "$DMG_PATH" >/dev/null
  echo "✓ $DMG_PATH ($(du -h "$DMG_PATH" | cut -f1 | xargs))"
fi

if (( INSTALL )); then
  pkill -x Orbit 2>/dev/null || true
  rm -rf /Applications/Orbit.app
  cp -R "$APP" /Applications/
  open /Applications/Orbit.app
  echo "✓ Installed and launched /Applications/Orbit.app"
fi
