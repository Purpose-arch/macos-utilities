#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "=== Running NoiseWall & SwipeSnap Tests ==="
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

echo "=== Running ZeroClip Tests & Benchmarks ==="
ZBIN="/tmp/zeroclip_tests"
swiftc -O \
    "$ROOT_DIR/ZeroClip/Sources/Models.swift" \
    "$ROOT_DIR/ZeroClip/Sources/PrivacyFilter.swift" \
    "$ROOT_DIR/ZeroClip/Sources/MediaCodec.swift" \
    "$ROOT_DIR/ZeroClip/Sources/CASStore.swift" \
    "$ROOT_DIR/ZeroClip/Sources/StorageEngine.swift" \
    "$ROOT_DIR/ZeroClip/Sources/SearchArena.swift" \
    "$SCRIPT_DIR/test_zeroclip.swift" \
    -o "$ZBIN" \
    -lsqlite3 \
    -lcompression \
    -framework AppKit \
    -framework ImageIO \
    -framework CryptoKit \
    -framework UniformTypeIdentifiers

"$ZBIN"
rm -f "$ZBIN"
