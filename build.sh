#!/bin/bash
# Builds "Usage Bloom.app" (native Swift, no dependencies) and a DMG/zip in dist/.
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Usage Bloom.app"
VERSION="2.0.0"
rm -rf "$APP" build/icon.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/icons" build dist

swiftc -O -warnings-as-errors -target arm64-apple-macos13.0 -o build/UsageBloom-arm64 Sources/*.swift -framework AppKit
swiftc -O -warnings-as-errors -target x86_64-apple-macos13.0 -o build/UsageBloom-x86_64 Sources/*.swift -framework AppKit
lipo -create build/UsageBloom-arm64 build/UsageBloom-x86_64 -output "$APP/Contents/MacOS/UsageBloom"

# App icon, drawn by the app itself
mkdir -p build/icon.iconset
for s in 16 32 128 256 512; do
  "$APP/Contents/MacOS/UsageBloom" --icon "build/icon.iconset/icon_${s}x${s}.png" --size $s
  "$APP/Contents/MacOS/UsageBloom" --icon "build/icon.iconset/icon_${s}x${s}@2x.png" --size $((s*2))
done
iconutil -c icns build/icon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cp Resources/icons/*.png "$APP/Contents/Resources/icons/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Usage Bloom</string>
  <key>CFBundleDisplayName</key><string>Usage Bloom</string>
  <key>CFBundleIdentifier</key><string>dev.usagebloom.touchbar</string>
  <key>CFBundleExecutable</key><string>UsageBloom</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Usage Bloom • Menu bar and Touch Bar quota meters</string>
</dict></plist>
PLIST

codesign --force --sign - --identifier dev.usagebloom.touchbar "$APP"
codesign --verify --strict "$APP"
rm -f dist/UsageBloom.zip dist/UsageBloom.dmg
ditto -c -k --keepParent "$APP" dist/UsageBloom.zip
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "Usage Bloom" -srcfolder "$STAGE" -ov -format UDZO dist/UsageBloom.dmg
(cd dist && shasum -a 256 UsageBloom.dmg UsageBloom.zip > SHA256SUMS.txt)
echo "built $APP, dist/UsageBloom.dmg, dist/UsageBloom.zip"
