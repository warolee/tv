--[[ SylvanasDPSSuite — engine/defensive_engine.lua
     Spec-agnostic Defensive Recommendation Engine combining health_prediction
     (physical vs magical incoming damage), HP% fallback when health_prediction
     is unavailable, and EncounterEngine raid-damage alerts. ]]

local M = {}

local DEFAULT_KIT = {
  FEINT            = 1966,
  CLOAK_OF_SHADOWS = 31224,
  EVASION          = 5277,
  CRIMSON_VIAL     = 185311,
}

function M.new(adapter)
  local de = {
    _locked_until = 0,
  }

  function de:is_defensive_spell(spell_id, kit)
    if not spell_id or spell_id <= 0 then return false end
    local k = kit or DEFAULT_KIT
    for _, sid in pairs(k) do
      if sid == spell_id then return true end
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

    local spells = kit or DEFAULT_KIT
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
