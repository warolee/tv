--[[ SylvanasDPSSuite — specs/rogue/talents_rogue.lua
     Talent, Hero Tree (Deathstalker / Fatebound), and Apex Talent detection
     for Midnight 12.x Rogue. Cached per combat_state frame/out-of-combat. ]]

local Spells = require("specs/rogue/spells_rogue")

local M = {}

M.TALENT_IDS = {
  -- Spec & Class Talents
  SUBTERFUGE          = 108208,
  IMPROVED_GARROTE    = 381632,
  BLINDSIDE           = 111240,
  IMPROVED_AMBUSH     = 381620,
  SHROUDED_SUFFOCATION= 385478,
  CRIMSON_TEMPEST     = 1247227,
  KINGSBANE           = 385627,
  DEATHMARK           = 360194,
  SCENT_OF_BLOOD      = 381799,
  INDISCRIMINATE_CARN = 381802,
  CAUSTIC_SPATTER     = 421975,
  TOXIC_STILETTO      = 1267182,
  RAZOR_WIRE          = 1249802,
  THISTLE_TEA         = 381623,
  AMPLIFYING_POISON   = 381664,
  ATROPHIC_POISON     = 381637,
  DEEPER_STRATAGEM    = 193531,

  -- Hero: Deathstalker
  DEATHSTALKERS_MARK  = 457052,
  DARKEST_NIGHT       = 457058,
  CLEAR_THE_WITNESSES = 1248793,
  MARK_FOR_DEATH      = 1293340,

  -- Hero: Fatebound
  HAND_OF_FATE        = 452536,

  -- Apex: Implacable
  IMPLACABLE_1        = 1265385,
  IMPLACABLE_4        = 1265387,
}

-- Pre-computed deterministic talent scan array to avoid per-tick pairs() and string.lower() allocations.
local TALENT_LIST = {}
for key, sid in pairs(M.TALENT_IDS) do
  TALENT_LIST[#TALENT_LIST + 1] = { field = string.lower(key), id = sid }
end
table.sort(TALENT_LIST, function(a, b) return a.field < b.field end)

local VALID_TIER_OVERRIDES = {
  auto = true,
  none = true,
  mid1_2pc = true,
  mid1_4pc = true,
  mid2_2pc = true,
  mid2_4pc = true,
}

local TALENT_CACHE_TTL_SEC = 2.0
local DEFAULT_GARROTE_COST = 45
local MID1_4PC_GARROTE_COST = 35
local DEFAULT_ENERGY_POWER_TYPE = 3

local function is_finite_positive(v)
  return type(v) == "number" and v == v and v > 0 and v < math.huge
end

local function query_garrote_energy_cost(adapter)
  if type(adapter) ~= "table" or type(adapter.get_spell_resource_cost) ~= "function" then
    return nil
  end
  local energy_pt = DEFAULT_ENERGY_POWER_TYPE
  if type(adapter.power_types) == "function" then
    local ok_pt, pts = pcall(adapter.power_types, adapter)
    if ok_pt and type(pts) == "table" and type(pts.ENERGY) == "number" then
      energy_pt = pts.ENERGY
    end
  end
  local ok_c, cost = pcall(adapter.get_spell_resource_cost, adapter, Spells.SPELLS.GARROTE[1], energy_pt)
  if ok_c and is_finite_positive(cost) then
    return cost
  end
  return nil
end

local function detect_tier_set(combat_state, snap, override, garrote_cost)
  -- Priority 1: Explicit user override
  if override ~= "auto" then
    if override == "none" then
      return { mid1_2pc = false, mid1_4pc = false, mid2_2pc = false, mid2_4pc = false, source = "override" }
    elseif override == "mid1_2pc" then
      return { mid1_2pc = true, mid1_4pc = false, mid2_2pc = false, mid2_4pc = false, source = "override" }
    elseif override == "mid1_4pc" then
      return { mid1_2pc = true, mid1_4pc = true, mid2_2pc = false, mid2_4pc = false, source = "override" }
    elseif override == "mid2_2pc" then
      return { mid1_2pc = false, mid1_4pc = false, mid2_2pc = true, mid2_4pc = false, source = "override" }
    elseif override == "mid2_4pc" then
      return { mid1_2pc = false, mid1_4pc = false, mid2_2pc = true, mid2_4pc = true, source = "override" }
    end
  end

  -- Priority 2: Passive spell / player aura check for verified Midnight tier set IDs
  local ts = Spells.TIER_SETS
  local has_buffs = (snap ~= nil and snap.player ~= nil)
  local m1_2 = combat_state:is_learned(ts.MID1_2PC) or (has_buffs and combat_state:has_buff(snap, ts.MID1_2PC))
  local m1_4 = combat_state:is_learned(ts.MID1_4PC) or (has_buffs and combat_state:has_buff(snap, ts.MID1_4PC))
  local m2_2 = combat_state:is_learned(ts.MID2_2PC) or (has_buffs and combat_state:has_buff(snap, ts.MID2_2PC))
  local m2_4 = combat_state:is_learned(ts.MID2_4PC) or (has_buffs and combat_state:has_buff(snap, ts.MID2_4PC))
  if m1_4 then m1_2 = true end
  if m2_4 then m2_2 = true end
  if m1_2 or m1_4 or m2_2 or m2_4 then
    return {
      mid1_2pc = m1_2 == true,
      mid1_4pc = m1_4 == true,
      mid2_2pc = m2_2 == true,
      mid2_4pc = m2_4 == true,
      source = "passive_aura",
    }
  end

  -- Priority 3: Garrote Energy cost inference (MID1 4pc reduces Garrote from 45 -> 35)
  if garrote_cost ~= nil and garrote_cost <= MID1_4PC_GARROTE_COST then
    return {
      mid1_2pc = true,
      mid1_4pc = true,
      mid2_2pc = false,
      mid2_4pc = false,
      source = "garrote_cost_inference",
    }
  end

  -- Priority 4: No tier set bonus detected
  return {
    mid1_2pc = false,
    mid1_4pc = false,
    mid2_2pc = false,
    mid2_4pc = false,
    source = "none",
  }
end

local function compute_tier_aura_mask(combat_state, snap)
  if not (snap and snap.player) then return 0 end
  local ts = Spells.TIER_SETS
  local mask = 0
  if combat_state:has_buff(snap, ts.MID1_2PC) then mask = mask + 1 end
  if combat_state:has_buff(snap, ts.MID1_4PC) then mask = mask + 2 end
  if combat_state:has_buff(snap, ts.MID2_2PC) then mask = mask + 4 end
  if combat_state:has_buff(snap, ts.MID2_4PC) then mask = mask + 8 end
  return mask
end

function M.detect(combat_state, snap, cfg, adapter)
  local spec_cfg = (cfg and cfg.specs and cfg.specs.rogue_assassination) or nil
  local raw_override = (spec_cfg and spec_cfg.tierSetOverride) or "auto"
  local override = VALID_TIER_OVERRIDES[raw_override] and raw_override or "auto"
  local eff_adapter = adapter or (combat_state and combat_state._adapter) or nil
  local garrote_cost = (override == "auto") and query_garrote_energy_cost(eff_adapter) or nil

  local max_cp = (snap and snap.player and snap.player.max_cp) or 5
  local has_dn_buff = (snap and snap.player and combat_state:has_buff(snap, Spells.BUFFS.DARKEST_NIGHT)) and 1 or 0
  local has_cache = (combat_state ~= nil and type(combat_state.get_talent_cache) == "function")
  local cache_key = nil
  if has_cache then
    local spec_id = (snap and snap.player and snap.player.spec_id) or 0
    local tier_aura_mask = (override == "auto") and compute_tier_aura_mask(combat_state, snap) or 0
    local rev = combat_state._talent_cache_rev or combat_state.talent_revision or 0
    cache_key = "rogue_assa:" .. spec_id .. ":" .. max_cp .. ":" .. has_dn_buff .. ":"
      .. tier_aura_mask .. ":" .. override .. ":" .. (garrote_cost or "nil") .. ":" .. rev
    local cached = combat_state:get_talent_cache(cache_key)
    if type(cached) == "table" then
      return cached
    end
  end

  local t = {}
  for i = 1, #TALENT_LIST do
    local item = TALENT_LIST[i]
    t[item.field] = combat_state:is_learned(item.id)
  end
  -- Fallback heuristics when passive talent IDs differ on some builds:
  if not t.crimson_tempest then
    t.crimson_tempest = combat_state:is_learned(121411)
  end
  if not t.darkest_night and has_dn_buff == 1 then
    t.darkest_night = true
    t.deathstalkers_mark = true
  end
  if t.mark_for_death then
    t.deathstalkers_mark = true
  end

  local hero_tree
  if t.deathstalkers_mark or t.darkest_night or t.clear_the_witnesses then
    hero_tree = "deathstalker"
  elseif t.hand_of_fate then
    hero_tree = "fatebound"
  else
    hero_tree = "fatebound" -- Default Assassination Midnight secondary tree when Deathstalker absent
  end

  local tier_set = detect_tier_set(combat_state, snap, override, garrote_cost)
  t.hero_tree = hero_tree
  t.tier_set = tier_set
  if override ~= "auto" then
    t.garrote_energy_cost = tier_set.mid1_4pc and MID1_4PC_GARROTE_COST or DEFAULT_GARROTE_COST
  elseif garrote_cost ~= nil then
    t.garrote_energy_cost = garrote_cost
  else
    t.garrote_energy_cost = tier_set.mid1_4pc and MID1_4PC_GARROTE_COST or DEFAULT_GARROTE_COST
  end

  -- Rupture base duration scales with max combo points (24s at 5, 28s at 6, 32s at 7)
  t.rupture_base_dur = (max_cp >= 7 and 32) or (max_cp == 6 and 28) or 24

  if has_cache and type(combat_state.set_talent_cache) == "function" then
    combat_state:set_talent_cache(cache_key, t, TALENT_CACHE_TTL_SEC)
  end
  return t
end

return M
