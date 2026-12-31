# macOS Utilities

A small collection of native, lightweight macOS utilities written in Swift, SwiftUI, and Metal — built with AI assistance and shared openly under the MIT License.

| App | Description | Tech |
| --- | --- | --- |
| **[NoiseWall 4K](NoiseWall/)** | Real-time GPU procedural noise live wallpaper generator with seamless 4K PNG & MP4/HEVC loop export | SwiftUI, Metal, AVFoundation |
| **[SwipeSnap](SwipeSnap/)** | Minimal menu-bar window snapper controlled by two-finger trackpad swipes with glassmorphic preview overlays | AppKit, Accessibility API |

## Download

Pre-built macOS (Apple Silicon) `.app` archives are automatically built and published to **[Releases](../../releases/latest)** on every push to `main` (old releases are cleaned up automatically so only the latest build stays available).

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
│   ├── Info.plist
│   ├── build.sh
│   └── README.md
├── SwipeSnap/
│   ├── main.swift
│   ├── Info.plist
│   ├── build.sh
│   └── README.md
├── LICENSE
└── README.md
```

## Quick Start

Both apps compile directly with `swiftc` via their standalone `build.sh` scripts.

### Build NoiseWall 4K

```bash
cd NoiseWall
chmod +x build.sh
./build.sh
open build/NoiseWall.app
```

### Build SwipeSnap

```bash
cd SwipeSnap
chmod +x build.sh
./build.sh
open build/SwipeSnap.app
```

> SwipeSnap requires **Accessibility** permission to resize and move other windows. On first launch, macOS will prompt you or you can open **System Settings → Privacy & Security → Accessibility** and enable SwipeSnap.

To install either app permanently, move the built `.app` bundle from `build/` into `/Applications` (or `~/Applications`).

## NoiseWall 4K Highlights

- **6 real-time Metal procedural algorithms**: Topographic, Liquid Silk, Gyroid Flow, Voronoi Cells, Tectonic Ridge, and Fluid Turbulence
- **7 built-in color palettes** plus custom background, line, and accent color pickers
- **Live desktop wallpaper mode** rendered behind desktop icons across multiple displays
- **Mathematically seamless loop export** in 4K (3840×2160) as **PNG**, **H.264 MP4**, or **HEVC MP4** (5s / 10s / 15s / 30s at 30 or 60 FPS)
- **Menu bar quick controls** to open the studio window, toggle live wallpaper, randomize seed, or quit

See [NoiseWall/README.md](NoiseWall/README.md) for full details.

## SwipeSnap Highlights

- **Two-finger scroll gesture on any window title bar** (or anywhere on a window while holding `⌥ Option`)
- **8 snap directions** via swipe angle: Left, Right, Top-Left, Top-Right, Bottom-Left, Bottom-Right, Full Screen (Up), and Minimize (Down)
- **Native glassmorphic HUD preview** with subtle haptic feedback as you switch zones
- **Smooth cubic ease-out animation** running at 60 FPS on a dedicated background queue
- **Tiny footprint**: single Swift file, zero background UI windows, menu-bar only (`LSUIElement`)

See [SwipeSnap/README.md](SwipeSnap/README.md) for full details.

## Credits

Created by **Purpose-arch** with AI assistance.

## License

Released under the [MIT License](LICENSE).
