#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "=== Running Moire & Lattice Tests ==="
BIN="/tmp/macos_utilities_tests"
swiftc \
    "$ROOT_DIR/Lattice/Sources/SnapGeometry.swift" \
    "$ROOT_DIR/Moire/Sources/Uniforms.swift" \
    "$SCRIPT_DIR/test_main.swift" \
    -o "$BIN" \
    -framework SwiftUI \
    -framework AppKit \
    -framework ServiceManagement

"$BIN"
rm -f "$BIN"

echo "=== Running Engram Tests & Benchmarks ==="
ZBIN="/tmp/engram_tests"
swiftc -O \
    "$ROOT_DIR/Engram/Sources/Models.swift" \
    "$ROOT_DIR/Engram/Sources/PrivacyFilter.swift" \
    "$ROOT_DIR/Engram/Sources/MediaCodec.swift" \
    "$ROOT_DIR/Engram/Sources/CASStore.swift" \
    "$ROOT_DIR/Engram/Sources/StorageEngine.swift" \
    "$ROOT_DIR/Engram/Sources/SearchArena.swift" \
    "$SCRIPT_DIR/test_engram.swift" \
    -o "$ZBIN" \
    -lsqlite3 \
    -lcompression \
    -framework AppKit \
    -framework ImageIO \
    -framework CryptoKit \
    -framework UniformTypeIdentifiers

"$ZBIN"
rm -f "$ZBIN"

echo "=== Running Orexin Tests ==="
OBIN="/tmp/orexin_tests"
swiftc -O \
    "$ROOT_DIR/Orexin/Sources/Models.swift" \
    "$ROOT_DIR/Orexin/Sources/ClosedDisplayManager.swift" \
    "$SCRIPT_DIR/test_orexin.swift" \
    -o "$OBIN" \
    -framework Foundation \
    -framework Carbon

"$OBIN" "$ROOT_DIR"
rm -f "$OBIN"
