--[[ SylvanasHealingSuite — drawing/palette.lua
     Immutable semantic RGBA palette presets with accessible colorblind modes
     and non-mutating opacity scaling.
     Presets: default, deuteranopia, protanopia, tritanopia, high_contrast.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local M = {}

M.PRESET_ORDER = {
  "default",
  "deuteranopia",
  "protanopia",
  "tritanopia",
  "high_contrast",
}

M.ROLES = {
  "danger",
  "warning",
  "info",
  "soak",
  "spread",
  "stack",
  "dispel",
  "hot_covered",
  "hot_expiring",
  "hot_missing",
  "range_ok",
  "range_warn",
  "range_out",
  "tank",
  "healer",
  "dps",
  "timeline_bg",
  "timeline_bar",
  "text",
  "experimental",
  "low_confidence",
  "protection",
  "cooldown",
  "mana",
  "health",
}

local PRESETS = {
  default = {
    danger         = { r = 235, g =  60, b =  60, a = 235 },
    warning        = { r = 255, g = 200, b =  60, a = 235 },
    info           = { r =  80, g = 180, b = 255, a = 235 },
    soak           = { r =  80, g = 180, b = 255, a = 235 },
    spread         = { r = 235, g = 130, b = 255, a = 235 },
    stack          = { r =  90, g = 220, b = 120, a = 235 },
    dispel         = { r = 130, g = 225, b = 255, a = 240 },
    hot_covered    = { r =  80, g = 215, b = 130, a = 215 },
    hot_expiring   = { r = 255, g = 195, b =  55, a = 230 },
    hot_missing    = { r = 225, g =  95, b =  95, a = 215 },
    range_ok       = { r =  95, g = 210, b = 130, a = 155 },
    range_warn     = { r = 255, g = 205, b =  70, a = 195 },
    range_out      = { r = 235, g =  70, b =  70, a = 220 },
    tank           = { r = 120, g = 175, b = 255, a = 235 },
    healer         = { r =  95, g = 235, b = 150, a = 235 },
    dps            = { r = 235, g = 145, b = 110, a = 235 },
    timeline_bg    = { r =  18, g =  22, b =  30, a = 195 },
    timeline_bar   = { r =  90, g = 165, b = 245, a = 225 },
    text           = { r = 245, g = 248, b = 255, a = 255 },
    experimental   = { r = 205, g = 125, b = 255, a = 235 },
    low_confidence = { r = 185, g = 190, b = 200, a = 215 },
    protection     = { r = 120, g = 245, b = 235, a = 240 },
    cooldown       = { r = 155, g = 135, b = 255, a = 235 },
    mana           = { r =  70, g = 150, b = 255, a = 235 },
    health         = { r =  85, g = 220, b = 135, a = 235 },
  },

  -- Deuteranopia (green-cone deficiency): orange/vermilion vs sky-blue/royal-blue.
  deuteranopia = {
    danger         = { r = 213, g =  94, b =   0, a = 240 },
    warning        = { r = 240, g = 228, b =  66, a = 235 },
    info           = { r =   0, g = 114, b = 178, a = 235 },
    soak           = { r =   0, g = 114, b = 178, a = 235 },
    spread         = { r = 204, g = 121, b = 167, a = 235 },
    stack          = { r =  86, g = 180, b = 233, a = 235 },
    dispel         = { r = 170, g = 230, b = 255, a = 245 },
    hot_covered    = { r =  86, g = 180, b = 233, a = 220 },
    hot_expiring   = { r = 240, g = 228, b =  66, a = 235 },
    hot_missing    = { r = 204, g =  85, b = 155, a = 225 },
    range_ok       = { r =  86, g = 180, b = 233, a = 160 },
    range_warn     = { r = 240, g = 228, b =  66, a = 200 },
    range_out      = { r = 213, g =  94, b =   0, a = 230 },
    tank           = { r =   0, g = 114, b = 178, a = 240 },
    healer         = { r =  86, g = 180, b = 233, a = 240 },
    dps            = { r = 230, g = 159, b =   0, a = 235 },
    timeline_bg    = { r =  16, g =  22, b =  34, a = 205 },
    timeline_bar   = { r =  86, g = 180, b = 233, a = 230 },
    text           = { r = 250, g = 250, b = 250, a = 255 },
    experimental   = { r = 204, g = 121, b = 167, a = 240 },
    low_confidence = { r = 175, g = 182, b = 195, a = 215 },
    protection     = { r = 165, g = 225, b = 255, a = 245 },
    cooldown       = { r = 204, g = 121, b = 167, a = 235 },
    mana           = { r =   0, g = 114, b = 178, a = 235 },
    health         = { r =  86, g = 180, b = 233, a = 235 },
  },

  -- Protanopia (red-cone deficiency): bright amber/gold vs deep navy/sky blue.
  protanopia = {
    danger         = { r = 230, g = 159, b =   0, a = 245 },
    warning        = { r = 245, g = 235, b =  95, a = 235 },
    info           = { r =   0, g = 100, b = 185, a = 235 },
    soak           = { r =  30, g = 125, b = 215, a = 235 },
    spread         = { r = 195, g = 145, b = 230, a = 235 },
    stack          = { r =  86, g = 180, b = 233, a = 235 },
    dispel         = { r = 200, g = 245, b = 255, a = 245 },
    hot_covered    = { r =  86, g = 180, b = 233, a = 220 },
    hot_expiring   = { r = 245, g = 235, b =  95, a = 235 },
    hot_missing    = { r = 180, g =  95, b = 205, a = 225 },
    range_ok       = { r =  86, g = 180, b = 233, a = 160 },
    range_warn     = { r = 245, g = 235, b =  95, a = 200 },
    range_out      = { r = 230, g = 159, b =   0, a = 235 },
    tank           = { r =   0, g = 100, b = 185, a = 240 },
    healer         = { r = 115, g = 205, b = 245, a = 240 },
    dps            = { r = 230, g = 159, b =   0, a = 235 },
    timeline_bg    = { r =  14, g =  20, b =  36, a = 205 },
    timeline_bar   = { r =  30, g = 125, b = 215, a = 230 },
    text           = { r = 252, g = 252, b = 245, a = 255 },
    experimental   = { r = 195, g = 145, b = 230, a = 240 },
    low_confidence = { r = 175, g = 180, b = 195, a = 215 },
    protection     = { r = 190, g = 240, b = 255, a = 245 },
    cooldown       = { r = 195, g = 145, b = 230, a = 235 },
    mana           = { r =  30, g = 125, b = 215, a = 235 },
    health         = { r = 115, g = 205, b = 245, a = 235 },
  },

  -- Tritanopia (blue-yellow deficiency): crimson/coral vs teal/aqua.
  tritanopia = {
    danger         = { r = 235, g =  45, b =  70, a = 245 },
    warning        = { r = 255, g = 135, b = 120, a = 235 },
    info           = { r =   0, g = 195, b = 195, a = 235 },
    soak           = { r =   0, g = 145, b = 160, a = 235 },
    spread         = { r = 255, g = 175, b = 195, a = 235 },
    stack          = { r =  40, g = 215, b = 195, a = 235 },
    dispel         = { r = 150, g = 245, b = 235, a = 245 },
    hot_covered    = { r =  40, g = 215, b = 195, a = 220 },
    hot_expiring   = { r = 255, g = 125, b =  95, a = 235 },
    hot_missing    = { r = 220, g =  35, b =  65, a = 225 },
    range_ok       = { r =  40, g = 215, b = 195, a = 160 },
    range_warn     = { r = 255, g = 135, b = 120, a = 200 },
    range_out      = { r = 235, g =  45, b =  70, a = 235 },
    tank           = { r =   0, g = 150, b = 165, a = 240 },
    healer         = { r =  85, g = 230, b = 215, a = 240 },
    dps            = { r = 245, g = 105, b = 120, a = 235 },
    timeline_bg    = { r =  20, g =  22, b =  26, a = 205 },
    timeline_bar   = { r =   0, g = 195, b = 195, a = 230 },
    text           = { r = 252, g = 248, b = 248, a = 255 },
    experimental   = { r = 255, g = 175, b = 195, a = 240 },
    low_confidence = { r = 185, g = 180, b = 182, a = 215 },
    protection     = { r = 150, g = 245, b = 235, a = 245 },
    cooldown       = { r = 255, g = 155, b = 175, a = 235 },
    mana           = { r =   0, g = 165, b = 180, a = 235 },
    health         = { r =  60, g = 220, b = 205, a = 235 },
  },

  -- High contrast: pure saturation primaries, maximum alpha legibility.
  high_contrast = {
    danger         = { r = 255, g =   0, b =   0, a = 255 },
    warning        = { r = 255, g = 255, b =   0, a = 255 },
    info           = { r =   0, g = 255, b = 255, a = 255 },
    soak           = { r =   0, g = 255, b = 255, a = 255 },
    spread         = { r = 255, g =   0, b = 255, a = 255 },
    stack          = { r =   0, g = 255, b =   0, a = 255 },
    dispel         = { r = 255, g = 255, b = 255, a = 255 },
    hot_covered    = { r =   0, g = 255, b =   0, a = 255 },
    hot_expiring   = { r = 255, g = 255, b =   0, a = 255 },
    hot_missing    = { r = 255, g =   0, b =   0, a = 255 },
    range_ok       = { r =   0, g = 255, b =   0, a = 235 },
    range_warn     = { r = 255, g = 255, b =   0, a = 245 },
    range_out      = { r = 255, g =   0, b =   0, a = 255 },
    tank           = { r =   0, g = 200, b = 255, a = 255 },
    healer         = { r =   0, g = 255, b = 128, a = 255 },
    dps            = { r = 255, g = 140, b =   0, a = 255 },
    timeline_bg    = { r =   0, g =   0, b =   0, a = 240 },
    timeline_bar   = { r =   0, g = 255, b = 255, a = 255 },
    text           = { r = 255, g = 255, b = 255, a = 255 },
    experimental   = { r = 255, g =   0, b = 255, a = 255 },
    low_confidence = { r = 210, g = 210, b = 210, a = 255 },
    protection     = { r =   0, g = 255, b = 255, a = 255 },
    cooldown       = { r = 255, g =   0, b = 255, a = 255 },
    mana           = { r =   0, g = 160, b = 255, a = 255 },
    health         = { r =   0, g = 255, b =   0, a = 255 },
  },
}

local function is_finite(n)
  return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function clamp(x, lo, hi, fallback)
  if not is_finite(x) then
    return fallback
  end
  if x < lo then return lo end
  if x > hi then return hi end
  return x
end

local function clamp_byte(x)
  return math.floor(clamp(x, 0, 255, 0) + 0.5)
end

local function copy_scaled(base, mult)
  local r = clamp_byte(base.r)
  local g = clamp_byte(base.g)
  local b = clamp_byte(base.b)
  local a = clamp_byte(base.a * mult)
  return { r = r, g = g, b = b, a = a }
end

--- Return a fresh copy of supported preset names in canonical order.
function M.list_presets()
  local out = {}
  for i = 1, #M.PRESET_ORDER do
    out[i] = M.PRESET_ORDER[i]
  end
  return out
end

--- Return a fresh copy of supported semantic role names.
function M.list_roles()
  local out = {}
  for i = 1, #M.ROLES do
    out[i] = M.ROLES[i]
  end
  return out
end

--- Resolve a non-mutating scaled color getter for `preset_name` and `global_opacity`.
--- Unknown presets fall back to `"default"`. Opacity is clamped to [0, 1].
local RESOLVER_CACHE = {}

local function resolver_lookup_base(resolver, role)
  local base_table = resolver._base
  if type(role) == "string" and base_table[role] ~= nil then
    return base_table[role]
  end
  return base_table.info
end

local function make_resolver(name, base_table, opacity)
  local resolver = {
    name = name,
    opacity = opacity,
    _base = base_table,
  }

  local mt = {
    __call = function(self, role, alpha_mult)
      local mult = self.opacity * clamp(alpha_mult, 0, 1, 1.0)
      return copy_scaled(resolver_lookup_base(self, role), mult)
    end,
  }

  local function r_get(arg1, arg2, arg3)
    local role = arg1
    local alpha_mult = arg2
    if arg1 == resolver then
      role = arg2
      alpha_mult = arg3
    end
    local mult = resolver.opacity * clamp(alpha_mult, 0, 1, 1.0)
    return copy_scaled(resolver_lookup_base(resolver, role), mult)
  end

  local function r_abs(arg1, arg2, arg3)
    local role = arg1
    local alpha_255 = arg2
    if arg1 == resolver then
      role = arg2
      alpha_255 = arg3
    end
    local base = resolver_lookup_base(resolver, role)
    local a = clamp_byte(clamp(alpha_255, 0, 255, base.a) * resolver.opacity)
    return { r = clamp_byte(base.r), g = clamp_byte(base.g), b = clamp_byte(base.b), a = a }
  end

  local function r_as_table()
    local bt = resolver._base
    local op = resolver.opacity
    local out = {}
    for i = 1, #M.ROLES do
      local role = M.ROLES[i]
      out[role] = copy_scaled(bt[role], op)
    end
    return out
  end

  resolver.get = r_get
  resolver.abs = r_abs
  resolver.as_table = r_as_table
  resolver.list_roles = M.list_roles
  setmetatable(resolver, mt)
  return resolver
end

local OVERRIDE_CACHE = {
  name = nil,
  opacity = nil,
  resolver = nil,
  snapshot = {},
}

local function normalize_override_entry(val)
  if type(val) ~= "table" then
    return nil
  end
  local r = val.r; if r == nil then r = val[1] end
  local g = val.g; if g == nil then g = val[2] end
  local b = val.b; if b == nil then b = val[3] end
  local a = val.a; if a == nil then a = val[4] end
  if not (is_finite(r) and is_finite(g) and is_finite(b)) then
    return nil
  end
  return {
    r = clamp_byte(r),
    g = clamp_byte(g),
    b = clamp_byte(b),
    a = is_finite(a) and clamp_byte(a) or 235,
  }
end

local function overrides_equal(snap, overrides)
  local seen = 0
  for k, v in pairs(overrides) do
    if type(k) == "string" and type(v) == "table" then
      local s = snap[k]
      local r = v.r; if r == nil then r = v[1] end
      local g = v.g; if g == nil then g = v[2] end
      local b = v.b; if b == nil then b = v[3] end
      local a = v.a; if a == nil then a = v[4] end
      if s == nil or not (is_finite(r) and is_finite(g) and is_finite(b)) then
        return false
      end
      local ca = is_finite(a) and clamp_byte(a) or 235
      if s.r ~= clamp_byte(r) or s.g ~= clamp_byte(g) or s.b ~= clamp_byte(b) or s.a ~= ca then
        return false
      end
      seen = seen + 1
    end
  end
  local snap_count = 0
  for _ in pairs(snap) do snap_count = snap_count + 1 end
  return seen == snap_count
end

function M.resolve(preset_name, global_opacity, color_overrides)
  local name = "default"
  if type(preset_name) == "string" and PRESETS[preset_name] ~= nil then
    name = preset_name
  end
  local opacity = clamp(global_opacity, 0, 1, 1.0)
  local has_overrides = type(color_overrides) == "table" and next(color_overrides) ~= nil
  if not has_overrides then
    local cached = RESOLVER_CACHE[name]
    if cached ~= nil and cached.opacity == opacity then
      return cached
    end
    local resolver = make_resolver(name, PRESETS[name], opacity)
    RESOLVER_CACHE[name] = resolver
    return resolver
  end
  if OVERRIDE_CACHE.resolver ~= nil
      and OVERRIDE_CACHE.name == name
      and OVERRIDE_CACHE.opacity == opacity
      and overrides_equal(OVERRIDE_CACHE.snapshot, color_overrides) then
    return OVERRIDE_CACHE.resolver
  end
  local base = PRESETS[name]
  local merged = {}
  for i = 1, #M.ROLES do
    local role = M.ROLES[i]
    merged[role] = base[role]
  end
  local snap = {}
  local any_applied = false
  for k, v in pairs(color_overrides) do
    if type(k) == "string" then
      local norm = normalize_override_entry(v)
      if norm ~= nil then
        merged[k] = norm
        snap[k] = norm
        any_applied = true
      end
    end
  end
  if not any_applied then
    local cached = RESOLVER_CACHE[name]
    if cached ~= nil and cached.opacity == opacity then
      return cached
    end
    local resolver = make_resolver(name, base, opacity)
    RESOLVER_CACHE[name] = resolver
    return resolver
  end
  local resolver = make_resolver(name, merged, opacity)
  OVERRIDE_CACHE.name = name
  OVERRIDE_CACHE.opacity = opacity
  OVERRIDE_CACHE.snapshot = snap
  OVERRIDE_CACHE.resolver = resolver
  return resolver
end

return M
