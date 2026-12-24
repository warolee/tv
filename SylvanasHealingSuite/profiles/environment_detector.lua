--[[ SylvanasHealingSuite — profiles/environment_detector.lua
     Automatic Mythic+ vs Raid environment identification and dual-season
     (Season 2 12.1.7 Live / Season 3 12.2.0 PTR) instance matcher.
     Uses adapter:get_instance_context() and normalized group roster size
     only (no global game-client references, no boss-mod globals, no casts,
     no hardcoded specialization spell IDs).
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Config = require("core/config")
local Util = require("core/util")

local M = {}

local SOLO_FALLBACK_CONFIDENCE = 0.45
local MIN_SUBSTRING_LEN = 5

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function safe_require_dataset(module_path)
  local ok, data = pcall(require, module_path)
  if ok and type(data) == "table" then
    return data
  end
  return {}
end

local function normalize_name(name)
  if type(name) ~= "string" then
    return ""
  end
  local s = string.lower(name)
  s = string.gsub(s, "^%s+", "")
  s = string.gsub(s, "%s+$", "")
  s = string.gsub(s, "%s+", " ")
  return s
end

local function get_roster_size(roster)
  if type(roster) ~= "table" then
    return 0
  end
  if is_finite(roster.total_members) and roster.total_members >= 0 then
    return math.floor(roster.total_members)
  end
  if is_finite(roster.size) and roster.size >= 0 then
    return math.floor(roster.size)
  end
  if type(roster.members) == "table" then
    return #roster.members
  end
  return 0
end

local function index_encounters(raw_list, default_season)
  local by_key = {}
  local ordered = {}
  if type(raw_list) ~= "table" then
    return { by_key = by_key, list = ordered }
  end

  for i = 1, #raw_list do
    local enc = raw_list[i]
    if type(enc) == "table" then
      local inst_name = (type(enc.instance_name) == "string" and enc.instance_name ~= "") and enc.instance_name or ""
      local key = normalize_name(inst_name)
      if key ~= "" then
        local entry = by_key[key]
        if entry == nil then
          local season = (type(enc.season) == "string" and enc.season ~= "") and enc.season or default_season
          local first_mech = (type(enc.mechanics) == "table") and enc.mechanics[1] or nil
          entry = {
            key = key,
            instance_name = inst_name,
            instance_type = (type(enc.instance_type) == "string" and enc.instance_type ~= "") and enc.instance_type or "unknown",
            season = season,
            experimental = (season == "season3") or (type(first_mech) == "table" and first_mech.experimental == true),
            data_source = (type(first_mech) == "table" and type(first_mech.data_source) == "string") and first_mech.data_source or "",
            version_compat = (type(first_mech) == "table" and type(first_mech.version_compat) == "string") and first_mech.version_compat or "",
            encounter_count = 0,
            bosses = {},
            phases = {},
          }
          by_key[key] = entry
          ordered[#ordered + 1] = entry
        end
        entry.encounter_count = entry.encounter_count + 1
        if type(enc.name) == "string" and enc.name ~= "" then
          entry.bosses[#entry.bosses + 1] = enc.name
        end
        if type(enc.phases) == "table" then
          for pi = 1, #enc.phases do
            if type(enc.phases[pi]) == "string" and #entry.phases < 16 then
              entry.phases[#entry.phases + 1] = enc.phases[pi]
            end
          end
        end
      end
    end
  end

  table.sort(ordered, function(a, b)
    if a.key ~= b.key then
      return a.key < b.key
    end
    return a.season < b.season
  end)

  return { by_key = by_key, list = ordered }
end

local function match_in_index(idx, raw_name)
  local norm = normalize_name(raw_name)
  if norm == "" or idx == nil then
    return nil
  end
  local exact = idx.by_key[norm]
  if exact ~= nil then
    return exact
  end
  if #norm < MIN_SUBSTRING_LEN then
    return nil
  end
  local list = idx.list
  for i = 1, #list do
    local entry = list[i]
    if string.find(norm, entry.key, 1, true) ~= nil or string.find(entry.key, norm, 1, true) ~= nil then
      return entry
    end
  end
  return nil
end

local function read_instance_context(adapter)
  local out = {
    map_id = 0,
    map_name = "",
    instance_id = 0,
    instance_name = "",
    instance_type = "",
    difficulty_id = 0,
    difficulty_name = "",
    keystone_level = 0,
    is_mythic_plus = false,
    mythic_scaling = 1.0,
    is_heroic = false,
    is_mythic = false,
    kind = "open_world",
    available = false,
  }
  if adapter == nil or type(adapter.get_instance_context) ~= "function" then
    return out
  end
  local ok, raw = pcall(adapter.get_instance_context, adapter)
  if not ok or type(raw) ~= "table" then
    return out
  end
  out.available = true
  out.map_id = Util.safe_num(raw.map_id, 0)
  out.map_name = (type(raw.map_name) == "string") and raw.map_name or ""
  out.instance_id = Util.safe_num(raw.instance_id, 0)
  out.instance_name = (type(raw.instance_name) == "string") and raw.instance_name or ""
  out.instance_type = (type(raw.instance_type) == "string") and string.lower(raw.instance_type) or ""
  out.difficulty_id = Util.safe_num(raw.difficulty_id, 0)
  out.difficulty_name = (type(raw.difficulty_name) == "string") and raw.difficulty_name or ""
  out.keystone_level = math.max(0, Util.safe_num(raw.keystone_level, 0))
  out.is_mythic_plus = (raw.is_mythic_plus == true) or (out.keystone_level > 0)
  local sc = Util.safe_num(raw.mythic_scaling, 1.0)
  out.mythic_scaling = (sc > 0) and sc or 1.0
  out.is_heroic = (raw.is_heroic == true)
  out.is_mythic = (raw.is_mythic == true)
  if type(raw.kind) == "string" and raw.kind ~= "" then
    out.kind = string.lower(raw.kind)
  end
  return out
end

local function copy_match_summary(entry)
  if entry == nil then
    return nil
  end
  local bosses = {}
  for i = 1, #entry.bosses do
    bosses[i] = entry.bosses[i]
  end
  local phases = {}
  for i = 1, #entry.phases do
    phases[i] = entry.phases[i]
  end
  return {
    instance_name = entry.instance_name,
    instance_type = entry.instance_type,
    season = entry.season,
    experimental = entry.experimental,
    data_source = entry.data_source,
    version_compat = entry.version_compat,
    encounter_count = entry.encounter_count,
    bosses = bosses,
    phases = phases,
  }
end

local function copy_instance_names(idx)
  local out = {}
  for i = 1, #idx.list do
    local e = idx.list[i]
    out[#out + 1] = {
      instance_name = e.instance_name,
      instance_type = e.instance_type,
      season = e.season,
      experimental = e.experimental,
      encounter_count = e.encounter_count,
    }
  end
  return out
end

--- Create a new EnvironmentDetector instance.
--- Optional `opts.s2_encounters` and `opts.s3_encounters` allow isolated injection.
function M.new(opts)
  local o = (type(opts) == "table") and opts or {}
  local s2_raw = (type(o.s2_encounters) == "table") and o.s2_encounters or safe_require_dataset("data/encounters_midnight_s2")
  local s3_raw = (type(o.s3_encounters) == "table") and o.s3_encounters or safe_require_dataset("data/encounters_midnight_s3_ptr")

  local inst = {
    _s2_index = index_encounters(s2_raw, "season2"),
    _s3_index = index_encounters(s3_raw, "season3"),
    _last_detection = nil,
  }

  function inst:reset()
    self._last_detection = nil
  end

  function inst:get_last_detection()
    return self._last_detection
  end

  --- List known instance metadata for `"season2_live"`, `"season3_ptr"`, or `"all"`.
  function inst:get_known_instances(season_mode)
    if season_mode == "season3_ptr" then
      return copy_instance_names(self._s3_index)
    elseif season_mode == "season2_live" then
      return copy_instance_names(self._s2_index)
    end
    local all = copy_instance_names(self._s2_index)
    local s3 = copy_instance_names(self._s3_index)
    for i = 1, #s3 do
      all[#all + 1] = s3[i]
    end
    return all
  end

  --- Match an instance (or fallback map) name against active vs alternate season datasets.
  function inst:match_instance(instance_name, season3_active, map_name)
    local primary_idx = season3_active and self._s3_index or self._s2_index
    local secondary_idx = season3_active and self._s2_index or self._s3_index
    local primary_season = season3_active and "season3_ptr" or "season2_live"
    local secondary_season = season3_active and "season2_live" or "season3_ptr"

    local m = match_in_index(primary_idx, instance_name)
    if m == nil and map_name ~= nil and map_name ~= "" then
      m = match_in_index(primary_idx, map_name)
    end
    if m ~= nil then
      return copy_match_summary(m), primary_season, "active_season"
    end

    m = match_in_index(secondary_idx, instance_name)
    if m == nil and map_name ~= nil and map_name ~= "" then
      m = match_in_index(secondary_idx, map_name)
    end
    if m ~= nil then
      return copy_match_summary(m), secondary_season, "other_season"
    end

    return nil, nil, "unmatched"
  end

  --- Detect active profile (`"mythic_plus"` | `"raid"`), season mode, and instance metadata.
  --- `override_mode` (optional) accepts `"auto" | "mythic_plus" | "raid"`; when nil,
  --- reads `cfg.profileMode`.
  function inst:detect(adapter, roster, cfg, override_mode)
    local s3_active = Config.is_season3_active(cfg)
    local season_mode = s3_active and "season3_ptr" or "season2_live"
    local inst_ctx = read_instance_context(adapter)
    local roster_size = get_roster_size(roster)

    local subgroup_source = (type(roster) == "table" and type(roster.subgroup_source) == "string")
      and roster.subgroup_source or "unknown"
    local connection_source = (type(roster) == "table" and type(roster.connection_source) == "string")
      and roster.connection_source or "unknown"
    local has_native_subgroups = (type(roster) == "table" and roster.has_native_subgroups == true)
    local has_native_connection = (type(roster) == "table" and roster.has_native_connection == true)

    local matched_inst, matched_season, season_match = self:match_instance(
      inst_ctx.instance_name,
      s3_active,
      inst_ctx.map_name
    )

    -- Determine effective mode selection without mutating cfg
    local requested_mode = "auto"
    if override_mode == "mythic_plus" or override_mode == "raid" or override_mode == "auto" then
      requested_mode = override_mode
    elseif type(cfg) == "table" and (cfg.profileMode == "mythic_plus" or cfg.profileMode == "raid" or cfg.profileMode == "auto") then
      requested_mode = cfg.profileMode
    end

    local profile = "mythic_plus"
    local source = "fallback_solo"
    local confidence = SOLO_FALLBACK_CONFIDENCE
    local override_active = false
    local reason = "Open-world/solo fallback to mythic_plus profile."

    if requested_mode == "mythic_plus" or requested_mode == "raid" then
      profile = requested_mode
      source = "manual_override"
      confidence = 1.0
      override_active = true
      reason = "Manual profile override active (" .. requested_mode .. ")."
    elseif inst_ctx.is_mythic_plus or inst_ctx.kind == "mythic_plus" then
      profile = "mythic_plus"
      source = "instance_mythic_plus"
      confidence = (roster_size <= 5) and 0.98 or 0.85
      reason = "Active Mythic+ keystone instance detected."
    elseif inst_ctx.instance_type == "raid" or inst_ctx.kind == "raid" then
      profile = "raid"
      source = "instance_raid"
      confidence = (roster_size > 5) and 0.98 or 0.90
      reason = "Raid instance detected via adapter context."
    elseif roster_size > 5 then
      profile = "raid"
      source = "roster_size_gt_5"
      confidence = 0.85
      reason = "Group roster exceeds 5 members (" .. tostring(roster_size) .. ")."
    elseif inst_ctx.instance_type == "party" or inst_ctx.kind == "dungeon" then
      profile = "mythic_plus"
      source = "instance_party"
      confidence = 0.90
      reason = "5-player dungeon/party instance detected."
    elseif matched_inst ~= nil and matched_inst.instance_type == "raid" then
      profile = "raid"
      source = "encounter_dataset_raid"
      confidence = 0.72
      reason = "Matched raid instance in encounter dataset (" .. matched_inst.instance_name .. ")."
    elseif matched_inst ~= nil and matched_inst.instance_type == "dungeon" then
      profile = "mythic_plus"
      source = "encounter_dataset_dungeon"
      confidence = 0.72
      reason = "Matched dungeon instance in encounter dataset (" .. matched_inst.instance_name .. ")."
    elseif roster_size >= 2 and roster_size <= 5 then
      profile = "mythic_plus"
      source = "roster_size_party"
      confidence = 0.65
      reason = "Party-sized group detected (" .. tostring(roster_size) .. " members)."
    end

    local env_kind = inst_ctx.kind
    if env_kind == "open_world" and matched_inst ~= nil then
      if matched_inst.instance_type == "raid" or matched_inst.instance_type == "dungeon" or matched_inst.instance_type == "lair" then
        env_kind = matched_inst.instance_type
      end
    end

    local updated_at = 0
    if type(roster) == "table" and is_finite(roster.updated_at) then
      updated_at = roster.updated_at
    elseif adapter ~= nil and type(adapter.now) == "function" then
      local ok_n, raw_n = pcall(adapter.now, adapter)
      if ok_n then updated_at = Util.safe_num(raw_n, 0) end
    end

    local result = {
      profile = profile,
      requested_mode = requested_mode,
      override_active = override_active,
      source = source,
      confidence = confidence,
      reason = reason,
      season_mode = season_mode,
      season3_active = s3_active,
      experimental = s3_active or (matched_inst ~= nil and matched_inst.experimental == true),
      environment_kind = env_kind,
      instance_available = inst_ctx.available,
      instance_id = inst_ctx.instance_id,
      instance_name = inst_ctx.instance_name,
      instance_type = inst_ctx.instance_type,
      map_id = inst_ctx.map_id,
      map_name = inst_ctx.map_name,
      difficulty_id = inst_ctx.difficulty_id,
      difficulty_name = inst_ctx.difficulty_name,
      keystone_level = inst_ctx.keystone_level,
      is_mythic_plus = inst_ctx.is_mythic_plus,
      mythic_scaling = inst_ctx.mythic_scaling,
      is_heroic = inst_ctx.is_heroic,
      is_mythic = inst_ctx.is_mythic,
      roster_size = roster_size,
      subgroup_source = subgroup_source,
      connection_source = connection_source,
      has_native_subgroups = has_native_subgroups,
      has_native_connection = has_native_connection,
      matched_instance = matched_inst,
      matched_season = matched_season,
      instance_season_match = season_match,
      season_mismatch = (season_match == "other_season"),
      updated_at = updated_at,
    }
    self._last_detection = result
    return result
  end

  return inst
end

local DEFAULT_DETECTOR = nil

--- Module-level convenience wrapper using a cached read-only detector.
function M.detect(adapter, roster, cfg, override_mode)
  if DEFAULT_DETECTOR == nil then
    DEFAULT_DETECTOR = M.new()
  end
  return DEFAULT_DETECTOR:detect(adapter, roster, cfg, override_mode)
end

return M
