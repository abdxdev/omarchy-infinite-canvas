-- Drop-in autostart entries for Omarchy Infinite Canvas.
-- Include from ~/.config/hypr/autostart.lua with:
--   dofile(os.getenv("HOME") .. "/.config/hypr/canvas-autostart.lua")

-- Infinite-canvas panning daemon (zyrophix/hyprland-canvas).
o.exec_on_start(os.getenv("HOME") .. "/.local/bin/canvasd")

-- Transparent bottom-layer Wayland surface for bare two-finger scroll panning
-- and two-finger pinch-to-zoom on empty desktop.
-- Tune speed with: "CANVAS_SCROLL_SPEED=4.0 " .. os.getenv("HOME") .. "/.local/bin/canvas-scroll-catcher"
o.exec_on_start(os.getenv("HOME") .. "/.local/bin/canvas-scroll-catcher")
