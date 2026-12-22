#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
echo "Building Verge (release, -Osize, dead_strip)..."
swift build -c release -Xswiftc -Osize -Xswiftc -whole-module-optimization -Xlinker -dead_strip

APP_DIR="Verge.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp ".build/release/Verge" "$APP_DIR/Contents/MacOS/Verge"
strip -x "$APP_DIR/Contents/MacOS/Verge"
chmod +x "$APP_DIR/Contents/MacOS/Verge"

# Generate simple native app icon (.icns) if not present yet
if [ ! -f "AppIcon.icns" ] && [ -f "scripts/generate_icon.swift" ]; then
    echo "Generating AppIcon.icns..."
    swift scripts/generate_icon.swift "AppIcon.iconset"
    iconutil -c icns "AppIcon.iconset" -o "AppIcon.icns"
    rm -rf "AppIcon.iconset"
fi
if [ -f "AppIcon.icns" ]; then
    cp "AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

cat > "$APP_DIR/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Verge</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.verge.trackpad</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Verge</string>
    <key>CFBundleDisplayName</key>
    <string>Verge</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSAccessibilityUsageDescription</key>
    <string>Verge uses Accessibility access to hold the pointer still while sliding along trackpad edges.</string>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_DIR"
echo "Done: $(pwd)/$APP_DIR"
