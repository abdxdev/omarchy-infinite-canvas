# Omarchy Infinite Canvas

Turns **Infinite Canvas** into a first-class 4th workspace layout alongside **Dwindle**, **Floating**, and **Scrolling** in [Omarchy](https://omarchy.org/) (Hyprland Lua config) — complete with bare two-finger trackpad panning, pinch-to-zoom, 2D grid arranging, and zoom-to-fit active window.

<p align="center">
  <img src="assets/modes.svg" alt="Comparison of Dwindle, Floating, Scrolling, and Infinite Canvas modes" width="100%">
</p>

## Features

- **4-mode workspace cycling (`SUPER + L` / `SUPER + ALT + L`)**: `dwindle → floating → scrolling → canvas → dwindle` (and reverse), keeping Omarchy's native notifications, state files, bar/dock refresh, and floating titlebars intact.
- **Bare two-finger panning & pinch-to-zoom on empty desktop**: Powered by `canvas-scroll-catcher`, a ~38 KB pure-C Wayland `wlr-layer-shell` daemon sitting strictly on the `bottom` layer behind all windows. Scrolling or pinching over apps/websites goes straight to those apps untouched; doing it over empty desktop pans and zooms the canvas smoothly in 2D.
- **Uniform initial card sizing (`1280×670`)**: Entering canvas for the first time resizes windows to uniform `1280×670` cards spaced `40px` apart (with newly spawned windows also matching `1280×670`). Manual rearrangements are preserved across toggles.
- **Cursor-anchored spatial zoom (`0.35×` – `2.50×`)**: Zoom out to see your whole workspace at once, zoom in around your cursor, pan while zoomed without drift, or reset to `1.0×`. Zoom resets automatically before leaving canvas so your `1.0×` layout is saved cleanly.
- **2D grid arrange & overview**: Snap scattered windows into a clean 2D grid (`SUPER + ALT + A`) or arrange and auto-fit all windows onto your screen at once (`SUPER + CTRL + ALT + A`).
- **Zoom-to-fit active window (`SUPER + F`)**: Scales and centers the canvas so the active window fills your usable screen (`1.0×` ↔ fit), while keeping Omarchy's stock fullscreen behavior on all other workspace modes (optional commented-out overrides for scrolling/dwindle/floating are included in `canvas-bindings.lua`).
- **`SUPER + Arrows` & 3-finger swipes**: Focus and pan smoothly to the nearest window in any direction on canvas workspaces, while preserving normal directional focus elsewhere.

---

## Controls Cheat Sheet

| Input | On Canvas Workspace | On Other Workspaces |
|---|---|---|
| `SUPER + L` / `SUPER + ALT + L` | Cycle `dwindle → floating → scrolling → canvas` (and back) | Same |
| **2-finger scroll** (empty desktop) | Smooth 2D canvas pan (website-style) | Normal (no-op on wallpaper) |
| **2-finger pinch** (empty desktop) | Smooth cursor-anchored zoom in / out | Normal |
| `SUPER` + **2-finger scroll** (anywhere) | Pan canvas even while hovering over a window | Switch workspace (`m+1` / `m-1`) |
| `SUPER + CTRL` + **2-finger scroll** | Zoom canvas in / out anywhere | — |
| `SUPER + CTRL + 0` | Reset canvas zoom to `1.0×` | — |
| `SUPER + F` | Toggle zoom-to-fit active window | Full screen (Omarchy default) |
| `SUPER + ALT + A` | Arrange windows into a `1280×670` 2D grid (active centered) | — |
| `SUPER + CTRL + ALT + A` | Arrange & zoom-to-fit every window on screen | — |
| `SUPER + Arrow` / **3-finger swipe** | Navigate & pan canvas to nearest window (L/R/U/D) | Focus window (L/R/U/D) |
| `SUPER + CTRL + ALT + SPACE` | Toggle canvas mode directly | Toggle canvas mode directly |
| `SUPER + CTRL + ALT + V` | Toggle single focused window in/out of canvas | Same |

---

## How to Pull It Off (Installation)

### 1. Prerequisites (Arch / Omarchy)

Make sure you have `uv`, `gcc`, `make`, `jq`, `wayland`, and `wayland-protocols` installed:

```bash
omarchy pkg add uv gcc make jq wayland wayland-protocols
```

### 2. Clone & run the installer

```bash
git clone https://github.com/abdxdev/omarchy-infinite-canvas.git
cd omarchy-infinite-canvas
./install.sh
```

What `install.sh` does:
1. Installs [`zyrophix/hyprland-canvas`](https://github.com/zyrophix/hyprland-canvas) (`canvasd` + `canvas-ctl`) via `uv tool install` if not already present.
2. Compiles `canvas-scroll-catcher/canvas-scroll-catcher` with `wayland-scanner` + `gcc` and installs it to `~/.local/bin/canvas-scroll-catcher`.
3. Installs `bin/workspace-layout-toggle` to `~/.local/bin/workspace-layout-toggle`.
4. Copies `config/canvas/config.yml` to `~/.config/canvas/config.yml` (skipped if you already have one).
5. Copies the three drop-in Lua modules (`canvas-bindings.lua`, `canvas-gestures.lua`, `canvas-autostart.lua`) to `~/.config/hypr/`.

### 3. Wire the three one-liners into your Omarchy Hyprland config

1. **`~/.config/hypr/autostart.lua`** — start `canvasd` and `canvas-scroll-catcher` on login:
   ```lua
   dofile(os.getenv("HOME") .. "/.config/hypr/canvas-autostart.lua")
   ```

2. **`~/.config/hypr/bindings.lua`** — load all canvas bindings, zoom, arrange, and 4-mode `SUPER + L`:
   ```lua
   dofile(os.getenv("HOME") .. "/.config/hypr/canvas-bindings.lua")
   ```

3. **`~/.config/hypr/input.lua`** *(optional, for 3-finger swipe navigation)*:
   ```lua
   dofile(os.getenv("HOME") .. "/.config/hypr/canvas-gestures.lua")
   ```
   *(If you use 3-finger swipes, make sure `omarchy_default_gestures = false` is set above `require("default.hypr.omarchy")` in `~/.config/hypr/hyprland.lua`, or unset Omarchy's default 3-finger gestures first.)*

### 4. Reload Hyprland & start the daemons

```bash
hyprctl reload && hyprctl configerrors
hyprctl eval 'hl.exec_cmd(os.getenv("HOME") .. "/.local/bin/canvasd")'
hyprctl eval 'hl.exec_cmd(os.getenv("HOME") .. "/.local/bin/canvas-scroll-catcher")'
```

Verify the bottom-layer catcher is active:

```bash
hyprctl layers -j | jq '[.. | objects | select(.namespace? == "canvas-scroll-catcher")]'
```

---

## How It Works Under the Hood

- **Why a Wayland `bottom`-layer daemon (`canvas-scroll-catcher`)?**
  In Hyprland, binding bare `mouse_up`/`mouse_down`/`mouse_left`/`mouse_right` swallows pointer axis events even with `non_consuming = true`, breaking scrolling inside apps and websites. Placing a transparent `zwlr_layer_shell_v1` surface on `ZWLR_LAYER_SHELL_V1_LAYER_BOTTOM` (`keyboard_interactivity = NONE`, `exclusive_zone = 0`) lets the compositor route all scroll and pinch events to windows above it naturally, while sending smooth sub-pixel `wl_pointer::axis` and `zwp_pointer_gesture_pinch_v1` events to our daemon **only** when the pointer is over empty desktop.
- **Why a modified `workspace-layout-toggle`?**
  Hyprland only reports `tiledLayout` (`dwindle` or `scrolling`), never `floating`. Basing the cycle script directly on Omarchy's stock `/usr/share/omarchy/bin/omarchy-hyprland-workspace-layout-toggle` (which reads `omarchy-hyprland-workspace-layout-current`) keeps all four modes cleanly in sync.
- **How zoom works**:
  Hyprland's built-in `cursor:zoom_factor` only magnifies (`>= 1.0`). To support zooming **out** (`0.35×` – `2.50×`) without ABI-fragile compositor hooks, `canvas-bindings.lua` performs drift-free floating-point spatial scaling of window positions and sizes around your cursor while tracking each window's `1.0×` base size. *(Note: apps with a strict minimum window size won't shrink below their own minimum.)*

---

## Customization

- **Card size & gap**: Edit `CANVAS_WIDTH=1280`, `CANVAS_HEIGHT=670`, `CANVAS_GAP=40` in `~/.local/bin/workspace-layout-toggle`, `local bw, bh, gap = 1280, 670, 40` in `~/.config/hypr/canvas-bindings.lua`, and `canvas.spawn.default` in `~/.config/canvas/config.yml` (then run `canvas-ctl reload`).
- **2-finger scroll pan speed**: Prefix `canvas-scroll-catcher` in `~/.config/hypr/canvas-autostart.lua` with `CANVAS_SCROLL_SPEED=4.5` (default is `3.0`).
- **Reset a workspace's saved canvas layout**: Run `canvas-ctl canvas-reset`.

---

## Credits

- Built on top of [`zyrophix/hyprland-canvas`](https://github.com/zyrophix/hyprland-canvas) for the core Hyprland infinite-canvas daemon and navigation engine.
- Made for [Omarchy](https://omarchy.org/) and [Hyprland](https://hypr.land/) (the `workspace-layout-toggle` script is minimally adapted from Omarchy's stock `omarchy-hyprland-workspace-layout-toggle`).
- Designed and iterated with [abdxdev](https://github.com/abdxdev) and **Antigravity** (Google DeepMind's agentic coding assistant).
