--[[ SylvanasHealingSuite — specs/monk/mistweaver.lua
     Mistweaver Monk Healing Contract v3 Specialization Module.
     Dual-season fidelity:
       - Default: Midnight Season 2 (12.1.7.71586 Live)
       - Feature-flagged: Midnight Season 3 (12.2.0.71601 PTR) via season3_compat.lua
     Models Renewing Mist coverage, Vivify cleave, Enveloping Mist amp,
     Soothing Mist + Vital Expenditure warning, Essence Font non-applicability,
     Sheilun's Gift clouds + Tranquil Tea, Thunder Focus Tea empowerments,
     Yu'lon / Chi-Ji / Celestial Conduit / Master of Harmony vitality pool,
     Jadefire Teachings / Ancient Teachings / Way of the Crane fistweaving,
     Mastery: Gust of Mists + Resplendent Mist, Detox dispel gating,
     Mana Tea efficiency, MID2 2pc/4pc free-kick proc, and MID3 Void Cocoon.
     Strictly informational / manual-control only (manual_control = true).
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Spells = require("specs/monk/spells_mistweaver")
local Season3 = require("specs/monk/season3_compat")
local Talents = require("specs/monk/talents_mistweaver")
local CombatState = require("engine/combat_state")

local M = {}

M.SPEC_KEY = Spells.SPEC_KEY
M.SPEC_NAME = Spells.SPEC_NAME
M.CLASS_ID = Spells.CLASS_ID
M.SPEC_ID = Spells.SPEC_ID
M.ROLE = "healer"
M.CONTRACT_VERSION = 3

M.spell_registry = Spells
M.talent_registry = Talents
M.season_overlay = Season3
M.hot_aura_ids = Spells.HOT_AURA_IDS
M.external_absorb_ids = Spells.EXTERNAL_ABSORB_IDS
M.watched_cooldowns = Spells.WATCHED_COOLDOWNS
M.telemetry_auras = Spells.TELEMETRY_AURAS

M.dispel_capabilities = {
  spell_id = Spells.DISPEL_CAPABILITIES.spell_id,
  improved_talent_id = Spells.DISPEL_CAPABILITIES.improved_talent_id,
  magic = true,
  poison = false,
  disease = false,
  curse = false,
  enrage = false,
  poison_requires_talent = Spells.DISPEL_CAPABILITIES.improved_talent_id,
  disease_requires_talent = Spells.DISPEL_CAPABILITIES.improved_talent_id,
  mass_dispel_spell_id = Spells.DISPEL_CAPABILITIES.mass_dispel_spell_id,
  restoral_spell_id = Spells.DISPEL_CAPABILITIES.restoral_spell_id,
  cooldown = Spells.DISPEL_CAPABILITIES.cooldown,
  mana_pct = Spells.DISPEL_CAPABILITIES.mana_pct,
  resolve = Spells.get_dispel_capabilities,
}

M.config_defaults = {
  enabled = true,
  tierSetOverride = "auto",
  preferApexlessInMPlus = true,
  vitalExpenditureAlert = true,
  renewingMistTargetMPlus = 4,
  renewingMistTargetRaid = 8,
  manaTeaStackThreshold = 10,
  sheilunCloudThreshold = 4,
  lifeCocoonEmergencyPct = 32,
  revivalRaidDeficitPct = 35,
  revivalInjuredCount = 4,
  detoxPriority = true,
  fistweavingEnabled = true,
  coeffOverrides = {},
}

local VALID_TIER_OVERRIDES = {
  auto = true,
  none = true,
  mid1_2pc = true,
  mid1_4pc = true,
  mid2_2pc = true,
  mid2_4pc = true,
  mid3_2pc_ptr = true,
  mid3_4pc_ptr = true,
}

-- Numeric debuff type IDs are NEVER hardcoded; resolved exclusively via adapter:buff_types().

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local NO_METHOD = {}

local function _invoke0(obj, method)
  local fn = obj[method]
  if type(fn) ~= "function" then
    return NO_METHOD
  end
  return fn(obj)
end

local function _invoke1(obj, method, arg)
  local fn = obj[method]
  if type(fn) ~= "function" then
    return NO_METHOD
  end
  return fn(obj, arg)
end

local function _invoke4(obj, method, a1, a2, a3, a4)
  local fn = obj[method]
  if type(fn) ~= "function" then
    return NO_METHOD
  end
  return fn(obj, a1, a2, a3, a4)
end

local function _invoke5(obj, method, a1, a2, a3, a4, a5)
  local fn = obj[method]
  if type(fn) ~= "function" then
    return NO_METHOD
  end
  return fn(obj, a1, a2, a3, a4, a5)
end

local function compare_dispel_candidates(a, b)
  if a.priority ~= b.priority then return a.priority > b.priority end
  return a.hp_pct < b.hp_pct
end

local function is_method(obj, name)
  local ot = type(obj)
  if ot ~= "table" and ot ~= "userdata" then
    return false
  end
  return type(obj[name]) == "function"
end

local function safe_call0(obj, method, fallback)
  local ot = type(obj)
  if ot ~= "table" and ot ~= "userdata" then
    return fallback
  end
  local ok, res = pcall(_invoke0, obj, method)
  if ok and res ~= NO_METHOD then
    return res
  end
  return fallback
end

local function safe_call1(obj, method, arg, fallback)
  local ot = type(obj)
  if ot ~= "table" and ot ~= "userdata" then
    return fallback
  end
  local ok, res = pcall(_invoke1, obj, method, arg)
  if ok and res ~= NO_METHOD then
    return res
  end
  return fallback
end

local _SPEC_CFG_SCRATCH = {}
local _PROFILE_CFG_SCRATCH = {}
local _DEFAULT_MPLUS_PROFILE = {
  emergencyHpPct = 38,
  tankHpPct = 55,
  groupDeficitPct = 28,
  hotTargetCount = 4,
  manaReservePct = 20,
  meleeUptimeTarget = 0.65,
}
local _DEFAULT_RAID_PROFILE = {
  emergencyHpPct = 32,
  tankHpPct = 48,
  groupDeficitPct = 32,
  hotTargetCount = 8,
  manaReservePct = 25,
  meleeUptimeTarget = 0.55,
}

local function get_spec_cfg(cfg)
  local src = nil
  if type(cfg) == "table" then
    if type(cfg.specs) == "table" and type(cfg.specs.monk_mistweaver) == "table" then
      src = cfg.specs.monk_mistweaver
    elseif cfg.tierSetOverride ~= nil or cfg.manaTeaStackThreshold ~= nil then
      src = cfg
    end
  end
  if src == nil then
    return M.config_defaults
  end
  local out = _SPEC_CFG_SCRATCH
  local def = M.config_defaults
  if src.enabled ~= nil then out.enabled = src.enabled else out.enabled = def.enabled end
  if src.tierSetOverride ~= nil then out.tierSetOverride = src.tierSetOverride else out.tierSetOverride = def.tierSetOverride end
  if src.preferApexlessInMPlus ~= nil then out.preferApexlessInMPlus = src.preferApexlessInMPlus else out.preferApexlessInMPlus = def.preferApexlessInMPlus end
  if src.vitalExpenditureAlert ~= nil then out.vitalExpenditureAlert = src.vitalExpenditureAlert else out.vitalExpenditureAlert = def.vitalExpenditureAlert end
  if src.renewingMistTargetMPlus ~= nil then out.renewingMistTargetMPlus = src.renewingMistTargetMPlus else out.renewingMistTargetMPlus = def.renewingMistTargetMPlus end
  if src.renewingMistTargetRaid ~= nil then out.renewingMistTargetRaid = src.renewingMistTargetRaid else out.renewingMistTargetRaid = def.renewingMistTargetRaid end
  if src.manaTeaStackThreshold ~= nil then out.manaTeaStackThreshold = src.manaTeaStackThreshold else out.manaTeaStackThreshold = def.manaTeaStackThreshold end
  if src.sheilunCloudThreshold ~= nil then out.sheilunCloudThreshold = src.sheilunCloudThreshold else out.sheilunCloudThreshold = def.sheilunCloudThreshold end
  if src.lifeCocoonEmergencyPct ~= nil then out.lifeCocoonEmergencyPct = src.lifeCocoonEmergencyPct else out.lifeCocoonEmergencyPct = def.lifeCocoonEmergencyPct end
  if src.revivalRaidDeficitPct ~= nil then out.revivalRaidDeficitPct = src.revivalRaidDeficitPct else out.revivalRaidDeficitPct = def.revivalRaidDeficitPct end
  if src.revivalInjuredCount ~= nil then out.revivalInjuredCount = src.revivalInjuredCount else out.revivalInjuredCount = def.revivalInjuredCount end
  if src.detoxPriority ~= nil then out.detoxPriority = src.detoxPriority else out.detoxPriority = def.detoxPriority end
  if src.fistweavingEnabled ~= nil then out.fistweavingEnabled = src.fistweavingEnabled else out.fistweavingEnabled = def.fistweavingEnabled end
  if src.coeffOverrides ~= nil then out.coeffOverrides = src.coeffOverrides else out.coeffOverrides = def.coeffOverrides end
  return out
end

local function get_profile_cfg(cfg, ctx)
  local active = "mythic_plus"
  if type(ctx) == "table" and (ctx.active_profile == "mythic_plus" or ctx.active_profile == "raid") then
    active = ctx.active_profile
  elseif type(cfg) == "table" and (cfg.activeProfile == "mythic_plus" or cfg.activeProfile == "raid") then
    active = cfg.activeProfile
  end
  local base = (active == "raid") and _DEFAULT_RAID_PROFILE or _DEFAULT_MPLUS_PROFILE
  local cfg_prof = (type(cfg) == "table" and type(cfg.profiles) == "table" and type(cfg.profiles[active]) == "table")
    and cfg.profiles[active] or nil
  local ctx_prof = (type(ctx) == "table" and type(ctx.profile) == "table") and ctx.profile or nil
  if cfg_prof == nil and ctx_prof == nil then
    return base, active
  end
  local p = _PROFILE_CFG_SCRATCH
  p.emergencyHpPct = (ctx_prof and ctx_prof.emergencyHpPct ~= nil) and ctx_prof.emergencyHpPct
    or (cfg_prof and cfg_prof.emergencyHpPct ~= nil) and cfg_prof.emergencyHpPct or base.emergencyHpPct
  p.tankHpPct = (ctx_prof and ctx_prof.tankHpPct ~= nil) and ctx_prof.tankHpPct
    or (cfg_prof and cfg_prof.tankHpPct ~= nil) and cfg_prof.tankHpPct or base.tankHpPct
  p.groupDeficitPct = (ctx_prof and ctx_prof.groupDeficitPct ~= nil) and ctx_prof.groupDeficitPct
    or (cfg_prof and cfg_prof.groupDeficitPct ~= nil) and cfg_prof.groupDeficitPct or base.groupDeficitPct
  p.hotTargetCount = (ctx_prof and ctx_prof.hotTargetCount ~= nil) and ctx_prof.hotTargetCount
    or (cfg_prof and cfg_prof.hotTargetCount ~= nil) and cfg_prof.hotTargetCount or base.hotTargetCount
  p.manaReservePct = (ctx_prof and ctx_prof.manaReservePct ~= nil) and ctx_prof.manaReservePct
    or (cfg_prof and cfg_prof.manaReservePct ~= nil) and cfg_prof.manaReservePct or base.manaReservePct
  p.meleeUptimeTarget = (ctx_prof and ctx_prof.meleeUptimeTarget ~= nil) and ctx_prof.meleeUptimeTarget
    or (cfg_prof and cfg_prof.meleeUptimeTarget ~= nil) and cfg_prof.meleeUptimeTarget or base.meleeUptimeTarget
  return p, active
end

--- Validate Mistweaver spec configuration table without mutating input.
function M.validate_config(spec_cfg)
  if type(spec_cfg) ~= "table" then
    return false, "spec config must be a table"
  end
  local bool_keys = {
    "enabled",
    "preferApexlessInMPlus",
    "vitalExpenditureAlert",
    "detoxPriority",
    "fistweavingEnabled",
  }
  for i = 1, #bool_keys do
    local k = bool_keys[i]
    if spec_cfg[k] ~= nil and type(spec_cfg[k]) ~= "boolean" then
      return false, k .. " must be a boolean"
    end
  end
  if spec_cfg.tierSetOverride ~= nil and not VALID_TIER_OVERRIDES[spec_cfg.tierSetOverride] then
    return false, "tierSetOverride invalid enum value '" .. tostring(spec_cfg.tierSetOverride) .. "'"
  end
  local num_ranges = {
    renewingMistTargetMPlus = { 1, 5 },
    renewingMistTargetRaid = { 1, 40 },
    manaTeaStackThreshold = { 1, 20 },
    sheilunCloudThreshold = { 1, 10 },
    lifeCocoonEmergencyPct = { 1, 100 },
    revivalRaidDeficitPct = { 1, 100 },
    revivalInjuredCount = { 1, 40 },
  }
  for k, bounds in pairs(num_ranges) do
    local v = spec_cfg[k]
    if v ~= nil then
      if not is_finite(v) or v < bounds[1] or v > bounds[2] then
        return false, string.format("%s must be a finite number between %d and %d", k, bounds[1], bounds[2])
      end
    end
  end
  if spec_cfg.coeffOverrides ~= nil then
    if type(spec_cfg.coeffOverrides) ~= "table" then
      return false, "coeffOverrides must be a table"
    end
    for ok, ov in pairs(spec_cfg.coeffOverrides) do
      if type(ok) ~= "string" or not is_finite(ov) then
        return false, "coeffOverrides[" .. tostring(ok) .. "] must be a finite number under a string key"
      end
    end
  end
  return true, nil
end

local _CACHED_COEFFS_S2, _CACHED_META_S2 = nil, nil
local _CACHED_COEFFS_S3, _CACHED_META_S3, _CACHED_S3_SIG = nil, nil, nil

local _S3_FLAG_NAMES = {
  "pve_healing_tuning_15pct",
  "resplendent_mist_missing_hp_scaling",
  "refreshment_3_stacks",
  "mana_tea_channel_speed_20pct",
  "energizing_brew_40pct",
  "moh_vitality_cap_300pct",
  "moh_purified_spirit_tft_expel",
  "spiritfont_no_transfer",
  "mid3_void_cocoon_2pc",
  "mid3_void_shatter_4pc",
}

local function s3_flags_sig()
  local ff = Season3.FEATURE_FLAGS
  if type(ff) ~= "table" then return 0 end
  local mask = 0
  local bit = 1
  for i = 1, #_S3_FLAG_NAMES do
    if ff[_S3_FLAG_NAMES[i]] == true then
      mask = mask + bit
    end
    bit = bit * 2
  end
  return mask
end

local function has_coeff_overrides(cfg)
  if type(cfg) ~= "table" then return false end
  local sc = (type(cfg.specs) == "table" and type(cfg.specs.monk_mistweaver) == "table") and cfg.specs.monk_mistweaver or nil
  local ov = sc and sc.coeffOverrides or cfg.coeffOverrides
  return type(ov) == "table" and next(ov) ~= nil
end

--- Resolve effective coefficients in strict priority order:
---   1. Season 2 Live defaults (spells_mistweaver.lua)
---   2. Season 3 PTR overlay (season3_compat.lua) — ONLY if Season 3 active
---   3. User coeffOverrides (cfg.specs.monk_mistweaver.coeffOverrides) — always wins
function M.resolve_effective_coefficients(cfg)
  local s3_active = Season3.is_active(cfg)
  if not has_coeff_overrides(cfg) then
    if s3_active then
      local sig = s3_flags_sig()
      if _CACHED_COEFFS_S3 == nil or _CACHED_S3_SIG ~= sig then
        local base = Spells.copy_default_coefficients()
        _CACHED_COEFFS_S3, _CACHED_META_S3 = Season3.apply_coefficients(base, cfg)
        _CACHED_S3_SIG = sig
      end
      return _CACHED_COEFFS_S3, "season3_ptr", _CACHED_META_S3
    else
      if _CACHED_COEFFS_S2 == nil then
        local base = Spells.copy_default_coefficients()
        _CACHED_COEFFS_S2, _CACHED_META_S2 = Season3.apply_coefficients(base, cfg)
      end
      return _CACHED_COEFFS_S2, "season2_live", _CACHED_META_S2
    end
  end
  local base = Spells.copy_default_coefficients()
  local s3_coeffs, s3_meta = Season3.apply_coefficients(base, cfg)
  local final_coeffs, has_override = Spells.apply_coeff_overrides(s3_coeffs, cfg)
  local source = "season2_live"
  if s3_meta.season3_active then
    source = "season3_ptr"
  end
  if has_override then
    source = source .. "+overrides"
  end
  return final_coeffs, source, s3_meta
end

--- Return external/absorb aura IDs appropriate for the active season.
function M.get_external_absorb_ids(cfg)
  local out = {}
  for i = 1, #Spells.EXTERNAL_ABSORB_IDS do
    out[#out + 1] = Spells.EXTERNAL_ABSORB_IDS[i]
  end
  if Season3.is_active(cfg) then
    local ptr_ids = Season3.external_absorb_ids()
    for i = 1, #ptr_ids do
      out[#out + 1] = ptr_ids[i]
    end
  end
  return out
end

local function aura_id_of(a)
  if type(a) ~= "table" then
    return nil
  end
  local sid = a.spell_id or a.buff_id or a.id
  if type(sid) == "number" and sid > 0 then
    return sid
  end
  return nil
end

local function aura_remaining_of(a, now)
  if type(a) ~= "table" then
    return 0
  end
  if is_finite(a.remaining) then
    return math.max(0, a.remaining)
  end
  if is_finite(a.rem) then
    return math.max(0, a.rem)
  end
  if is_finite(a.expiration_time) and is_finite(now) then
    return math.max(0, a.expiration_time - now)
  end
  if is_finite(a.expires) and is_finite(now) then
    return math.max(0, a.expires - now)
  end
  if is_finite(a.duration) and a.duration > 0 then
    return a.duration
  end
  return 0
end

local function aura_stacks_of(a)
  if type(a) ~= "table" then
    return 0
  end
  local s = a.stacks or a.stack or a.count or a.applications
  if is_finite(s) and s >= 0 then
    return math.floor(s)
  end
  return 1
end

local function find_aura(list, id_or_list, now)
  if type(list) ~= "table" then
    return nil, 0, 0
  end
  local kind = type(id_or_list)
  local is_indexed = CombatState.is_indexed_aura_map(list)
  if kind == "number" then
    local direct = list[id_or_list]
    if type(direct) == "table" and aura_id_of(direct) == id_or_list then
      return direct, aura_remaining_of(direct, now), aura_stacks_of(direct)
    end
    if is_indexed then
      return nil, 0, 0
    end
    local n = #list
    if n > 0 then
      for i = 1, n do
        local a = list[i]
        if aura_id_of(a) == id_or_list then
          return a, aura_remaining_of(a, now), aura_stacks_of(a)
        end
      end
      return nil, 0, 0
    end
    for _, a in pairs(list) do
      if aura_id_of(a) == id_or_list then
        return a, aura_remaining_of(a, now), aura_stacks_of(a)
      end
    end
    return nil, 0, 0
  elseif kind == "table" then
    local id_n = #id_or_list
    if id_n == 0 then
      return nil, 0, 0
    end
    for i = 1, id_n do
      local target_id = id_or_list[i]
      if target_id ~= nil then
        local direct = list[target_id]
        if type(direct) == "table" and aura_id_of(direct) == target_id then
          return direct, aura_remaining_of(direct, now), aura_stacks_of(direct)
        end
      end
    end
    if is_indexed then
      return nil, 0, 0
    end
    local n = #list
    if n > 0 then
      for j = 1, n do
        local a = list[j]
        local sid = aura_id_of(a)
        if sid ~= nil then
          for i = 1, id_n do
            if id_or_list[i] == sid then
              return a, aura_remaining_of(a, now), aura_stacks_of(a)
            end
          end
        end
      end
      return nil, 0, 0
    end
    for _, a in pairs(list) do
      local sid = aura_id_of(a)
      if sid ~= nil then
        for i = 1, id_n do
          if id_or_list[i] == sid then
            return a, aura_remaining_of(a, now), aura_stacks_of(a)
          end
        end
      end
    end
    return nil, 0, 0
  end
  return nil, 0, 0
end

--- Return (owned_aura, rem, stacks, cohealer_seen) excluding auras flagged is_mine == false.
local function find_owned_aura(list, id_or_list, now)
  local aura, rem, stacks = find_aura(list, id_or_list, now)
  if aura == nil then
    return nil, 0, 0, false
  end
  if aura.is_mine == false then
    return nil, 0, 0, true
  end
  return aura, rem, stacks, false
end

local function build_buff_type_reverse(adapter)
  local rev = {}
  if type(adapter) ~= "table" and type(adapter) ~= "userdata" then
    return rev
  end
  local ok, bt = pcall(_invoke0, adapter, "buff_types")
  if not ok or bt == NO_METHOD or type(bt) ~= "table" then
    return rev
  end
  for name, val in pairs(bt) do
    if type(name) == "string" and is_finite(val) then
      rev[val] = string.lower(name)
    end
  end
  return rev
end

local function normalize_debuff_type(d, rev_buff_types)
  if type(d) ~= "table" then
    return "unknown"
  end
  if type(d.dispel_type) == "string" and d.dispel_type ~= "" then
    return string.lower(d.dispel_type)
  end
  if type(d.debuff_type) == "string" and d.debuff_type ~= "" then
    return string.lower(d.debuff_type)
  end
  if type(d.type_name) == "string" and d.type_name ~= "" then
    return string.lower(d.type_name)
  end
  if type(d.type) == "string" and d.type ~= "" then
    return string.lower(d.type)
  end
  if type(d.type) == "number" and type(rev_buff_types) == "table" then
    local mapped = rev_buff_types[d.type]
    if mapped then
      return mapped
    end
  end
  return "unknown"
end

local function get_ctx_parts(ctx)
  ctx = type(ctx) == "table" and ctx or {}
  local adapter = ctx.adapter
  local cs = ctx.combat_state or ctx.cs
  local combat = type(ctx.combat) == "table" and ctx.combat or nil
  if adapter == nil and type(cs) == "table" then
    adapter = cs.adapter
  end
  local cfg = ctx.cfg or ctx.config
  local now = 0
  if is_finite(ctx.now) then
    now = ctx.now
  elseif combat ~= nil and is_finite(combat.now) then
    now = combat.now
  elseif type(cs) == "table" and is_finite(cs.now) then
    now = cs.now
  elseif adapter ~= nil then
    local t = safe_call0(adapter, "now", 0)
    if is_finite(t) then
      now = t
    end
  end
  return adapter, cs, cfg, now
end

local function get_player_unit(adapter, cs, ctx)
  if type(ctx) == "table" then
    if ctx.player_unit ~= nil then
      return ctx.player_unit
    end
    local combat = ctx.combat
    if type(combat) == "table" then
      if combat.player_unit ~= nil then
        return combat.player_unit
      end
      if type(combat.player) == "table" and combat.player.unit ~= nil then
        return combat.player.unit
      elseif combat.player ~= nil and type(combat.player) ~= "table" then
        return combat.player
      end
    end
  end
  if type(cs) == "table" then
    if cs.player_unit ~= nil then
      return cs.player_unit
    end
    if type(cs.player) == "table" and cs.player.unit ~= nil then
      return cs.player.unit
    end
  end
  if adapter ~= nil then
    return safe_call0(adapter, "get_local_player", nil)
  end
  return nil
end

local function read_player_buffs(player, cs, ctx)
  if type(ctx) == "table" and type(ctx.combat) == "table" then
    local combat = ctx.combat
    if type(combat.player_buffs) == "table" then return combat.player_buffs end
    if type(combat.buffs) == "table" then return combat.buffs end
    if type(combat.player) == "table" and type(combat.player.buffs) == "table" then return combat.player.buffs end
  end
  if type(cs) == "table" then
    if type(cs.player_buffs) == "table" then return cs.player_buffs end
    if type(cs.player) == "table" and type(cs.player.buffs) == "table" then return cs.player.buffs end
    if type(cs.buffs) == "table" then return cs.buffs end
  end
  if type(ctx) == "table" and type(ctx.player_buffs) == "table" then
    return ctx.player_buffs
  end
  if player ~= nil then
    local b = safe_call0(player, "get_buffs", nil)
    if type(b) == "table" then
      return b
    end
  end
  return {}
end

local function read_mana_state(player, cs, ctx)
  local mana = nil
  local max_mana = nil
  local mana_pct = nil

  local m = nil
  local combat = nil
  if type(ctx) == "table" then
    m = ctx.mana or ctx.mana_model
    combat = type(ctx.combat) == "table" and ctx.combat or nil
  end
  if type(m) == "table" then
    if is_finite(m.mana) then mana = m.mana end
    if is_finite(m.current) then mana = mana or m.current end
    if is_finite(m.max_mana) then max_mana = m.max_mana end
    if is_finite(m.max) then max_mana = max_mana or m.max end
    if is_finite(m.mana_pct) then mana_pct = m.mana_pct end
    if is_finite(m.pct) then mana_pct = mana_pct or m.pct end
  end
  if combat ~= nil then
    if mana == nil and is_finite(combat.mana) then mana = combat.mana end
    if max_mana == nil and is_finite(combat.max_mana) then max_mana = combat.max_mana end
    if mana_pct == nil and is_finite(combat.mana_pct) then mana_pct = combat.mana_pct end
    if type(combat.player) == "table" then
      local p = combat.player
      if mana == nil and is_finite(p.mana) then mana = p.mana end
      if max_mana == nil and is_finite(p.max_mana) then max_mana = p.max_mana end
      if mana_pct == nil and is_finite(p.mana_pct) then mana_pct = p.mana_pct end
    end
  end
  if type(cs) == "table" and type(cs.player) == "table" then
    local p = cs.player
    if mana == nil and is_finite(p.mana) then mana = p.mana end
    if max_mana == nil and is_finite(p.max_mana) then max_mana = p.max_mana end
    if mana_pct == nil and is_finite(p.mana_pct) then mana_pct = p.mana_pct end
  end
  if (mana == nil or max_mana == nil) and player ~= nil then
    local cur = safe_call1(player, "get_power", 0, nil)
    local mx = safe_call1(player, "get_max_power", 0, nil)
    if mana == nil and is_finite(cur) then mana = cur end
    if max_mana == nil and is_finite(mx) then max_mana = mx end
  end
  if mana == nil then mana = 100000 end
  if max_mana == nil or max_mana <= 0 then max_mana = 100000 end
  if mana_pct == nil then
    mana_pct = (mana / max_mana) * 100
  end
  if mana_pct < 0 then mana_pct = 0 end
  if mana_pct > 100 then mana_pct = 100 end
  return mana, max_mana, mana_pct
end

local function read_spell_cd(adapter, cs, spell_id, key, cds_by_id)
  if type(cs) == "table" and type(cs.cooldowns) == "table" then
    local entry = cs.cooldowns[key]
    if entry == nil then
      entry = cs.cooldowns[spell_id]
    end
    if type(entry) == "table" then
      if is_finite(entry.rem) then return math.max(0, entry.rem) end
      if is_finite(entry.remaining) then return math.max(0, entry.remaining) end
      if entry.ready == true then return 0 end
    elseif is_finite(entry) then
      return math.max(0, entry)
    end
  end
  if cds_by_id ~= nil then
    local ce = cds_by_id[spell_id]
    if ce ~= nil and is_finite(ce.remaining_cd) then
      return math.max(0, ce.remaining_cd)
    end
  end
  if adapter ~= nil then
    local rem = safe_call1(adapter, "get_spell_cooldown", spell_id, 0)
    if is_finite(rem) then
      return math.max(0, rem)
    end
  end
  return 0
end

local function read_spell_charges(adapter, cs, spell_id, key, default_max, cds_by_id)
  if type(cs) == "table" and type(cs.cooldowns) == "table" then
    local entry = cs.cooldowns[key]
    if entry == nil then entry = cs.cooldowns[spell_id] end
    if type(entry) == "table" and is_finite(entry.charges) then
      local mx = default_max
      if is_finite(entry.max_charges) then mx = entry.max_charges end
      return entry.charges, mx
    end
  end
  if cds_by_id ~= nil then
    local ce = cds_by_id[spell_id]
    if ce ~= nil and is_finite(ce.charges) then
      local mx = (is_finite(ce.max_charges) and ce.max_charges > 0) and ce.max_charges or default_max
      return ce.charges, mx
    end
  end
  if type(adapter) == "table" or type(adapter) == "userdata" then
    local ok, cur, mx = pcall(_invoke1, adapter, "get_spell_charges", spell_id)
    if ok and cur ~= NO_METHOD and is_finite(cur) then
      local m = default_max
      if is_finite(mx) and mx > 0 then m = mx end
      return cur, m
    end
  end
  local rem = read_spell_cd(adapter, cs, spell_id, key, cds_by_id)
  if rem <= 0.1 then
    return default_max or 1, default_max or 1
  end
  return 0, default_max or 1
end

local function read_rotational_cds_fast(adapter, out)
  local get_cd = adapter.get_spell_cooldown
  out.jfs = get_cd(adapter, Spells.SPELLS.JADEFIRE_STOMP[1])
  out.rsk = get_cd(adapter, Spells.SPELLS.RISING_SUN_KICK[1])
  out.rwk = get_cd(adapter, Spells.SPELLS.RUSHING_WIND_KICK[1])
  out.bok = get_cd(adapter, Spells.SPELLS.BLACKOUT_KICK[1])
end

local _ROT_CDS_SCRATCH = {}

local function read_roster_members(ctx, cs, adapter)
  local roster_tbl = nil
  local raw = nil
  if type(ctx) == "table" then
    if type(ctx.roster) == "table" then
      roster_tbl = ctx.roster
      raw = roster_tbl.members or roster_tbl
    elseif type(ctx.group_state) == "table" then
      if type(ctx.group_state.roster) == "table" then
        roster_tbl = ctx.group_state.roster
        raw = roster_tbl.members or roster_tbl
      elseif type(ctx.group_state.members) == "table" then
        roster_tbl = ctx.group_state
        raw = ctx.group_state.members
      end
    elseif type(ctx.group) == "table" then
      roster_tbl = ctx.group
      raw = roster_tbl.members or roster_tbl
    end
  end
  if raw == nil and type(cs) == "table" and type(cs.roster) == "table" then
    roster_tbl = cs.roster
    raw = roster_tbl.members or roster_tbl
  end
  if raw == nil and (type(adapter) == "table" or type(adapter) == "userdata") then
    local p = safe_call0(adapter, "get_local_player", nil)
    local pos = p and safe_call0(p, "get_position", nil) or nil
    local ok, list = pcall(_invoke5, adapter, "get_ally_list_around", pos, 40, true, true, true)
    if ok and list ~= NO_METHOD and type(list) == "table" then
      raw = list
    end
  end
  if type(raw) ~= "table" then
    return {}
  end

  -- Zero-copy fast path for canonical GroupState rosters (members already normalized with alive & effective_hp_pct)
  if type(roster_tbl) == "table" and type(roster_tbl.by_key) == "table" and type(roster_tbl.members) == "table" and raw == roster_tbl.members then
    local n = #raw
    if n == 0 or (type(raw[1]) == "table" and raw[1].alive ~= nil and raw[1].effective_hp_pct ~= nil) then
      return raw
    end
  end

  local out = {}
  for i = 1, #raw do
    local entry = raw[i]
    if type(entry) == "table" then
      -- Canonical group_model member vs raw mock/game unit
      local is_canonical = (entry.hp_pct ~= nil and entry.unit ~= nil) or (entry.effective_hp_pct ~= nil)
      if is_canonical then
        local hp_pct = is_finite(entry.hp_pct) and entry.hp_pct or 100
        local max_hp = is_finite(entry.max_hp) and entry.max_hp or 1000000
        local hp = is_finite(entry.hp) and entry.hp or (max_hp * hp_pct / 100)
        local alive = (entry.dead ~= true) and (entry.ghost ~= true) and (entry.feigning ~= true) and (entry.connected ~= false)
        local buffs = type(entry.buffs) == "table" and entry.buffs or {}
        if next(buffs) == nil and type(entry.hots) == "table" and next(entry.hots) ~= nil then
          buffs = entry.hots
        end
        local debuffs = type(entry.debuff_list) == "table" and entry.debuff_list
          or (type(entry.debuffs) == "table" and entry.debuffs or {})
        local in_range = entry.in_range
        if in_range == nil then in_range = true end
        local in_los = entry.in_los
        if in_los == nil then in_los = true end
        out[#out + 1] = {
          unit = entry.unit,
          key = entry.key or entry.name or tostring(i),
          name = entry.name or entry.key or ("Ally" .. tostring(i)),
          role = entry.role or "dps",
          hp = hp,
          max_hp = max_hp,
          hp_pct = hp_pct,
          shield = is_finite(entry.shield) and entry.shield or 0,
          incoming_damage = is_finite(entry.incoming_damage) and entry.incoming_damage or 0,
          dist = is_finite(entry.dist) and entry.dist or 0,
          in_range = in_range == true,
          in_los = in_los == true,
          alive = alive,
          buffs = buffs,
          hots = type(entry.hots) == "table" and entry.hots or {},
          debuffs = debuffs,
          dispellable_debuffs = type(entry.dispellable_debuffs) == "table" and entry.dispellable_debuffs or nil,
        }
      else
        local max_hp = safe_call0(entry, "get_max_health", 1000000)
        local hp = safe_call0(entry, "get_health", max_hp)
        if not is_finite(max_hp) or max_hp <= 0 then max_hp = 1000000 end
        if not is_finite(hp) then hp = max_hp end
        local hp_pct = (hp / max_hp) * 100
        local dead = safe_call0(entry, "is_dead", false) == true
        local ghost = safe_call0(entry, "is_ghost", false) == true
        local feigning = safe_call0(entry, "is_feign_death", false) == true
        local role = "dps"
        if adapter ~= nil then
          local r = safe_call1(adapter, "get_unit_role", entry, "dps")
          if type(r) == "string" then role = r end
        end
        local name = safe_call0(entry, "get_name", "Ally" .. tostring(i))
        local buffs = safe_call0(entry, "get_buffs", {})
        local debuffs = safe_call0(entry, "get_debuffs", {})
        out[#out + 1] = {
          unit = entry,
          key = name,
          name = name,
          role = role,
          hp = hp,
          max_hp = max_hp,
          hp_pct = hp_pct,
          shield = safe_call0(entry, "get_total_shield", 0),
          incoming_damage = 0,
          dist = 0,
          in_range = true,
          in_los = true,
          alive = (not dead) and (not ghost) and (not feigning),
          buffs = type(buffs) == "table" and buffs or {},
          hots = {},
          debuffs = type(debuffs) == "table" and debuffs or {},
          dispellable_debuffs = nil,
        }
      end
    end
  end
  return out
end

local function read_melee_enemy(ctx, cs, adapter, player)
  if type(ctx) == "table" and ctx.enemy_target ~= nil then
    local dist = is_finite(ctx.enemy_dist) and ctx.enemy_dist or 5.0
    return ctx.enemy_target, dist <= 6.5, dist <= 12.0, 1
  end
  local combat = (type(ctx) == "table" and type(ctx.combat) == "table") and ctx.combat or nil
  local enemies = nil
  if type(ctx) == "table" and type(ctx.enemies) == "table" then
    enemies = ctx.enemies
  elseif combat ~= nil and type(combat.enemies) == "table" then
    enemies = combat.enemies
  elseif type(cs) == "table" and type(cs.enemies) == "table" then
    enemies = cs.enemies
  elseif type(adapter) == "table" or type(adapter) == "userdata" then
    local pos = (combat and combat.pos) or (type(cs) == "table" and cs.pos) or (player and safe_call0(player, "get_position", nil)) or nil
    local ok, list = pcall(_invoke4, adapter, "get_enemy_list_around", pos, 30, false, false)
    if ok and list ~= NO_METHOD and type(list) == "table" then
      enemies = list
    end
  end
  if type(enemies) ~= "table" or #enemies == 0 then
    return nil, false, false, 0
  end
  local e_n = #enemies
  if combat ~= nil and combat.target ~= nil and combat.target_valid == true and combat.target_hostile == true
      and is_finite(combat.target_dist) and e_n == 1 and enemies[1] == combat.target then
    return combat.target, combat.target_dist <= 6.5, combat.target_dist <= 12.0, 1
  end
  local ppos = (combat and combat.pos) or (type(cs) == "table" and cs.pos) or (player and safe_call0(player, "get_position", nil)) or nil
  local best = enemies[1]
  local best_dist = 999
  for i = 1, e_n do
    local e = enemies[i]
    local d = 999
    if type(e) == "table" and is_finite(e.dist) then
      d = e.dist
    elseif combat ~= nil and e == combat.target and is_finite(combat.target_dist) then
      d = combat.target_dist
    elseif ppos and e ~= nil then
      local epos = safe_call0(e, "get_position", nil)
      if type(epos) == "table" then
        local dx = (epos.x or 0) - (ppos.x or 0)
        local dy = (epos.y or 0) - (ppos.y or 0)
        local dz = (epos.z or 0) - (ppos.z or 0)
        d = math.sqrt(dx * dx + dy * dy + dz * dz)
      end
    end
    if d < best_dist then
      best_dist = d
      best = e
    end
  end
  local target_unit = best
  if type(best) == "table" and best.unit ~= nil then
    target_unit = best.unit
  end
  return target_unit, best_dist <= 6.5, best_dist <= 12.0, e_n
end

local function read_vitality_pool(player_buffs, cs, ctx)
  if type(ctx) == "table" and is_finite(ctx.vitality_pool) then
    return ctx.vitality_pool
  end
  if type(cs) == "table" and is_finite(cs.vitality_pool) then
    return cs.vitality_pool
  end
  local aura, _, stacks = find_aura(player_buffs, Spells.BUFFS.ASPECT_OF_HARMONY, 0)
  if aura then
    if is_finite(aura.value) then return aura.value end
    if is_finite(aura.points) then return aura.points end
    return stacks
  end
  return 0
end

local function read_sheilun_clouds(adapter, player_buffs, cs, ctx, cds_by_id)
  if type(ctx) == "table" and is_finite(ctx.sheilun_clouds) then
    return math.max(0, math.floor(ctx.sheilun_clouds))
  end
  if type(cs) == "table" and is_finite(cs.sheilun_clouds) then
    return math.max(0, math.floor(cs.sheilun_clouds))
  end
  local aura, _, stacks = find_aura(player_buffs, Spells.BUFFS.SHEILUN_CLOUDS, 0)
  if aura then
    return stacks
  end
  if cds_by_id ~= nil then
    local ce = cds_by_id[Spells.SPELLS.SHEILUNS_GIFT[1]]
    if ce ~= nil and is_finite(ce.charges) and ce.charges >= 0 then
      return math.floor(ce.charges)
    end
  end
  if type(adapter) == "table" or type(adapter) == "userdata" then
    local ok, cur = pcall(_invoke1, adapter, "get_spell_charges", Spells.SPELLS.SHEILUNS_GIFT[1])
    if ok and cur ~= NO_METHOD and is_finite(cur) and cur >= 0 then
      return math.floor(cur)
    end
  end
  return 0
end

--- Mana model hooks exported via Healing Contract v3.
M.mana_model_hooks = {
  mana_tea_channel_id = Spells.SPELLS.MANA_TEA[1],
  mana_tea_stack_buff_id = Spells.BUFFS.MANA_TEA_STACKS[1],
  mana_tea_passive_id = Spells.BUFFS.MANA_TEA_PASSIVE[1],
  energizing_brew_talent_id = Spells.TALENTS.ENERGIZING_BREW[1],
  refreshment_talent_id = Spells.TALENTS.REFRESHMENT[1],
  tranquil_tea_talent_id = Spells.TALENTS.TRANQUIL_TEA[1],
  vital_expenditure_talent_id = Spells.TALENTS.VITAL_EXPENDITURE[1],

  estimate_mana_tea_return = function(state, cfg)
    state = type(state) == "table" and state or {}
    local coeffs = M.resolve_effective_coefficients(cfg)
    local stacks = is_finite(state.mana_tea_stacks) and math.max(0, math.floor(state.mana_tea_stacks)) or 0
    local max_mana = is_finite(state.max_mana) and state.max_mana > 0 and state.max_mana or 100000
    local has_eb = state.energizing_brew == true
    local has_tt = state.tranquil_tea == true
    local base_tick = coeffs.mana_tea_tick_sec or 0.50
    local tick_sec = base_tick
    local mana_mult = 1.0
    if has_eb then
      tick_sec = base_tick * (1.0 - (coeffs.energizing_brew_speed_pct or 0.50))
      mana_mult = 1.0 + (coeffs.energizing_brew_mana_bonus or 0.20)
    end
    local per_stack = max_mana * (coeffs.mana_tea_base_mana_restore_pct or 0.03) * mana_mult
    local total_mana = per_stack * stacks
    local channel_sec = tick_sec * stacks
    local clouds = 0
    if has_tt and stacks > 0 then
      clouds = math.min(10, stacks)
    end
    return {
      stacks = stacks,
      tick_sec = tick_sec,
      channel_sec = channel_sec,
      per_stack_mana = per_stack,
      total_mana = total_mana,
      mana_bonus_pct = (mana_mult - 1.0) * 100,
      tranquil_tea_clouds = clouds,
      refreshment_stacks = coeffs.refreshment_mana_tea_stacks or 5,
    }
  end,

  estimate_spell_mana_cost = function(spell_id, max_mana, state, cfg)
    local meta = Spells.SPELL_META[spell_id]
    if not meta or meta.applicable == false then
      return 0
    end
    local mx = is_finite(max_mana) and max_mana > 0 and max_mana or 100000
    local coeffs = M.resolve_effective_coefficients(cfg)
    state = type(state) == "table" and state or {}

    -- MID2 4pc free RSK/RWK proc reduces resource cost by 100%
    if state.mid2_4pc_proc_active == true and (spell_id == 107428 or spell_id == 467307) then
      return 0
    end

    local pct = meta.mana_pct or 0
    if spell_id == 115175 then
      pct = (meta.per_tick_mana_pct or 0.4)
      if state.vital_expenditure == true then
        pct = pct * (1.0 + (coeffs.vital_expenditure_mana_penalty or 2.0))
      end
    end
    return mx * (pct / 100)
  end,

  regen_potential = (function()
    local zero_regen = { mana = 0, pct = 0, label = "Mana Tea (0)" }
    local regen_labels = {}
    for i = 1, 20 do regen_labels[i] = "Mana Tea (" .. tostring(i) .. ")" end
    local regen_out = { mana = 0, pct = 0, label = "" }
    return function(combat, _prev_state, cfg)
      local buffs = nil
      local max_mana = 100000
      if type(combat) == "table" then
        if type(combat.player_buffs) == "table" then
          buffs = combat.player_buffs
        elseif type(combat.buffs) == "table" then
          buffs = combat.buffs
        elseif type(combat.player) == "table" and type(combat.player.buffs) == "table" then
          buffs = combat.player.buffs
        end
        if is_finite(combat.max_mana) and combat.max_mana > 0 then
          max_mana = combat.max_mana
        elseif type(combat.player) == "table" and is_finite(combat.player.max_mana) and combat.player.max_mana > 0 then
          max_mana = combat.player.max_mana
        end
      end
      local _, _, stacks = find_aura(buffs, Spells.BUFFS.MANA_TEA_STACKS, 0)
      if stacks <= 0 then
        return zero_regen
      end
      local coeffs = M.resolve_effective_coefficients(cfg)
      local st_n = math.floor(stacks)
      local per_stack = max_mana * (coeffs.mana_tea_base_mana_restore_pct or 0.03)
      local total = per_stack * st_n
      if not is_finite(total) then total = 0 end
      regen_out.mana = total
      regen_out.pct = (max_mana > 0) and ((total / max_mana) * 100) or 0
      regen_out.label = regen_labels[st_n] or ("Mana Tea (" .. tostring(st_n) .. ")")
      return regen_out
    end
  end)(),
}

M.combat_state_hooks = {
  hot_aura_ids = Spells.HOT_AURA_IDS,
  external_absorb_ids = Spells.EXTERNAL_ABSORB_IDS,
  tracked_buff_ids = Spells.TELEMETRY_AURAS,
  dispel_spell_id = Spells.SPELLS.DETOX[1],
  improved_dispel_talent_id = Spells.TALENTS.IMPROVED_DETOX[1],
  on_spell_cast = nil,
}

M.resource_model = {
  primary = "mana",
  secondary = "mana_tea_stacks",
  special_pools = { "sheilun_clouds", "vitality_pool" },
  mana_pct_costs = {
    [115151] = 1.8,
    [116670] = 3.0,
    [124682] = 3.6,
    [115175] = 0.4, -- per tick
    [399491] = 3.0,
    [115310] = 4.374,
    [388615] = 4.374,
    [116849] = 2.4,
    [322118] = 5.0,
    [325197] = 5.0,
    [115450] = 1.3,
    [107428] = 2.5,
    [467307] = 1.25,
    [101546] = 1.0,
    [388193] = 4.0,
    [443028] = 5.0,
  },
}

--- Compute full Mistweaver diagnostic state for the current tick.
local function make_pooled_diag()
  return {
    rm_coverage = {},
    vivify_cleave_value = {},
    enveloping_mist_state = {},
    soothing_mist_state = {},
    essence_font = {
      applicable = false,
      removed_in = "11.0.0",
      ids = Spells.REMOVED_SPELLS.ESSENCE_FONT.ids,
      note = Spells.REMOVED_SPELLS.ESSENCE_FONT.note,
    },
    sheilun_clouds = {},
    tft_empowerments = {},
    tft_options = {},
    celestials = {},
    fistweaving = {},
    mastery_gust_value = {},
    mana_tea_efficiency = {},
    dispel_candidates = {},
    protection_targets = {},
    encounter_plan = {},
    pre_ramp_window = false,
    warnings = {},
  }
end

local _TFT_OPT_RM = { key = "renewing_mist", spell_id = 115151, effect = "+10s duration (spreads RM cleave)" }
local _TFT_OPT_EM = { key = "enveloping_mist", spell_id = 124682, effect = "Instant cast + immediate burst heal" }
local _TFT_OPT_RWK = { key = "rushing_wind_kick", spell_id = 467307, effect = "Empowered cone burst heal + CDR (replaces RSK)" }
local _TFT_OPT_RSK = { key = "rising_sun_kick", spell_id = 107428, effect = "-9s cooldown (extra fistweaving / Rapid Diffusion)" }
local _TFT_OPT_VC = { key = "void_cocoon_synergy", spell_id = Spells.TIER_SETS.MID3_VOID_COCOON_PTR, effect = "PTR MID3: Zen Pulse -5s TFT CD & Void Cocoon uptime" }

local _POOLED_DIAG = make_pooled_diag()

local function analyze_impl(ctx, pool)
  local adapter, cs, cfg, now = get_ctx_parts(ctx)
  local combat = (type(ctx) == "table" and type(ctx.combat) == "table") and ctx.combat or nil
  local cds_by_id = (type(ctx) == "table" and type(ctx.cooldowns) == "table" and type(ctx.cooldowns.by_id) == "table")
    and ctx.cooldowns.by_id or nil
  local spec_cfg = get_spec_cfg(cfg)
  local profile, active_profile = get_profile_cfg(cfg, ctx)
  local coeffs, coeff_source, s3_meta = M.resolve_effective_coefficients(cfg)
  local s3_active = s3_meta.season3_active == true
  local season_mode = "season2_live"
  if s3_active then
    season_mode = "season3_ptr"
  end

  local player = get_player_unit(adapter, cs, ctx)
  local player_buffs = read_player_buffs(player, cs, ctx)
  local mana, max_mana, mana_pct = read_mana_state(player, cs, ctx)
  local det = Talents.detect(adapter, cs, cfg)
  local tal = det.talents
  local tier_set = det.tier_set
  local dispel_caps = det.dispel_capabilities
  local members = read_roster_members(ctx, cs, adapter)

  -- Analyze group HP, HoT coverage, dispels, and Void Cocoon count
  local alive_count = 0
  local injured_count = 0
  local deficit_sum = 0
  local lowest_member = nil
  local lowest_hp = 101
  local tank_target = nil
  local tank_hp = 101
  local rm_count = 0
  local cohealer_rm_count = 0
  local rm_expiring_count = 0
  local rm_injured_count = 0
  local em_count = 0
  local void_cocoon_count = 0
  local best_rm_target = nil
  local best_rm_score = -1
  local best_vivify_target = nil
  local best_vivify_score = -1
  local best_em_target = nil
  local best_em_score = -1
  local dispel_candidates
  if pool ~= nil then
    dispel_candidates = pool.dispel_candidates
    for di = #dispel_candidates, 1, -1 do dispel_candidates[di] = nil end
  else
    dispel_candidates = {}
  end
  local has_mass_magic = false
  local has_mass_pd = false
  local rev_buff_types = nil

  for i = 1, #members do
    local m = members[i]
    if m.alive then
      alive_count = alive_count + 1
      local hp_pct = m.hp_pct
      local def = math.max(0, 100 - hp_pct)
      deficit_sum = deficit_sum + def
      if hp_pct < 92 then
        injured_count = injured_count + 1
      end
      if m.in_range and m.in_los then
        if hp_pct < lowest_hp then
          lowest_hp = hp_pct
          lowest_member = m
        end
        if m.role == "tank" and hp_pct < tank_hp then
          tank_hp = hp_pct
          tank_target = m
        end
      end

      local rm_aura, rm_rem, _, rm_cohealer = find_owned_aura(m.buffs, Spells.BUFFS.RENEWING_MIST, now)
      if rm_cohealer then
        cohealer_rm_count = cohealer_rm_count + 1
      end
      local em_aura = find_owned_aura(m.buffs, Spells.BUFFS.ENVELOPING_MIST, now)
      if s3_active then
        local vc_aura = find_aura(m.buffs, Spells.TIER_SETS.MID3_VOID_COCOON_PTR, now)
        if vc_aura then
          void_cocoon_count = void_cocoon_count + 1
        end
      end

      local has_rm = rm_aura ~= nil
      if has_rm then
        rm_count = rm_count + 1
        if rm_rem > 0 and rm_rem < 4.0 then
          rm_expiring_count = rm_expiring_count + 1
        end
        if hp_pct < 95 then
          rm_injured_count = rm_injured_count + 1
        end
      end
      if em_aura ~= nil then
        em_count = em_count + 1
      end

      if m.in_range and m.in_los then
        -- Best RM jump/spread target: prefer missing RM or expiring <4s, injured, tank bias
        local rm_score = 0
        if not has_rm then
          rm_score = 100 + def
        elseif rm_rem < 4.0 then
          rm_score = 60 + def + (4.0 - rm_rem) * 5
        end
        if m.role == "tank" then rm_score = rm_score + 10 end
        if rm_score > best_rm_score then
          best_rm_score = rm_score
          best_rm_target = m
        end

        -- Best Vivify target: injured ally (slight bonus if RM missing isn't penalized; primary hit + cleave)
        local viv_score = def
        if m.role == "tank" then viv_score = viv_score + 8 end
        if m.incoming_damage > 0 then viv_score = viv_score + 12 end
        if viv_score > best_vivify_score then
          best_vivify_score = viv_score
          best_vivify_target = m
        end

        -- Best Enveloping Mist target: tank/spike target without EM already active
        local em_score = def
        if m.role == "tank" then em_score = em_score + 20 end
        if m.incoming_damage > 0 then em_score = em_score + 18 end
        if em_aura == nil then em_score = em_score + 25 end
        if em_score > best_em_score then
          best_em_score = em_score
          best_em_target = m
        end

        -- Dispellable debuff inspection
        local debuff_list = m.dispellable_debuffs
        if debuff_list == nil or #debuff_list == 0 then
          debuff_list = (type(m.debuff_list) == "table") and m.debuff_list or m.debuffs
        end
        for j = 1, #debuff_list do
          local d = debuff_list[j]
          if type(d) == "table" and type(d.type) == "number" and rev_buff_types == nil then
            rev_buff_types = build_buff_type_reverse(adapter)
          end
          local dtype = normalize_debuff_type(d, rev_buff_types)
          if dtype == "magic" then has_mass_magic = true end
          if dtype == "poison" or dtype == "disease" then has_mass_pd = true end
          local can_dispel = false
          if dtype == "magic" and dispel_caps.magic then
            can_dispel = true
          elseif dtype == "poison" and dispel_caps.poison then
            can_dispel = true
          elseif dtype == "disease" and dispel_caps.disease then
            can_dispel = true
          end
          if can_dispel then
            local prio = 50
            if dtype == "magic" then prio = 80 end
            if m.role == "tank" then prio = prio + 15 end
            if hp_pct < 60 then prio = prio + 10 end
            dispel_candidates[#dispel_candidates + 1] = {
              unit = m.unit,
              key = m.key,
              name = m.name,
              role = m.role,
              hp_pct = hp_pct,
              debuff_id = aura_id_of(d) or 0,
              debuff_name = (type(d) == "table" and d.name) or dtype,
              debuff_type = dtype,
              priority = prio,
              can_dispel = true,
            }
          end
        end
      end
    end
  end

  if #dispel_candidates > 1 then
    table.sort(dispel_candidates, compare_dispel_candidates)
  end

  local avg_deficit_pct = 0
  local rm_pct = 0
  if alive_count > 0 then
    avg_deficit_pct = deficit_sum / alive_count
    rm_pct = (rm_count / alive_count) * 100
  end

  local rm_target_count = spec_cfg.renewingMistTargetMPlus or 4
  if active_profile == "raid" then
    rm_target_count = spec_cfg.renewingMistTargetRaid or 8
  end
  if rm_target_count > alive_count and alive_count > 0 then
    rm_target_count = alive_count
  end

  local default_rm_max = tal.pool_of_mists and 3 or 2
  local rm_charges, rm_max_charges = read_spell_charges(adapter, cs, Spells.SPELLS.RENEWING_MIST[1], "renewing_mist", default_rm_max, cds_by_id)
  if tal.pool_of_mists and rm_max_charges < 3 then
    rm_max_charges = 3
  end
  local rm_cd_rem = read_spell_cd(adapter, cs, Spells.SPELLS.RENEWING_MIST[1], "renewing_mist", cds_by_id)

  local player_moving
  if pool ~= nil and combat ~= nil and type(combat.moving) == "boolean" then
    player_moving = combat.moving
  elseif (combat ~= nil and combat.moving == true) or (type(cs) == "table" and cs.moving == true) then
    player_moving = true
  elseif player ~= nil then
    player_moving = (safe_call0(player, "is_moving", false) == true)
  else
    player_moving = false
  end

  -- Active player buffs & procs
  local tft_aura, tft_rem = find_aura(player_buffs, Spells.BUFFS.THUNDER_FOCUS_TEA, now)
  local viv_aura, viv_rem = find_aura(player_buffs, Spells.BUFFS.VIVACIOUS_VIVIFICATION, now)
  local zp_proc_aura = find_aura(player_buffs, Spells.BUFFS.ZEN_PULSE_PROC, now)
  local sf_ready_aura = find_aura(player_buffs, Spells.BUFFS.SPIRITFONT_READY, now)
  local sf_active_aura = find_aura(player_buffs, Spells.BUFFS.SPIRITFONT_ACTIVE, now)
  local jft_aura, jft_rem = find_aura(player_buffs, Spells.BUFFS.JADEFIRE_TEACHINGS, now)
  local at_aura, at_rem = find_aura(player_buffs, Spells.BUFFS.ANCIENT_TEACHINGS, now)
  local totm_aura, _, totm_stacks = find_aura(player_buffs, Spells.BUFFS.TEACHINGS_OF_THE_MONASTERY, now)
  local yulon_aura, yulon_rem = find_aura(player_buffs, Spells.BUFFS.INVOKE_YULON, now)
  local chiji_aura, chiji_rem = find_aura(player_buffs, Spells.BUFFS.INVOKE_CHIJI, now)
  local chiji_move_aura = find_aura(player_buffs, Spells.BUFFS.INVOKE_CHIJI_MOVE_CAST, now)
  local chiji_instant_em = (chiji_move_aura ~= nil) or (chiji_aura ~= nil and totm_aura ~= nil and totm_stacks >= 3)
  local conduit_aura, conduit_rem = find_aura(player_buffs, Spells.BUFFS.CELESTIAL_CONDUIT, now)
  local aoh_aura = find_aura(player_buffs, Spells.BUFFS.ASPECT_OF_HARMONY, now)
  local mt_chan_aura = find_aura(player_buffs, Spells.BUFFS.MANA_TEA_CHANNEL, now)
  local _, _, mt_stacks = find_aura(player_buffs, Spells.BUFFS.MANA_TEA_STACKS, now)
  local mid2_proc_aura, mid2_proc_rem = find_aura(player_buffs, Spells.TIER_SETS.MID2_4PC_PROC, now)

  local channeling_soothing = false
  local ch_id = nil
  if pool ~= nil and combat ~= nil and type(combat.active_channel_spell_id) == "number" then
    ch_id = combat.active_channel_spell_id
  elseif combat ~= nil and combat.active_channel_spell_id == Spells.SPELLS.SOOTHING_MIST[1] then
    ch_id = combat.active_channel_spell_id
  elseif player ~= nil then
    ch_id = safe_call0(player, "get_active_channel_spell_id", 0)
  end
  if ch_id == Spells.SPELLS.SOOTHING_MIST[1] then
    channeling_soothing = true
  end
  if not channeling_soothing and find_aura(player_buffs, Spells.BUFFS.SOOTHING_MIST, now) ~= nil then
    channeling_soothing = true
  end

  local vital_exp_warning = nil
  local vital_exp_active = tal.vital_expenditure and channeling_soothing
  if tal.vital_expenditure and spec_cfg.vitalExpenditureAlert ~= false then
    if channeling_soothing then
      vital_exp_warning = "Vital Expenditure active: Soothing Mist heals +300% but costs +200% mana (3.0x per tick)!"
    end
  end

  -- Watched cooldowns reuse ctx.cooldowns.by_id (zero pcall); 4 rotational CDs batched in one pcall
  local lc_cd = read_spell_cd(adapter, cs, Spells.SPELLS.LIFE_COCOON[1], "life_cocoon", cds_by_id)
  local revival_cd = read_spell_cd(adapter, cs, Spells.SPELLS.REVIVAL[1], "revival", cds_by_id)
  local restoral_cd = read_spell_cd(adapter, cs, Spells.SPELLS.RESTORAL[1], "restoral", cds_by_id)
  local detox_cd = read_spell_cd(adapter, cs, Spells.SPELLS.DETOX[1], "detox", cds_by_id)
  local tft_cd = read_spell_cd(adapter, cs, Spells.SPELLS.THUNDER_FOCUS_TEA[1], "thunder_focus_tea", cds_by_id)
  local yulon_cd = read_spell_cd(adapter, cs, Spells.SPELLS.INVOKE_YULON[1], "invoke_yulon", cds_by_id)
  local chiji_cd = read_spell_cd(adapter, cs, Spells.SPELLS.INVOKE_CHIJI[1], "invoke_chiji", cds_by_id)
  local conduit_cd = read_spell_cd(adapter, cs, Spells.SPELLS.CELESTIAL_CONDUIT[1], "celestial_conduit", cds_by_id)
  local unity_cd = read_spell_cd(adapter, cs, Spells.SPELLS.UNITY_WITHIN[1], "unity_within", cds_by_id)
  local zen_pulse_cd = read_spell_cd(adapter, cs, Spells.SPELLS.ZEN_PULSE[1], "zen_pulse", cds_by_id)
  local jfs_cd, rsk_cd, rwk_cd, bok_cd
  local has_cs_cds = (type(cs) == "table" and type(cs.cooldowns) == "table")
  if not has_cs_cds and adapter ~= nil and type(adapter.get_spell_cooldown) == "function"
      and pcall(read_rotational_cds_fast, adapter, _ROT_CDS_SCRATCH) then
    jfs_cd = is_finite(_ROT_CDS_SCRATCH.jfs) and math.max(0, _ROT_CDS_SCRATCH.jfs) or 0
    rsk_cd = is_finite(_ROT_CDS_SCRATCH.rsk) and math.max(0, _ROT_CDS_SCRATCH.rsk) or 0
    rwk_cd = is_finite(_ROT_CDS_SCRATCH.rwk) and math.max(0, _ROT_CDS_SCRATCH.rwk) or 0
    bok_cd = is_finite(_ROT_CDS_SCRATCH.bok) and math.max(0, _ROT_CDS_SCRATCH.bok) or 0
  else
    jfs_cd = read_spell_cd(adapter, cs, Spells.SPELLS.JADEFIRE_STOMP[1], "jadefire_stomp", cds_by_id)
    rsk_cd = read_spell_cd(adapter, cs, Spells.SPELLS.RISING_SUN_KICK[1], "rising_sun_kick", cds_by_id)
    rwk_cd = read_spell_cd(adapter, cs, Spells.SPELLS.RUSHING_WIND_KICK[1], "rushing_wind_kick", cds_by_id)
    bok_cd = read_spell_cd(adapter, cs, Spells.SPELLS.BLACKOUT_KICK[1], "blackout_kick", cds_by_id)
  end

  local mid2_4pc_proc_active = mid2_proc_aura ~= nil
  -- SimC 12.1.7/12.2.0: Rushing Wind Kick (467307) replaces Rising Sun Kick (107428).
  local rsk_ready = (not tal.rushing_wind_kick) and ((rsk_cd <= 0.1) or mid2_4pc_proc_active)
  local rwk_ready = tal.rushing_wind_kick and ((rwk_cd <= 0.1) or mid2_4pc_proc_active)

  local enemy_unit, in_melee, in_rwk_range, enemy_count = read_melee_enemy(ctx, cs, adapter, player)
  local sheilun_clouds = read_sheilun_clouds(adapter, player_buffs, cs, ctx, cds_by_id)
  local vitality_pool = read_vitality_pool(player_buffs, cs, ctx)

  -- TFT empowerment option evaluation (RWK replaces RSK when talented)
  local tft_options
  if pool ~= nil then
    tft_options = pool.tft_options
    for ti = #tft_options, 1, -1 do tft_options[ti] = nil end
    tft_options[1] = _TFT_OPT_RM
    tft_options[2] = _TFT_OPT_EM
    tft_options[3] = tal.rushing_wind_kick and _TFT_OPT_RWK or _TFT_OPT_RSK
    if s3_active and (tier_set.mid3_2pc_ptr or tier_set.mid3_4pc_ptr) then
      tft_options[4] = _TFT_OPT_VC
    end
  else
    tft_options = {
      { key = "renewing_mist", spell_id = 115151, effect = "+10s duration (spreads RM cleave)" },
      { key = "enveloping_mist", spell_id = 124682, effect = "Instant cast + immediate burst heal" },
    }
    if tal.rushing_wind_kick then
      tft_options[#tft_options + 1] = { key = "rushing_wind_kick", spell_id = 467307, effect = "Empowered cone burst heal + CDR (replaces RSK)" }
    else
      tft_options[#tft_options + 1] = { key = "rising_sun_kick", spell_id = 107428, effect = "-9s cooldown (extra fistweaving / Rapid Diffusion)" }
    end
    if s3_active and (tier_set.mid3_2pc_ptr or tier_set.mid3_4pc_ptr) then
      tft_options[#tft_options + 1] = { key = "void_cocoon_synergy", spell_id = Spells.TIER_SETS.MID3_VOID_COCOON_PTR, effect = "PTR MID3: Zen Pulse -5s TFT CD & Void Cocoon uptime" }
    end
  end
  local tft_rec_option = "renewing_mist"
  if lowest_member and lowest_hp <= (profile.tankHpPct or 55) then
    tft_rec_option = "enveloping_mist"
  elseif tal.rushing_wind_kick and (in_rwk_range or in_melee) and rwk_ready then
    tft_rec_option = "rushing_wind_kick"
  elseif (not tal.rushing_wind_kick) and in_melee and rsk_ready then
    tft_rec_option = "rising_sun_kick"
  end

  -- Fistweaving transfer calculations
  local transfer_mult = coeffs.ancient_teachings_base_transfer or 2.50
  if tal.jadefire_teachings or jft_aura ~= nil then
    transfer_mult = coeffs.jadefire_teachings_transfer or 3.20
  end
  local sck_transfer_mult = 0
  if tal.way_of_the_crane then
    sck_transfer_mult = coeffs.way_of_the_crane_transfer or 2.80
  end

  -- Mastery: Gust of Mists + Resplendent Mist
  local gust_target_hp = lowest_member and lowest_hp or 100
  local gust_mult = Season3.resplendent_mist_multiplier(gust_target_hp, coeffs, tal.resplendent_mist)
  local resplendent_mode = "inactive"
  if tal.resplendent_mist then
    if (coeffs.resplendent_mist_missing_hp_scaling or 0) > 0 then
      resplendent_mode = "missing_hp_scaling_ptr"
    else
      resplendent_mode = "proc_chance_live"
    end
  end

  -- Mana Tea efficiency
  local mt_eval = M.mana_model_hooks.estimate_mana_tea_return({
    mana_tea_stacks = mt_stacks,
    max_mana = max_mana,
    energizing_brew = tal.energizing_brew,
    tranquil_tea = tal.tranquil_tea,
  }, cfg)
  local mt_threshold = spec_cfg.manaTeaStackThreshold or 10
  local recommend_drink = (mt_stacks >= mt_threshold) and (mana_pct <= math.max(65, (profile.manaReservePct or 20) + 25))

  -- Enveloping Mist amp (honestly reporting verified SimC base + Mist Wrap + historic ref)
  local em_amp_simc = coeffs.enveloping_mist_amp_base or 0.10
  if tal.mist_wrap then
    em_amp_simc = em_amp_simc + (coeffs.mist_wrap_amp_bonus or 0.10)
  end

  -- Void Cocoon (strictly inactive in Season 2 Live!)
  local void_cocoon = Season3.model_void_cocoon(tier_set, coeffs, cfg, void_cocoon_count, injured_count)

  -- Warnings
  local warnings
  if pool ~= nil then
    warnings = pool.warnings
    for wi = #warnings, 1, -1 do warnings[wi] = nil end
  else
    warnings = {}
  end
  if vital_exp_warning then
    warnings[#warnings + 1] = vital_exp_warning
  end
  if tier_set.warning then
    warnings[#warnings + 1] = tier_set.warning
  end

  local apex_advice = nil
  if active_profile == "mythic_plus" and spec_cfg.preferApexlessInMPlus ~= false and det.has_spiritfont then
    apex_advice = "Spiritfont equipped in M+; config prefers Apexless build for M+ flexibility."
  end

  local use_restoral = tal.restoral and (restoral_cd <= 0.1) and (not has_mass_magic) and has_mass_pd

  local d = (pool ~= nil) and pool or make_pooled_diag()
  d.spec_id = M.SPEC_KEY
  d.season_mode = season_mode
  d.season3_active = s3_active
  d.coeff_source = coeff_source
  d.coefficients = coeffs
  d.active_profile = active_profile
  d.hero_tree = det.hero_tree
  d.apex_mode = det.apex_mode
  d.apex_advice = apex_advice
  d.tier_set = tier_set
  d.mana_pct = mana_pct
  d.mana = mana
  d.max_mana = max_mana
  d.alive_count = alive_count
  d.injured_count = injured_count
  d.avg_deficit_pct = avg_deficit_pct
  d.player_moving = player_moving
  d.lowest_member = lowest_member
  d.tank_target = tank_target
  d.enemy_unit = enemy_unit
  d.enemy_count = enemy_count

  local rmc = d.rm_coverage
  rmc.count = rm_count
  rmc.cohealer_count = cohealer_rm_count
  rmc.total_alive = alive_count
  rmc.pct = rm_pct
  rmc.target_count = rm_target_count
  rmc.deficit_count = math.max(0, rm_target_count - rm_count)
  rmc.expiring_soon_count = rm_expiring_count
  rmc.expiring_threshold_sec = 4.0
  rmc.best_target = best_rm_target
  rmc.best_target_name = best_rm_target and best_rm_target.name or nil
  rmc.charges = rm_charges
  rmc.max_charges = rm_max_charges
  rmc.cooldown_rem = rm_cd_rem
  rmc.capping_charges = (rm_charges >= rm_max_charges)

  local vc = d.vivify_cleave_value
  vc.rm_targets_total = rm_count
  vc.rm_targets_injured = rm_injured_count
  vc.vivacious_ready = viv_aura ~= nil
  vc.vivacious_rem = viv_rem
  vc.zen_pulse_learned = tal.zen_pulse
  vc.zen_pulse_proc_active = zp_proc_aura ~= nil
  vc.zen_pulse_ready = (zp_proc_aura ~= nil) or (tal.zen_pulse and (zen_pulse_cd <= 0.1))
  vc.zen_pulse_cd_rem = zen_pulse_cd
  vc.best_target = best_vivify_target
  vc.best_target_name = best_vivify_target and best_vivify_target.name or nil
  vc.estimated_targets_hit = 1 + rm_injured_count

  local ems = d.enveloping_mist_state
  ems.active_count = em_count
  ems.best_target = best_em_target
  ems.best_target_name = best_em_target and best_em_target.name or nil
  ems.amp_pct = em_amp_simc * 100
  ems.amp_ref_pct = (coeffs.enveloping_mist_amp_ref_pct or 0.30) * 100
  ems.mist_wrap_talent = tal.mist_wrap
  ems.spiritfont_ready = sf_ready_aura ~= nil
  ems.tft_instant_ready = tft_aura ~= nil
  ems.chiji_instant_ready = chiji_instant_em

  local sms = d.soothing_mist_state
  sms.channeling = channeling_soothing
  sms.vital_expenditure_talent = tal.vital_expenditure
  sms.vital_expenditure_active = vital_exp_active
  sms.mana_cost_mult = tal.vital_expenditure and (1.0 + (coeffs.vital_expenditure_mana_penalty or 2.0)) or 1.0
  sms.heal_bonus_pct = tal.vital_expenditure and ((coeffs.vital_expenditure_heal_bonus or 3.0) * 100) or 0
  sms.warning = vital_exp_warning
  sms.spiritfont_active = sf_active_aura ~= nil
  sms.spiritfont_max_targets = coeffs.spiritfont_max_targets or 5
  sms.spiritfont_jumps_on_full_hp = (coeffs.spiritfont_jumps_on_full_hp or 1.0) > 0

  local sc = d.sheilun_clouds
  sc.learned = tal.sheiluns_gift
  sc.stacks = sheilun_clouds
  sc.threshold = spec_cfg.sheilunCloudThreshold or 4
  sc.ready_to_cast = tal.sheiluns_gift and (sheilun_clouds >= (spec_cfg.sheilunCloudThreshold or 4))
  sc.tranquil_tea_talent = tal.tranquil_tea
  sc.cloud_sp_coeff = coeffs.sheilun_cloud_sp_coeff or 4.79504
  sc.estimated_targets = math.min(alive_count, 5)

  local te = d.tft_empowerments
  te.ready = (tft_cd <= 0.1) and (tft_aura == nil)
  te.cooldown_rem = tft_cd
  te.buff_active = tft_aura ~= nil
  te.buff_rem = tft_rem
  te.focused_thunder = tal.focused_thunder
  te.emperors_elixir = tal.emperors_elixir
  te.options = tft_options
  te.recommended_option = tft_rec_option
  te.mid3_void_cocoon_synergy = s3_active and (tier_set.mid3_2pc_ptr or tier_set.mid3_4pc_ptr)

  local cel = d.celestials
  cel.yulon_learned = tal.invoke_yulon
  cel.yulon_ready = tal.invoke_yulon and (yulon_cd <= 0.1) and (yulon_aura == nil)
  cel.yulon_cd_rem = yulon_cd
  cel.yulon_active = yulon_aura ~= nil
  cel.yulon_rem = yulon_rem
  cel.chiji_learned = tal.invoke_chiji
  cel.chiji_ready = tal.invoke_chiji and (chiji_cd <= 0.1) and (chiji_aura == nil)
  cel.chiji_cd_rem = chiji_cd
  cel.chiji_active = chiji_aura ~= nil
  cel.chiji_rem = chiji_rem
  cel.conduit_learned = tal.celestial_conduit
  cel.conduit_ready = tal.celestial_conduit and (conduit_cd <= 0.1) and (conduit_aura == nil)
  cel.conduit_cd_rem = conduit_cd
  cel.conduit_active = conduit_aura ~= nil
  cel.conduit_rem = conduit_rem
  cel.unity_within_ready = tal.unity_within and (unity_cd <= 0.1)
  cel.aspect_of_harmony_active = tal.aspect_of_harmony or (aoh_aura ~= nil)
  cel.vitality_pool = vitality_pool
  cel.vitality_cap_pct = (coeffs.aspect_of_harmony_vitality_cap_pct or 1.0) * 100
  cel.purified_spirit_tft_expel_pct = (coeffs.purified_spirit_tft_expel_pct or 0.0) * 100

  local fw = d.fistweaving
  fw.enabled = spec_cfg.fistweavingEnabled ~= false
  fw.in_melee = in_melee
  fw.in_rwk_range = in_rwk_range
  fw.enemy_count = enemy_count
  fw.jadefire_teachings_talent = tal.jadefire_teachings
  fw.jadefire_teachings_active = (jft_aura ~= nil)
  fw.jadefire_teachings_rem = jft_rem
  fw.ancient_teachings_active = (at_aura ~= nil)
  fw.ancient_teachings_rem = at_rem
  fw.transfer_pct = transfer_mult * 100
  fw.estimated_transfer_mult = transfer_mult
  fw.sck_transfer_pct = sck_transfer_mult * 100
  fw.way_of_the_crane = tal.way_of_the_crane
  fw.totm_stacks = totm_aura and totm_stacks or 0
  fw.jadefire_stomp_ready = tal.jadefire_stomp and (jfs_cd <= 0.1)
  fw.jadefire_stomp_cd_rem = jfs_cd
  fw.rsk_ready = rsk_ready
  fw.rsk_cd_rem = rsk_cd
  fw.rwk_learned = tal.rushing_wind_kick
  fw.rwk_ready = rwk_ready
  fw.rwk_cd_rem = rwk_cd
  fw.bok_ready = bok_cd <= 0.1
  fw.bok_cd_rem = bok_cd
  fw.mid2_4pc_proc_active = mid2_4pc_proc_active
  fw.mid2_4pc_proc_rem = mid2_proc_rem

  local mg = d.mastery_gust_value
  mg.mastery_gust_base_pct = coeffs.mastery_gust_base_pct or 249.48
  mg.gust_sp_coeff = coeffs.gust_sp_coeff or 0.31185
  mg.resplendent_mist_talent = tal.resplendent_mist
  mg.resplendent_mode = resplendent_mode
  mg.best_target_hp_pct = gust_target_hp
  mg.estimated_gust_mult = gust_mult

  d.dispel_candidates = dispel_candidates
  d.dispel_capabilities = dispel_caps
  d.detox_ready = detox_cd <= 0.1
  d.detox_cd_rem = detox_cd
  d.life_cocoon_ready = lc_cd <= 0.1
  d.life_cocoon_cd_rem = lc_cd
  d.revival_ready = revival_cd <= 0.1
  d.revival_cd_rem = revival_cd
  d.restoral_ready = tal.restoral and (restoral_cd <= 0.1)
  d.restoral_cd_rem = restoral_cd
  d.prefer_restoral = use_restoral

  local mte = d.mana_tea_efficiency
  mte.stacks = mt_eval.stacks
  mte.threshold = mt_threshold
  mte.channeling = mt_chan_aura ~= nil
  mte.tick_sec = mt_eval.tick_sec
  mte.channel_sec = mt_eval.channel_sec
  mte.channel_speed_mult = coeffs.mana_tea_channel_speed_mult or 1.0
  mte.energizing_brew_active = tal.energizing_brew
  mte.mana_bonus_pct = mt_eval.mana_bonus_pct
  mte.refreshment_stacks = mt_eval.refreshment_stacks
  mte.tranquil_tea_clouds = mt_eval.tranquil_tea_clouds
  mte.estimated_mana_return = mt_eval.total_mana
  mte.recommend_drink = recommend_drink
  mte.mana_pct = mana_pct

  -- v0.3.0 shared encounter intelligence & protection tracking
  local enc_tbl = (type(ctx) == "table" and type(ctx.encounter) == "table") and ctx.encounter or nil
  local enc_plan = (pool ~= nil and pool.encounter_plan) or {}
  for pi = #enc_plan, 1, -1 do enc_plan[pi] = nil end
  local pre_ramp_window = false
  if enc_tbl ~= nil then
    if enc_tbl.pre_ramp_active == true then
      pre_ramp_window = true
    end
    local src_plan = enc_tbl.cooldown_plan
    if type(src_plan) == "table" then
      for pi = 1, #src_plan do
        enc_plan[pi] = src_plan[pi]
        if type(src_plan[pi]) == "table" and src_plan[pi].status == "pre_ramp" then
          pre_ramp_window = true
        end
      end
    end
    if enc_tbl.next_periodic_damage ~= nil and type(enc_tbl.next_periodic_damage.eta_sec) == "number" and enc_tbl.next_periodic_damage.eta_sec <= 6.0 then
      pre_ramp_window = true
    end
  end
  d.encounter_plan = enc_plan
  d.pre_ramp_window = pre_ramp_window

  local prot_tgts = (pool ~= nil and pool.protection_targets) or {}
  for pi = #prot_tgts, 1, -1 do prot_tgts[pi] = nil end
  local roster_members = (type(ctx) == "table" and type(ctx.roster) == "table" and type(ctx.roster.members) == "table")
    and ctx.roster.members or nil
  if roster_members ~= nil then
    local p_n = 0
    for mi = 1, #roster_members do
      local m = roster_members[mi]
      if type(m) == "table" and type(m.external_absorbs) == "table" and #m.external_absorbs > 0 then
        p_n = p_n + 1
        prot_tgts[p_n] = {
          name = m.name,
          key = m.key,
          count = #m.external_absorbs,
        }
      end
    end
  end
  d.protection_targets = prot_tgts

  d.void_cocoon = void_cocoon
  d.warnings = warnings
  d.talents = det
  return d
end

local function analyze_public_fn(ctx)
  return analyze_impl(ctx, nil)
end

M.analyze = analyze_public_fn

local _EMPTY_WARNINGS = {}
local _MW_CHANNEL_RULES = {
  [115175] = { name = "Soothing Mist", protected = false, allow_instant = true },
  [443028] = { name = "Celestial Conduit", protected = true, allow_instant = false },
  [115294] = { name = "Mana Tea", protected = false, allow_instant = false },
}
local _MW_PROTECTED_CHANNELS = {
  [443028] = true, -- Celestial Conduit
}

local function build_exec_meta(diag, action_id, spell_id, category)
  local cast_type = "target"
  local off_gcd = false
  local is_channel = false
  local protected_channel = false
  local emergency_cancellable = true
  local cast_while_moving = true
  local range_yd = 40.0
  local mana_cost_pct = 0.0
  local emergency = (category == "emergency" or category == "raid_cd")
  local allows_instant_during_channel = false
  local cast_sec = 0.0
  local channel_sec = 0.0
  local free_proc = false

  if action_id == "life_cocoon" then
    off_gcd = false
    mana_cost_pct = 2.4
  elseif action_id == "revival" or action_id == "restoral" then
    cast_type = "self"
    mana_cost_pct = 4.374
  elseif action_id == "detox" then
    mana_cost_pct = 2.6
  elseif action_id == "thunder_focus_tea" then
    cast_type = "self"
    off_gcd = true
  elseif action_id == "invoke_yulon" or action_id == "invoke_chiji" then
    cast_type = "self"
    mana_cost_pct = 5.0
  elseif action_id == "celestial_conduit" then
    cast_type = "self"
    is_channel = true
    protected_channel = true
    emergency_cancellable = false
    channel_sec = 4.0
    cast_while_moving = true
  elseif action_id == "sheiluns_gift" then
    cast_while_moving = false
    cast_sec = 2.0
    mana_cost_pct = 2.5
  elseif action_id == "enveloping_mist" then
    local em = diag.enveloping_mist_state
    local instant = (em and (em.tft_instant_ready == true or em.chiji_instant_ready == true)) == true
    cast_while_moving = instant
    allows_instant_during_channel = instant
    cast_sec = instant and 0.0 or ((em and em.spiritfont_ready) and 1.0 or 2.0)
    mana_cost_pct = 4.8
  elseif action_id == "vivify" then
    local viv = diag.vivify_cleave_value
    local instant = (viv and viv.vivacious_ready == true) == true
    cast_while_moving = instant
    allows_instant_during_channel = instant
    cast_sec = instant and 0.0 or 1.5
    mana_cost_pct = 3.0
  elseif action_id == "renewing_mist" then
    mana_cost_pct = 1.8
  elseif action_id == "mana_tea" then
    cast_type = "self"
    is_channel = true
    cast_while_moving = true
    channel_sec = (diag.mana_tea_efficiency and diag.mana_tea_efficiency.channel_sec) or 2.0
  elseif action_id == "rushing_wind_kick_mid2_proc" or action_id == "rising_sun_kick_mid2_proc" then
    cast_type = "enemy"
    free_proc = true
    range_yd = (action_id == "rushing_wind_kick_mid2_proc") and 15.0 or 5.0
  elseif action_id == "jadefire_stomp" then
    cast_type = "self"
    range_yd = 15.0
    mana_cost_pct = 4.0
  elseif action_id == "rushing_wind_kick" then
    cast_type = "enemy"
    range_yd = 15.0
    mana_cost_pct = 2.0
  elseif action_id == "spinning_crane_kick" then
    cast_type = "enemy"
    is_channel = true
    range_yd = 8.0
    channel_sec = 1.5
  elseif action_id == "rising_sun_kick" or action_id == "blackout_kick" or action_id == "tiger_palm" then
    cast_type = "enemy"
    range_yd = 5.0
  elseif spell_id == 0 then
    cast_type = "self"
  end

  return {
    cast_type = cast_type,
    off_gcd = off_gcd,
    is_channel = is_channel,
    protected_channel = protected_channel,
    emergency_cancellable = emergency_cancellable,
    cast_while_moving = cast_while_moving,
    range_yd = range_yd,
    mana_cost_pct = mana_cost_pct,
    free_proc = free_proc,
    emergency = emergency,
    allows_instant_during_channel = allows_instant_during_channel,
    cast_sec = cast_sec,
    channel_sec = channel_sec,
    channel_spell_rules = _MW_CHANNEL_RULES,
    protected_channel_ids = _MW_PROTECTED_CHANNELS,
  }
end

local function make_rec(diag, rejected, action_id, spell_id, category, priority_tier, target_member, reason_code, reason, confidence)
  local target_obj = nil
  local target_name = nil
  if type(target_member) == "table" and target_member.name ~= nil then
    target_obj = target_member.unit
    target_name = target_member.name
  elseif target_member ~= nil then
    target_obj = target_member
  end
  local compact_diag = {
    season_mode = diag.season_mode,
    season3_active = diag.season3_active,
    coeff_source = diag.coeff_source,
    hero_tree = diag.hero_tree,
    apex_mode = diag.apex_mode,
    tier_set = diag.tier_set.active_label,
    rm_count = diag.rm_coverage.count,
    rm_target = diag.rm_coverage.target_count,
    rm_charges = diag.rm_coverage.charges,
    mana_tea_stacks = diag.mana_tea_efficiency.stacks,
    sheilun_clouds = diag.sheilun_clouds.stacks,
    dispel_count = #diag.dispel_candidates,
    mid2_4pc_proc_active = diag.fistweaving.mid2_4pc_proc_active,
    void_cocoon_active = diag.void_cocoon.active,
    pre_ramp_window = diag.pre_ramp_window == true,
    protection_count = type(diag.protection_targets) == "table" and #diag.protection_targets or 0,
    essence_font_applicable = false,
  }
  local out_warnings = _EMPTY_WARNINGS
  if type(diag.warnings) == "table" and #diag.warnings > 0 then
    out_warnings = {}
    for wi = 1, #diag.warnings do
      out_warnings[wi] = diag.warnings[wi]
    end
  end
  return {
    action_id = action_id,
    spell_id = spell_id,
    spell_name = Spells.NAMES[spell_id] or action_id,
    category = category,
    priority_tier = priority_tier,
    target = target_obj,
    target_name = target_name,
    reason_code = reason_code,
    reason = reason,
    confidence = confidence,
    manual_control = true,
    alternatives_rejected = rejected,
    mistweaver_diag = compact_diag,
    season_mode = diag.season_mode,
    season3_active = diag.season3_active,
    warnings = out_warnings,
    execution_meta = build_exec_meta(diag, action_id, spell_id, category),
  }
end

--- Produce a ranked strictly informational / manual-control recommendation.
--- Priority ladder:
---   1. Emergency Life Cocoon
---   2. Emergency Revival / Restoral
---   3. Detox dangerous dispels (Magic; Poison/Disease w/ Improved Detox; never Curse)
---   4. Free MID2_4PC RSK / RWK proc (1296687)
---   5. Sheilun's Gift burst / Yu'lon / Chi-Ji / Celestial Conduit
---   6. Thunder Focus Tea empowerment (w/ MID3 Void Cocoon note under S3)
---   7. Enveloping Mist (tank / spike / Spiritfont / TFT instant)
---   8. Renewing Mist maintenance (charge cap / coverage / expiring <4s)
---   9. Vivify cleave (preferring Vivacious Vivification / Zen Pulse)
---  10. Mana Tea (stacks >= threshold & mana low)
---  11. Fistweaving damage-to-healing rotation
---  12. Idle / mana-conserve advice
function M.recommend(ctx)
  local _, _, cfg = get_ctx_parts(ctx)
  local spec_cfg = get_spec_cfg(cfg)
  local profile = get_profile_cfg(cfg, ctx)
  local diag
  if type(ctx) == "table" and type(ctx.spec_diag) == "table" and ctx.spec_diag.spec_id == M.SPEC_KEY then
    diag = ctx.spec_diag
  elseif M.analyze ~= analyze_public_fn then
    diag = M.analyze(ctx)
  else
    diag = analyze_impl(ctx, _POOLED_DIAG)
  end
  local rejected = {}

  local function reject(action_id, spell_id, why)
    rejected[#rejected + 1] = { action_id = action_id, spell_id = spell_id, reason = why }
  end

  local lowest = diag.lowest_member
  local tank = diag.tank_target

  -- 1. Emergency Life Cocoon
  local lc_thresh = spec_cfg.lifeCocoonEmergencyPct or 32
  local lc_target = nil
  if lowest and lowest.hp_pct <= lc_thresh then
    lc_target = lowest
  elseif tank and tank.hp_pct <= lc_thresh then
    lc_target = tank
  end
  if lc_target then
    if diag.life_cocoon_ready then
      return make_rec(diag, rejected, "life_cocoon", Spells.SPELLS.LIFE_COCOON[1], "emergency", 1, lc_target,
        "MW_EMERGENCY_LIFE_COCOON",
        string.format("Emergency Life Cocoon on %s (%.1f%% HP <= %d%% threshold); grants %d Mana Tea stacks w/ Refreshment.",
          lc_target.name, lc_target.hp_pct, lc_thresh, diag.mana_tea_efficiency.refreshment_stacks),
        0.96)
    else
      reject("life_cocoon", Spells.SPELLS.LIFE_COCOON[1], "on_cooldown")
    end
  else
    reject("life_cocoon", Spells.SPELLS.LIFE_COCOON[1], "above_threshold")
  end

  -- 2. Emergency Revival / Restoral
  local rev_deficit = spec_cfg.revivalRaidDeficitPct or 35
  local rev_injured = spec_cfg.revivalInjuredCount or 4
  if diag.injured_count >= rev_injured and diag.avg_deficit_pct >= rev_deficit then
    if diag.prefer_restoral and diag.restoral_ready then
      return make_rec(diag, rejected, "restoral", Spells.SPELLS.RESTORAL[1], "raid_cd", 2, nil,
        "MW_EMERGENCY_RESTORAL",
        string.format("Group emergency: %d injured, avg deficit %.1f%% >= %d%% -> Restoral (Poison/Disease mass dispel).",
          diag.injured_count, diag.avg_deficit_pct, rev_deficit),
        0.94)
    elseif diag.revival_ready then
      return make_rec(diag, rejected, "revival", Spells.SPELLS.REVIVAL[1], "raid_cd", 2, nil,
        "MW_EMERGENCY_REVIVAL",
        string.format("Group emergency: %d injured, avg deficit %.1f%% >= %d%% -> Revival (group burst + Magic/Poison/Disease dispel).",
          diag.injured_count, diag.avg_deficit_pct, rev_deficit),
        0.94)
    else
      reject("revival", Spells.SPELLS.REVIVAL[1], "on_cooldown")
    end
  else
    reject("revival", Spells.SPELLS.REVIVAL[1], "below_group_deficit_threshold")
  end

  -- 3. Detox dangerous dispels
  if spec_cfg.detoxPriority ~= false and #diag.dispel_candidates > 0 then
    if diag.detox_ready then
      local top = diag.dispel_candidates[1]
      return make_rec(diag, rejected, "detox", Spells.SPELLS.DETOX[1], "dispel", 3,
        { unit = top.unit, name = top.name },
        "MW_DISPEL_DETOX",
        string.format("Dispel %s (%s) on %s (%.1f%% HP) via Detox.", top.debuff_name, top.debuff_type, top.name, top.hp_pct),
        0.92)
    else
      reject("detox", Spells.SPELLS.DETOX[1], "on_cooldown")
    end
  else
    reject("detox", Spells.SPELLS.DETOX[1], "no_dispellable_debuff")
  end

  -- 4. Free MID2_4PC RSK / RWK proc (1296687)
  local fw = diag.fistweaving
  if fw.mid2_4pc_proc_active then
    if fw.rwk_learned and (fw.in_rwk_range or fw.in_melee) then
      return make_rec(diag, rejected, "rushing_wind_kick_mid2_proc", Spells.SPELLS.RUSHING_WIND_KICK[1], "proc", 4,
        diag.enemy_unit,
        "MW_MID2_4PC_FREE_RWK",
        "Free no-CD MID2 4pc proc (1296687) active -> Rushing Wind Kick (zero mana, +100% heal from 2pc).",
        0.95)
    elseif fw.in_melee and diag.enemy_unit ~= nil then
      return make_rec(diag, rejected, "rising_sun_kick_mid2_proc", Spells.SPELLS.RISING_SUN_KICK[1], "proc", 4,
        diag.enemy_unit,
        "MW_MID2_4PC_FREE_RSK",
        "Free no-CD MID2 4pc proc (1296687) active -> Rising Sun Kick (zero mana, +30% dmg from 2pc).",
        0.95)
    else
      reject("mid2_4pc_free_kick", Spells.SPELLS.RISING_SUN_KICK[1], "no_enemy_target")
    end
  else
    reject("mid2_4pc_free_kick", Spells.SPELLS.RISING_SUN_KICK[1], "proc_inactive")
  end

  -- 5. Major Burst: Sheilun's Gift / Yu'lon / Chi-Ji / Celestial Conduit
  local moving = (diag.player_moving == true)
  local grp_thresh = profile.groupDeficitPct or 28
  if diag.sheilun_clouds.ready_to_cast and diag.injured_count >= 2 then
    if moving then
      reject("sheiluns_gift", Spells.SPELLS.SHEILUNS_GIFT[1], "player_moving_requires_instant")
    else
      local sg_target = diag.vivify_cleave_value.best_target or lowest
      local s3_note = ""
      if diag.void_cocoon.active then
        s3_note = " (PTR MID3: pairs with Zen Pulse for Void Cocoon!)"
      end
      return make_rec(diag, rejected, "sheiluns_gift", Spells.SPELLS.SHEILUNS_GIFT[1], "throughput", 5, sg_target,
        "MW_SHEILUNS_GIFT_BURST",
        string.format("Sheilun's Gift ready with %d/%d clouds for %d injured allies%s.",
          diag.sheilun_clouds.stacks, diag.sheilun_clouds.threshold, diag.injured_count, s3_note),
        0.90)
    end
  else
    reject("sheiluns_gift", Spells.SPELLS.SHEILUNS_GIFT[1], "insufficient_clouds_or_injured")
  end

  if diag.avg_deficit_pct >= grp_thresh or diag.injured_count >= 3 then
    if diag.celestials.conduit_ready then
      return make_rec(diag, rejected, "celestial_conduit", Spells.SPELLS.CELESTIAL_CONDUIT[1], "major_cd", 5, nil,
        "MW_HERO_CELESTIAL_CONDUIT",
        string.format("Conduit of the Celestials burst: avg deficit %.1f%% (%d injured) -> Celestial Conduit.",
          diag.avg_deficit_pct, diag.injured_count),
        0.91)
    elseif diag.celestials.yulon_ready then
      return make_rec(diag, rejected, "invoke_yulon", Spells.SPELLS.INVOKE_YULON[1], "major_cd", 5, nil,
        "MW_CD_INVOKE_YULON",
        string.format("Elevated group deficit %.1f%% (%d injured) -> Invoke Yu'lon, the Jade Serpent.",
          diag.avg_deficit_pct, diag.injured_count),
        0.89)
    elseif diag.celestials.chiji_ready then
      return make_rec(diag, rejected, "invoke_chiji", Spells.SPELLS.INVOKE_CHIJI[1], "major_cd", 5, nil,
        "MW_CD_INVOKE_CHIJI",
        string.format("Elevated group deficit %.1f%% (%d injured) -> Invoke Chi-Ji, the Red Crane.",
          diag.avg_deficit_pct, diag.injured_count),
        0.89)
    else
      reject("major_celestials", Spells.SPELLS.INVOKE_YULON[1], "on_cooldown")
    end
  else
    reject("major_celestials", Spells.SPELLS.INVOKE_YULON[1], "below_group_deficit_threshold")
  end

  -- 6. Thunder Focus Tea empowerment
  local tft = diag.tft_empowerments
  if tft.ready and (diag.injured_count >= 1 or diag.rm_coverage.deficit_count > 0) then
    local extra = ""
    if tft.mid3_void_cocoon_synergy then
      extra = " (PTR MID3: Zen Pulse -5s TFT CD & Void Cocoon burst synergy)"
    elseif diag.celestials.purified_spirit_tft_expel_pct > 0 then
      extra = string.format(" (PTR MoH: expels %.0f%% vitality/2s for 8s)", diag.celestials.purified_spirit_tft_expel_pct)
    end
    return make_rec(diag, rejected, "thunder_focus_tea", Spells.SPELLS.THUNDER_FOCUS_TEA[1], "throughput", 6, nil,
      "MW_THUNDER_FOCUS_TEA",
      string.format("Thunder Focus Tea ready -> empower %s%s.", tft.recommended_option, extra),
      0.86)
  else
    reject("thunder_focus_tea", Spells.SPELLS.THUNDER_FOCUS_TEA[1], "on_cooldown_or_buff_active")
  end

  -- 7. Enveloping Mist (tank / spike / Spiritfont / TFT instant / Chi-Ji instant)
  -- SimC 1260565: Spiritfont reduces EM cast time by -50% (1.0s), NOT instant.
  local em_state = diag.enveloping_mist_state
  local em_target = em_state.best_target
  local tank_thresh = profile.tankHpPct or 55
  local em_instant = (em_state.tft_instant_ready == true) or (em_state.chiji_instant_ready == true)
  local em_needed = false
  if em_target then
    if em_state.spiritfont_ready and em_target.hp_pct < 92 then
      em_needed = true
    elseif em_instant and em_target.hp_pct < 85 then
      em_needed = true
    elseif em_target.role == "tank" and em_target.hp_pct <= tank_thresh then
      em_needed = true
    elseif em_target.hp_pct <= (profile.emergencyHpPct or 38) + 10 then
      em_needed = true
    end
  end
  if em_needed and em_target then
    if moving and not em_instant then
      reject("enveloping_mist", Spells.SPELLS.ENVELOPING_MIST[1], "player_moving_requires_instant")
    else
      local tag = "Enveloping Mist"
      if em_state.tft_instant_ready then tag = "Instant TFT Enveloping Mist"
      elseif em_state.chiji_instant_ready then tag = "Instant Chi-Ji Enveloping Mist"
      elseif em_state.spiritfont_ready then tag = "Spiritfont Enveloping Mist (-50% cast)" end
      return make_rec(diag, rejected, "enveloping_mist", Spells.SPELLS.ENVELOPING_MIST[1], "single_target", 7, em_target,
        "MW_ENVELOPING_MIST",
        string.format("%s on %s (%.1f%% HP, +%.0f%% verified amp).", tag, em_target.name, em_target.hp_pct, em_state.amp_pct),
        0.87)
    end
  else
    reject("enveloping_mist", Spells.SPELLS.ENVELOPING_MIST[1], "no_spike_or_proc_target")
  end

  -- 8. Renewing Mist maintenance (never cap charges / reach coverage / expiring <4s)
  local rm = diag.rm_coverage
  if rm.charges >= 1 and rm.best_target and (rm.capping_charges or rm.deficit_count > 0 or rm.expiring_soon_count > 0) then
    local rm_reason = string.format("Renewing Mist coverage %d/%d (charges %d/%d)",
      rm.count, rm.target_count, rm.charges, rm.max_charges)
    if rm.capping_charges then
      rm_reason = string.format("Avoid capping Renewing Mist charges (%d/%d) -> spread for Vivify cleave",
        rm.charges, rm.max_charges)
    elseif rm.expiring_soon_count > 0 then
      rm_reason = string.format("Renewing Mist expiring (<4s on %d ally) -> maintain cleave coverage", rm.expiring_soon_count)
    end
    return make_rec(diag, rejected, "renewing_mist", Spells.SPELLS.RENEWING_MIST[1], "hot_maintenance", 8, rm.best_target,
      "MW_RENEWING_MIST",
      rm_reason .. " on " .. rm.best_target.name .. ".",
      0.88)
  else
    reject("renewing_mist", Spells.SPELLS.RENEWING_MIST[1], "coverage_satisfied_or_no_charges")
  end

  -- 9. Vivify cleave (preferring Vivacious Vivification / Zen Pulse)
  local viv = diag.vivify_cleave_value
  if viv.best_target and (viv.vivacious_ready and viv.best_target.hp_pct < 92 or (diag.injured_count >= 2 and viv.rm_targets_injured >= 1 and viv.best_target.hp_pct < 82) or viv.best_target.hp_pct < 72) then
    if moving and not viv.vivacious_ready then
      reject("vivify", Spells.SPELLS.VIVIFY[1], "player_moving_requires_instant")
    else
      local reason_code = "MW_VIVIFY_CLEAVE"
      local extra = string.format("cleaving %d injured RM targets", viv.rm_targets_injured)
      if viv.vivacious_ready then
        reason_code = "MW_VIVIFY_VIVACIOUS_INSTANT"
        extra = "instant Vivacious Vivification proc + " .. extra
      end
      if viv.zen_pulse_ready then
        extra = extra .. " (Zen Pulse ready)"
        if diag.void_cocoon.active then
          extra = extra .. " [PTR MID3: Void Cocoon trigger]"
        end
      end
      return make_rec(diag, rejected, "vivify", Spells.SPELLS.VIVIFY[1], "cleave_heal", 9, viv.best_target,
        reason_code,
        string.format("Vivify on %s (%.1f%% HP) — %s.", viv.best_target.name, viv.best_target.hp_pct, extra),
        0.84)
    end
  else
    reject("vivify", Spells.SPELLS.VIVIFY[1], "no_cleave_or_injured_target")
  end

  -- 10. Mana Tea (stacks >= threshold & mana low; SimC 115294 castable while moving at -40% speed)
  local mt = diag.mana_tea_efficiency
  if mt.recommend_drink and not mt.channeling then
    local move_note = moving and " (-40% move speed while channeling)" or ""
    return make_rec(diag, rejected, "mana_tea", Spells.SPELLS.MANA_TEA[1], "mana", 10, nil,
      "MW_MANA_TEA_DRINK",
      string.format("Mana Tea at %d stacks (%.1f%% mana) -> channel %.1fs (%.2fs/stack, ~%.0f mana return)%s.",
        mt.stacks, mt.mana_pct, mt.channel_sec, mt.tick_sec, mt.estimated_mana_return, move_note),
      0.85)
  else
    reject("mana_tea", Spells.SPELLS.MANA_TEA[1], "stacks_below_threshold_or_mana_sufficient")
  end

  -- 11. Fistweaving damage-to-healing rotation
  if fw.enabled and diag.enemy_unit ~= nil then
    if fw.jadefire_stomp_ready and (not fw.jadefire_teachings_active or fw.jadefire_teachings_rem < 3.0) then
      return make_rec(diag, rejected, "jadefire_stomp", Spells.SPELLS.JADEFIRE_STOMP[1], "fistweaving", 11, diag.enemy_unit,
        "MW_FW_JADEFIRE_STOMP",
        string.format("Maintain Jadefire Teachings (%.0f%% dmg->heal transfer) -> Jadefire Stomp.", fw.transfer_pct),
        0.82)
    elseif fw.rwk_learned and fw.rwk_ready and (fw.in_rwk_range or fw.in_melee) then
      return make_rec(diag, rejected, "rushing_wind_kick", Spells.SPELLS.RUSHING_WIND_KICK[1], "fistweaving", 11, diag.enemy_unit,
        "MW_FW_RUSHING_WIND_KICK",
        string.format("Fistweaving cone heal/transfer (%.0f%%) -> Rushing Wind Kick.", fw.transfer_pct),
        0.83)
    elseif fw.rsk_ready and fw.in_melee then
      return make_rec(diag, rejected, "rising_sun_kick", Spells.SPELLS.RISING_SUN_KICK[1], "fistweaving", 11, diag.enemy_unit,
        "MW_FW_RISING_SUN_KICK",
        string.format("Fistweaving priority kick (%.0f%% dmg->heal, triggers Rapid Diffusion/Rising Mist) -> Rising Sun Kick.", fw.transfer_pct),
        0.83)
    elseif fw.bok_ready and fw.in_melee and fw.totm_stacks >= 2 then
      return make_rec(diag, rejected, "blackout_kick", Spells.SPELLS.BLACKOUT_KICK[1], "fistweaving", 11, diag.enemy_unit,
        "MW_FW_BLACKOUT_KICK_TOTM",
        string.format("Consume %d Teachings of the Monastery stacks -> Blackout Kick (RSK reset chance).", fw.totm_stacks),
        0.80)
    elseif fw.way_of_the_crane and fw.enemy_count >= 3 and diag.injured_count >= 1 and fw.in_rwk_range then
      return make_rec(diag, rejected, "spinning_crane_kick", Spells.SPELLS.SPINNING_CRANE_KICK[1], "fistweaving", 11, diag.enemy_unit,
        "MW_FW_SPINNING_CRANE_KICK",
        string.format("Way of the Crane AoE transfer (%.0f%% dmg->heal) vs %d enemies -> Spinning Crane Kick.", fw.sck_transfer_pct, fw.enemy_count),
        0.79)
    elseif fw.in_melee then
      return make_rec(diag, rejected, "tiger_palm", Spells.SPELLS.TIGER_PALM[1], "fistweaving", 11, diag.enemy_unit,
        "MW_FW_TIGER_PALM",
        string.format("Build Teachings of the Monastery (%d stacks) -> Tiger Palm.", fw.totm_stacks),
        0.75)
    else
      reject("fistweaving", Spells.SPELLS.RISING_SUN_KICK[1], "not_in_melee")
    end
  else
    reject("fistweaving", Spells.SPELLS.RISING_SUN_KICK[1], "disabled_or_no_enemy")
  end

  -- 12. Idle / mana-conserve advice
  return make_rec(diag, rejected, "conserve_mana", 0, "idle", 12, nil,
    "MW_IDLE_CONSERVE",
    string.format("Group stable (%d alive, RM %d/%d, %.1f%% mana). Conserve mana or reposition for melee fistweaving.",
      diag.alive_count, rm.count, rm.target_count, diag.mana_pct),
    0.70)
end

--- Build the Healing Contract v3 descriptor registered in specs/init.lua.
function M.build_descriptor(adapter)
  local class_id = M.CLASS_ID
  local spec_id = M.SPEC_ID
  if type(adapter) == "table" or type(adapter) == "userdata" then
    local ok, cids = pcall(_invoke0, adapter, "class_ids")
    if ok and cids ~= NO_METHOD and type(cids) == "table" and is_finite(cids.MONK) then
      class_id = cids.MONK
    end
    local ok_se, se = pcall(_invoke0, adapter, "spec_enum")
    if ok_se and se ~= NO_METHOD and type(se) == "table" and se.get_spec_id_from_enum and se.spec_enum and se.spec_enum.MISTWEAVER_MONK then
      local ok2, id = pcall(se.get_spec_id_from_enum, se.spec_enum.MISTWEAVER_MONK)
      if ok2 and is_finite(id) and id > 0 then
        spec_id = id
      end
    end
  end

  return {
    id = M.SPEC_KEY,
    key = M.SPEC_KEY,
    class_id = class_id,
    spec_id = spec_id,
    spec_name = M.SPEC_NAME,
    role = M.ROLE,
    contract_version = M.CONTRACT_VERSION,
    spell_registry = M.spell_registry,
    talent_registry = M.talent_registry,
    hot_aura_ids = M.hot_aura_ids,
    external_absorb_ids = function(ctx)
      return M.get_external_absorb_ids(type(ctx) == "table" and ctx.cfg or nil)
    end,
    dispel_capabilities = function(ctx)
      local improved = false
      if type(ctx) == "table" then
        local a = ctx.adapter
        if type(a) == "table" or type(a) == "userdata" then
          local id = Spells.TALENTS.IMPROVED_DETOX[1]
          local ok1, r1 = pcall(_invoke1, a, "has_spell", id)
          if ok1 and r1 == true then
            improved = true
          else
            local ok2, r2 = pcall(_invoke1, a, "is_spell_learned", id)
            if ok2 and r2 == true then
              improved = true
            end
          end
        end
        if not improved and (ctx.combat ~= nil or ctx.cfg ~= nil) then
          local ok_t, det = pcall(Talents.detect, ctx.adapter, ctx.combat, ctx.cfg)
          if ok_t and type(det) == "table" and type(det.talents) == "table" then
            improved = det.talents.improved_detox == true
          end
        end
      end
      return Spells.get_dispel_capabilities(improved)
    end,
    watched_cooldowns = M.watched_cooldowns,
    mana_model_hooks = M.mana_model_hooks,
    resource_model = M.resource_model,
    season_overlay = M.season_overlay,
    telemetry_auras = M.telemetry_auras,
    combat_state_hooks = M.combat_state_hooks,
    config_defaults = M.config_defaults,
    validate_config = M.validate_config,
    analyze = M.analyze,
    recommend = M.recommend,
  }
end

return M
