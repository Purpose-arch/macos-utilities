#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$SCRIPT_DIR/build/NoiseWall.app"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$SCRIPT_DIR/Info.plist" "$APP_DIR/Contents/Info.plist"
if [ -f "$SCRIPT_DIR/Resources/AppIcon.icns" ]; then
    cp "$SCRIPT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

swiftc -O \
    "$SCRIPT_DIR"/Sources/*.swift \
    -o "$APP_DIR/Contents/MacOS/NoiseWall" \
    -framework SwiftUI \
    -framework AppKit \
    -framework Metal \
    -framework MetalKit \
    -framework AVFoundation \
    -framework CoreVideo \
    -framework CoreImage \
    -framework UniformTypeIdentifiers

codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "Built: $APP_DIR"
