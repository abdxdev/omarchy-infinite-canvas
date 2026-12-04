-- Drop-in keybindings and canvas helpers for Omarchy Infinite Canvas.
-- Include from ~/.config/hypr/bindings.lua with:
--   dofile(os.getenv("HOME") .. "/.config/hypr/canvas-bindings.lua")

local home = os.getenv("HOME")
local canvas_bin = home .. "/.local/bin/canvas-ctl"
local layout_toggle_bin = home .. "/.local/bin/workspace-layout-toggle"
do
  local f = io.open(layout_toggle_bin, "r")
  if f then
    f:close()
  else
    layout_toggle_bin = home .. "/bin/workspace-layout-toggle"
  end
end

local function canvas(cmd)
  return hl.dsp.exec_cmd(canvas_bin .. " " .. cmd)
end

-- Direct hyprland-canvas controls (non-conflicting with Omarchy defaults).
o.bind("SUPER + CTRL + ALT + SPACE", "Canvas: toggle workspace", canvas("canvas-toggle"))
o.bind("SUPER + CTRL + ALT + V",     "Canvas: toggle window",    canvas("canvas-toggle-single"))
o.bind("SUPER + CTRL + ALT + G",     "Canvas: invert pan",       canvas("toggle"))

o.bind("SUPER + CTRL + ALT + LEFT",  "Canvas: navigate left",  canvas("nav-left"))
o.bind("SUPER + CTRL + ALT + RIGHT", "Canvas: navigate right", canvas("nav-right"))
o.bind("SUPER + CTRL + ALT + UP",    "Canvas: navigate up",    canvas("nav-up"))
o.bind("SUPER + CTRL + ALT + DOWN",  "Canvas: navigate down",  canvas("nav-down"))

o.bind("SUPER + SHIFT + CTRL + ALT + LEFT",  "Canvas: pan left",  canvas("pan-left"))
o.bind("SUPER + SHIFT + CTRL + ALT + RIGHT", "Canvas: pan right", canvas("pan-right"))
o.bind("SUPER + SHIFT + CTRL + ALT + UP",    "Canvas: pan up",    canvas("pan-up"))
o.bind("SUPER + SHIFT + CTRL + ALT + DOWN",  "Canvas: pan down",  canvas("pan-down"))

local canvas_state_file = (os.getenv("XDG_RUNTIME_DIR") or "/run/user/1000") .. "/canvas/toggle-state.json"
local function is_canvas_workspace(ws_id)
  if not ws_id then return false end
  if _G._canvas_spawn_live and _G._canvas_spawn_live["canvas-spawn-ws" .. tostring(ws_id) .. "-default"] then
    return true
  end
  local f = io.open(canvas_state_file, "r")
  if not f then return false end
  local data = f:read("*a")
  f:close()
  return data:match('"' .. tostring(ws_id) .. '"%s*:%s*{%s*"active"%s*:%s*true') ~= nil
end

local canvas_scroll_step = 70
_G._canvas_zoom = _G._canvas_zoom or {}

local function pan_canvas(ws_id, dx, dy)
  local zstate = _G._canvas_zoom[ws_id]
  for _, w in ipairs(hl.get_workspace_windows(ws_id)) do
    if w.floating and not w.pinned and (w.fullscreen or 0) == 0 then
      hl.dispatch(hl.dsp.window.move({ x = dx, y = dy, relative = true, window = w }))
      if zstate and zstate.exact then
        local e = zstate.exact[tostring(w.address)]
        if e then
          e.x = e.x + dx
          e.y = e.y + dy
          e.last_x = e.last_x + dx
          e.last_y = e.last_y + dy
        end
      end
    end
  end
end

local function canvas_zoom_apply(ws_id, target_scale, px, py)
  local zstate = _G._canvas_zoom[ws_id]
  if not zstate then
    zstate = { scale = 1.0, exact = {} }
    _G._canvas_zoom[ws_id] = zstate
  end

  local old_z = zstate.scale or 1.0
  local new_z = math.max(0.35, math.min(2.50, target_scale))
  if math.abs(new_z - old_z) < 0.001 then return end

  if not px or not py then
    local c = hl.get_cursor_pos()
    if c then
      px, py = c.x, c.y
    else
      local m = hl.get_active_monitor()
      px = m and ((m.x or 0) + (m.width or 1920) / (2 * (m.scale or 1))) or 960
      py = m and ((m.y or 0) + (m.height or 1080) / (2 * (m.scale or 1))) or 540
    end
  end

  local ratio = new_z / old_z
  for _, w in ipairs(hl.get_workspace_windows(ws_id)) do
    if w.floating and not w.pinned and (w.fullscreen or 0) == 0 and w.at and w.size then
      local addr = tostring(w.address)
      local e = zstate.exact[addr]
      if not e then
        e = {
          x = w.at.x,
          y = w.at.y,
          bw = w.size.x / old_z,
          bh = w.size.y / old_z,
          last_x = w.at.x,
          last_y = w.at.y,
          last_w = w.size.x,
          last_h = w.size.y,
        }
        zstate.exact[addr] = e
      else
        local ddx = w.at.x - e.last_x
        local ddy = w.at.y - e.last_y
        if math.abs(ddx) > 4 or math.abs(ddy) > 4 then
          e.x = e.x + ddx
          e.y = e.y + ddy
        end
        if e.last_w and e.last_h and (math.abs(w.size.x - e.last_w) > 4 or math.abs(w.size.y - e.last_h) > 4) then
          e.bw = w.size.x / old_z
          e.bh = w.size.y / old_z
        end
      end

      e.x = px + (e.x - px) * ratio
      e.y = py + (e.y - py) * ratio
      local nx = math.floor(e.x + 0.5)
      local ny = math.floor(e.y + 0.5)
      local nw = math.max(240, math.floor(e.bw * new_z + 0.5))
      local nh = math.max(180, math.floor(e.bh * new_z + 0.5))
      e.last_x = nx
      e.last_y = ny
      e.last_w = nw
      e.last_h = nh

      hl.dispatch(hl.dsp.window.resize({ x = nw, y = nh, relative = false, window = w }))
      hl.dispatch(hl.dsp.window.move({ x = nx, y = ny, relative = false, window = w }))
    end
  end

  zstate.scale = new_z
  if math.abs(new_z - 1.0) < 0.005 then
    _G._canvas_zoom[ws_id] = nil
  end
end

_G.canvas_zoom_by = function(factor)
  local ws = hl.get_active_workspace()
  if not ws or not is_canvas_workspace(ws.id) then return end
  if _G._canvas_zoom[ws.id] then _G._canvas_zoom[ws.id].fit_active = nil end
  local cur = (_G._canvas_zoom[ws.id] and _G._canvas_zoom[ws.id].scale) or 1.0
  canvas_zoom_apply(ws.id, cur * factor)
end

_G.canvas_zoom_reset = function(ws_id)
  local id = ws_id
  if not id then
    local ws = hl.get_active_workspace()
    id = ws and ws.id
  end
  if id and _G._canvas_zoom[id] then
    canvas_zoom_apply(id, 1.0)
  end
end

local function super_scroll_or_workspace(dx, dy, ws_target)
  return function()
    local ws = hl.get_active_workspace()
    if ws and is_canvas_workspace(ws.id) then
      pan_canvas(ws.id, dx, dy)
    elseif ws_target then
      if o.workspaces and o.workspaces.focus then
        o.workspaces.focus(ws_target)()
      else
        hl.dispatch(hl.dsp.focus({ workspace = ws_target }))
      end
    end
  end
end

-- SUPER + two-finger scroll pans the canvas anywhere (even over windows); switches workspaces elsewhere.
-- Applied on start/reload so it wins over late monitor/workspace config loaders.
local function bind_super_canvas_scroll()
  o.rebind("SUPER + mouse_down",  "Scroll workspace / Canvas pan up",   super_scroll_or_workspace(0, -canvas_scroll_step, "m+1"))
  o.rebind("SUPER + mouse_up",    "Scroll workspace / Canvas pan down", super_scroll_or_workspace(0,  canvas_scroll_step, "m-1"))
  -- Optional (if using hyprmoncfg global workspace scrolling, use "e+1" / "e-1" above instead).
  o.rebind("SUPER + mouse_right", "Canvas pan left",                    super_scroll_or_workspace(-canvas_scroll_step, 0, nil))
  o.rebind("SUPER + mouse_left",  "Canvas pan right",                   super_scroll_or_workspace( canvas_scroll_step, 0, nil))
end
bind_super_canvas_scroll()
hl.on("hyprland.start", bind_super_canvas_scroll)
hl.on("config.reloaded", bind_super_canvas_scroll)

-- Canvas zoom: SUPER + CTRL + scroll (anywhere) and SUPER + CTRL + 0 to reset.
o.bind("SUPER + CTRL + mouse_up",   "Canvas: zoom in",    function() _G.canvas_zoom_by(1.12) end)
o.bind("SUPER + CTRL + mouse_down", "Canvas: zoom out",   function() _G.canvas_zoom_by(1 / 1.12) end)
o.bind("SUPER + CTRL + code:19",    "Canvas: reset zoom", function()
  local ws = hl.get_active_workspace()
  if ws and is_canvas_workspace(ws.id) then
    _G.canvas_zoom_reset(ws.id)
  -- else
  --   -- Optional: also reset Hyprland's cursor zoom on non-canvas workspaces.
  --   hl.config({ cursor = { zoom_factor = 1 } })
  end
end)

-- Arrange canvas windows into a clean 2D grid (1280x620 cards, 40px gap).
local function canvas_arrange(fit_all)
  local ws = hl.get_active_workspace()
  if not ws or not is_canvas_workspace(ws.id) then return end

  local wins = {}
  for _, w in ipairs(hl.get_workspace_windows(ws.id)) do
    if w.floating and not w.pinned and (w.fullscreen or 0) == 0 and w.at and w.size then
      wins[#wins + 1] = w
    end
  end
  local n = #wins
  if n == 0 then return end

  table.sort(wins, function(a, b)
    local ra, rb = math.floor(a.at.y / 360), math.floor(b.at.y / 360)
    if ra ~= rb then return ra < rb end
    if a.at.x ~= b.at.x then return a.at.x < b.at.x end
    return tostring(a.address) < tostring(b.address)
  end)

  local m = hl.get_active_monitor()
  local scale = (m and m.scale) or 1
  local mw = m and math.floor((m.width or 1920) / scale) or 1920
  local mh = m and math.floor((m.height or 1080) / scale) or 1080
  if m and ((m.transform or 0) % 2 == 1) then mw, mh = mh, mw end
  local res = (m and m.reserved) or {}
  local wx = ((m and m.x) or 0) + (res.left or 0)
  local wy = ((m and m.y) or 0) + (res.top or 0)
  local ww = mw - (res.left or 0) - (res.right or 0)
  local wh = mh - (res.top or 0) - (res.bottom or 0)

  local titlebar_h = 0
  if hl.get_config("plugin.hyprbars.enabled") then
    titlebar_h = tonumber(hl.get_config("plugin.hyprbars.bar_height")) or 30
  end

  local bw, bh, gap = 1280, 620, 40
  local cols = (n <= 3) and n or math.ceil(math.sqrt(n))
  local rows = math.ceil(n / cols)

  if fit_all then
    local total_w = cols * bw + (cols - 1) * gap
    local total_h = rows * bh + (rows - 1) * gap
    local avail_h = math.max(180, wh - 40 - rows * titlebar_h)
    local z = math.max(0.35, math.min(1.0, (ww - 40) / total_w, avail_h / total_h))
    local sw = math.max(240, math.floor(bw * z + 0.5))
    local sh = math.max(180, math.floor(bh * z + 0.5))
    local sgap = math.max(12, math.floor(gap * z + 0.5))
    local grid_w = cols * sw + (cols - 1) * sgap
    local grid_h = rows * (sh + titlebar_h) + (rows - 1) * sgap
    local x0 = wx + math.floor((ww - grid_w) / 2)
    local y0 = wy + titlebar_h + math.floor((wh - grid_h) / 2)

    local exact = {}
    for i, w in ipairs(wins) do
      local col = (i - 1) % cols
      local row = math.floor((i - 1) / cols)
      local nx = x0 + col * (sw + sgap)
      local ny = y0 + row * (sh + titlebar_h + sgap)
      hl.dispatch(hl.dsp.window.resize({ x = sw, y = sh, relative = false, window = w }))
      hl.dispatch(hl.dsp.window.move({ x = nx, y = ny, relative = false, window = w }))
      exact[tostring(w.address)] = { x = nx, y = ny, bw = bw, bh = bh, last_x = nx, last_y = ny, last_w = sw, last_h = sh }
    end
    _G._canvas_zoom[ws.id] = (z < 0.995) and { scale = z, exact = exact } or nil
  else
    local active = hl.get_active_window()
    local active_addr = active and tostring(active.address) or nil
    local fc, fr = 0, 0
    for i, w in ipairs(wins) do
      if active_addr and tostring(w.address) == active_addr then
        fc = (i - 1) % cols
        fr = math.floor((i - 1) / cols)
        break
      end
    end
    local x0 = wx + math.floor((ww - bw) / 2) - fc * (bw + gap)
    local y0 = wy + titlebar_h + math.floor((wh - (bh + titlebar_h)) / 2) - fr * (bh + titlebar_h + gap)

    for i, w in ipairs(wins) do
      local col = (i - 1) % cols
      local row = math.floor((i - 1) / cols)
      local nx = x0 + col * (bw + gap)
      local ny = y0 + row * (bh + titlebar_h + gap)
      hl.dispatch(hl.dsp.window.resize({ x = bw, y = bh, relative = false, window = w }))
      hl.dispatch(hl.dsp.window.move({ x = nx, y = ny, relative = false, window = w }))
    end
    _G._canvas_zoom[ws.id] = nil
  end
end

_G.canvas_arrange = canvas_arrange
o.bind("SUPER + ALT + A",        "Canvas: arrange grid",         function() canvas_arrange(false) end)
o.bind("SUPER + CTRL + ALT + A", "Canvas: arrange & fit screen", function() canvas_arrange(true) end)

-- Optional helper to customize SUPER + F per non-canvas Omarchy layout mode
-- (dwindle / floating / scrolling). Uncomment along with the branch in
-- canvas_zoom_fit_active() below if you want colresize/maximize instead of
-- Omarchy's stock fullscreen on non-canvas workspaces.
--
-- local omarchy_layouts_dir = (os.getenv("XDG_STATE_HOME") or (home .. "/.local/state")) .. "/omarchy/workspace-layouts"
-- local function omarchy_workspace_mode(ws)
--   if ws and ws.id and ws.id >= 1 then
--     local f = io.open(omarchy_layouts_dir .. "/" .. tostring(ws.id) .. ".lua", "r")
--     if f then
--       local s = f:read("*a"); f:close()
--       local m = s:match('mode%s*=%s*"([a-z]+)"')
--       if m then return m end
--     end
--     local df = io.open(omarchy_layouts_dir .. "/default.lua", "r")
--     if df then
--       local s = df:read("*a"); df:close()
--       local m = s:match('default%s*=%s*"([a-z]+)"')
--       if m then return m end
--     end
--   end
--   return (ws and ws.tiled_layout) or "dwindle"
-- end

-- SUPER + F: zoom-to-fit active window toggle on canvas; Omarchy default fullscreen elsewhere.
local function canvas_zoom_fit_active()
  local ws = hl.get_active_workspace()
  if not ws or not is_canvas_workspace(ws.id) then
    -- Omarchy default SUPER + F behavior:
    hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen" }))
    -- Optional custom other-mode overrides (uncomment omarchy_workspace_mode above):
    -- if omarchy_workspace_mode(ws) == "scrolling" then
    --   hl.dispatch(hl.dsp.layout("colresize +conf"))
    -- else
    --   hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized" }))
    -- end
    return
  end

  local win = hl.get_active_window()
  if not win or not win.floating or win.pinned or (win.fullscreen or 0) ~= 0 or not win.at or not win.size then
    return
  end

  local m = hl.get_active_monitor()
  local scale = (m and m.scale) or 1
  local mw = m and math.floor((m.width or 1920) / scale) or 1920
  local mh = m and math.floor((m.height or 1080) / scale) or 1080
  if m and ((m.transform or 0) % 2 == 1) then mw, mh = mh, mw end
  local res = (m and m.reserved) or {}
  local wx = ((m and m.x) or 0) + (res.left or 0)
  local wy = ((m and m.y) or 0) + (res.top or 0)
  local ww = mw - (res.left or 0) - (res.right or 0)
  local wh = mh - (res.top or 0) - (res.bottom or 0)

  local titlebar_h = 0
  if hl.get_config("plugin.hyprbars.enabled") then
    titlebar_h = tonumber(hl.get_config("plugin.hyprbars.bar_height")) or 30
  end

  local addr = tostring(win.address)
  local zstate = _G._canvas_zoom[ws.id]
  local wcx = win.at.x + win.size.x / 2
  local wcy = win.at.y + win.size.y / 2

  if zstate and zstate.fit_active == addr then
    local old_z = zstate.scale or 1.0
    local e = zstate.exact and zstate.exact[addr]
    local resized = e and e.last_w and e.last_h
      and (math.abs(win.size.x - e.last_w) > 4 or math.abs(win.size.y - e.last_h) > 4)
    local bw = (not resized and e and e.bw) or (win.size.x / old_z)
    local bh = (not resized and e and e.bh) or (win.size.y / old_z)
    canvas_zoom_apply(ws.id, 1.0, wcx, wcy)
    local nw = math.max(240, math.floor(bw + 0.5))
    local nh = math.max(180, math.floor(bh + 0.5))
    local tx = wx + math.floor((ww - nw) / 2)
    local ty = wy + titlebar_h + math.floor((wh - titlebar_h - nh) / 2)
    local nx = math.floor(wcx - nw / 2 + 0.5)
    local ny = math.floor(wcy - nh / 2 + 0.5)
    pan_canvas(ws.id, tx - nx, ty - ny)
    return
  end

  local cur_z = (zstate and zstate.scale) or 1.0
  local e = zstate and zstate.exact and zstate.exact[addr]
  local bw = (e and e.bw) or (win.size.x / cur_z)
  local bh = (e and e.bh) or (win.size.y / cur_z)
  if bw <= 0 or bh <= 0 then return end

  local target_z = math.max(0.35, math.min(2.50, (ww - 16) / bw, (wh - titlebar_h - 16) / bh))
  canvas_zoom_apply(ws.id, target_z, wcx, wcy)

  zstate = _G._canvas_zoom[ws.id]
  local cur_e = zstate and zstate.exact and zstate.exact[addr]
  local nw = math.max(240, math.floor(bw * target_z + 0.5))
  local nh = math.max(180, math.floor(bh * target_z + 0.5))
  local cur_x = (cur_e and cur_e.last_x) or math.floor(wcx - nw / 2 + 0.5)
  local cur_y = (cur_e and cur_e.last_y) or math.floor(wcy - nh / 2 + 0.5)
  local tx = wx + math.floor((ww - nw) / 2)
  local ty = wy + titlebar_h + math.floor((wh - titlebar_h - nh) / 2)
  pan_canvas(ws.id, tx - cur_x, ty - cur_y)

  if zstate then
    zstate.fit_active = addr
  end
end

_G.canvas_zoom_fit_active = canvas_zoom_fit_active
o.rebind("SUPER + F", "Full screen / Canvas: zoom to fit window", canvas_zoom_fit_active)

-- Fallback mouse drag pan & center-under-cursor.
hl.bind("SUPER + CTRL + ALT + mouse:272", canvas("pan-start"), { mouse = true })
hl.bind("SUPER + CTRL + ALT + mouse:272", canvas("pan-stop"), { release = true, transparent = true })
hl.bind("SUPER + CTRL + ALT + mouse:274", canvas("center-cursor"), { mouse = true })

-- Cycle: dwindle -> floating -> scrolling -> canvas -> dwindle
o.rebind("SUPER + L",       "Cycle: dwindle / floating / scrolling / canvas",      layout_toggle_bin)
o.rebind("SUPER + ALT + L", "Cycle back: canvas / scrolling / floating / dwindle", layout_toggle_bin .. " back")

-- Super + Arrow (and 3-finger swipes in canvas-gestures.lua): navigate & pan canvas on canvas workspaces.
local function nav_or_focus(dir, canvas_cmd)
  return function()
    local ws = hl.get_active_workspace()
    if ws and is_canvas_workspace(ws.id) then
      hl.exec_cmd(canvas_bin .. " " .. canvas_cmd)
    else
      hl.dispatch(hl.dsp.focus({ direction = dir }))
    end
  end
end
_G.canvas_nav_or_focus = nav_or_focus

o.rebind("SUPER + LEFT",  "Focus left / Canvas nav left",   nav_or_focus("l", "nav-left"))
o.rebind("SUPER + RIGHT", "Focus right / Canvas nav right", nav_or_focus("r", "nav-right"))
o.rebind("SUPER + UP",    "Focus up / Canvas nav up",       nav_or_focus("u", "nav-up"))
o.rebind("SUPER + DOWN",  "Focus down / Canvas nav down",   nav_or_focus("d", "nav-down"))
