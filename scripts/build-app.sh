#!/usr/bin/env bash
# Builds dist/Doodle.app. The firewall lets a phone reach a signed app without asking.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -d web/node_modules ] || npm ci --prefix web --ignore-scripts --no-audit --no-fund
node web/build.mjs
swift build -c release --scratch-path .build/app
APP=dist/Doodle.app
rm -rf dist; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" .build/AppIcon.iconset
cp .build/app/release/Doodle "$APP/Contents/MacOS/"
cp Resources/* "$APP/Contents/Resources/"; cp -R .build/page "$APP/Contents/Resources/"; cp LICENSE "$APP/Contents/Resources/Napkin-LICENSE"
for p in 16 32 128 256 512; do for s in 1 2; do
  n=icon_${p}x${p}; [ $s = 2 ] && n+=@2x
  sips -z $((p * s)) $((p * s)) icon.png --out ".build/AppIcon.iconset/$n.png" >/dev/null
done; done
iconutil -c icns .build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Doodle</string>
  <key>CFBundleIdentifier</key><string>local.doodle</string>
  <key>CFBundleName</key><string>Doodle</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>local.doodle</string>
    <key>CFBundleURLSchemes</key><array><string>doodle</string></array>
  </dict></array>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Lets your phone draw on this Mac over your Wi-Fi.</string>
  <key>NSHumanReadableCopyright</key><string>Built on Excalidraw, Napkin (Alexander Kharchenko) and perfect-freehand (Steve Ruiz), MIT.</string>
</dict></plist>
P
ID="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development[^"]*\)".*/\1/p' | head -1)}"
codesign --force --sign "${ID:--}" "$APP"
codesign --verify --strict "$APP" && echo "Built $APP, signed by ${ID:-nobody}"
