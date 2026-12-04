-- Drop-in 3-finger touchpad gestures for Omarchy Infinite Canvas.
-- Include from ~/.config/hypr/input.lua with:
--   dofile(os.getenv("HOME") .. "/.config/hypr/canvas-gestures.lua")
-- Note: if Omarchy's default 3-finger gestures are enabled, unset them first
-- or set `omarchy_default_gestures = false` in ~/.config/hypr/hyprland.lua.

local function swipe_nav(dir, canvas_cmd)
  return function()
    if _G.canvas_nav_or_focus then
      _G.canvas_nav_or_focus(dir, canvas_cmd)()
    else
      hl.dispatch(hl.dsp.focus({ direction = dir }))
    end
  end
end

hl.gesture({ fingers = 3, direction = "left",  action = swipe_nav("r", "nav-right") })
hl.gesture({ fingers = 3, direction = "right", action = swipe_nav("l", "nav-left") })
hl.gesture({ fingers = 3, direction = "up",    action = swipe_nav("d", "nav-down") })
hl.gesture({ fingers = 3, direction = "down",  action = swipe_nav("u", "nav-up") })
