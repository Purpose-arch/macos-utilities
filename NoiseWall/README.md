# NoiseWall 4K

A real-time procedural noise live wallpaper studio for macOS, powered by Metal shaders and SwiftUI.

## Features

- **6 GPU-accelerated procedural algorithms**:
  - **Topographic** — Sharp isoline contours on a deep obsidian base
  - **Liquid Silk** — Smooth rotated domain warping with satin highlights
  - **Gyroid Flow** — Minimal surface ribbons and soft volumetric depth
  - **Voronoi Cells** — Organic Voronoi cells with glowing caustic edges
  - **Tectonic Ridge** — Sharp crystalline veins with molten glow
  - **Fluid Turbulence** — Swirling vortex threads and luminous bands
- **Color palettes**: 7 curated presets (Obsidian Gold, Midnight Cyan, Emerald Void, Crimson Carbon, Arctic Silver, Sunset Copper, Amethyst Dusk) plus live Background, Lines, and Accent color pickers.
- **Full parameter control**: Scale, line density, line width, warp strength, contour overlay, glow, contrast, vignette, film grain, animation speed, and random seed.
- **Live desktop wallpaper mode**: Renders behind desktop icons across all connected displays at 30 FPS.
- **Seamless 4K export (3840×2160)**:
  - Instant **PNG 4K** snapshot
  - Mathematically seamless loop **MP4** (H.264 or HEVC, 5s / 10s / 15s / 30s at 30 or 60 FPS)
- **Menu bar controls**: Quickly open the studio window, toggle live wallpaper mode, randomize the pattern seed, or quit.

## Requirements

- macOS 14.0 or later
- Apple Silicon or Metal-compatible Intel Mac
- Xcode Command Line Tools (`xcode-select --install`)

## Build & Run

```bash
chmod +x build.sh
./build.sh
open build/NoiseWall.app
```

To keep it installed, move `build/NoiseWall.app` to `/Applications`.

## License

MIT License — see the root [LICENSE](../LICENSE).
