--[[ SylvanasHealingSuite — drawing/primitives.lua
     Thin, pcall-isolated wrappers over documented Sylvanas core.graphics
     primitives passed in explicitly via `g` (obtained from adapter:get_graphics()).
     Zero unguarded global access; zero cast calls; strict density-budget support.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Geom = require("drawing/geometry")

local M = {}

local TWO_PI = math.pi * 2

local ok_color, color_lib = pcall(require, "common/color")
local HAVE_COLOR_LIB = ok_color and (type(color_lib) == "table" or type(color_lib) == "userdata")

local function is_indexable(v)
  local tv = type(v)
  return tv == "table" or tv == "userdata" or tv == "cdata"
end

local function raw_get(tbl, key)
  return tbl[key]
end

local function clamp_num(n, lo, hi, fallback)
  if not Geom.is_finite(n) then
    return fallback
  end
  if n < lo then return lo end
  if n > hi then return hi end
  return n
end

local function clamp_byte(n, fallback)
  return math.floor(clamp_num(n, 0, 255, fallback) + 0.5)
end

local function has_valid_2d(p)
  if not is_indexable(p) then
    return false, 0, 0
  end
  if type(p) == "table" and getmetatable(p) == nil then
    local x = p.x
    if x == nil then x = p[1] end
    local y = p.y
    if y == nil then y = p[2] end
    if Geom.is_finite(x) and Geom.is_finite(y) then
      return true, x, y
    end
    return false, 0, 0
  end
  local ok_x, x = pcall(raw_get, p, "x")
  if not ok_x or x == nil then ok_x, x = pcall(raw_get, p, 1) end
  local ok_y, y = pcall(raw_get, p, "y")
  if not ok_y or y == nil then ok_y, y = pcall(raw_get, p, 2) end
  if ok_x and ok_y and Geom.is_finite(x) and Geom.is_finite(y) then
    return true, x, y
  end
  return false, 0, 0
end

local function has_valid_3d(p)
  if not is_indexable(p) then
    return false, 0, 0, 0
  end
  if type(p) == "table" and getmetatable(p) == nil then
    local x = p.x
    if x == nil then x = p[1] end
    local y = p.y
    if y == nil then y = p[2] end
    if not (Geom.is_finite(x) and Geom.is_finite(y)) then
      return false, 0, 0, 0
    end
    local z = p.z
    if z == nil then z = p[3] end
    local fz = 0
    if z ~= nil then
      if not Geom.is_finite(z) then
        return false, 0, 0, 0
      end
      fz = z
    end
    return true, x, y, fz
  end
  local ok_x, x = pcall(raw_get, p, "x")
  if not ok_x or x == nil then ok_x, x = pcall(raw_get, p, 1) end
  local ok_y, y = pcall(raw_get, p, "y")
  if not ok_y or y == nil then ok_y, y = pcall(raw_get, p, 2) end
  local ok_z, z = pcall(raw_get, p, "z")
  if not ok_z or z == nil then ok_z, z = pcall(raw_get, p, 3) end
  if not (ok_x and ok_y and Geom.is_finite(x) and Geom.is_finite(y)) then
    return false, 0, 0, 0
  end
  local fz = 0
  if ok_z and z ~= nil then
    if not Geom.is_finite(z) then
      return false, 0, 0, 0
    end
    fz = z
  end
  return true, x, y, fz
end

--- Allocate a fresh stats counter table for tracking draw outcomes.
function M.new_stats()
  return {
    drawn = 0,
    failed = 0,
    last_error = nil,
  }
end

local function record_ok(stats, budget)
  if type(stats) == "table" then
    stats.drawn = (stats.drawn or 0) + 1
  end
  if type(budget) == "table" then
    budget.used = (budget.used or 0) + 1
  end
end

local function record_fail(stats, opts, fn_name, err)
  local msg = tostring(fn_name) .. ": " .. tostring(err)
  if type(stats) == "table" then
    stats.failed = (stats.failed or 0) + 1
    stats.last_error = msg
  end
  if type(opts) == "table" and type(opts.on_error) == "function" then
    pcall(opts.on_error, fn_name, tostring(err))
  end
end

local function get_fn(g, fn_name)
  if not is_indexable(g) then
    return nil
  end
  if type(g) == "table" and getmetatable(g) == nil then
    local fn = g[fn_name]
    if type(fn) == "function" then
      return fn
    end
    return nil
  end
  local ok, fn = pcall(raw_get, g, fn_name)
  if ok and type(fn) == "function" then
    return fn
  end
  return nil
end

local function check_budget(budget)
  if type(budget) ~= "table" or budget.remaining == nil then
    return true
  end
  if budget.remaining <= 0 then
    budget.dropped = (budget.dropped or 0) + 1
    budget.truncated = true
    return false
  end
  budget.remaining = budget.remaining - 1
  return true
end

local function invoke(g, fn_name, opts, ...)
  local stats = opts and opts.stats or nil
  local budget = opts and opts.budget or nil
  local fn = get_fn(g, fn_name)
  if not fn then
    return false, false -- (succeeded, existed)
  end
  if not check_budget(budget) then
    return false, true
  end
  local ok, err = pcall(fn, ...)
  if ok then
    record_ok(stats, budget)
    return true, true
  end
  record_fail(stats, opts, fn_name, err)
  return false, true
end

local function safe_w2s(g, pos, opts)
  local fn = get_fn(g, "w2s")
  if not fn then
    return nil
  end
  local ok, pt = pcall(fn, pos)
  if not ok then
    record_fail(opts and opts.stats or nil, opts, "w2s", pt)
    return nil
  end
  local ok_pt, x, y = has_valid_2d(pt)
  if not ok_pt then
    return nil
  end
  return Geom.V2(x, y)
end

local function construct_color(r, g, b, a)
  if type(color_lib.new) == "function" then return color_lib.new(r, g, b, a) end
  if type(color_lib.rgba) == "function" then return color_lib.rgba(r, g, b, a) end
  return color_lib(r, g, b, a)
end

--- Convert RGBA table into Sylvanas color object (when available) or clean RGBA table.
--- Non-mutating; accepts `{ r, g, b, a }` or `{ r, g, b, a }` positional arrays.
function M.to_color(c, alpha_mult)
  local r, g, b, a = 255, 255, 255, 255
  if type(c) == "table" and getmetatable(c) == nil then
    local rv = c.r; if rv == nil then rv = c[1] end
    local gv = c.g; if gv == nil then gv = c[2] end
    local bv = c.b; if bv == nil then bv = c[3] end
    local av = c.a; if av == nil then av = c[4] end
    r = clamp_byte(rv, 255)
    g = clamp_byte(gv, 255)
    b = clamp_byte(bv, 255)
    a = clamp_byte(av, 255)
  elseif is_indexable(c) then
    local ok_r, rv = pcall(raw_get, c, "r"); if not ok_r or rv == nil then ok_r, rv = pcall(raw_get, c, 1) end
    local ok_g, gv = pcall(raw_get, c, "g"); if not ok_g or gv == nil then ok_g, gv = pcall(raw_get, c, 2) end
    local ok_b, bv = pcall(raw_get, c, "b"); if not ok_b or bv == nil then ok_b, bv = pcall(raw_get, c, 3) end
    local ok_a, av = pcall(raw_get, c, "a"); if not ok_a or av == nil then ok_a, av = pcall(raw_get, c, 4) end
    if ok_r then r = clamp_byte(rv, 255) end
    if ok_g then g = clamp_byte(gv, 255) end
    if ok_b then b = clamp_byte(bv, 255) end
    if ok_a then a = clamp_byte(av, 255) end
  end
  if alpha_mult ~= nil then
    a = clamp_byte(a * clamp_num(alpha_mult, 0, 1, 1.0), a)
  end
  if HAVE_COLOR_LIB then
    local ok, made = pcall(construct_color, r, g, b, a)
    if ok and made ~= nil then
      return made
    end
  end
  return { r = r, g = g, b = b, a = a }
end

local function is_convex_xy(pts)
  -- `pts` is a closed loop { p1, p2, ..., pN, p1 } with >= 4 entries.
  local n = #pts - 1
  if n < 3 then
    return false
  end
  local sign = 0
  for i = 1, n do
    local p0 = pts[i]
    local p1 = pts[(i % n) + 1]
    local p2 = pts[((i + 1) % n) + 1]
    local x0, y0 = Geom.xyz(p0)
    local x1, y1 = Geom.xyz(p1)
    local x2, y2 = Geom.xyz(p2)
    local cross = (x1 - x0) * (y2 - y1) - (y1 - y0) * (x2 - x1)
    if not Geom.is_finite(cross) then
      return false
    end
    if math.abs(cross) > 1e-7 then
      local cur = cross > 0 and 1 or -1
      if sign == 0 then
        sign = cur
      elseif sign ~= cur then
        return false
      end
    end
  end
  return sign ~= 0
end

local function line_segment_list(g, pts, col, opts, closed)
  if #pts < 2 then
    return false
  end
  local any = false
  local count = #pts - 1
  for i = 1, count do
    local ok = M.line(g, pts[i], pts[i + 1], col, opts)
    if ok then
      any = true
    end
  end
  if closed and #pts >= 3 then
    local ok = M.line(g, pts[#pts], pts[1], col, opts)
    if ok then
      any = true
    end
  end
  return any
end

local function resolve_thickness(opts, default_t)
  local base = clamp_num(opts and opts.thickness, 0.5, 24, default_t)
  local scale = clamp_num(opts and opts.thickness_scale, 0.25, 4.0, 1.0)
  return clamp_num(base * scale, 0.5, 24, default_t)
end

-- =========================================================================
-- 2D Primitive Helpers
-- =========================================================================

function M.text_2d(g, str, pos2d, col, opts)
  opts = opts or {}
  local ok_p, x, y = has_valid_2d(pos2d)
  if not ok_p then return false end
  local size = clamp_num(opts.size, 6, 96, 14)
  local c = M.to_color(col, opts.alpha_mult)
  local ok = invoke(g, "text_2d", opts, tostring(str or ""), Geom.V2(x, y), size, c)
  return ok
end

function M.line_2d(g, a2d, b2d, col, opts)
  opts = opts or {}
  local ok_a, ax, ay = has_valid_2d(a2d)
  local ok_b, bx, by = has_valid_2d(b2d)
  if not (ok_a and ok_b) then return false end
  local thickness = resolve_thickness(opts, 2.0)
  local c = M.to_color(col, opts.alpha_mult)
  local ok = invoke(g, "line_2d", opts, Geom.V2(ax, ay), Geom.V2(bx, by), c, thickness)
  return ok
end

function M.rect_2d(g, pos2d, w, h, col, opts)
  opts = opts or {}
  local ok_p, x, y = has_valid_2d(pos2d)
  if not ok_p or not (Geom.is_finite(w) and Geom.is_finite(h)) or w <= 0 or h <= 0 then
    return false
  end
  local thickness = resolve_thickness(opts, 1.0)
  local rounding = clamp_num(opts.rounding, 0, 64, 0)
  local c = M.to_color(col, opts.alpha_mult)
  local ok = invoke(g, "rect_2d", opts, Geom.V2(x, y), w, h, c, thickness, rounding)
  return ok
end

function M.rect_2d_filled(g, pos2d, w, h, col, opts)
  opts = opts or {}
  local ok_p, x, y = has_valid_2d(pos2d)
  if not ok_p or not (Geom.is_finite(w) and Geom.is_finite(h)) or w <= 0 or h <= 0 then
    return false
  end
  local rounding = clamp_num(opts.rounding, 0, 64, 0)
  local c = M.to_color(col, opts.alpha_mult)
  local ok = invoke(g, "rect_2d_filled", opts, Geom.V2(x, y), w, h, c, rounding)
  return ok
end

function M.circle_2d(g, pos2d, radius, col, opts)
  opts = opts or {}
  local ok_p, x, y = has_valid_2d(pos2d)
  if not ok_p or not Geom.is_finite(radius) or radius <= 0 then
    return false
  end
  local thickness = resolve_thickness(opts, 1.5)
  local c = M.to_color(col, opts.alpha_mult)
  local ok = invoke(g, "circle_2d", opts, Geom.V2(x, y), radius, c, thickness)
  return ok
end

function M.circle_2d_filled(g, pos2d, radius, col, opts)
  opts = opts or {}
  local ok_p, x, y = has_valid_2d(pos2d)
  if not ok_p or not Geom.is_finite(radius) or radius <= 0 then
    return false
  end
  local c = M.to_color(col, opts.alpha_mult)
  local ok = invoke(g, "circle_2d_filled", opts, Geom.V2(x, y), radius, c)
  return ok
end

function M.triangle_2d_filled(g, p1, p2, p3, col, opts)
  opts = opts or {}
  local ok1, x1, y1 = has_valid_2d(p1)
  local ok2, x2, y2 = has_valid_2d(p2)
  local ok3, x3, y3 = has_valid_2d(p3)
  if not (ok1 and ok2 and ok3) then
    return false
  end
  local c = M.to_color(col, opts.alpha_mult)
  local ok = invoke(g, "triangle_2d_filled", opts, Geom.V2(x1, y1), Geom.V2(x2, y2), Geom.V2(x3, y3), c)
  return ok
end

-- =========================================================================
-- 3D & Composite Primitives (All 11 Required)
-- =========================================================================

--- 3D ground line with w2s + line_2d fallback when line_3d is absent.
function M.line(g, a, b, col, opts)
  opts = opts or {}
  local ok_a, ax, ay, az = has_valid_3d(a)
  local ok_b, bx, by, bz = has_valid_3d(b)
  if not (ok_a and ok_b) then
    return false
  end
  local va = Geom.V3(ax, ay, az)
  local vb = Geom.V3(bx, by, bz)
  local thickness = resolve_thickness(opts, 2.0)
  local c = M.to_color(col, opts.alpha_mult)
  local ok, existed = invoke(g, "line_3d", opts, va, vb, c, thickness)
  if ok or existed then
    return ok
  end
  local p1 = safe_w2s(g, va, opts)
  local p2 = safe_w2s(g, vb, opts)
  if p1 and p2 then
    return M.line_2d(g, p1, p2, col, opts)
  end
  return false
end

--- 3D rectangle helper wrapping documented core.graphics.rect_3d.
function M.rect_3d(g, pos, w, h, col, opts)
  opts = opts or {}
  local ok_p, x, y, z = has_valid_3d(pos)
  if not ok_p or not (Geom.is_finite(w) and Geom.is_finite(h)) or w <= 0 or h <= 0 then
    return false
  end
  local thickness = resolve_thickness(opts, 2.0)
  local c = M.to_color(col, opts.alpha_mult)
  local ok = invoke(g, "rect_3d", opts, Geom.V3(x, y, z), w, h, c, thickness)
  return ok
end

--- 3D circle (optional fill) -> line_3d strip -> w2s + 2D line strip fallback.
function M.circle(g, center, radius, col, opts)
  opts = opts or {}
  local ok_c, cx, cy, cz = has_valid_3d(center)
  if not ok_c or not Geom.is_finite(radius) or radius <= 0 then
    return false
  end
  local vc = Geom.V3(cx, cy, cz)
  local thickness = resolve_thickness(opts, 2.0)
  local fade = clamp_num(opts.fade, 0, 1, 0)
  local any_ok = false

  if opts.filled then
    local fill_mult = clamp_num(opts.fill_alpha_mult, 0, 1, 0.25)
    local fc = M.to_color(col, fill_mult)
    local ok_f = invoke(g, "circle_3d_filled", opts, vc, radius, fc)
    if ok_f then
      any_ok = true
    end
  end

  local c = M.to_color(col, opts.alpha_mult)
  local ok, existed = invoke(g, "circle_3d", opts, vc, radius, c, thickness, fade)
  if ok then
    return true
  end
  if existed then
    return any_ok
  end

  -- Fallback when circle_3d is absent: line_3d strip (or w2s -> line_2d).
  local pts = Geom.circle_points(vc, radius, opts.segments or 24)
  if #pts >= 2 then
    if line_segment_list(g, pts, col, opts, false) then
      return true
    end
  end
  return any_ok
end

--- Concentric 3D ring (outer + optional inner circle).
function M.ring(g, center, inner_r, outer_r, col, opts)
  opts = opts or {}
  local ok_c, cx, cy, cz = has_valid_3d(center)
  if not ok_c or not Geom.is_finite(outer_r) or outer_r <= 0 then
    return false
  end
  local ir = Geom.is_finite(inner_r) and inner_r or 0
  if ir < 0 or ir >= outer_r then
    return false
  end
  local vc = Geom.V3(cx, cy, cz)
  local ring_opts = {
    stats = opts.stats,
    budget = opts.budget,
    on_error = opts.on_error,
    thickness = opts.thickness,
    thickness_scale = opts.thickness_scale,
    fade = opts.fade,
    segments = opts.segments,
    alpha_mult = opts.alpha_mult,
    filled = false,
  }
  local ok_outer = M.circle(g, vc, outer_r, col, ring_opts)
  local ok_inner = false
  if ir > 0 then
    ok_inner = M.circle(g, vc, ir, col, ring_opts)
  end
  return ok_outer or ok_inner
end

--- 3D arc composed from arc_points + line_3d (or circle_3d_percentage if requested).
function M.arc(g, center, yaw, arc_rad, radius, col, opts)
  opts = opts or {}
  local ok_c, cx, cy, cz = has_valid_3d(center)
  if not ok_c or not (Geom.is_finite(yaw) and Geom.is_finite(arc_rad) and Geom.is_finite(radius)) then
    return false
  end
  if arc_rad <= 0 or radius <= 0 then
    return false
  end
  local vc = Geom.V3(cx, cy, cz)
  if opts.use_percentage then
    local pct = clamp_num(arc_rad / TWO_PI, 0, 1, 1.0)
    local thickness = resolve_thickness(opts, 2.0)
    local c = M.to_color(col, opts.alpha_mult)
    local ok, existed = invoke(g, "circle_3d_percentage", opts, vc, radius, c, pct, thickness)
    if ok or existed then
      return ok
    end
  end
  local pts = Geom.arc_points(vc, yaw, arc_rad, radius, opts.segments or 16)
  return line_segment_list(g, pts, col, opts, false)
end

--- 3D cone fan: two side edges, outer arc, and optional triangle_3d_filled fan.
function M.cone(g, tip, yaw, length, width_rad, col, opts)
  opts = opts or {}
  local ok_t, tx, ty, tz = has_valid_3d(tip)
  if not ok_t or not (Geom.is_finite(yaw) and Geom.is_finite(length) and Geom.is_finite(width_rad)) then
    return false
  end
  if length <= 0 or width_rad <= 0 then
    return false
  end
  local pts = Geom.cone_points(Geom.V3(tx, ty, tz), yaw, length, width_rad, opts.segments or 12)
  if #pts < 3 then
    return false
  end
  local any_ok = false
  if opts.filled and get_fn(g, "triangle_3d_filled") then
    local fill_mult = clamp_num(opts.fill_alpha_mult, 0, 1, 0.25)
    local fc = M.to_color(col, fill_mult)
    for i = 2, #pts - 1 do
      local ok_f = invoke(g, "triangle_3d_filled", opts, pts[1], pts[i], pts[i + 1], fc)
      if ok_f then any_ok = true end
    end
  end
  if M.line(g, pts[1], pts[2], col, opts) then any_ok = true end
  if M.line(g, pts[1], pts[#pts], col, opts) then any_ok = true end
  for i = 2, #pts - 1 do
    if M.line(g, pts[i], pts[i + 1], col, opts) then any_ok = true end
  end
  return any_ok
end

--- 3D closed polygon with optional fan fill for convex XY polygons.
function M.polygon(g, verts, col, opts)
  opts = opts or {}
  local pts = Geom.polygon_points(verts)
  if #pts < 4 then
    return false
  end
  local any_ok = false
  if opts.filled and get_fn(g, "triangle_3d_filled") and is_convex_xy(pts) then
    local fill_mult = clamp_num(opts.fill_alpha_mult, 0, 1, 0.25)
    local fc = M.to_color(col, fill_mult)
    for i = 2, #pts - 2 do
      local ok_f = invoke(g, "triangle_3d_filled", opts, pts[1], pts[i], pts[i + 1], fc)
      if ok_f then any_ok = true end
    end
  end
  if line_segment_list(g, pts, col, opts, false) then
    any_ok = true
  end
  return any_ok
end

--- 3D world text with w2s + text_2d fallback when text_3d is absent.
function M.text(g, str, pos, col, opts)
  opts = opts or {}
  local ok_p, x, y, z = has_valid_3d(pos)
  if not ok_p then
    return false
  end
  local vp = Geom.V3(x, y, z)
  local size = clamp_num(opts.size, 6, 96, 15)
  local centered = opts.centered ~= false
  local c = M.to_color(col, opts.alpha_mult)
  local ok, existed = invoke(g, "text_3d", opts, tostring(str or ""), vp, size, c, centered)
  if ok or existed then
    return ok
  end
  local p2 = safe_w2s(g, vp, opts)
  if p2 then
    return M.text_2d(g, str, p2, col, opts)
  end
  return false
end

--- Countdown label paired with radial progress (3D circle_3d_percentage) or 2D bar.
function M.countdown_timer(g, label, remaining_sec, pos, col, opts)
  opts = opts or {}
  local rem = clamp_num(remaining_sec, 0, 36000, 0)
  local total = clamp_num(opts.duration or opts.max_duration, 0.1, 36000, math.max(rem, 1.0))
  local pct = clamp_num(rem / total, 0, 1, 0)
  local text_str = string.format("%s %.1fs", tostring(label or ""), rem)

  if opts.space == "screen" then
    local ok_p, sx, sy = has_valid_2d(pos)
    if not ok_p then return false end
    local w = clamp_num(opts.width, 20, 600, 120)
    local h = clamp_num(opts.height, 4, 60, 12)
    local bg = opts.bg_color or { r = 20, g = 24, b = 32, a = 190 }
    local ok_bg = M.rect_2d_filled(g, Geom.V2(sx, sy), w, h, bg, opts)
    local ok_fg = false
    if pct > 0 then
      ok_fg = M.rect_2d_filled(g, Geom.V2(sx, sy), math.max(1, w * pct), h, col, opts)
    end
    local ok_txt = M.text_2d(g, text_str, Geom.V2(sx + 4, sy - clamp_num(opts.size, 6, 48, 13) - 2), col, opts)
    return ok_bg or ok_fg or ok_txt
  end

  local ok_p, x, y, z = has_valid_3d(pos)
  if not ok_p then return false end
  local vp = Geom.V3(x, y, z)
  local radius = clamp_num(opts.radius, 0.5, 60, 2.0)
  local thickness = resolve_thickness(opts, 2.5)
  local c = M.to_color(col, opts.alpha_mult)
  local ok_ring, existed = invoke(g, "circle_3d_percentage", opts, vp, radius, c, pct, thickness)
  local ok_txt = M.text(g, text_str, Geom.V3(x, y, z + clamp_num(opts.height, 0, 20, 2.0)), col, opts)
  if not existed and not ok_ring then
    local p2 = safe_w2s(g, vp, opts)
    if p2 then
      local bar_opts = {
        stats = opts.stats,
        budget = opts.budget,
        on_error = opts.on_error,
        rounding = 2,
      }
      local bar_w = 80
      M.rect_2d_filled(g, Geom.V2(p2.x - bar_w * 0.5, p2.y + 4), bar_w, 6, { r = 20, g = 24, b = 32, a = 180 }, bar_opts)
      if pct > 0 then
        ok_ring = M.rect_2d_filled(g, Geom.V2(p2.x - bar_w * 0.5, p2.y + 4), math.max(1, bar_w * pct), 6, col, bar_opts)
      end
    end
  end
  return ok_ring or ok_txt
end

--- Vertical pole + base ring + floating text label marker in world space.
function M.world_marker(g, pos, label, col, opts)
  opts = opts or {}
  local ok_p, x, y, z = has_valid_3d(pos)
  if not ok_p then
    return false
  end
  local vp = Geom.V3(x, y, z)
  local height = clamp_num(opts.height, 0.5, 40, 4.0)
  local radius = clamp_num(opts.radius, 0.3, 40, 1.5)
  local ok_ring = M.circle(g, vp, radius, col, opts)
  local ok_line = M.line(g, vp, Geom.V3(x, y, z + height), col, opts)
  local ok_txt = false
  if label ~= nil and tostring(label) ~= "" then
    ok_txt = M.text(g, tostring(label), Geom.V3(x, y, z + height + 0.5), opts.text_color or col, opts)
  end
  return ok_ring or ok_line or ok_txt
end

--- Screen-space circular badge marker + optional adjacent text label.
function M.screen_marker(g, pos2d, label, col, opts)
  opts = opts or {}
  local ok_p, x, y = has_valid_2d(pos2d)
  if not ok_p then
    return false
  end
  local p2 = Geom.V2(x, y)
  local radius = clamp_num(opts.radius, 2, 64, 7)
  local fill_opts = {
    stats = opts.stats,
    budget = opts.budget,
    on_error = opts.on_error,
    alpha_mult = clamp_num(opts.fill_alpha_mult, 0, 1, 0.8),
  }
  local ok_fill = M.circle_2d_filled(g, p2, radius, col, fill_opts)
  local ok_ring = M.circle_2d(g, p2, radius, opts.border_color or col, opts)
  local ok_txt = false
  if label ~= nil and tostring(label) ~= "" then
    local size = clamp_num(opts.size, 6, 48, 13)
    ok_txt = M.text_2d(g, tostring(label), Geom.V2(x + radius + 5, y - size * 0.5), opts.text_color or col, {
      stats = opts.stats,
      budget = opts.budget,
      on_error = opts.on_error,
      size = size,
    })
  end
  return ok_fill or ok_ring or ok_txt
end

--- Range indicator ring centered on `origin` (e.g., 40yd healing or 6.5yd melee).
function M.range_indicator(g, origin, radius, col, opts)
  opts = opts or {}
  local ok_o, x, y, z = has_valid_3d(origin)
  if not ok_o or not Geom.is_finite(radius) or radius <= 0 then
    return false
  end
  local vo = Geom.V3(x, y, z)
  local inner_r = opts.inner_radius
  if Geom.is_finite(inner_r) and inner_r > 0 and inner_r < radius then
    return M.ring(g, vo, inner_r, radius, col, opts)
  end
  local r_opts = {
    stats = opts.stats,
    budget = opts.budget,
    on_error = opts.on_error,
    thickness = clamp_num(opts.thickness, 0.5, 16, 1.5),
    thickness_scale = opts.thickness_scale,
    fade = opts.fade,
    segments = opts.segments,
    alpha_mult = clamp_num(opts.alpha_mult, 0, 1, 0.55),
    filled = false,
  }
  return M.circle(g, vo, radius, col, r_opts)
end

--- 3D directional line with arrowhead wings pointing from `from_pos` to `to_pos`.
function M.directional_line(g, from_pos, to_pos, col, opts)
  opts = opts or {}
  local ok_shaft = M.line(g, from_pos, to_pos, col, opts)
  local arrow = Geom.arrow_head_points(from_pos, to_pos, opts.head_len or 1.5, opts.spread_rad)
  local ok_w1, ok_w2 = false, false
  if #arrow == 3 then
    ok_w1 = M.line(g, arrow[1], arrow[2], col, opts)
    ok_w2 = M.line(g, arrow[2], arrow[3], col, opts)
  end
  return ok_shaft or ok_w1 or ok_w2
end

--- Stack or spread indicator with strict anti-fabrication screen-space downgrade.
--- Returns `(ok, space_used)` where `space_used` is `"world"` or `"screen"`.
function M.stack_spread_indicator(g, pos_or_nil, mode, radius, label, col, opts)
  opts = opts or {}
  local kind = (mode == "spread") and "spread" or "stack"
  local tag = (kind == "spread") and "[SPREAD]" or "[STACK]"
  local text_str = (label ~= nil and tostring(label) ~= "") and (tag .. " " .. tostring(label)) or tag

  local ok_p, px, py, pz = has_valid_3d(pos_or_nil)
  if opts.space ~= "screen" and opts.position_known ~= false and ok_p and Geom.is_finite(radius) and radius > 0 then
    local vp = Geom.V3(px, py, pz)
    local ok_g
    if kind == "stack" then
      ok_g = M.ring(g, vp, math.max(0.25, radius * 0.45), radius, col, opts)
    else
      ok_g = M.circle(g, vp, radius, col, opts)
    end
    local ok_t = M.text(g, text_str, Geom.V3(px, py, pz + clamp_num(opts.height, 0, 20, 2.2)), opts.text_color or col, opts)
    return (ok_g or ok_t), "world"
  end

  local sp = opts.screen_pos
  if not has_valid_2d(sp) then
    if opts.space == "screen" and has_valid_2d(pos_or_nil) then
      sp = pos_or_nil
    else
      sp = Geom.V2(clamp_num(opts.x, 0, 7680, 840), clamp_num(opts.y, 0, 4320, 175))
    end
  end
  local ok_s = M.screen_marker(g, sp, text_str, col, opts)
  return ok_s, "screen"
end

--- 2D horizontal progress bar with background fill, optional border, clamped fill, and label.
function M.progress_bar_2d(g, pos2d, w, h, frac, fg_col, bg_col, label, opts)
  opts = opts or {}
  local ok_p, sx, sy = has_valid_2d(pos2d)
  if not ok_p or not (Geom.is_finite(w) and Geom.is_finite(h)) or w <= 0 or h <= 0 then
    return false
  end
  local p = clamp_num(frac, 0, 1, 0)
  local bg = bg_col or { r = 20, g = 24, b = 32, a = 195 }
  local ok_bg = M.rect_2d_filled(g, Geom.V2(sx, sy), w, h, bg, opts)
  local ok_fg = false
  if p > 0 then
    ok_fg = M.rect_2d_filled(g, Geom.V2(sx, sy), math.max(1, w * p), h, fg_col, opts)
  end
  local ok_bd = false
  if opts.border ~= false then
    ok_bd = M.rect_2d(g, Geom.V2(sx, sy), w, h, opts.border_color or fg_col, opts)
  end
  local ok_tx = false
  if label ~= nil and tostring(label) ~= "" then
    local sz = clamp_num(opts.size, 6, 48, 12)
    local ty = opts.label_inside and (sy + math.max(0, (h - sz) * 0.5)) or (sy - sz - 2)
    ok_tx = M.text_2d(g, tostring(label), Geom.V2(sx + 4, ty), opts.text_color or fg_col, {
      stats = opts.stats,
      budget = opts.budget,
      on_error = opts.on_error,
      size = sz,
    })
  end
  return ok_bg or ok_fg or ok_bd or ok_tx
end

return M
