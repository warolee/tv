--[[ SylvanasDPSSuite — engine/defensive_engine.lua
     Defensive Recommendation Engine combining health_prediction (physical vs
     magical incoming damage), HP thresholds, and EncounterEngine raid damage. ]]

local M = {}

local DEF_SPELLS = {
  FEINT            = 1966,
  CLOAK_OF_SHADOWS = 31224,
  EVASION          = 5277,
  CRIMSON_VIAL     = 185311,
}

function M.new(adapter)
  local de = {
    _locked_until = 0,
  }

  function de:evaluate(snap, encounter, cfg, combat_state)
    local dc = cfg.defensives or {}
    if dc.enabled == false or not snap.in_combat then
      return nil
    end
    local now = snap.now
    if now < self._locked_until then
      return nil
    end
    if not adapter:is_defensive_allowed() then
      return nil
    end

    local p = snap.player
    local total_inc, phys_inc, mag_inc = adapter:get_incoming_damage(p.unit, 3.0)
    local max_hp = math.max(1, p.max_hp)
    local inc_pct = (total_inc / max_hp) * 100
    local phys_pct = (phys_inc / max_hp) * 100
    local mag_pct  = (mag_inc / max_hp) * 100
    local hp_pct   = p.hp_pct

    -- 1) Cloak of Shadows: high magical spike or critical low HP with magic damage
    if combat_state:is_learned(DEF_SPELLS.CLOAK_OF_SHADOWS) and adapter:get_spell_cooldown(DEF_SPELLS.CLOAK_OF_SHADOWS) <= 0.1 then
      if mag_pct >= (dc.cloakMagicPct or 15) or (hp_pct <= (dc.cloakHpPct or 60) and mag_inc > phys_inc and mag_pct > 5) then
        return {
          action_id = "cloak_of_shadows",
          spell_id = DEF_SPELLS.CLOAK_OF_SHADOWS,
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
    if combat_state:is_learned(DEF_SPELLS.EVASION) and adapter:get_spell_cooldown(DEF_SPELLS.EVASION) <= 0.1 then
      if phys_pct >= (dc.evasionPhysPct or 20) or (hp_pct <= (dc.evasionHpPct or 55) and phys_inc >= mag_inc) then
        return {
          action_id = "evasion",
          spell_id = DEF_SPELLS.EVASION,
          spell_name = "Evasion",
          category = "defensive",
          target = p.unit,
          reason_code = "DEF_EVASION_PHYS_SPIKE",
          reason = string.format("Incoming physical damage %.1f%% HP (player HP %.1f%%)", phys_pct, hp_pct),
          confidence = 0.90,
          off_gcd = true,
        }
      end
    end

    -- 3) Feint: encounter raid-wide damage imminent OR moderate incoming damage
    local has_feint_buff = combat_state:has_buff(snap, DEF_SPELLS.FEINT)
    if not has_feint_buff and combat_state:is_learned(DEF_SPELLS.FEINT) and adapter:get_spell_cooldown(DEF_SPELLS.FEINT) <= 0.1 and p.energy >= 35 then
      local raid_soon = encounter and encounter.flags and encounter.flags.raid_damage_soon
      if raid_soon or inc_pct >= (dc.feintIncomingPct or 20) or hp_pct <= (dc.feintHpPct or 75) and inc_pct >= 8 then
        return {
          action_id = "feint",
          spell_id = DEF_SPELLS.FEINT,
          spell_name = "Feint",
          category = "defensive",
          target = p.unit,
          reason_code = raid_soon and "DEF_FEINT_ENCOUNTER_RAID_DMG" or "DEF_FEINT_INCOMING_DMG",
          reason = raid_soon and "Encounter raid-wide AoE damage imminent -> Feint mitigation"
            or string.format("Incoming damage %.1f%% HP (HP %.1f%%)", inc_pct, hp_pct),
          confidence = 0.92,
          off_gcd = true,
        }
      end
    end

    -- 4) Crimson Vial: self-heal on sustained HP loss
    if combat_state:is_learned(DEF_SPELLS.CRIMSON_VIAL) and adapter:get_spell_cooldown(DEF_SPELLS.CRIMSON_VIAL) <= 0.1 and p.energy >= 20 then
      if hp_pct <= (dc.crimsonVialHpPct or 65) then
        return {
          action_id = "crimson_vial",
          spell_id = DEF_SPELLS.CRIMSON_VIAL,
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
    local lockout = (cfg.defensives and cfg.defensives.lockoutSec) or 1.25
    self._locked_until = now + lockout
    adapter:set_defensive_block_time(lockout)
  end

  return de
end

return M
