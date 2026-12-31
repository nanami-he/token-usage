#!/bin/bash
# Builds "build/Token Usage.app" for Apple silicon and Intel, macOS 15 or later.
set -euo pipefail
cd "$(dirname "$0")/.."
# local.env (not in git) can set NAME, BUNDLE_ID and INSTALL_DIR for your own copy.
NAME="Token Usage"; BUNDLE_ID="io.github.nanami-he.token-usage"; INSTALL_DIR=""
[ -f local.env ] && . ./local.env
A="build/$NAME.app"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
rm -rf "$A"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources" "$T/i.iconset"
for arch in arm64 x86_64; do
  swiftc -O -enable-bare-slash-regex -parse-as-library -target $arch-apple-macos15.0 Sources/main.swift -o "$T/$arch" &
done
swiftc scripts/icon.swift -o "$T/icon"; wait
[ -f "$T/arm64" ] && [ -f "$T/x86_64" ]
lipo -create "$T/arm64" "$T/x86_64" -output "$A/Contents/MacOS/TokenUsage"
"$T/icon" "$T/i.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$T/i.png" --out "$T/i.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$T/i.png" --out "$T/i.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$T/i.iconset" -o "$A/Contents/Resources/AppIcon.icns"
cp Resources/*.js "$A/Contents/Resources/"
cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
<key>CFBundleExecutable</key><string>TokenUsage</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Reads usage from the other computers you added.</string>
</dict></plist>
P
codesign --force -s - "$A"
echo "Built $A"
if [ -n "$INSTALL_DIR" ]; then
  mkdir -p "$INSTALL_DIR"; rm -rf "${INSTALL_DIR:?}/${NAME:?}.app"; ditto "$A" "$INSTALL_DIR/$NAME.app"; echo "Installed $INSTALL_DIR/$NAME.app"
fi
