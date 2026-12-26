--[[ SylvanasHealingSuite — drawing/geometry.lua
     Pure, stateless, NaN/+-inf-safe 2D/3D geometry helpers.
     Uses optional Sylvanas common/geometry/vector_{2,3} via pcall(require)
     with plain { x, y, z } table fallbacks for offline testing.
     Zero unguarded globals; zero side effects.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local M = {}

local TWO_PI = math.pi * 2

local MAX_TRIG_CACHE = 16
local _TRIG_CACHE = {}
local _TRIG_ORDER = {}
local _trig_hits = 0
local _trig_misses = 0

local function get_cached_circle_trig(n)
  local key = "c:" .. tostring(n)
  local entry = _TRIG_CACHE[key]
  if entry ~= nil then
    _trig_hits = _trig_hits + 1
    return entry.cos, entry.sin
  end
  _trig_misses = _trig_misses + 1
  local cos_t = {}
  local sin_t = {}
  for i = 0, n - 1 do
    local a = (i / n) * TWO_PI
    cos_t[i + 1] = math.cos(a)
    sin_t[i + 1] = math.sin(a)
  end
  if #_TRIG_ORDER >= MAX_TRIG_CACHE then
    local oldest = table.remove(_TRIG_ORDER, 1)
    if oldest ~= nil then
      _TRIG_CACHE[oldest] = nil
    end
  end
  _TRIG_CACHE[key] = { cos = cos_t, sin = sin_t }
  _TRIG_ORDER[#_TRIG_ORDER + 1] = key
  return cos_t, sin_t
end

local function get_cached_arc_trig(n, span)
  local key = "a:" .. tostring(n) .. ":" .. tostring(span)
  local entry = _TRIG_CACHE[key]
  if entry ~= nil then
    _trig_hits = _trig_hits + 1
    return entry.cos, entry.sin
  end
  _trig_misses = _trig_misses + 1
  local half = span * 0.5
  local cos_t = {}
  local sin_t = {}
  for i = 0, n do
    local a = -half + (i / n) * span
    cos_t[i + 1] = math.cos(a)
    sin_t[i + 1] = math.sin(a)
  end
  if #_TRIG_ORDER >= MAX_TRIG_CACHE then
    local oldest = table.remove(_TRIG_ORDER, 1)
    if oldest ~= nil then
      _TRIG_CACHE[oldest] = nil
    end
  end
  _TRIG_CACHE[key] = { cos = cos_t, sin = sin_t }
  _TRIG_ORDER[#_TRIG_ORDER + 1] = key
  return cos_t, sin_t
end

--- Return trig cache utilization counters (fresh copy).
function M.trig_cache_stats()
  return {
    entries = #_TRIG_ORDER,
    max_entries = MAX_TRIG_CACHE,
    hits = _trig_hits,
    misses = _trig_misses,
  }
end

local ok_vec2, vec2 = pcall(require, "common/geometry/vector_2")
local ok_vec3, vec3 = pcall(require, "common/geometry/vector_3")

local HAVE_VEC2 = ok_vec2 and (type(vec2) == "table" or type(vec2) == "userdata")
  and (type(vec2.new) == "function" or getmetatable(vec2) ~= nil)
local HAVE_VEC3 = ok_vec3 and (type(vec3) == "table" or type(vec3) == "userdata")
  and (type(vec3.new) == "function" or getmetatable(vec3) ~= nil)

local function is_indexable(v)
  local tv = type(v)
  return tv == "table" or tv == "userdata" or tv == "cdata"
end

local function raw_get(tbl, key)
  return tbl[key]
end

--- Return true iff `n` is a finite number (rejects NaN, +inf, -inf, non-numbers).
function M.is_finite(n)
  return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function finite_or(n, fallback)
  if M.is_finite(n) then
    return n
  end
  return fallback or 0
end

local function clamp_int(n, lo, hi, default_val)
  local v = finite_or(n, default_val)
  v = math.floor(v)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function clamp_num(n, lo, hi, default_val)
  local v = finite_or(n, default_val)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

--- Portable atan2 compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4.
local function atan2(y, x)
  if not (M.is_finite(y) and M.is_finite(x)) then
    return 0
  end
  if math.atan2 then
    return math.atan2(y, x)
  end
  if x > 0 then
    return math.atan(y / x)
  elseif x < 0 then
    if y >= 0 then
      return math.atan(y / x) + math.pi
    else
      return math.atan(y / x) - math.pi
    end
  elseif y > 0 then
    return math.pi * 0.5
  elseif y < 0 then
    return -math.pi * 0.5
  end
  return 0
end

--- Normalize angle in radians to (-pi, pi] without looping on large inputs.
local function normalize_angle(rad)
  if not M.is_finite(rad) then
    return 0
  end
  local a = math.fmod(rad, TWO_PI)
  if a > math.pi then
    a = a - TWO_PI
  elseif a <= -math.pi then
    a = a + TWO_PI
  end
  return a
end

--- Strict coordinate extraction; returns ok, x, y, z where ok is false if `v`
--- is not indexable or has missing/non-finite x/y or non-finite explicit z.
local function try_xyz(v)
  if not is_indexable(v) then
    return false, 0, 0, 0
  end
  if type(v) == "table" and getmetatable(v) == nil then
    local rx = v.x
    if rx == nil then rx = v[1] end
    local ry = v.y
    if ry == nil then ry = v[2] end
    if not (M.is_finite(rx) and M.is_finite(ry)) then
      return false, 0, 0, 0
    end
    local rz = v.z
    if rz == nil then rz = v[3] end
    local z = 0
    if rz ~= nil then
      if not M.is_finite(rz) then
        return false, 0, 0, 0
      end
      z = rz
    end
    return true, rx, ry, z
  end
  local ok_x, rx = pcall(raw_get, v, "x")
  if not ok_x or rx == nil then
    ok_x, rx = pcall(raw_get, v, 1)
  end
  local ok_y, ry = pcall(raw_get, v, "y")
  if not ok_y or ry == nil then
    ok_y, ry = pcall(raw_get, v, 2)
  end
  local ok_z, rz = pcall(raw_get, v, "z")
  if not ok_z or rz == nil then
    ok_z, rz = pcall(raw_get, v, 3)
  end
  if not (ok_x and ok_y and M.is_finite(rx) and M.is_finite(ry)) then
    return false, 0, 0, 0
  end
  local z = 0
  if ok_z and rz ~= nil then
    if not M.is_finite(rz) then
      return false, 0, 0, 0
    end
    z = rz
  end
  return true, rx, ry, z
end

local function construct_vec2(fx, fy)
  if type(vec2.new) == "function" then
    return vec2.new(fx, fy)
  end
  return vec2(fx, fy)
end

local function construct_vec3(fx, fy, fz)
  if type(vec3.new) == "function" then
    return vec3.new(fx, fy, fz)
  end
  return vec3(fx, fy, fz)
end

--- Construct a finite 2D vector using common/geometry/vector_2 when available.
function M.V2(x, y)
  local fx = finite_or(x, 0)
  local fy = finite_or(y, 0)
  if HAVE_VEC2 then
    local ok, v = pcall(construct_vec2, fx, fy)
    if ok and v ~= nil then
      return v
    end
  end
  return { x = fx, y = fy }
end

--- Construct a finite 3D vector using common/geometry/vector_3 when available.
function M.V3(x, y, z)
  local fx = finite_or(x, 0)
  local fy = finite_or(y, 0)
  local fz = finite_or(z, 0)
  if HAVE_VEC3 then
    local ok, v = pcall(construct_vec3, fx, fy, fz)
    if ok and v ~= nil then
      return v
    end
  end
  return { x = fx, y = fy, z = fz }
end

--- Safely extract finite x, y, z from a vec2/vec3 userdata or plain table.
--- Non-finite or missing components default to 0.
function M.xyz(v)
  if not is_indexable(v) then
    return 0, 0, 0
  end
  if type(v) == "table" and getmetatable(v) == nil then
    local rx = v.x
    if rx == nil then rx = v[1] end
    local ry = v.y
    if ry == nil then ry = v[2] end
    local rz = v.z
    if rz == nil then rz = v[3] end
    local x = M.is_finite(rx) and rx or 0
    local y = M.is_finite(ry) and ry or 0
    local z = M.is_finite(rz) and rz or 0
    return x, y, z
  end
  local ok_x, rx = pcall(raw_get, v, "x")
  if not ok_x or rx == nil then
    ok_x, rx = pcall(raw_get, v, 1)
  end
  local ok_y, ry = pcall(raw_get, v, "y")
  if not ok_y or ry == nil then
    ok_y, ry = pcall(raw_get, v, 2)
  end
  local ok_z, rz = pcall(raw_get, v, "z")
  if not ok_z or rz == nil then
    ok_z, rz = pcall(raw_get, v, 3)
  end
  local x = (ok_x and M.is_finite(rx)) and rx or 0
  local y = (ok_y and M.is_finite(ry)) and ry or 0
  local z = (ok_z and M.is_finite(rz)) and rz or 0
  return x, y, z
end

--- Squared 3D distance. Returns math.huge on invalid/non-finite inputs or overflow
--- so range checks fail closed instead of treating invalid points as distance 0.
function M.dist2(a, b)
  local ok_a, ax, ay, az = try_xyz(a)
  local ok_b, bx, by, bz = try_xyz(b)
  if not (ok_a and ok_b) then
    return math.huge
  end
  local dx = ax - bx
  local dy = ay - by
  local dz = az - bz
  local d2 = dx * dx + dy * dy + dz * dz
  if not M.is_finite(d2) then
    return math.huge
  end
  return d2
end

--- 3D Euclidean distance. Returns math.huge on invalid/non-finite inputs or overflow.
function M.dist(a, b)
  local d2 = M.dist2(a, b)
  if not M.is_finite(d2) then
    return math.huge
  end
  local d = math.sqrt(d2)
  if not M.is_finite(d) then
    return math.huge
  end
  return d
end

--- Horizontal (XY plane) Euclidean distance ignoring Z.
--- Returns math.huge on invalid/non-finite inputs or overflow.
function M.dist_xy(a, b)
  local ok_a, ax, ay = try_xyz(a)
  local ok_b, bx, by = try_xyz(b)
  if not (ok_a and ok_b) then
    return math.huge
  end
  local dx = ax - bx
  local dy = ay - by
  local d2 = dx * dx + dy * dy
  if not M.is_finite(d2) then
    return math.huge
  end
  local d = math.sqrt(d2)
  if not M.is_finite(d) then
    return math.huge
  end
  return d
end

--- Advance `d` yards from `origin` along heading `yaw` (radians) on the XY plane.
function M.advance(origin, yaw, d)
  local ox, oy, oz = M.xyz(origin)
  if not (M.is_finite(yaw) and M.is_finite(d)) then
    return M.V3(ox, oy, oz)
  end
  local x = ox + math.cos(yaw) * d
  local y = oy + math.sin(yaw) * d
  if not (M.is_finite(x) and M.is_finite(y)) then
    return M.V3(ox, oy, oz)
  end
  return M.V3(x, y, oz)
end

--- Closed polyline sample points around `center` at horizontal radius `r`.
--- Returns empty table if `center` or `r` is invalid/non-finite or `r <= 0`.
function M.circle_points(center, r, segs)
  local ok, cx, cy, cz = try_xyz(center)
  if not ok or not M.is_finite(r) or r <= 0 then
    return {}
  end
  local n = clamp_int(segs, 8, 128, 36)
  local cos_t, sin_t = get_cached_circle_trig(n)
  local pts = {}
  for i = 1, n do
    local x = cx + cos_t[i] * r
    local y = cy + sin_t[i] * r
    if not (M.is_finite(x) and M.is_finite(y)) then
      return {}
    end
    pts[i] = M.V3(x, y, cz)
  end
  pts[n + 1] = pts[1]
  return pts
end

--- Concentric ring sample sets `{ inner = pts, outer = pts }`.
--- Returns `{ inner = {}, outer = {} }` on invalid/non-finite inputs.
function M.ring_points(center, inner_r, outer_r, segs)
  local ok = try_xyz(center)
  if not ok or not M.is_finite(outer_r) or outer_r <= 0 then
    return { inner = {}, outer = {} }
  end
  local ir = M.is_finite(inner_r) and inner_r or 0
  if ir < 0 or ir >= outer_r then
    return { inner = {}, outer = {} }
  end
  local n = clamp_int(segs, 8, 128, 36)
  local outer = M.circle_points(center, outer_r, n)
  local inner = {}
  if ir > 0 then
    inner = M.circle_points(center, ir, n)
  end
  return { inner = inner, outer = outer }
end

--- Sample points along an arc centered at `yaw` spanning `arc_rad` radians.
--- Returns empty table on invalid/non-finite inputs or non-positive radius/arc.
function M.arc_points(center, yaw, arc_rad, r, segs)
  local ok, cx, cy, cz = try_xyz(center)
  if not ok or not M.is_finite(yaw) or not M.is_finite(arc_rad) or not M.is_finite(r) then
    return {}
  end
  if r <= 0 or arc_rad <= 0 then
    return {}
  end
  local span = clamp_num(arc_rad, 0, TWO_PI, 0)
  local n = clamp_int(segs, 4, 128, 18)
  local cos_t, sin_t = get_cached_arc_trig(n, span)
  local cyaw = math.cos(yaw)
  local syaw = math.sin(yaw)
  local pts = {}
  for i = 1, n + 1 do
    local lc = cos_t[i]
    local ls = sin_t[i]
    local x = cx + (cyaw * lc - syaw * ls) * r
    local y = cy + (syaw * lc + cyaw * ls) * r
    if not (M.is_finite(x) and M.is_finite(y)) then
      return {}
    end
    pts[i] = M.V3(x, y, cz)
  end
  return pts
end

--- Compute arrowhead wing points `{ left_wing, tip, right_wing }` pointing
--- from `from_pos` to `to_pos` on the XY plane. Returns `{}` on invalid,
--- non-finite, or zero-length segments.
function M.arrow_head_points(from_pos, to_pos, head_len, spread_rad)
  local ok_f, fx, fy = try_xyz(from_pos)
  local ok_t, tx, ty, tz = try_xyz(to_pos)
  if not (ok_f and ok_t) then
    return {}
  end
  local dx = tx - fx
  local dy = ty - fy
  local d2 = dx * dx + dy * dy
  if not M.is_finite(d2) or d2 <= 1e-12 then
    return {}
  end
  local len = clamp_num(head_len, 0.05, 100, 1.5)
  local spread = clamp_num(spread_rad, 0.05, math.pi * 0.49, math.pi / 6)
  local back_angle = atan2(dy, dx) + math.pi
  local la = back_angle + spread
  local ra = back_angle - spread
  local lx = tx + math.cos(la) * len
  local ly = ty + math.sin(la) * len
  local rx = tx + math.cos(ra) * len
  local ry = ty + math.sin(ra) * len
  if not (M.is_finite(lx) and M.is_finite(ly) and M.is_finite(rx) and M.is_finite(ry)) then
    return {}
  end
  return { M.V3(lx, ly, tz), M.V3(tx, ty, tz), M.V3(rx, ry, tz) }
end

--- Cone fan points `{ tip, arc_0, arc_1, ..., arc_n }`.
--- `width_rad` is full angular width (e.g., 90 deg = math.pi * 0.5).
function M.cone_points(tip, yaw, len, width_rad, segs)
  local ok, tx, ty, tz = try_xyz(tip)
  if not ok or not M.is_finite(yaw) or not M.is_finite(len) or not M.is_finite(width_rad) then
    return {}
  end
  if len <= 0 or width_rad <= 0 then
    return {}
  end
  local span = clamp_num(width_rad, 0, TWO_PI, 0)
  local n = clamp_int(segs, 4, 64, 18)
  local origin = M.V3(tx, ty, tz)
  local arc = M.arc_points(origin, yaw, span, len, n)
  if #arc == 0 then
    return {}
  end
  local pts = { origin }
  for i = 1, #arc do
    pts[#pts + 1] = arc[i]
  end
  return pts
end

--- Validate and copy polygon vertices into a closed `{ p1, ..., pN, p1 }` array.
--- Returns empty table if fewer than 3 valid finite vertices exist.
function M.polygon_points(verts)
  if type(verts) ~= "table" then
    return {}
  end
  local n = #verts
  if n < 3 then
    return {}
  end
  local pts = {}
  for i = 1, n do
    local ok, vx, vy, vz = try_xyz(verts[i])
    if not ok then
      return {}
    end
    pts[#pts + 1] = M.V3(vx, vy, vz)
  end
  pts[#pts + 1] = pts[1]
  return pts
end

--- Horizontal circle containment check; returns false on any non-finite input.
function M.in_circle(pt, center, radius)
  if not M.is_finite(radius) or radius < 0 then
    return false
  end
  local ok_p, px, py = try_xyz(pt)
  local ok_c, cx, cy = try_xyz(center)
  if not (ok_p and ok_c) then
    return false
  end
  local dx = px - cx
  local dy = py - cy
  local d2 = dx * dx + dy * dy
  local r2 = radius * radius
  if not (M.is_finite(d2) and M.is_finite(r2)) then
    return false
  end
  return d2 <= r2
end

--- Horizontal annulus (ring) containment check; returns false on non-finite input.
function M.in_ring(pt, center, inner_r, outer_r)
  if not (M.is_finite(inner_r) and M.is_finite(outer_r)) then
    return false
  end
  if inner_r < 0 or outer_r < inner_r then
    return false
  end
  local ok_p, px, py = try_xyz(pt)
  local ok_c, cx, cy = try_xyz(center)
  if not (ok_p and ok_c) then
    return false
  end
  local dx = px - cx
  local dy = py - cy
  local d2 = dx * dx + dy * dy
  local ir2 = inner_r * inner_r
  local or2 = outer_r * outer_r
  if not (M.is_finite(d2) and M.is_finite(ir2) and M.is_finite(or2)) then
    return false
  end
  return d2 >= ir2 and d2 <= or2
end

--- Horizontal cone containment check; returns false on any non-finite input.
function M.in_cone(pt, tip, yaw, len, width_rad)
  if not (M.is_finite(yaw) and M.is_finite(len) and M.is_finite(width_rad)) then
    return false
  end
  if len < 0 or width_rad < 0 then
    return false
  end
  local ok_p, px, py = try_xyz(pt)
  local ok_t, tx, ty = try_xyz(tip)
  if not (ok_p and ok_t) then
    return false
  end
  local dx = px - tx
  local dy = py - ty
  local d2 = dx * dx + dy * dy
  local l2 = len * len
  if not (M.is_finite(d2) and M.is_finite(l2)) then
    return false
  end
  if d2 > l2 then
    return false
  end
  if d2 == 0 then
    return true
  end
  local pa = atan2(dy, dx)
  local diff = normalize_angle(pa - yaw)
  return math.abs(diff) <= width_rad * 0.5
end

local function on_segment_xy(px, py, ax, ay, bx, by)
  local cross = (px - ax) * (by - ay) - (py - ay) * (bx - ax)
  if not M.is_finite(cross) then
    return false
  end
  local seg_len = math.sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay))
  if not M.is_finite(seg_len) then
    return false
  end
  local eps = math.max(1e-9, seg_len * 1e-9)
  if math.abs(cross) > eps then
    return false
  end
  local minx = math.min(ax, bx) - 1e-9
  local maxx = math.max(ax, bx) + 1e-9
  local miny = math.min(ay, by) - 1e-9
  local maxy = math.max(ay, by) + 1e-9
  return px >= minx and px <= maxx and py >= miny and py <= maxy
end

--- Horizontal 2D ray-casting polygon containment check (boundary-inclusive).
--- Returns false on non-finite coordinates or fewer than 3 vertices.
function M.in_polygon(pt, verts)
  local ok_p, px, py = try_xyz(pt)
  if not ok_p or type(verts) ~= "table" then
    return false
  end
  local n = #verts
  if n < 3 then
    return false
  end
  local xs = {}
  local ys = {}
  for i = 1, n do
    local ok_v, vx, vy = try_xyz(verts[i])
    if not ok_v then
      return false
    end
    xs[i] = vx
    ys[i] = vy
  end
  local inside = false
  local j = n
  for i = 1, n do
    local xi, yi = xs[i], ys[i]
    local xj, yj = xs[j], ys[j]
    if on_segment_xy(px, py, xj, yj, xi, yi) then
      return true
    end
    local crosses = ((yi > py) ~= (yj > py))
    if crosses then
      local denom = yj - yi
      if denom ~= 0 then
        local ix = (xj - xi) * (py - yi) / denom + xi
        if M.is_finite(ix) and px < ix then
          inside = not inside
        end
      end
    end
    j = i
  end
  return inside
end

return M
