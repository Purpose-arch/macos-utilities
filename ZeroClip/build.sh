#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$SCRIPT_DIR/build/ZeroClip.app"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$SCRIPT_DIR/Info.plist" "$APP_DIR/Contents/Info.plist"
if [ -f "$SCRIPT_DIR/Resources/AppIcon.icns" ]; then
    cp "$SCRIPT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
for lproj in "$SCRIPT_DIR"/Resources/*.lproj; do
    [ -d "$lproj" ] && cp -R "$lproj" "$APP_DIR/Contents/Resources/"
done

swiftc -O \
    "$SCRIPT_DIR"/Sources/*.swift \
    -o "$APP_DIR/Contents/MacOS/ZeroClip" \
    -lsqlite3 \
    -lcompression \
    -framework Cocoa \
    -framework Carbon \
    -framework ImageIO \
    -framework CryptoKit \
    -framework ApplicationServices \
    -framework UniformTypeIdentifiers \
    -framework ServiceManagement

codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "Built: $APP_DIR"
