# macOS Utilities

A small collection of native, lightweight macOS utilities written in Swift, SwiftUI, and Metal — built with AI assistance and shared openly under the MIT License.

| App | Description | Tech |
| --- | --- | --- |
| **[NoiseWall 4K](NoiseWall/)** | Real-time GPU procedural noise live wallpaper generator with seamless 4K PNG & zero-copy MP4/HEVC loop export | SwiftUI, Metal, AVFoundation |
| **[SwipeSnap](SwipeSnap/)** | Minimal menu-bar window snapper controlled by two-finger trackpad swipes with glassmorphic preview overlays | AppKit, Accessibility API |

## Download

Pre-built macOS (Apple Silicon) `.app` archives are automatically built and published to **[Releases](../../releases/latest)** on every push to `main`.

> **First launch tip:** Because builds are ad-hoc signed, if macOS Gatekeeper warns before opening, run:
> ```bash
> xattr -cr /Applications/NoiseWall.app
> xattr -cr /Applications/SwipeSnap.app
> ```

## Requirements

- **macOS 14.0 (Sonoma)** or later
- **Xcode Command Line Tools** (`xcode-select --install`) — no Xcode project or third-party dependencies required
- **Metal-compatible GPU** (for NoiseWall)
- **Trackpad + Accessibility permission** (for SwipeSnap)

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
├── Tests/
│   ├── run_tests.sh
│   └── test_main.swift
├── LICENSE
└── README.md
```

## Quick Start

Both apps compile directly with `swiftc` via their standalone `build.sh` scripts.

```bash
cd NoiseWall && chmod +x build.sh && ./build.sh && open build/NoiseWall.app
cd SwipeSnap && chmod +x build.sh && ./build.sh && open build/SwipeSnap.app
```

Run the unit tests (geometry, `ShaderUniforms` MSL stride/alignment, and preset JSON round-trip):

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

## License

Released under the [MIT License](LICENSE).
