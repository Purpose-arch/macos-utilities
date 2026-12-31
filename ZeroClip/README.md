# ZeroClip

An ultra-light, unlimited macOS menu-bar clipboard manager with deduplicated content-addressable storage, smart compression, instant search, and history import.

## Features

- **Unlimited deduplicated storage**: SQLite metadata paired with a SHA-256 content-addressable store (`CASStore`) using 2-character hex prefix sharding and atomic `fsync` + `rename` writes.
- **Smart compression**: Streaming LZFSE compression for text, HTML, and RTF payloads (512 B+), lossless TIFF → PNG conversion by default, and opt-in lossy HEIC image compression.
- **Instant search**: Flat contiguous UTF-8 `SearchArena` supporting 1-character, Cyrillic, emoji, and long queries.
- **Zero-permission global hotkey**: Powered by Carbon `RegisterEventHotKey`, defaulting to `⌘⇧C` (configurable presets: `⌘⇧C`, `⌘⇧V`, `⌃⌥V`, `⌃⌥C`, `⌥⇧V`).
- **Privacy filtering**: Skips transient, concealed, auto-generated, and remote pasteboard markers (`org.nspasteboard.*`, etc.) as well as common password managers before reading payload bytes.
- **Clipboard history import**: WAL-safe read-only import with auto-discovery for **Maccy**, **Alfred**, **CopyClip / CopyClip 2**, **Flycut**, and **Jumpcut**, plus generic SQLite, plist, JSON, CSV, and plain text files.
- **Menu bar controls**: Open history, import history, optimize storage, toggle auto-paste or HEIC compression, pin items, clear unpinned/all history, and Launch at Login (`SMAppService`).

## Requirements

- macOS 14.0 or later
- Xcode Command Line Tools (`xcode-select --install`)
- **No extra permissions required** for global hotkeys (optional Full Disk Access is only needed for one-click import from sandboxed clipboard app containers)

## Build & Run

```bash
chmod +x build.sh
./build.sh
open build/ZeroClip.app
```

To keep it installed, move `build/ZeroClip.app` to `/Applications`.

## License

MIT License — see the root [LICENSE](../LICENSE).
