# SwipeSnap

A minimal macOS menu-bar utility for snapping and resizing windows with two-finger trackpad swipes.

## Features

- **Effortless gesture control**: Place your cursor over any window's title bar (top 60 pt) and perform a two-finger swipe — or hold `⌥ Option` to trigger from anywhere inside the window.
- **8 snap directions**:
  - **Up** — Maximize to fill visible screen frame
  - **Down** — Minimize window
  - **Left / Right** — Left or right half
  - **Up-Left / Up-Right / Down-Left / Down-Right** — Corner quarters
- **Glassmorphic preview overlay**: Shows the target zone and a centered SF Symbol HUD with haptic feedback before you lift your fingers.
- **Smooth animations**: 60 FPS cubic ease-out transitions powered by the macOS Accessibility API, with momentum scrolling swallowed right after snapping.
- **Lightweight**: Single Swift file, zero dependencies, menu-bar only (`LSUIElement`).

## Requirements

- macOS 14.0 or later
- Xcode Command Line Tools (`xcode-select --install`)
- **Accessibility** permission in *System Settings → Privacy & Security → Accessibility*

## Build & Run

```bash
chmod +x build.sh
./build.sh
open build/SwipeSnap.app
```

To keep it installed, move `build/SwipeSnap.app` to `/Applications` or `~/Applications`.

## License

MIT License — see the root [LICENSE](../LICENSE).
