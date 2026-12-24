--[[ SylvanasHealingSuite — drawing/encounter_schema.lua
     Strict encounter definition schema validator and deterministic library compiler.
     Rejects malformed visuals, non-finite durations/radii, confidence outside [0, 1],
     regex pipes `|` in keywords, uppercase keywords, and unverified world coordinates
     marked as confirmed.
     Zero unguarded globals; zero cast APIs.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Geom = require("drawing/geometry")

local M = {}

local VALID_INSTANCE_TYPES = { raid = true, dungeon = true, lair = true }
local VALID_SEASONS = { season2 = true, season3 = true }
local VALID_SEVERITIES = { low = true, medium = true, high = true, critical = true }
local VALID_SPACES = { screen = true, world = true }
local VALID_VISUAL_KINDS = {
  screen_banner = true,
  timeline = true,
  dispel_alert = true,
  heal_check = true,
  circle = true,
  ring = true,
  line = true,
  arc = true,
  cone = true,
  polygon = true,
  world_marker = true,
  screen_marker = true,
  range_indicator = true,
  text = true,
  countdown_timer = true,
}
local VALID_ANCHORS = {
  self = true,
  target = true,
  tank = true,
  boss = true,
  unit = true,
  debuff_target = true,
}

local TWO_PI = math.pi * 2

local function is_array(t)
  if type(t) ~= "table" then
    return false
  end
  local n = #t
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or k > n or k ~= math.floor(k) then
      return false
    end
  end
  return true
end

local function is_nonempty_str(s)
  return type(s) == "string" and s ~= ""
end

local function is_pos_int(n)
  return Geom.is_finite(n) and n > 0 and n == math.floor(n)
end

local function validate_pos(pos, path)
  if type(pos) ~= "table" then
    return false, path .. " must be a table with finite x, y"
  end
  if not (Geom.is_finite(pos.x) and Geom.is_finite(pos.y)) then
    return false, path .. " must contain finite x and y"
  end
  if pos.z ~= nil and not Geom.is_finite(pos.z) then
    return false, path .. ".z must be finite"
  end
  return true, nil
end

local function validate_visual(v, path)
  if type(v) ~= "table" then
    return false, path .. " must be a table"
  end
  local kind = v.kind or v.type
  if not is_nonempty_str(kind) or not VALID_VISUAL_KINDS[kind] then
    return false, path .. ".kind invalid: " .. tostring(kind)
  end
  local space = v.space
  if not is_nonempty_str(space) or not VALID_SPACES[space] then
    return false, path .. ".space must be 'screen' or 'world'"
  end

  if v.duration ~= nil and (not Geom.is_finite(v.duration) or v.duration < 0) then
    return false, path .. ".duration must be a finite number >= 0"
  end
  if v.radius ~= nil and (not Geom.is_finite(v.radius) or v.radius <= 0) then
    return false, path .. ".radius must be a finite number > 0"
  end
  if v.inner_r ~= nil then
    if not Geom.is_finite(v.inner_r) or v.inner_r < 0 then
      return false, path .. ".inner_r must be a finite number >= 0"
    end
  end
  if v.outer_r ~= nil then
    if not Geom.is_finite(v.outer_r) or v.outer_r <= 0 then
      return false, path .. ".outer_r must be a finite number > 0"
    end
    if v.inner_r ~= nil and v.inner_r >= v.outer_r then
      return false, path .. ".inner_r must be < outer_r"
    end
  end
  if v.length ~= nil and (not Geom.is_finite(v.length) or v.length <= 0) then
    return false, path .. ".length must be a finite number > 0"
  end
  if v.width_rad ~= nil and (not Geom.is_finite(v.width_rad) or v.width_rad <= 0 or v.width_rad > TWO_PI) then
    return false, path .. ".width_rad must be finite in (0, 2*pi]"
  end
  if v.arc_rad ~= nil and (not Geom.is_finite(v.arc_rad) or v.arc_rad <= 0 or v.arc_rad > TWO_PI) then
    return false, path .. ".arc_rad must be finite in (0, 2*pi]"
  end
  if v.yaw ~= nil and not Geom.is_finite(v.yaw) then
    return false, path .. ".yaw must be finite"
  end
  if v.verts ~= nil then
    if not is_array(v.verts) or #v.verts < 3 then
      return false, path .. ".verts must be an array with >= 3 points"
    end
    for i = 1, #v.verts do
      local ok, err = validate_pos(v.verts[i], path .. ".verts[" .. i .. "]")
      if not ok then return false, err end
    end
  end
  if v.role ~= nil and type(v.role) ~= "string" then
    return false, path .. ".role must be a string"
  end
  if v.label ~= nil and type(v.label) ~= "string" then
    return false, path .. ".label must be a string"
  end

  if space == "world" then
    if v.source == "timer_only" then
      return false, path .. " cannot use space='world' for timer_only visual"
    end
    if v.confirmed == true and v.position_verified ~= true then
      return false, path .. " unverified world coordinates cannot be marked confirmed=true"
    end
    if v.pos ~= nil then
      local ok_p, perr = validate_pos(v.pos, path .. ".pos")
      if not ok_p then return false, perr end
      if v.position_verified ~= true then
        return false, path .. " static world pos requires position_verified=true"
      end
      if v.position_known == false then
        return false, path .. " cannot set position_known=false with static world pos"
      end
    elseif v.anchor ~= nil then
      if not VALID_ANCHORS[v.anchor] then
        return false, path .. ".anchor invalid: " .. tostring(v.anchor)
      end
    else
      return false, path .. " world visual requires either verified pos or runtime anchor"
    end
  else
    -- Screen-space visuals must not falsely claim confirmed static world coordinates.
    if v.pos ~= nil and v.position_known == false then
      return false, path .. " screen visual with position_known=false must not carry pos"
    end
  end

  return true, nil
end

local function validate_timing(t, path)
  if type(t) == "string" then
    if t == "" then
      return false, path .. " string must be non-empty"
    end
    return true, nil
  end
  if type(t) ~= "table" then
    return false, path .. " must be a table or non-empty string"
  end
  local numeric_keys = { "interval_sec", "first_sec", "warn_sec", "cooldown_sec" }
  for i = 1, #numeric_keys do
    local k = numeric_keys[i]
    if t[k] ~= nil and (not Geom.is_finite(t[k]) or t[k] < 0) then
      return false, path .. "." .. k .. " must be a finite number >= 0"
    end
  end
  return true, nil
end

local function validate_mechanic(m, path)
  if type(m) ~= "table" then
    return false, path .. " must be a table"
  end
  if m.spell_id ~= nil then
    if not is_pos_int(m.spell_id) then
      return false, path .. ".spell_id must be a positive integer or nil"
    end
    if m.spell_id_verified == false then
      return false, path .. ".spell_id marked unverified must be nil"
    end
  end
  if not is_nonempty_str(m.name) then
    return false, path .. ".name must be a non-empty string"
  end
  if not is_array(m.keywords) then
    return false, path .. ".keywords must be an array of lowercase plain strings"
  end
  for i = 1, #m.keywords do
    local kw = m.keywords[i]
    if not is_nonempty_str(kw) then
      return false, path .. ".keywords[" .. i .. "] must be a non-empty string"
    end
    if kw ~= string.lower(kw) then
      return false, path .. ".keywords[" .. i .. "] must be lowercase: " .. kw
    end
    if string.find(kw, "|", 1, true) ~= nil then
      return false, path .. ".keywords[" .. i .. "] must not contain regex pipe '|': " .. kw
    end
  end
  if type(m.description) ~= "string" then
    return false, path .. ".description must be a string"
  end
  local ok_t, terr = validate_timing(m.timing, path .. ".timing")
  if not ok_t then
    return false, terr
  end
  if not is_array(m.visuals) or #m.visuals == 0 then
    return false, path .. ".visuals must be a non-empty array"
  end
  for i = 1, #m.visuals do
    local ok_v, verr = validate_visual(m.visuals[i], path .. ".visuals[" .. i .. "]")
    if not ok_v then
      return false, verr
    end
  end
  if not Geom.is_finite(m.duration) or m.duration < 0 then
    return false, path .. ".duration must be a finite number >= 0"
  end
  if not is_nonempty_str(m.severity) or not VALID_SEVERITIES[m.severity] then
    return false, path .. ".severity invalid: " .. tostring(m.severity)
  end
  if not Geom.is_finite(m.confidence) or m.confidence < 0 or m.confidence > 1 then
    return false, path .. ".confidence must be a finite number in [0, 1]"
  end
  if not is_nonempty_str(m.data_source) then
    return false, path .. ".data_source must be a non-empty string"
  end
  if not is_nonempty_str(m.version_compat) then
    return false, path .. ".version_compat must be a non-empty string"
  end
  if type(m.experimental) ~= "boolean" then
    return false, path .. ".experimental must be a boolean"
  end
  return true, nil
end

--- Validate a single encounter definition table against the schema.
--- Returns `true, nil` when valid, or `false, reason` when invalid.
function M.validate(def)
  if type(def) ~= "table" then
    return false, "encounter definition must be a table"
  end
  if not is_nonempty_str(def.encounter_id) then
    return false, "encounter_id must be a non-empty string"
  end
  if def.instance_id ~= nil then
    local ti = type(def.instance_id)
    if ti == "number" then
      if not (Geom.is_finite(def.instance_id) and def.instance_id >= 0 and def.instance_id == math.floor(def.instance_id)) then
        return false, "instance_id number must be a non-negative integer or nil"
      end
    elseif ti == "string" then
      if def.instance_id == "" then
        return false, "instance_id string tag must be non-empty"
      end
    else
      return false, "instance_id must be a non-negative integer, non-empty string tag, or nil"
    end
  end
  if not is_nonempty_str(def.instance_type) or not VALID_INSTANCE_TYPES[def.instance_type] then
    return false, "instance_type must be 'raid', 'dungeon', or 'lair'"
  end
  if not is_nonempty_str(def.season) or not VALID_SEASONS[def.season] then
    return false, "season must be 'season2' or 'season3'"
  end
  if not is_nonempty_str(def.name) then
    return false, "name must be a non-empty string"
  end
  if def.instance_name ~= nil and type(def.instance_name) ~= "string" then
    return false, "instance_name must be a string when present"
  end
  if not is_array(def.phases) then
    return false, "phases must be an array"
  end
  for i = 1, #def.phases do
    local ph = def.phases[i]
    if type(ph) == "string" then
      if ph == "" then
        return false, "phases[" .. i .. "] string must be non-empty"
      end
    elseif type(ph) == "table" then
      if not is_nonempty_str(ph.name) and not is_nonempty_str(ph.id) then
        return false, "phases[" .. i .. "] table must have non-empty id or name"
      end
    else
      return false, "phases[" .. i .. "] must be a non-empty string or table"
    end
  end
  if not is_array(def.mechanics) then
    return false, "mechanics must be an array"
  end
  for i = 1, #def.mechanics do
    local ok_m, merr = validate_mechanic(def.mechanics[i], def.encounter_id .. ".mechanics[" .. i .. "]")
    if not ok_m then
      return false, merr
    end
  end
  return true, nil
end

--- Compile an array (or `{ encounters = array }`) of encounter definitions into
--- lookup indices keyed by encounter_id, instance_id, spell_id, and plain lowercase keywords.
--- Returns `(compiled_library, errors_array)`.
function M.compile_library(defs)
  local list = defs
  if type(defs) == "table" and not is_array(defs) and type(defs.encounters) == "table" then
    list = defs.encounters
  end
  local lib = {
    encounters = {},
    by_id = {},
    by_instance_id = {},
    by_instance_name = {},
    by_season = { season2 = {}, season3 = {} },
    by_spell_id = {},
    keyword_index = {},
    valid_count = 0,
    invalid_count = 0,
    mechanic_count = 0,
    errors = {},
  }
  local errors = lib.errors

  if type(list) ~= "table" then
    lib.invalid_count = 1
    errors[#errors + 1] = "encounter library must be an array"
    return lib, errors
  end

  for i = 1, #list do
    local def = list[i]
    local ok, err = M.validate(def)
    if not ok then
      lib.invalid_count = lib.invalid_count + 1
      errors[#errors + 1] = string.format("[%d] %s", i, tostring(err))
    elseif lib.by_id[def.encounter_id] ~= nil then
      lib.invalid_count = lib.invalid_count + 1
      errors[#errors + 1] = string.format("[%d] duplicate encounter_id: %s", i, def.encounter_id)
    else
      lib.valid_count = lib.valid_count + 1
      lib.encounters[#lib.encounters + 1] = def
      lib.by_id[def.encounter_id] = def
      if def.instance_id ~= nil and def.instance_id ~= 0 then
        local bucket = lib.by_instance_id[def.instance_id]
        if not bucket then
          bucket = {}
          lib.by_instance_id[def.instance_id] = bucket
        end
        bucket[#bucket + 1] = def
      end
      if is_nonempty_str(def.instance_name) then
        local key = string.lower(def.instance_name)
        local bucket = lib.by_instance_name[key]
        if not bucket then
          bucket = {}
          lib.by_instance_name[key] = bucket
        end
        bucket[#bucket + 1] = def
      end
      local sbucket = lib.by_season[def.season]
      if sbucket then
        sbucket[#sbucket + 1] = def
      end
      for j = 1, #def.mechanics do
        local mech = def.mechanics[j]
        lib.mechanic_count = lib.mechanic_count + 1
        local entry = {
          encounter = def,
          encounter_id = def.encounter_id,
          instance_name = def.instance_name or def.name,
          season = def.season,
          mechanic = mech,
        }
        if mech.spell_id ~= nil then
          local spb = lib.by_spell_id[mech.spell_id]
          if not spb then
            spb = {}
            lib.by_spell_id[mech.spell_id] = spb
          end
          spb[#spb + 1] = entry
        end
        for k = 1, #mech.keywords do
          lib.keyword_index[#lib.keyword_index + 1] = {
            keyword = mech.keywords[k],
            keyword_len = #mech.keywords[k],
            entry = entry,
          }
        end
      end
    end
  end

  -- Longest keyword first for deterministic, most-specific matching.
  table.sort(lib.keyword_index, function(a, b)
    if a.keyword_len ~= b.keyword_len then
      return a.keyword_len > b.keyword_len
    end
    if a.keyword ~= b.keyword then
      return a.keyword < b.keyword
    end
    if a.entry.encounter_id ~= b.entry.encounter_id then
      return a.entry.encounter_id < b.entry.encounter_id
    end
    return a.entry.mechanic.name < b.entry.mechanic.name
  end)

  return lib, errors
end

return M
