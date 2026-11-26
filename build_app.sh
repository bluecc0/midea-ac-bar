#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="MideaACBar"
APP_BUNDLE="$PROJECT_DIR/dist/${APP_NAME}.app"

cd "$PROJECT_DIR"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

# Generate AppIcon.icns
ICONSET_DIR="$PROJECT_DIR/.build/AppIcon.iconset"
ICON_PNG="$PROJECT_DIR/.build/AppIcon-1024.png"
mkdir -p "$PROJECT_DIR/.build"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"
swift "$PROJECT_DIR/scripts/generate_icon.swift" "$ICON_PNG"
for sz in 16 32 128 256 512; do
    sips -z $sz $sz "$ICON_PNG" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z $sz2 $sz2 "$ICON_PNG" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

swiftc -O \
    -target arm64-apple-macosx14.0 \
    -framework SwiftUI \
    -framework AppKit \
    -parse-as-library \
    Sources/MideaACBar/*.swift \
    -o "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"

cat > "$APP_BUNDLE/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>美的空调</string>
    <key>CFBundleDisplayName</key>
    <string>美的空调</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.MideaACBar</string>
    <key>CFBundleVersion</key>
    <string>1.0.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleExecutable</key>
    <string>MideaACBar</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_BUNDLE"
echo "Built: $APP_BUNDLE"
