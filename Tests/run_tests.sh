#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BIN="/tmp/macos_utilities_tests"

swiftc \
    "$ROOT_DIR/SwipeSnap/Sources/SnapGeometry.swift" \
    "$ROOT_DIR/NoiseWall/Sources/Uniforms.swift" \
    "$SCRIPT_DIR/test_main.swift" \
    -o "$BIN" \
    -framework SwiftUI \
    -framework AppKit \
    -framework ServiceManagement

"$BIN"
rm -f "$BIN"
