--[[ SylvanasHealingSuite — specs/monk/season3_compat.lua
     Isolated WoW Midnight Season 3 (12.2.0.71601 PTR) experimental overlay.
     NEVER active when seasonMode == "season2_live" and season3Experimental == false.
     Verified against simulationcraft/simc midnight SpellDataDump/monk_ptr.txt
     and December 3 / 15, 2026 Blizzard PTR Development Notes.
     Strictly informational / manual-control only.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Spells = require("specs/monk/spells_mistweaver")

local M = {}

M.VERIFICATION_DATE = "2026-12-24"
M.BUILD = "12.2.0.71601 PTR"
M.STATUS = "ptr_experimental"
M.SOURCES = {
  "simulationcraft/simc midnight SpellDataDump/monk_ptr.txt (12.2.0.71601 PTR)",
  "Blizzard Midnight 12.2.0 PTR Development Notes (Dec 3 / Dec 15, 2026)",
}

--- Individual toggleable PTR feature flags (all applied only when M.is_active(cfg) == true).
M.FEATURE_FLAGS = {
  pve_healing_tuning_15pct = true,          -- 137024 passive -5% -> -19% (~ -15% PvE heal/absorb)
  resplendent_mist_missing_hp_scaling = true, -- 388020 proc -> missing-HP Gust scaling
  refreshment_3_stacks = true,              -- 467270 5 -> 3 Mana Tea stacks
  mana_tea_channel_speed_20pct = true,      -- 115294 0.5s -> 0.4s tick (-20% channel duration)
  energizing_brew_40pct = true,             -- 422031 -50% -> -40% channel duration
  moh_vitality_cap_300pct = true,           -- 450508 100% -> 300% vitality cap
  moh_purified_spirit_tft_expel = true,     -- 450867/1321701 20%/2s for 8s after TFT
  spiritfont_no_transfer = true,            -- 1260511 5-target without full-HP jump/split
  mid3_void_cocoon_2pc = true,              -- 1322239 / 1325195 Void Cocoon absorb (15s, SP 40)
  mid3_void_shatter_4pc = true,             -- 1322240 / 1325225 -5s TFT CD & 5-target burst (SP 12)
}

--- Return true ONLY when Season 3 PTR mode or experimental flag is explicitly enabled.
function M.is_active(cfg)
  if type(cfg) ~= "table" then
    return false
  end
  if cfg.seasonMode == "season3_ptr" then
    return true
  end
  if cfg.season3Experimental == true then
    return true
  end
  return false
end

local function flag_enabled(name, flags_override)
  if type(flags_override) == "table" and flags_override[name] ~= nil then
    return flags_override[name] == true
  end
  return M.FEATURE_FLAGS[name] == true
end

--- Apply Midnight Season 3 PTR coefficient adjustments onto a copy of `base_coeffs`.
--- Never mutates `base_coeffs`. When Season 3 is inactive, returns an untouched copy.
--- Returns `(coeffs, meta)` where `meta = { season3_active, applied_flags, status, build }`.
function M.apply_coefficients(base_coeffs, cfg, flags_override)
  local src = type(base_coeffs) == "table" and base_coeffs or Spells.DEFAULT_COEFFICIENTS
  local out = {}
  for k, v in pairs(src) do
    out[k] = v
  end

  local applied = {}
  if not M.is_active(cfg) then
    return out, {
      season3_active = false,
      status = "season2_live",
      build = Spells.VERIFIED_BUILD_LIVE,
      applied_flags = applied,
    }
  end

  -- 1. PvE healing / absorb / Ancient Teachings / Way of the Crane (-15% relative tuning).
  -- Verified in monk_ptr.txt: 137024 (-5% -> -19% => 0.81/0.95 = 0.8526);
  -- Way of the Crane 388779: 280% -> 240% (0.857).
  if flag_enabled("pve_healing_tuning_15pct", flags_override) then
    out.pve_healing_aura_mult = (out.pve_healing_aura_mult or 1.0) * 0.85
    out.pve_absorb_mult = (out.pve_absorb_mult or 1.0) * 0.85
    out.ancient_teachings_base_transfer = (out.ancient_teachings_base_transfer or 2.50) * 0.85
    out.jadefire_teachings_transfer = (out.jadefire_teachings_transfer or 3.20) * 0.85
    out.way_of_the_crane_transfer = 2.40
    applied[#applied + 1] = "pve_healing_tuning_15pct"
  end

  -- 2. Resplendent Mist (388020): replaces 30% proc chance with continuous missing-HP Gust scaling.
  -- Verified PTR dump: Base Value 100 (up to +100%); Dec 3/15 PTR notes cite 60%-120% tuning range,
  -- configurable cleanly via coeffOverrides.resplendent_mist_max_missing_hp_bonus.
  if flag_enabled("resplendent_mist_missing_hp_scaling", flags_override) then
    out.resplendent_mist_proc_chance = 1.0
    out.resplendent_mist_missing_hp_scaling = 1.0
    out.resplendent_mist_max_missing_hp_bonus = 1.00
    applied[#applied + 1] = "resplendent_mist_missing_hp_scaling"
  end

  -- 3. Refreshment (467270): Life Cocoon grants 3 stacks of Mana Tea (down from 5).
  if flag_enabled("refreshment_3_stacks", flags_override) then
    out.refreshment_mana_tea_stacks = 3
    applied[#applied + 1] = "refreshment_3_stacks"
  end

  -- 4. Mana Tea (115294): tick interval 0.5s -> 0.4s (+20% faster channel speed reduction).
  if flag_enabled("mana_tea_channel_speed_20pct", flags_override) then
    out.mana_tea_tick_sec = 0.40
    out.mana_tea_channel_speed_mult = 1.25
    applied[#applied + 1] = "mana_tea_channel_speed_20pct"
  end

  -- 5. Energizing Brew (422031): -50% -> -40% channel duration (+20% mana unchanged).
  if flag_enabled("energizing_brew_40pct", flags_override) then
    out.energizing_brew_speed_pct = 0.40
    applied[#applied + 1] = "energizing_brew_40pct"
  end

  -- 6. Master of Harmony — Aspect of Harmony (450508): vitality cap 100% -> 300%.
  if flag_enabled("moh_vitality_cap_300pct", flags_override) then
    out.aspect_of_harmony_vitality_cap_pct = 3.00
    applied[#applied + 1] = "moh_vitality_cap_300pct"
  end

  -- 7. Master of Harmony — Purified Spirit (450867 / 1321701): expels 20% vitality / 2s for 8s after TFT.
  if flag_enabled("moh_purified_spirit_tft_expel", flags_override) then
    out.purified_spirit_tft_expel_pct = 0.20
    out.purified_spirit_tft_tick_sec = 2.0
    out.purified_spirit_tft_duration_sec = 8.0
    applied[#applied + 1] = "moh_purified_spirit_tft_expel"
  end

  -- 8. Spiritfont (1260511): 5-target channel without full-HP jump/split transfer.
  if flag_enabled("spiritfont_no_transfer", flags_override) then
    out.spiritfont_max_targets = 5
    out.spiritfont_jumps_on_full_hp = 0.0
    applied[#applied + 1] = "spiritfont_no_transfer"
  end

  -- 9. Midnight 12.2 Class Set 2pc (1322239 / Void Cocoon 1325195).
  if flag_enabled("mid3_void_cocoon_2pc", flags_override) then
    out.mid3_2pc_void_cocoon_sp_coeff = 40.0
    out.mid3_2pc_void_cocoon_dur_sec = 15.0
    applied[#applied + 1] = "mid3_void_cocoon_2pc"
  end

  -- 10. Midnight 12.2 Class Set 4pc (1322240 / Void Shatter 1325225).
  if flag_enabled("mid3_void_shatter_4pc", flags_override) then
    out.mid3_4pc_tft_cdr_sec = 5.0
    out.mid3_4pc_burst_targets = 5
    out.mid3_4pc_burst_sp_coeff = 12.0
    applied[#applied + 1] = "mid3_void_shatter_4pc"
  end

  return out, {
    season3_active = true,
    status = M.STATUS,
    build = M.BUILD,
    applied_flags = applied,
  }
end

--- Compute Gust of Mists multiplier accounting for Resplendent Mist under Live vs PTR.
--- Under Season 2 Live: expected proc multiplier (1 + proc_chance * bonus).
--- Under Season 3 PTR: scales continuously with target missing HP up to max_missing_hp_bonus.
function M.resplendent_mist_multiplier(target_hp_pct, coeffs, has_resplendent_mist)
  if not has_resplendent_mist then
    return 1.0
  end
  local c = type(coeffs) == "table" and coeffs or Spells.DEFAULT_COEFFICIENTS
  local missing_scale = c.resplendent_mist_missing_hp_scaling or 0.0
  if missing_scale > 0 then
    local hp = target_hp_pct
    if type(hp) ~= "number" or hp ~= hp then
      hp = 100
    end
    if hp < 0 then hp = 0 end
    if hp > 100 then hp = 100 end
    local missing_frac = (100 - hp) / 100
    local max_bonus = c.resplendent_mist_max_missing_hp_bonus or 1.0
    return 1.0 + missing_frac * max_bonus * missing_scale
  end
  local chance = c.resplendent_mist_proc_chance or 0.30
  local bonus = c.resplendent_mist_bonus or 1.0
  return 1.0 + chance * bonus
end

--- Return PTR-only tier-set spell IDs for reference when Season 3 is enabled.
function M.ptr_tier_set_ids()
  return {
    mid3_2pc = Spells.TIER_SETS.MID3_2PC_PTR,
    mid3_4pc = Spells.TIER_SETS.MID3_4PC_PTR,
    void_cocoon = Spells.TIER_SETS.MID3_VOID_COCOON_PTR,
    void_shatter = Spells.TIER_SETS.MID3_VOID_SHATTER_PTR,
  }
end

--- Return additional external/absorb aura IDs introduced in Season 3 PTR.
function M.external_absorb_ids()
  return {
    Spells.TIER_SETS.MID3_VOID_COCOON_PTR,
  }
end

--- Model Midnight Season 3 Void Cocoon 2pc/4pc interaction.
--- Always reports active = false when Season 3 is disabled.
function M.model_void_cocoon(tier_set, coeffs, cfg, active_cocoon_count, injured_count)
  if not M.is_active(cfg) then
    return {
      active = false,
      ptr_only = true,
      enabled_in_season = false,
      reason = "season2_live",
      absorb_sp_coeff = 0,
      duration_sec = 0,
      tft_cdr_sec = 0,
      burst_targets = 0,
      burst_sp_coeff = 0,
      active_on_roster_count = 0,
    }
  end
  local c = type(coeffs) == "table" and coeffs or Spells.DEFAULT_COEFFICIENTS
  local has_2pc = type(tier_set) == "table" and tier_set.mid3_2pc_ptr == true
  local has_4pc = type(tier_set) == "table" and tier_set.mid3_4pc_ptr == true
  local absorb_coeff = 0
  local dur = 0
  local tft_cdr = 0
  local burst_targets = 0
  local burst_coeff = 0
  if has_2pc then
    absorb_coeff = c.mid3_2pc_void_cocoon_sp_coeff or 40.0
    dur = c.mid3_2pc_void_cocoon_dur_sec or 15.0
  end
  if has_4pc then
    tft_cdr = c.mid3_4pc_tft_cdr_sec or 5.0
    burst_targets = c.mid3_4pc_burst_targets or 5
    burst_coeff = c.mid3_4pc_burst_sp_coeff or 12.0
  end
  local effective_burst_targets = 0
  if has_4pc then
    local inj = injured_count or 0
    if inj < burst_targets then
      effective_burst_targets = inj
    else
      effective_burst_targets = burst_targets
    end
  end
  return {
    active = has_2pc or has_4pc,
    ptr_only = true,
    enabled_in_season = true,
    has_2pc = has_2pc,
    has_4pc = has_4pc,
    cocoon_spell_id = Spells.TIER_SETS.MID3_VOID_COCOON_PTR,
    shatter_spell_id = Spells.TIER_SETS.MID3_VOID_SHATTER_PTR,
    absorb_sp_coeff = absorb_coeff,
    duration_sec = dur,
    tft_cdr_sec = tft_cdr,
    burst_targets = burst_targets,
    effective_burst_targets = effective_burst_targets,
    burst_sp_coeff = burst_coeff,
    active_on_roster_count = active_cocoon_count or 0,
  }
end

--- Human-readable summary of Season 3 PTR deltas for UI/diagnostics.
function M.describe_changes()
  return {
    { key = "pve_healing_tuning_15pct", summary = "PvE healing, absorb, Ancient Teachings & Way of the Crane ~ -15% (137024: -5% -> -19%; WotC: 280% -> 240%)" },
    { key = "resplendent_mist_missing_hp_scaling", summary = "Resplendent Mist (388020): missing-HP Gust scaling up to +100% PTR dump (notes cite 60%-120%)" },
    { key = "refreshment_3_stacks", summary = "Refreshment (467270): Life Cocoon grants 3 Mana Tea stacks (down from 5)" },
    { key = "mana_tea_channel_speed_20pct", summary = "Mana Tea (115294): tick 0.5s -> 0.4s (+20% faster channel)" },
    { key = "energizing_brew_40pct", summary = "Energizing Brew (422031): channel speed bonus -50% -> -40%" },
    { key = "moh_vitality_cap_300pct", summary = "Aspect of Harmony (450508): vitality storage cap 100% -> 300%" },
    { key = "moh_purified_spirit_tft_expel", summary = "Purified Spirit (450867/1321701): expels 20% vitality / 2s for 8s after TFT" },
    { key = "spiritfont_no_transfer", summary = "Spiritfont (1260511): 5-target channel no longer jumps/splits from full-HP targets" },
    { key = "mid3_void_cocoon_2pc", summary = "MID3 2pc (1322239): Zen Pulse empowers Sheilun's/Vivify to apply Void Cocoon (1325195, 15s, SP 40)" },
    { key = "mid3_void_shatter_4pc", summary = "MID3 4pc (1322240): Zen Pulse -5s TFT CD & Void Cocoon bursts onto 5 injured allies (1325225, SP 12)" },
  }
end

return M
