# macOS Utilities

A small collection of native, lightweight macOS utilities written in Swift, SwiftUI, AppKit, and Metal — built with AI assistance and shared openly under the MIT License.

| App | Description | Tech |
| --- | --- | --- |
| **[NoiseWall 4K](NoiseWall/)** | Real-time GPU procedural noise live wallpaper generator with seamless 4K PNG & zero-copy MP4/HEVC loop export | SwiftUI, Metal, AVFoundation |
| **[SwipeSnap](SwipeSnap/)** | Minimal menu-bar window snapper controlled by two-finger trackpad swipes with glassmorphic preview overlays | AppKit, Accessibility API |
| **[ZeroClip](ZeroClip/)** | Ultra-light unlimited clipboard manager with deduplicated CAS storage, LZFSE/PNG/HEIC compression, instant UTF-8 search, and history import | AppKit, SQLite3, CryptoKit, Carbon |

## Download

Pre-built macOS (Apple Silicon) `.app` archives are automatically built and published to **[Releases](../../releases/latest)** on every push to `main`.

> **First launch tip:** Because builds are ad-hoc signed, if macOS Gatekeeper warns before opening, run:
> ```bash
> xattr -cr /Applications/NoiseWall.app
> xattr -cr /Applications/SwipeSnap.app
> xattr -cr /Applications/ZeroClip.app
> ```

## Requirements

- **macOS 14.0 (Sonoma)** or later
- **Xcode Command Line Tools** (`xcode-select --install`) — no Xcode project or third-party dependencies required
- **Metal-compatible GPU** (for NoiseWall)
- **Trackpad + Accessibility permission** (for SwipeSnap)
- **No extra permissions required** for ZeroClip hotkeys (uses Carbon `RegisterEventHotKey`); optional Full Disk Access is only needed for one-click import from sandboxed clipboard app containers

## Repository Structure

```text
.
├── NoiseWall/
│   ├── Sources/
│   │   ├── ContentView.swift
│   │   ├── DesktopWallpaperManager.swift
│   │   ├── MetalRenderer.swift
│   │   ├── NoiseWallApp.swift
│   │   ├── ShaderSource.swift
│   │   └── Uniforms.swift
│   ├── Resources/ (en.lproj, ru.lproj, AppIcon.icns)
│   ├── Info.plist
│   └── build.sh
├── SwipeSnap/
│   ├── Sources/
│   │   ├── SnapGeometry.swift
│   │   └── main.swift
│   ├── Resources/ (en.lproj, ru.lproj, AppIcon.icns)
│   ├── Info.plist
│   └── build.sh
├── ZeroClip/
│   ├── Sources/
│   │   ├── CASStore.swift
│   │   ├── ClipboardMonitor.swift
│   │   ├── HistoryImporter.swift
│   │   ├── HotKeyManager.swift
│   │   ├── ImportWindowController.swift
│   │   ├── MediaCodec.swift
│   │   ├── Models.swift
│   │   ├── PanelController.swift
│   │   ├── PasteEngine.swift
│   │   ├── PrivacyFilter.swift
│   │   ├── SearchArena.swift
│   │   ├── SettingsStore.swift
│   │   ├── StorageEngine.swift
│   │   └── main.swift
│   ├── Resources/ (en.lproj, ru.lproj, AppIcon.icns)
│   ├── Info.plist
│   └── build.sh
├── Tests/
│   ├── run_tests.sh
│   ├── test_main.swift
│   └── test_zeroclip.swift
├── LICENSE
└── README.md
```

## Quick Start

All three apps compile directly with `swiftc` via their standalone `build.sh` scripts.

```bash
cd NoiseWall && chmod +x build.sh && ./build.sh && open build/NoiseWall.app
cd SwipeSnap && chmod +x build.sh && ./build.sh && open build/SwipeSnap.app
cd ZeroClip && chmod +x build.sh && ./build.sh && open build/ZeroClip.app
```

Run the unit tests and benchmarks (SwipeSnap geometry, NoiseWall `ShaderUniforms` MSL stride/alignment and preset JSON round-trip, plus ZeroClip storage, compression, privacy filter, and search tests):

```bash
chmod +x Tests/run_tests.sh
./Tests/run_tests.sh
```

## NoiseWall 4K Highlights

- **6 dedicated Metal fragment shaders**: Topographic, Liquid Silk, Gyroid Flow, Voronoi Cells, Tectonic Ridge, and Fluid Turbulence (with aspect-ratio-corrected vignette)
- **Thread-safe render pipeline**: cached `ShaderUniforms` snapshots (no per-frame `NSColor` conversion on the GPU render thread)
- **Smart desktop battery saving**: configurable desktop FPS (15 / 24 / 30 / 60) and resolution scale (0.5× / 0.75× / 1.0×), automatic pause on screen sleep, Low Power Mode, and fullscreen apps
- **Persistence & user presets**: auto-saved state in `UserDefaults`, save/apply/delete custom presets, and a menu bar presets submenu
- **Fast 4K export (3840×2160)**:
  - Async **PNG 4K** snapshot of the exact current/paused frame
  - **Zero-copy MP4 / HEVC** loop export via `CVMetalTextureCache` with cancel support
  - One-click **Set Current Frame as Static Wallpaper**
- **Menu bar quick controls**, Launch at Login (`SMAppService`), and EN/RU localization

## SwipeSnap Highlights

- **Two-finger scroll gesture on any window title bar** (or anywhere on a window while holding your chosen modifier: `⌥ Option`, `⌃ Control`, or `⌥+⇧`)
- **8-direction swipe snapping** plus **Quick Snap** menu zones for Thirds (1/3, 2/3), Center, and Next/Previous Display
- **Safe & non-blocking Accessibility**: zero force-unwraps, `AXUIElementSetMessagingTimeout`, and lock-protected animation state
- **Gesture cancellation & Undo**: drag back into the dead-zone or press `Esc` to cancel; undo the last snap from the menu bar or with `⌃⌥Z`
- **Preferences & app exclusions**: configurable title bar height, swipe threshold, animation toggle, excluded bundle IDs, Launch at Login (`SMAppService`), and EN/RU localization

## ZeroClip Highlights

- **Unlimited deduplicated storage**: SQLite metadata paired with a SHA-256 content-addressable store (`CASStore`) using 2-character hex prefix sharding and atomic `fsync` + `rename` writes
- **Smart compression**: streaming LZFSE compression for text/HTML/RTF payloads (512 B+), lossless TIFF → PNG conversion by default, and opt-in lossy HEIC image compression
- **Instant search**: flat contiguous UTF-8 `SearchArena` supporting 1-character, Cyrillic, emoji, and long queries
- **Zero-permission global hotkey**: Carbon `RegisterEventHotKey` defaulting to `⌘⇧C` (configurable presets: `⌘⇧C`, `⌘⇧V`, `⌃⌥V`, `⌃⌥C`, `⌥⇧V`), plus optional Auto-Paste toggle
- **Privacy filtering**: skips transient, concealed, auto-generated, and remote pasteboard markers (`org.nspasteboard.*`, etc.) plus common password managers before reading payload bytes
- **Clipboard history import**: WAL-safe read-only import with auto-discovery for **Maccy**, **Alfred**, **CopyClip / CopyClip 2**, **Flycut**, and **Jumpcut**, plus generic SQLite, plist, JSON, CSV, and plain text files
- **Menu bar controls**, storage optimization, pinning, Launch at Login (`SMAppService`), and EN/RU localization

## License

Released under the [MIT License](LICENSE).
