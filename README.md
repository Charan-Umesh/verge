# Verge

A lightweight, native macOS menu-bar utility that turns the four edges and corners of your MacBook trackpad into tactile controls. Built from scratch in Swift (SwiftUI + AppKit) with **~11 MB** idle physical memory footprint and **0.1%** idle CPU.

## Screenshots

<p align="center">
  <img src="docs/screenshots/trackpad.png" alt="Verge Trackpad Control Zones" width="100%" />
</p>

<p align="center">
  <img src="docs/screenshots/panel.png" alt="Verge Menu Bar Panel" width="320" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/settings.png" alt="Verge Settings" width="320" />
</p>

<p align="center">
  <img src="docs/screenshots/hud.png" alt="Verge Floating Liquid Glass HUD" width="380" />
</p>

## Features

- **Side edges:** Slide vertically on the left edge for **Screen Brightness** (`DisplayServices`) and the right edge for **Volume** (`CoreAudio`). Supports **Swap sides**, **Active area**, **Edge width**, **Sensitivity**, and **Require Fn or ⌥**.
- **Top edge:** Slide horizontally for **Keyboard backlight** (`CoreBrightness`).
- **Bottom edge:**
  - **Dynamic relative media scrubber:** Grab the current playback position wherever you touch and slide smoothly forward or backward across the entire video/song (works on YouTube, Safari, Chrome, Apple Music, Spotify, QuickTime, VLC, and more).
  - **Tap zones:** Left / Center / Right for Previous / Play-Pause / Next via hardware `IOHIDPostEvent` media keys (`F7`/`F8`/`F9`).
- **Click to cancel:** Press down (click) on the trackpad while sliding **any** edge (Volume, Brightness, Key light, or Media scrub) to immediately cancel and snap back to the starting value with haptic feedback.
- **Four corner double-taps:** Assign any corner to Mute, Mute mic, Play/Pause, Next track, Mission Control, App windows, Show desktop, Spotlight, Screenshot, Lock screen, or Sleep display.
- **Notification Center safe:** Multi-finger suppression and direction lock ensure two-finger swipes from the right edge pass cleanly through to macOS.
- **Native macOS Liquid Glass UI:** Uses `NSGlassEffectView` on macOS 26+ (adapts live to the system Clear ↔ Tinted slider) with `NSVisualEffectView` fallback on macOS 13–15, genuine animated SF Symbols, and a smooth arrowless menu-bar panel.

## YouTube Frame Preview Extension (Optional)

To show YouTube's **native video-frame thumbnail preview card** inside the player while scrubbing the bottom edge (windowed and fullscreen), load the companion extension in `extension/`:

1. Open `chrome://extensions` (Chrome, Brave, Arc, Edge, or Vivaldi).
2. Enable **Developer mode**.
3. Click **Load unpacked** and select [`extension/`](extension/).

See [`extension/README.md`](extension/README.md) for details.

## Build & Run

Requires macOS 13+ (macOS 26+ SDK recommended for Liquid Glass) and Swift 5.9+.

```bash
chmod +x build_app.sh
./build_app.sh
open Verge.app
```

## Memory & Efficiency

- Lazy menu-bar panel & floating HUD creation (fully released on close)
- Lazy loading of `DisplayServices`, `CoreBrightness`, and `MediaRemote`
- Zero-allocation single-pass multitouch frame processing
- Lazy Apple-signed `MediaRemote` scrub bridge that auto-exits after 8s idle
- Compiled with `-Osize -whole-module-optimization -dead_strip` + `strip -x` (~388 KB binary)

## License

MIT
