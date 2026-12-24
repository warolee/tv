--[[ SylvanasDPSSuite — engine/defensive_engine.lua
     Spec-agnostic Defensive Recommendation Engine combining health_prediction
     (physical vs magical incoming damage), HP% fallback when health_prediction
     is unavailable, and EncounterEngine raid-damage alerts.
     Supports both generalized `kit.entries` arrays (Contract v2) and legacy
     flat spell-ID maps (`FEINT`, `CLOAK_OF_SHADOWS`, `EVASION`, `CRIMSON_VIAL`). ]]

local M = {}

local DEFAULT_KIT = {
  FEINT            = 1966,
  CLOAK_OF_SHADOWS = 31224,
  EVASION          = 5277,
  CRIMSON_VIAL     = 185311,
}

local function matches_spell_id(val, spell_id)
  if val == spell_id then return true end
  if type(val) == "table" then
    for i = 1, #val do
      if val[i] == spell_id then return true end
    end
  end
  return false
end

local function resolve_id(combat_state, id_or_list)
  if type(id_or_list) == "number" then
    return id_or_list
  end
  if combat_state and type(combat_state.resolve_spell_id) == "function" then
    return combat_state:resolve_spell_id(id_or_list)
  end
  if type(id_or_list) == "table" then
    return id_or_list[1]
  end
  return nil
end

--- Convert a legacy flat defensive kit map into a normalized `{ entries = ... }` table.
---@param flat? table
---@return table
function M.convert_legacy_kit(flat)
  local spells = flat or DEFAULT_KIT
  local entries = {}
  if spells.CLOAK_OF_SHADOWS then
    entries[#entries + 1] = {
      action_id = "cloak_of_shadows",
      spell_id = spells.CLOAK_OF_SHADOWS,
      spell_name = "Cloak of Shadows",
      category = "defensive",
      damage_type = "magic",
      threshold_key = "cloakMagicPct",
      default_threshold = 15,
      hp_threshold_key = "cloakHpPct",
      default_hp_threshold = 60,
      allow_hp_fallback = false,
      reason_code = "DEF_CLOAK_MAGIC_SPIKE",
      confidence = 0.94,
      off_gcd = true,
    }
  end
  if spells.EVASION then
    entries[#entries + 1] = {
      action_id = "evasion",
      spell_id = spells.EVASION,
      spell_name = "Evasion",
      category = "defensive",
      damage_type = "physical",
      threshold_key = "evasionPhysPct",
      default_threshold = 20,
      hp_threshold_key = "evasionHpPct",
      default_hp_threshold = 55,
      allow_hp_fallback = true,
      reason_code = "DEF_EVASION_PHYS_SPIKE",
      fallback_reason_code = "DEF_EVASION_HP_FALLBACK",
      confidence = 0.90,
      off_gcd = true,
    }
  end
  if spells.FEINT then
    entries[#entries + 1] = {
      action_id = "feint",
      spell_id = spells.FEINT,
      spell_name = "Feint",
      category = "defensive",
      damage_type = "raid",
      threshold_key = "feintIncomingPct",
      default_threshold = 20,
      hp_threshold_key = "feintHpPct",
      default_hp_threshold = 75,
      allow_hp_fallback = true,
      skip_if_buff = spells.FEINT,
      resource_type = "energy",
      resource_cost = 35,
      reason_code = "DEF_FEINT_INCOMING_DMG",
      raid_reason_code = "DEF_FEINT_ENCOUNTER_RAID_DMG",
      fallback_reason_code = "DEF_FEINT_HP_FALLBACK",
      confidence = 0.92,
      off_gcd = true,
    }
  end
  if spells.CRIMSON_VIAL then
    entries[#entries + 1] = {
      action_id = "crimson_vial",
      spell_id = spells.CRIMSON_VIAL,
      spell_name = "Crimson Vial",
      category = "defensive",
      damage_type = "heal",
      hp_threshold_key = "crimsonVialHpPct",
      default_hp_threshold = 65,
      resource_type = "energy",
      resource_cost = 20,
      reason_code = "DEF_CRIMSON_VIAL_HP",
      confidence = 0.85,
      off_gcd = false,
    }
  end
  return { entries = entries }
end

local function has_entry_resource(p, entry)
  local cost = entry.resource_cost or 0
  if cost <= 0 then
    return true
  end
  if entry.resource_type == "mana" then
    return (p.mana or 0) >= cost
  end
  return (p.energy or 0) >= cost
end

local function evaluate_entries(adapter, snap, encounter, cfg, dc, combat_state, entries, has_hp_pred, total_inc, phys_inc, mag_inc, inc_pct, phys_pct, mag_pct, hp_pct)
  local p = snap.player
  local raid_soon = encounter and encounter.flags and encounter.flags.raid_damage_soon == true or false

  for i = 1, #entries do
    local entry = entries[i]
    local raw_id = entry.spell_id
    if raw_id == nil then
      raw_id = entry.id
    end
    local sid = resolve_id(combat_state, raw_id)
    local buff_ok = true
    if entry.skip_if_buff ~= nil and combat_state:has_buff(snap, entry.skip_if_buff) then
      buff_ok = false
    end

    if sid and sid > 0 and buff_ok and combat_state:is_learned(sid)
        and adapter:get_spell_cooldown(sid) <= 0.1
        and has_entry_resource(p, entry) then
      local action_id = entry.action_id or entry.name or ("defensive_" .. tostring(sid))
      local spell_name = entry.spell_name or entry.name or action_id
      local category = entry.category or "defensive"
      local off_gcd = (entry.off_gcd == true)
      local base_conf = entry.confidence or 0.90

      if type(entry.condition) == "function" then
        local eval_ctx = {
          snap = snap,
          player = p,
          encounter = encounter,
          config = cfg,
          defensives = dc,
          combat_state = combat_state,
          has_hp_pred = has_hp_pred,
          total_inc = total_inc,
          phys_inc = phys_inc,
          mag_inc = mag_inc,
          inc_pct = inc_pct,
          phys_pct = phys_pct,
          mag_pct = mag_pct,
          hp_pct = hp_pct,
          raid_damage_soon = raid_soon,
          entry = entry,
        }
        local triggered, rcode, rmsg, conf = entry.condition(eval_ctx)
        if triggered then
          return {
            action_id = action_id,
            spell_id = sid,
            spell_name = spell_name,
            category = category,
            target = p.unit,
            reason_code = rcode or entry.reason_code or "DEF_CONDITION",
            reason = rmsg or string.format("%s triggered (HP %.1f%%)", spell_name, hp_pct),
            confidence = conf or base_conf,
            off_gcd = off_gcd,
          }
        end
      else
        local dtype = entry.damage_type or "any"
        local inc_thresh = (entry.threshold_key and dc[entry.threshold_key])
          or entry.incoming_threshold or entry.default_threshold
        local hp_thresh = (entry.hp_threshold_key and dc[entry.hp_threshold_key])
          or entry.hp_threshold or entry.default_hp_threshold
        if dtype == "heal" and hp_thresh == nil then
          hp_thresh = entry.threshold
        elseif dtype ~= "heal" and inc_thresh == nil then
          inc_thresh = entry.threshold
        end

        local triggered = false
        local rcode = entry.reason_code or "DEF_MITIGATION"
        local rmsg = nil

        if dtype == "magic" then
          local hp_fallback = (entry.allow_hp_fallback == true) and (not has_hp_pred) and hp_thresh and (hp_pct <= hp_thresh)
          if (inc_thresh and mag_pct >= inc_thresh)
              or (hp_thresh and hp_pct <= hp_thresh and mag_inc > phys_inc and mag_pct > 5)
              or hp_fallback then
            triggered = true
            if hp_fallback then
              rcode = entry.fallback_reason_code or "DEF_MAGIC_HP_FALLBACK"
              rmsg = string.format("HP %.1f%% <= %d%% threshold (health_prediction unavailable)", hp_pct, hp_thresh)
            else
              rmsg = string.format("Incoming magic damage %.1f%% HP (player HP %.1f%%)", mag_pct, hp_pct)
            end
          end
        elseif dtype == "physical" then
          local hp_fallback = (entry.allow_hp_fallback ~= false) and (not has_hp_pred) and hp_thresh and (hp_pct <= hp_thresh)
          if (inc_thresh and phys_pct >= inc_thresh)
              or (hp_thresh and hp_pct <= hp_thresh and phys_inc >= mag_inc and has_hp_pred)
              or hp_fallback then
            triggered = true
            if not has_hp_pred then
              rcode = entry.fallback_reason_code or "DEF_PHYS_HP_FALLBACK"
              rmsg = string.format("HP %.1f%% <= %d%% threshold (health_prediction unavailable)", hp_pct, hp_thresh)
            else
              rmsg = string.format("Incoming physical damage %.1f%% HP (player HP %.1f%%)", phys_pct, hp_pct)
            end
          end
        elseif dtype == "raid" then
          local hp_fallback = (entry.allow_hp_fallback ~= false) and (not has_hp_pred) and hp_thresh and (hp_pct <= hp_thresh)
          if raid_soon or (inc_thresh and inc_pct >= inc_thresh)
              or (hp_thresh and hp_pct <= hp_thresh and inc_pct >= 8)
              or hp_fallback then
            triggered = true
            if raid_soon then
              rcode = entry.raid_reason_code or "DEF_ENCOUNTER_RAID_DMG"
              rmsg = string.format("Encounter raid-wide AoE damage imminent -> %s mitigation", spell_name)
            elseif hp_fallback then
              rcode = entry.fallback_reason_code or "DEF_RAID_HP_FALLBACK"
              rmsg = string.format("Player HP %.1f%% <= %d%% (health_prediction absent -> %s fallback)", hp_pct, hp_thresh, spell_name)
            else
              rmsg = string.format("Incoming damage %.1f%% HP (HP %.1f%%)", inc_pct, hp_pct)
            end
          end
        elseif dtype == "heal" then
          if hp_thresh and hp_pct <= hp_thresh then
            triggered = true
            rcode = entry.reason_code or "DEF_SELF_HEAL_HP"
            rmsg = string.format("Player HP %.1f%% <= %d%% threshold", hp_pct, hp_thresh)
          end
        else
          local hp_fallback = (entry.allow_hp_fallback ~= false) and (not has_hp_pred) and hp_thresh and (hp_pct <= hp_thresh)
          if (inc_thresh and inc_pct >= inc_thresh)
              or (hp_thresh and hp_pct <= hp_thresh and inc_pct >= 8)
              or hp_fallback then
            triggered = true
            if hp_fallback then
              rcode = entry.fallback_reason_code or "DEF_HP_FALLBACK"
              rmsg = string.format("Player HP %.1f%% <= %d%% (health_prediction unavailable)", hp_pct, hp_thresh)
            else
              rmsg = string.format("Incoming damage %.1f%% HP (HP %.1f%%)", inc_pct, hp_pct)
            end
          end
        end

        if triggered then
          return {
            action_id = action_id,
            spell_id = sid,
            spell_name = spell_name,
            category = category,
            target = p.unit,
            reason_code = rcode,
            reason = rmsg,
            confidence = base_conf,
            off_gcd = off_gcd,
          }
        end
      end
    end
  end

  return nil
end

function M.new(adapter)
  local de = {
    _locked_until = 0,
  }

  function de:is_defensive_spell(spell_id, kit)
    if not spell_id or spell_id <= 0 then return false end
    local k = kit or DEFAULT_KIT
    if type(k.entries) == "table" then
      for i = 1, #k.entries do
        local e = k.entries[i]
        if e then
          local eid = e.spell_id
          if eid == nil then eid = e.id end
          if matches_spell_id(eid, spell_id) then
            return true
          end
        end
      end
    end
    for key, sid in pairs(k) do
      if key ~= "entries" and matches_spell_id(sid, spell_id) then
        return true
      end
    end
    return false
  end

  function de:evaluate(snap, encounter, cfg, combat_state, kit)
    local dc = cfg.defensives or {}
    if dc.enabled == false or not snap.in_combat then
      return nil
    end
    local now = snap.now
    if now < self._locked_until then
      if (self._locked_until - now) <= 30.0 then
        return nil
      end
      -- Clock jumped backward; reset stale lockout
      self._locked_until = 0
    end
    if not adapter:is_defensive_allowed() then
      return nil
    end

    local p = snap.player
    local caps = adapter:capabilities()
    local has_hp_pred = (not caps) or (caps.health_prediction ~= false)
    local total_inc, phys_inc, mag_inc = 0, 0, 0
    if has_hp_pred then
      total_inc, phys_inc, mag_inc = adapter:get_incoming_damage(p.unit, 3.0)
    end
    local max_hp = math.max(1, p.max_hp)
    local inc_pct = (total_inc / max_hp) * 100
    local phys_pct = (phys_inc / max_hp) * 100
    local mag_pct  = (mag_inc / max_hp) * 100
    local hp_pct   = p.hp_pct

    -- Generalized v2 entries path
    if kit and type(kit.entries) == "table" then
      return evaluate_entries(
        adapter, snap, encounter, cfg, dc, combat_state, kit.entries,
        has_hp_pred, total_inc, phys_inc, mag_inc, inc_pct, phys_pct, mag_pct, hp_pct
      )
    end

    -- Legacy flat-map path (zero extra table allocation per tick)
    local spells = kit or DEFAULT_KIT

    -- 1) Cloak of Shadows: high magical spike or low HP under magic pressure
    if spells.CLOAK_OF_SHADOWS and combat_state:is_learned(spells.CLOAK_OF_SHADOWS)
        and adapter:get_spell_cooldown(spells.CLOAK_OF_SHADOWS) <= 0.1 then
      if mag_pct >= (dc.cloakMagicPct or 15) or (hp_pct <= (dc.cloakHpPct or 60) and mag_inc > phys_inc and mag_pct > 5) then
        return {
          action_id = "cloak_of_shadows",
          spell_id = spells.CLOAK_OF_SHADOWS,
          spell_name = "Cloak of Shadows",
          category = "defensive",
          target = p.unit,
          reason_code = "DEF_CLOAK_MAGIC_SPIKE",
          reason = string.format("Incoming magic damage %.1f%% HP (player HP %.1f%%)", mag_pct, hp_pct),
          confidence = 0.94,
          off_gcd = true,
        }
      end
    end

    -- 2) Evasion: heavy physical incoming damage or low HP under physical pressure
    if spells.EVASION and combat_state:is_learned(spells.EVASION)
        and adapter:get_spell_cooldown(spells.EVASION) <= 0.1 then
      if phys_pct >= (dc.evasionPhysPct or 20)
          or (hp_pct <= (dc.evasionHpPct or 55) and (not has_hp_pred or phys_inc >= mag_inc)) then
        return {
          action_id = "evasion",
          spell_id = spells.EVASION,
          spell_name = "Evasion",
          category = "defensive",
          target = p.unit,
          reason_code = has_hp_pred and "DEF_EVASION_PHYS_SPIKE" or "DEF_EVASION_HP_FALLBACK",
          reason = has_hp_pred
            and string.format("Incoming physical damage %.1f%% HP (player HP %.1f%%)", phys_pct, hp_pct)
            or string.format("HP %.1f%% <= %d%% threshold (health_prediction unavailable)", hp_pct, dc.evasionHpPct or 55),
          confidence = 0.90,
          off_gcd = true,
        }
      end
    end

    -- 3) Feint: encounter raid-wide damage imminent, moderate incoming damage, OR HP% fallback when health_prediction absent
    local has_feint_buff = spells.FEINT and combat_state:has_buff(snap, spells.FEINT) or false
    if spells.FEINT and not has_feint_buff and combat_state:is_learned(spells.FEINT)
        and adapter:get_spell_cooldown(spells.FEINT) <= 0.1 and p.energy >= 35 then
      local raid_soon = encounter and encounter.flags and encounter.flags.raid_damage_soon
      local hp_fallback = (not has_hp_pred) and (hp_pct <= (dc.feintHpPct or 75))
      if raid_soon or inc_pct >= (dc.feintIncomingPct or 20) or (hp_pct <= (dc.feintHpPct or 75) and inc_pct >= 8) or hp_fallback then
        local rcode = raid_soon and "DEF_FEINT_ENCOUNTER_RAID_DMG"
          or (hp_fallback and "DEF_FEINT_HP_FALLBACK" or "DEF_FEINT_INCOMING_DMG")
        local rmsg = raid_soon and "Encounter raid-wide AoE damage imminent -> Feint mitigation"
          or (hp_fallback and string.format("Player HP %.1f%% <= %d%% (health_prediction absent -> Feint fallback)", hp_pct, dc.feintHpPct or 75)
          or string.format("Incoming damage %.1f%% HP (HP %.1f%%)", inc_pct, hp_pct))
        return {
          action_id = "feint",
          spell_id = spells.FEINT,
          spell_name = "Feint",
          category = "defensive",
          target = p.unit,
          reason_code = rcode,
          reason = rmsg,
          confidence = 0.92,
          off_gcd = true,
        }
      end
    end

    -- 4) Crimson Vial: self-heal on sustained HP loss
    if spells.CRIMSON_VIAL and combat_state:is_learned(spells.CRIMSON_VIAL)
        and adapter:get_spell_cooldown(spells.CRIMSON_VIAL) <= 0.1 and p.energy >= 20 then
      if hp_pct <= (dc.crimsonVialHpPct or 65) then
        return {
          action_id = "crimson_vial",
          spell_id = spells.CRIMSON_VIAL,
          spell_name = "Crimson Vial",
          category = "defensive",
          target = p.unit,
          reason_code = "DEF_CRIMSON_VIAL_HP",
          reason = string.format("Player HP %.1f%% <= %d%% threshold", hp_pct, dc.crimsonVialHpPct or 65),
          confidence = 0.85,
          off_gcd = false,
        }
      end
    end

    return nil
  end

  function de:mark_used(now, cfg)
    local lockout = (cfg and cfg.defensives and cfg.defensives.lockoutSec) or 1.25
    self._locked_until = now + lockout
    adapter:set_defensive_block_time(lockout)
  end

  return de
end

return M
