--[[ SylvanasDPSSuite — specs/rogue/assassination.lua
     Reference Specialization Module: Assassination Rogue (Midnight 12.1.7).
     Supports Deathstalker & Fatebound Hero Trees, Implacable Apex,
     Improved Garrote snapshotting, Crimson Tempest bleed spreading,
     Deathmark+Kingsbane+Vanish sync, Darkest Night 7-CP pooling,
     Envenom chaining, Encounter/Predictive overrides, and SimC APL parity. ]]

local Spells    = require("specs/rogue/spells_rogue")
local Talents   = require("specs/rogue/talents_rogue")
local APLEngine = require("engine/apl_engine")
local AplLines  = require("data/apl_rogue_assassination")

local M = {}

M.SPEC_KEY = "rogue_assassination"
M.SPEC_NAME = "Assassination Rogue"
M.ROLE = "dps"
M.CONTRACT_VERSION = 2

M.spell_registry = Spells
M.talent_registry = Talents

local VALID_TIER_OVERRIDES = {
  auto = true,
  none = true,
  mid1_2pc = true,
  mid1_4pc = true,
  mid2_2pc = true,
  mid2_4pc = true,
}

local VALID_LETHAL_MAIN = { deadly = true, instant = true }
local VALID_LETHAL_OFF = { amplifying = true, instant = true, none = true }
local VALID_NONLETHAL = { atrophic = true, crippling = true, numbing = true }

M.config_defaults = {
  autoStealthOoc = true,
  autoPoisons = true,
  lethalMainPoison = "deadly",
  lethalOffPoison = "amplifying",
  nonLethalPoison = "atrophic",
  autoTricksOnTank = true,
  useVanishOffensively = true,
  syncKingsbaneWithDeathmark = true,
  envenomChainWindowSec = 1.2,
  crimsonTempestSpread = true,
  darkestNightSevenCp = true,
  thistleTeaAutoPct = 30,
  minFinisherCp = 5,
  causticSpatterRouting = true,
  tierSetOverride = "auto",
}

local function is_finite_number(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function M.validate_config(spec_cfg)
  if type(spec_cfg) ~= "table" then
    return false, "spec config must be a table"
  end
  local bool_keys = {
    "autoStealthOoc", "autoPoisons", "autoTricksOnTank", "useVanishOffensively",
    "syncKingsbaneWithDeathmark", "crimsonTempestSpread", "darkestNightSevenCp",
    "causticSpatterRouting",
  }
  for i = 1, #bool_keys do
    local k = bool_keys[i]
    if spec_cfg[k] ~= nil and type(spec_cfg[k]) ~= "boolean" then
      return false, k .. " must be a boolean"
    end
  end
  if spec_cfg.minFinisherCp ~= nil and (not is_finite_number(spec_cfg.minFinisherCp) or spec_cfg.minFinisherCp < 1 or spec_cfg.minFinisherCp > 7) then
    return false, "minFinisherCp must be a finite number between 1 and 7"
  end
  if spec_cfg.envenomChainWindowSec ~= nil and (not is_finite_number(spec_cfg.envenomChainWindowSec) or spec_cfg.envenomChainWindowSec < 0) then
    return false, "envenomChainWindowSec must be a non-negative finite number"
  end
  if spec_cfg.thistleTeaAutoPct ~= nil and (not is_finite_number(spec_cfg.thistleTeaAutoPct) or spec_cfg.thistleTeaAutoPct < 0 or spec_cfg.thistleTeaAutoPct > 100) then
    return false, "thistleTeaAutoPct must be a finite number between 0 and 100"
  end
  if spec_cfg.lethalMainPoison ~= nil and not VALID_LETHAL_MAIN[spec_cfg.lethalMainPoison] then
    return false, "lethalMainPoison must be 'deadly' or 'instant'"
  end
  if spec_cfg.lethalOffPoison ~= nil and not VALID_LETHAL_OFF[spec_cfg.lethalOffPoison] then
    return false, "lethalOffPoison must be 'amplifying', 'instant', or 'none'"
  end
  if spec_cfg.nonLethalPoison ~= nil and not VALID_NONLETHAL[spec_cfg.nonLethalPoison] then
    return false, "nonLethalPoison must be 'atrophic', 'crippling', or 'numbing'"
  end
  if spec_cfg.tierSetOverride ~= nil and not VALID_TIER_OVERRIDES[spec_cfg.tierSetOverride] then
    return false, "tierSetOverride must be one of auto, none, mid1_2pc, mid1_4pc, mid2_2pc, mid2_4pc"
  end
  return true, nil
end

M.combat_state_hooks = {
  stealth_buff_ids = { 1784, 115191, 11327, 1856, 115192 },
  dot_snapshots = {
    [703] = {
      empowered_buff_ids = Spells.BUFFS.IMPROVED_GARROTE,
      multiplier = 1.5,
      ttl_sec = 45.0,
    },
  },
  on_spell_cast = nil,
}

local COMPILED_APL = APLEngine.parse_apl(AplLines)

local function build_rec(combat_state, id_or_list, target, action_id, category, reason_code, reason, confidence, extra)
  local sid = combat_state:resolve_spell_id(id_or_list)
  local rec = {
    action_id = action_id,
    spell_id = sid,
    spell_name = Spells.NAMES[sid] or action_id,
    category = category,
    target = target,
    reason_code = reason_code,
    reason = reason,
    confidence = confidence or 0.90,
  }
  if extra then
    for k, v in pairs(extra) do rec[k] = v end
  end
  return rec
end

function M.watched_cooldowns()
  return {
    deathmark      = Spells.SPELLS.DEATHMARK[1],
    kingsbane      = Spells.SPELLS.KINGSBANE[1],
    vanish         = Spells.SPELLS.VANISH[1],
    shiv           = Spells.SPELLS.SHIV[1],
    thistle_tea    = Spells.SPELLS.THISTLE_TEA[1],
    garrote        = Spells.SPELLS.GARROTE[1],
    mark_for_death = Spells.SPELLS.MARK_FOR_DEATH[1],
  }
end

function M.cooldown_sync_pairs()
  return {
    {
      primary = "deathmark",
      secondary = "kingsbane",
      sync_window_sec = 2.0,
      max_wait_sec = 5.0,
      min_ttd = 18,
      delay_reason_code = "PRED_SYNC_DEATHMARK_KINGSBANE",
      synced_reason_code = "PRED_DEATHMARK_SYNCED",
    },
  }
end

function M.defensive_kit()
  return {
    entries = {
      {
        action_id = "cloak_of_shadows",
        spell_id = Spells.SPELLS.CLOAK_OF_SHADOWS,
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
      },
      {
        action_id = "evasion",
        spell_id = Spells.SPELLS.EVASION,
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
      },
      {
        action_id = "feint",
        spell_id = Spells.SPELLS.FEINT,
        spell_name = "Feint",
        category = "defensive",
        damage_type = "raid",
        threshold_key = "feintIncomingPct",
        default_threshold = 20,
        hp_threshold_key = "feintHpPct",
        default_hp_threshold = 75,
        allow_hp_fallback = true,
        skip_if_buff = Spells.SPELLS.FEINT[1],
        resource_type = "energy",
        resource_cost = 35,
        reason_code = "DEF_FEINT_INCOMING_DMG",
        raid_reason_code = "DEF_FEINT_ENCOUNTER_RAID_DMG",
        fallback_reason_code = "DEF_FEINT_HP_FALLBACK",
        confidence = 0.92,
        off_gcd = true,
      },
      {
        action_id = "crimson_vial",
        spell_id = Spells.SPELLS.CRIMSON_VIAL,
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
      },
    },
  }
end

function M.interrupt_kit()
  return {
    stops = {
      {
        action_id = "kick",
        spell_id = Spells.SPELLS.KICK,
        spell_name = "Kick",
        category = "kick",
        range = 6.5,
        priority = 100,
        off_gcd = true,
        confidence = 0.98,
        reason_code = "INT_KICK_CAST",
      },
      {
        action_id = "cheap_shot_stop",
        spell_id = Spells.SPELLS.CHEAP_SHOT,
        spell_name = "Cheap Shot",
        category = "stun",
        range = 6.5,
        priority = 60,
        off_gcd = false,
        requires_not_boss = true,
        require_stun_backup = true,
        requires_stealth = true,
        min_energy = 40,
        confidence = 0.85,
        reason_code = "INT_CHEAP_SHOT_STOP",
      },
      {
        action_id = "kidney_shot_stop",
        spell_id = Spells.SPELLS.KIDNEY_SHOT,
        spell_name = "Kidney Shot",
        category = "stun",
        range = 6.5,
        priority = 50,
        off_gcd = false,
        requires_not_boss = true,
        require_stun_backup = true,
        min_cp = 1,
        confidence = 0.82,
        reason_code = "INT_KIDNEY_SHOT_STOP",
      },
    },
  }
end

function M.telemetry_auras()
  return {
    player_buffs = {
      envenom = Spells.BUFFS.ENVENOM,
    },
    target_debuffs = {
      garrote = Spells.DEBUFFS.GARROTE,
      rupture = Spells.DEBUFFS.RUPTURE,
      caustic_spatter = Spells.DEBUFFS.CAUSTIC_SPATTER,
    },
  }
end

function M.count_active_bleeds(_snap, targets, combat_state)
  local enemies = targets and targets.enemies
  if not enemies then return 0 end
  local count = 0
  for i = 1, #enemies do
    local deb = enemies[i].debuffs
    if combat_state:has_debuff(deb, Spells.DEBUFFS.GARROTE) then count = count + 1 end
    if combat_state:has_debuff(deb, Spells.DEBUFFS.RUPTURE) then count = count + 1 end
  end
  return count
end

function M.resource_model(snap, targets, combat_state, _cfg)
  return {
    primary_resource = "energy",
    active_bleeds = M.count_active_bleeds(snap, targets, combat_state),
    has_venomous_wounds = true,
  }
end

local function debuff_rem_fast(deb, id)
  if not deb then return 0 end
  local e = deb[id]
  return e and e.remains or 0
end

local APL_RESOLVERS = {
  ["stealthed.rogue"] = function(ctx) return ctx.player.stealthed and 1 or 0, true end,
  ["combo_points"] = function(ctx) return ctx.player.cp, true end,
  ["combo_points.deficit"] = function(ctx) return ctx.player.cp_deficit, true end,
  ["energy"] = function(ctx) return ctx.player.energy, true end,
  ["energy.pct"] = function(ctx) return ctx.player.energy_pct, true end,
  ["energy.regen_combined"] = function(ctx) return ctx.res_pred.regen_per_sec, true end,
  ["spell_targets.fan_of_knives"] = function(ctx) return ctx.fok_targets, true end,
  ["target.time_to_die"] = function(_ctx, eval_t) return eval_t and eval_t.ttd or 0, true end,
  ["fight_remains"] = function(ctx) return ctx.targets.global_ttd or 0, true end,
  ["main_hand.dagger"] = function() return 1, true end,
  ["off_hand.dagger"] = function() return 1, true end,

  -- Player buffs
  ["buff.darkest_night.up"] = function(ctx) return ctx.darkest_night and 1 or 0, true end,
  ["buff.improved_garrote.up"] = function(ctx) return ctx.imp_garrote and 1 or 0, true end,
  ["buff.envenom.up"] = function(ctx) return (ctx.envenom_rem > 0) and 1 or 0, true end,
  ["buff.envenom.remains"] = function(ctx) return ctx.envenom_rem, true end,
  ["buff.lingering_darkness.up"] = function(ctx) return (ctx.lingering_darkness_rem > 0) and 1 or 0, true end,
  ["buff.lingering_darkness.remains"] = function(ctx) return ctx.lingering_darkness_rem, true end,
  ["buff.scent_of_blood.stack"] = function(ctx) return ctx.scent_stacks, true end,

  -- Set bonuses (short + long SimC names)
  ["set_bonus.mid1_2pc"] = function(ctx) local ts = ctx.talents.tier_set; return (ts and ts.mid1_2pc) and 1 or 0, true end,
  ["set_bonus.midnight_season_1_2pc"] = function(ctx) local ts = ctx.talents.tier_set; return (ts and ts.mid1_2pc) and 1 or 0, true end,
  ["set_bonus.mid1_4pc"] = function(ctx) local ts = ctx.talents.tier_set; return (ts and ts.mid1_4pc) and 1 or 0, true end,
  ["set_bonus.midnight_season_1_4pc"] = function(ctx) local ts = ctx.talents.tier_set; return (ts and ts.mid1_4pc) and 1 or 0, true end,
  ["set_bonus.mid2_2pc"] = function(ctx) local ts = ctx.talents.tier_set; return (ts and ts.mid2_2pc) and 1 or 0, true end,
  ["set_bonus.midnight_season_2_2pc"] = function(ctx) local ts = ctx.talents.tier_set; return (ts and ts.mid2_2pc) and 1 or 0, true end,
  ["set_bonus.mid2_4pc"] = function(ctx) local ts = ctx.talents.tier_set; return (ts and ts.mid2_4pc) and 1 or 0, true end,
  ["set_bonus.midnight_season_2_4pc"] = function(ctx) local ts = ctx.talents.tier_set; return (ts and ts.mid2_4pc) and 1 or 0, true end,

  -- Active DoT counts
  ["active_dot.garrote"] = function(ctx) return ctx.bleed_counts.garrote, true end,
  ["active_dot.rupture"] = function(ctx) return ctx.bleed_counts.rupture, true end,
  ["active_dot.caustic_spatter"] = function(ctx) return ctx.bleed_counts.caustic_spatter, true end,

  -- Cooldowns
  ["cooldown.kingsbane.remains"] = function(ctx) local kb = ctx.cd.kingsbane; return kb and kb.remains or 999, true end,
  ["cooldown.kingsbane.ready"] = function(ctx) local kb = ctx.cd.kingsbane; return (kb and kb.ready) and 1 or 0, true end,
  ["cooldown.deathmark.remains"] = function(ctx) local dm = ctx.cd.deathmark; return dm and dm.remains or 999, true end,
  ["cooldown.deathmark.ready"] = function(ctx) local dm = ctx.cd.deathmark; return (dm and dm.ready) and 1 or 0, true end,

  -- Talents
  ["talent.blindside"] = function(ctx) return ctx.talents.blindside and 1 or 0, true end,
  ["talent.improved_ambush"] = function(ctx) return ctx.talents.improved_ambush and 1 or 0, true end,
  ["talent.shrouded_suffocation"] = function(ctx) return ctx.talents.shrouded_suffocation and 1 or 0, true end,
  ["talent.scent_of_blood"] = function(ctx) return ctx.talents.scent_of_blood and 1 or 0, true end,
  ["talent.scent_of_blood.rank"] = function(ctx) return ctx.talents.scent_of_blood and 2 or 0, true end,
  ["talent.improved_garrote"] = function(ctx) return ctx.talents.improved_garrote and 1 or 0, true end,
  ["talent.razor_wire"] = function(ctx) return ctx.talents.razor_wire and 1 or 0, true end,
  ["talent.toxic_stiletto"] = function(ctx) return ctx.talents.toxic_stiletto and 1 or 0, true end,
  ["talent.darkest_night"] = function(ctx) return ctx.talents.darkest_night and 1 or 0, true end,
  ["talent.clear_the_witnesses"] = function(ctx) return ctx.talents.clear_the_witnesses and 1 or 0, true end,
  ["talent.crimson_tempest"] = function(ctx) return ctx.talents.crimson_tempest and 1 or 0, true end,
  ["talent.caustic_spatter"] = function(ctx) return ctx.talents.caustic_spatter and 1 or 0, true end,
  ["talent.kingsbane"] = function(ctx) return ctx.talents.kingsbane and 1 or 0, true end,
  ["talent.deathmark"] = function(ctx) return ctx.talents.deathmark and 1 or 0, true end,
  ["talent.deathstalkers_mark"] = function(ctx) return ctx.talents.deathstalkers_mark and 1 or 0, true end,

  -- Target-scoped DoTs / Debuffs
  ["dot.garrote.ticking"] = function(ctx, eval_t, on_primary)
    return ((on_primary and ctx.garrote_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 703)) > 0) and 1 or 0, true
  end,
  ["dot.garrote.up"] = function(ctx, eval_t, on_primary)
    return ((on_primary and ctx.garrote_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 703)) > 0) and 1 or 0, true
  end,
  ["dot.garrote.remains"] = function(ctx, eval_t, on_primary)
    return on_primary and ctx.garrote_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 703), true
  end,
  ["dot.garrote.pmultiplier"] = function(ctx, eval_t, on_primary)
    if on_primary then return ctx.garrote_pmult, true end
    local rem = debuff_rem_fast(eval_t and eval_t.debuffs, 703)
    return eval_t and ctx.combat_state:get_dot_pmultiplier(eval_t.unit, 703, rem) or 1.0, true
  end,
  ["dot.rupture.ticking"] = function(ctx, eval_t, on_primary)
    return ((on_primary and ctx.rupture_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 1943)) > 0) and 1 or 0, true
  end,
  ["dot.rupture.up"] = function(ctx, eval_t, on_primary)
    return ((on_primary and ctx.rupture_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 1943)) > 0) and 1 or 0, true
  end,
  ["dot.rupture.remains"] = function(ctx, eval_t, on_primary)
    return on_primary and ctx.rupture_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 1943), true
  end,
  ["dot.caustic_spatter.ticking"] = function(ctx, eval_t, on_primary)
    return ((on_primary and ctx.caustic_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 421976)) > 0) and 1 or 0, true
  end,
  ["dot.caustic_spatter.up"] = function(ctx, eval_t, on_primary)
    return ((on_primary and ctx.caustic_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 421976)) > 0) and 1 or 0, true
  end,
  ["dot.caustic_spatter.remains"] = function(ctx, eval_t, on_primary)
    return on_primary and ctx.caustic_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 421976), true
  end,
  ["dot.kingsbane.ticking"] = function(ctx, eval_t, on_primary)
    local rem = on_primary and ctx.kingsbane_rem or ctx.combat_state:debuff_remains(eval_t and eval_t.debuffs, Spells.DEBUFFS.KINGSBANE)
    return (rem > 0) and 1 or 0, true
  end,
  ["dot.kingsbane.up"] = function(ctx, eval_t, on_primary)
    local rem = on_primary and ctx.kingsbane_rem or ctx.combat_state:debuff_remains(eval_t and eval_t.debuffs, Spells.DEBUFFS.KINGSBANE)
    return (rem > 0) and 1 or 0, true
  end,
  ["dot.kingsbane.remains"] = function(ctx, eval_t, on_primary)
    return on_primary and ctx.kingsbane_rem or ctx.combat_state:debuff_remains(eval_t and eval_t.debuffs, Spells.DEBUFFS.KINGSBANE), true
  end,
  ["buff.deathmark.up"] = function(ctx, eval_t, on_primary)
    return ((on_primary and ctx.deathmark_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 360194)) > 0) and 1 or 0, true
  end,
  ["dot.deathmark.ticking"] = function(ctx, eval_t, on_primary)
    return ((on_primary and ctx.deathmark_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 360194)) > 0) and 1 or 0, true
  end,
  ["dot.deathmark.up"] = function(ctx, eval_t, on_primary)
    return ((on_primary and ctx.deathmark_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 360194)) > 0) and 1 or 0, true
  end,
  ["debuff.deathmark.up"] = function(ctx, eval_t, on_primary)
    return ((on_primary and ctx.deathmark_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 360194)) > 0) and 1 or 0, true
  end,
  ["debuff.deathmark.ticking"] = function(ctx, eval_t, on_primary)
    return ((on_primary and ctx.deathmark_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 360194)) > 0) and 1 or 0, true
  end,
  ["debuff.deathmark.remains"] = function(ctx, eval_t, on_primary)
    return on_primary and ctx.deathmark_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 360194), true
  end,
  ["dot.deathmark.remains"] = function(ctx, eval_t, on_primary)
    return on_primary and ctx.deathmark_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 360194), true
  end,

  -- Action-scoped DoT tokens (SimC resolves unqualified remains/pmultiplier/refreshable to current action)
  ["remains"] = function(ctx, eval_t, on_primary)
    local act = ctx._current_action
    if act == "rupture" then
      return on_primary and ctx.rupture_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 1943), true
    elseif act == "crimson_tempest" then
      return on_primary and ctx.crimson_tempest_rem or ctx.combat_state:debuff_remains(eval_t and eval_t.debuffs, Spells.DEBUFFS.CRIMSON_TEMPEST), true
    end
    return on_primary and ctx.garrote_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 703), true
  end,
  ["pmultiplier"] = function(ctx, eval_t, on_primary)
    if ctx._current_action == "rupture" then return 1.0, true end
    if on_primary then return ctx.garrote_pmult, true end
    local rem = debuff_rem_fast(eval_t and eval_t.debuffs, 703)
    return eval_t and ctx.combat_state:get_dot_pmultiplier(eval_t.unit, 703, rem) or 1.0, true
  end,
  ["refreshable"] = function(ctx, eval_t, on_primary)
    local act = ctx._current_action
    local ratio = ctx.pandemic_ratio
    local cs = ctx.combat_state
    if act == "rupture" then
      local rr = on_primary and ctx.rupture_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 1943)
      return (rr <= 0 or rr <= ctx.talents.rupture_base_dur * ratio) and 1 or 0, true
    elseif act == "crimson_tempest" then
      local cr = on_primary and ctx.crimson_tempest_rem or cs:debuff_remains(eval_t and eval_t.debuffs, Spells.DEBUFFS.CRIMSON_TEMPEST)
      return (cr <= 0 or cr <= 12 * ratio) and 1 or 0, true
    end
    local gr = on_primary and ctx.garrote_rem or debuff_rem_fast(eval_t and eval_t.debuffs, 703)
    return (gr <= 0 or gr <= 18 * ratio) and 1 or 0, true
  end,

  -- Theoretical SimC raid_event tokens bridged via EncounterEngine when available
  ["raid_event.adds.in"] = function(ctx)
    local up = ctx.encounter and ctx.encounter.upcoming
    if up then
      for i = 1, #up do
        if up[i].category == "add_spawn" then return up[i].in_sec, true end
      end
    end
    return 999, false, "simc_theoretical_raid_event_adds_in"
  end,
  ["raid_event.adds.remains"] = function()
    return 0, false, "simc_theoretical_raid_event_adds_remains"
  end,
}

--- SimC APL token resolver mapped onto live/predicted Brain context.
--- O(1) dispatch table; reuses precomputed primary-target scalars and honors
--- `ctx._eval_target` for `target_if` / `cycle_targets` candidate evaluations.
local function apl_resolver(ident, ctx)
  local fn = APL_RESOLVERS[ident]
  if not fn then
    return 0, false, "unmapped_simc_token"
  end
  local eval_t = ctx._eval_target
  if eval_t == nil then
    return fn(ctx, ctx.targets.primary, true)
  end
  return fn(ctx, eval_t, eval_t == ctx.targets.primary)
end

-- Hoisted APL evaluator and reusable context tables to eliminate per-tick closure/table churn.
local APL_EVALUATOR = APLEngine.new_evaluator(apl_resolver)
local BLEED_COUNTS = { garrote = 0, rupture = 0, caustic_spatter = 0 }
local APL_CTX = {}

local function clear_apl_ctx()
  APL_CTX.config = nil
  APL_CTX.snap = nil
  APL_CTX.player = nil
  APL_CTX.combat_state = nil
  APL_CTX.targets = nil
  APL_CTX.res_pred = nil
  APL_CTX.cooldowns = nil
  APL_CTX.cd = nil
  APL_CTX.encounter = nil
  APL_CTX.talents = nil
  APL_CTX._eval_target = nil
  APL_CTX._current_action = nil
end

local function apl_action_ready(act, _entry, ctx)
  local p = ctx.player
  local cs = ctx.combat_state
  local cd = ctx.cd
  if act == "kick" then return false end -- Handled by InterruptEngine
  if act == "stealth" then return (not p.stealthed) and (not ctx.snap.in_combat) end
  if act == "deathmark" then return cd.deathmark and cd.deathmark.ready and cs:is_learned(Spells.SPELLS.DEATHMARK) end
  if act == "kingsbane" then return cd.kingsbane and cd.kingsbane.ready and cs:is_learned(Spells.SPELLS.KINGSBANE) end
  if act == "vanish" then return cd.vanish and cd.vanish.ready and cs:is_learned(Spells.SPELLS.VANISH) end
  if act == "garrote" then return cd.garrote and cd.garrote.ready and cs:is_learned(Spells.SPELLS.GARROTE) and p.energy >= ctx.garrote_cost end
  if act == "thistle_tea" then return cd.thistle_tea and cd.thistle_tea.ready and cs:is_learned(Spells.SPELLS.THISTLE_TEA) end
  if act == "crimson_tempest" then return cs:is_learned(Spells.SPELLS.CRIMSON_TEMPEST) and p.energy >= 45 end
  if act == "shiv" then return cd.shiv and cd.shiv.ready and cs:is_learned(Spells.SPELLS.SHIV) and p.energy >= 20 end
  if act == "ambush" then return p.stealthed or ctx.blindside end
  return true
end

local function select_aoe_targets(melee_enemies, primary)
  local ct_target = primary
  local ct_max_rupt = -1
  local anchor_target = nil
  local anchor_rem = 0
  local anchor_ttd = 0
  local best_apply = nil
  local best_apply_healthy = false
  local best_apply_hp = -1
  local best_apply_ttd = -1

  for i = 1, #melee_enemies do
    local e = melee_enemies[i]
    local d = e.debuffs
    local r_rem = debuff_rem_fast(d, 1943)
    if r_rem > ct_max_rupt then
      ct_max_rupt = r_rem
      ct_target = e
    end

    local e_ttd = e.ttd or 0
    local cs_rem = debuff_rem_fast(d, 421976)
    if cs_rem > 0 and (not anchor_target or cs_rem > anchor_rem) then
      anchor_target = e
      anchor_rem = cs_rem
      anchor_ttd = e_ttd
    end

    local healthy = (e_ttd >= 8)
    local hp = e.hp or 0
    if not best_apply
        or (healthy and not best_apply_healthy)
        or (healthy == best_apply_healthy and (hp > best_apply_hp or (hp == best_apply_hp and e_ttd > best_apply_ttd))) then
      best_apply = e
      best_apply_healthy = healthy
      best_apply_hp = hp
      best_apply_ttd = e_ttd
    end
  end

  local cs_target = nil
  local cs_mode = nil
  if anchor_target and (anchor_ttd >= 4 or not best_apply_healthy) then
    cs_target = anchor_target
    cs_mode = "anchor"
  elseif best_apply then
    cs_target = best_apply
    cs_mode = "apply"
  end

  return ct_target, cs_target, cs_mode
end

function M.recommend(ctx)
  local snap = ctx.snap
  local p = snap.player
  local cs = ctx.combat_state
  local targets = ctx.targets
  local cfg = ctx.config or {}
  local rot_cfg = cfg.rotation or {}
  local spec_cfg = (cfg.specs and cfg.specs.rogue_assassination) or {}
  local tal = Talents.detect(cs, snap, cfg, ctx.adapter)
  local cd = ctx.cooldowns.spells
  local rejected = {}
  local garrote_cost = tal.garrote_energy_cost or ((tal.tier_set and tal.tier_set.mid1_4pc) and 35 or 45)
  local mid2_2pc = (tal.tier_set and tal.tier_set.mid2_2pc == true) or false

  local function reject(action_id, reason_code, reason)
    rejected[#rejected + 1] = { action_id = action_id, reason_code = reason_code, reason = reason }
  end

  -- 1. Out-of-Combat Buff & Poison Maintenance
  if not snap.in_combat and not p.casting and not p.channeling then
    if spec_cfg.autoPoisons ~= false then
      local lethal_main = (spec_cfg.lethalMainPoison == "instant") and Spells.SPELLS.INSTANT_POISON or Spells.SPELLS.DEADLY_POISON
      local lethal_main_buff = (spec_cfg.lethalMainPoison == "instant") and Spells.BUFFS.INSTANT_POISON_WEAPON or Spells.BUFFS.DEADLY_POISON_WEAPON
      if cs:is_learned(lethal_main) and cs:buff_remains(snap, lethal_main_buff) < 120 then
        return build_rec(cs, lethal_main, p.unit, "apply_lethal_poison", "utility",
          "ASSA_OOC_LETHAL_POISON", "Main lethal poison missing or < 2m remaining", 0.99),
          { hero_tree = tal.hero_tree, tier_set = tal.tier_set, rejected = rejected }
      end
      if spec_cfg.lethalOffPoison == "amplifying" and cs:is_learned(Spells.SPELLS.AMPLIFYING_POISON)
          and cs:buff_remains(snap, Spells.BUFFS.AMPLIFYING_POISON_WPN) < 120 then
        return build_rec(cs, Spells.SPELLS.AMPLIFYING_POISON, p.unit, "apply_amplifying_poison", "utility",
          "ASSA_OOC_AMPLIFYING_POISON", "Amplifying Poison missing or < 2m remaining", 0.99),
          { hero_tree = tal.hero_tree, tier_set = tal.tier_set, rejected = rejected }
      end
      local nonlethal = Spells.SPELLS.ATROPHIC_POISON
      local nonlethal_buff = Spells.BUFFS.ATROPHIC_POISON_WPN
      if spec_cfg.nonLethalPoison == "crippling" then
        nonlethal, nonlethal_buff = Spells.SPELLS.CRIPPLING_POISON, Spells.BUFFS.CRIPPLING_POISON_WPN
      elseif spec_cfg.nonLethalPoison == "numbing" then
        nonlethal, nonlethal_buff = Spells.SPELLS.NUMBING_POISON, Spells.BUFFS.NUMBING_POISON_WPN
      end
      if cs:is_learned(nonlethal) and cs:buff_remains(snap, nonlethal_buff) < 120 then
        return build_rec(cs, nonlethal, p.unit, "apply_nonlethal_poison", "utility",
          "ASSA_OOC_NONLETHAL_POISON", "Non-lethal poison missing or < 2m remaining", 0.98),
          { hero_tree = tal.hero_tree, tier_set = tal.tier_set, rejected = rejected }
      end
    end

    if spec_cfg.autoStealthOoc ~= false and not p.stealthed and cs:is_learned(Spells.SPELLS.STEALTH)
        and ctx.adapter:get_spell_cooldown(Spells.SPELLS.STEALTH[1]) <= 0.1 then
      return build_rec(cs, Spells.SPELLS.STEALTH, p.unit, "stealth", "utility",
        "ASSA_OOC_STEALTH", "Entering Stealth out of combat for Improved Garrote / Ambush opener", 0.95),
        { hero_tree = tal.hero_tree, tier_set = tal.tier_set, rejected = rejected }
    end
  end

  local target = targets.primary
  if not target then
    return nil, { hero_tree = tal.hero_tree, tier_set = tal.tier_set, rejected = rejected }
  end

  -- Precompute primary debuff/buff values once for both APL parity and decision tree
  local deb = target.debuffs
  local garrote_rem  = debuff_rem_fast(deb, 703)
  local rupture_rem  = debuff_rem_fast(deb, 1943)
  local deathmark_rem = debuff_rem_fast(deb, 360194)
  local deathmark_up = deathmark_rem > 0
  local kingsbane_rem = cs:debuff_remains(deb, Spells.DEBUFFS.KINGSBANE)
  local caustic_rem   = debuff_rem_fast(deb, 421976)
  local crimson_tempest_rem = cs:debuff_remains(deb, Spells.DEBUFFS.CRIMSON_TEMPEST)
  local p_buffs = p.buffs
  local envenom_rem  = debuff_rem_fast(p_buffs, 32645)
  local imp_garrote  = (p_buffs ~= nil) and (p_buffs[392401] ~= nil or p_buffs[392403] ~= nil) or false
  local darkest_night = (p_buffs ~= nil) and (p_buffs[457280] ~= nil) or false
  local blindside    = (p_buffs ~= nil) and (p_buffs[121153] ~= nil) or false
  local lingering_darkness_rem = debuff_rem_fast(p_buffs, 457273)
  local scent_entry = p_buffs and p_buffs[394080] or nil
  local scent_stacks = scent_entry and scent_entry.stacks or 0
  local garrote_pmult = cs:get_dot_pmultiplier(target.unit, 703, garrote_rem)
  local is_single    = not targets.is_aoe
  local min_dot_ttd  = rot_cfg.minTtdDotApplySec or 10
  local pandemic_ratio = rot_cfg.pandemicRatio or 0.30
  local min_fin_cp   = spec_cfg.minFinisherCp or 5

  -- Count bleeds + Caustic Spatter across AoE targets in a single pass
  local garrote_count, rupture_count, caustic_count = 0, 0, 0
  local aoe_enemies = targets.aoe_enemies
  if aoe_enemies then
    for i = 1, #aoe_enemies do
      local d = aoe_enemies[i].debuffs
      if d then
        if d[703] ~= nil then garrote_count = garrote_count + 1 end
        if d[1943] ~= nil then rupture_count = rupture_count + 1 end
        if d[421976] ~= nil then caustic_count = caustic_count + 1 end
      end
    end
  end

  -- Optional SimC APL Parity check (runs in Diagnostics / offline verification)
  local apl_parity, unsupported_exprs = nil, {}
  if rot_cfg.useAplDiagnostics ~= false then
    BLEED_COUNTS.garrote = garrote_count
    BLEED_COUNTS.rupture = rupture_count
    BLEED_COUNTS.caustic_spatter = caustic_count

    APL_CTX.config = cfg
    APL_CTX.snap = snap
    APL_CTX.player = p
    APL_CTX.combat_state = cs
    APL_CTX.targets = targets
    APL_CTX.res_pred = ctx.res_pred
    APL_CTX.cooldowns = ctx.cooldowns
    APL_CTX.cd = cd
    APL_CTX.encounter = ctx.encounter
    APL_CTX.talents = tal
    APL_CTX.bleed_counts = BLEED_COUNTS
    APL_CTX.fok_targets = math.max(1, targets.target_count)
    APL_CTX.garrote_cost = garrote_cost
    APL_CTX.pandemic_ratio = pandemic_ratio
    APL_CTX.garrote_rem = garrote_rem
    APL_CTX.rupture_rem = rupture_rem
    APL_CTX.deathmark_rem = deathmark_rem
    APL_CTX.kingsbane_rem = kingsbane_rem
    APL_CTX.caustic_rem = caustic_rem
    APL_CTX.crimson_tempest_rem = crimson_tempest_rem
    APL_CTX.envenom_rem = envenom_rem
    APL_CTX.imp_garrote = imp_garrote
    APL_CTX.darkest_night = darkest_night
    APL_CTX.blindside = blindside
    APL_CTX.lingering_darkness_rem = lingering_darkness_rem
    APL_CTX.scent_stacks = scent_stacks
    APL_CTX.garrote_pmult = garrote_pmult
    APL_CTX._eval_target = nil
    APL_CTX._current_action = nil

    local ok_apl, hit = pcall(APL_EVALUATOR.run, APL_EVALUATOR, COMPILED_APL, APL_CTX, apl_action_ready)
    clear_apl_ctx()
    if not ok_apl then
      error(hit, 0)
    end

    if hit then
      apl_parity = {
        action = hit.action,
        list = hit.list,
        raw = hit.raw,
        target = hit.target and hit.target.unit or nil,
        target_name = hit.target and hit.target.name or nil,
      }
    end
    local unsup = APL_EVALUATOR:unsupported_list()
    if #unsup > 0 then
      for i = 1, #unsup do
        local u = unsup[i]
        unsupported_exprs[i] = { expr = u.expr, reason = u.reason }
      end
    end
  end

  local function finish(rec)
    return rec, {
      hero_tree = tal.hero_tree,
      tier_set = tal.tier_set,
      rejected = rejected,
      apl_parity = apl_parity,
      unsupported_expressions = unsupported_exprs,
    }
  end

  if cfg.movement and cfg.movement.requireLos ~= false and not ctx.movement.in_los then
    reject("melee_abilities", "OUT_OF_LOS", string.format("Target %s is out of line of sight", target.name))
    return finish(build_rec(cs, 0, target.unit, "move_to_los", "wait",
      "ASSA_OUT_OF_LOS", string.format("Target %s out of line of sight", target.name), 0.99))
  end

  if not ctx.movement.in_melee then
    reject("melee_abilities", "OUT_OF_MELEE_RANGE", string.format("Target %s is %.1f yds away", target.name, target.melee_dist))
    return finish(build_rec(cs, 0, target.unit, "move_to_melee", "wait",
      "ASSA_OUT_OF_RANGE", string.format("Target %s out of melee range (%.1f yds)", target.name, target.melee_dist), 0.99))
  end

  -- 2. Tricks of the Trade on tank in combat (M+/Raid)
  if snap.in_combat and spec_cfg.autoTricksOnTank ~= false and cs:is_learned(Spells.SPELLS.TRICKS_OF_THE_TRADE)
      and ctx.adapter:get_spell_cooldown(Spells.SPELLS.TRICKS_OF_THE_TRADE[1]) <= 0.1 then
    local tank = targets.allies and targets.allies[1]
    if tank and tank.is_tank and tank.dist <= 40 then
      return finish(build_rec(cs, Spells.SPELLS.TRICKS_OF_THE_TRADE, tank.unit, "tricks_of_the_trade", "utility",
        "ASSA_TRICKS_TANK", "Redirecting threat to tank " .. tank.name, 0.88, { off_gcd = true }))
    end
  end

  -- 3. Thistle Tea (emergency energy recovery / fight end dump)
  if snap.in_combat and cs:is_learned(Spells.SPELLS.THISTLE_TEA) and cd.thistle_tea and cd.thistle_tea.ready
      and not cs:has_buff(snap, Spells.BUFFS.THISTLE_TEA) then
    if p.energy_pct < (spec_cfg.thistleTeaAutoPct or 30) or target.ttd < 10 then
      return finish(build_rec(cs, Spells.SPELLS.THISTLE_TEA, p.unit, "thistle_tea", "cooldown",
        "ASSA_THISTLE_TEA_LOW_ENERGY", string.format("Energy at %.0f%% (TTD %.1fs) -> Thistle Tea recovery", p.energy_pct, target.ttd), 0.93, { off_gcd = true }))
    end
  end

  -- Precompute AoE targets for Caustic Spatter routing and Crimson Tempest max-Rupture targeting
  local melee_enemies = targets.melee_enemies or {}
  local ct_target, cs_target, cs_mode = target, nil, nil
  local caustic_routing_active = (not is_single) and tal.caustic_spatter and (spec_cfg.causticSpatterRouting ~= false)
  if not is_single and #melee_enemies > 0 then
    ct_target, cs_target, cs_mode = select_aoe_targets(melee_enemies, target)
    if not caustic_routing_active then
      cs_target, cs_mode = nil, nil
    end
  end

  -- 4. Opener Ambush when Blindside + Improved Ambush & !Shrouded Suffocation (SimC line)
  if p.stealthed and is_single and tal.blindside and tal.improved_ambush and not tal.shrouded_suffocation and p.energy >= 50 then
    return finish(build_rec(cs, Spells.SPELLS.AMBUSH, target.unit, "ambush_opener", "builder",
      "ASSA_STEALTH_AMBUSH_OPENER", "Stealth ST opener with Blindside + Improved Ambush", 0.91))
  end

  -- 5. Deathstalker Mark for Death swap when primary lacks Mark and Darkest Night isn't ready
  if tal.deathstalkers_mark and tal.mark_for_death and not darkest_night
      and not cs:has_debuff(deb, Spells.DEBUFFS.DEATHSTALKERS_MARK)
      and cd.mark_for_death and cd.mark_for_death.ready and target.ttd >= 8 then
    return finish(build_rec(cs, Spells.SPELLS.MARK_FOR_DEATH, target.unit, "mark_for_death", "utility",
      "ASSA_DEATHSTALKER_MARK_SWAP", "Primary target lacks Deathstalker's Mark -> Mark for Death swap", 0.90))
  end

  -- 6. Cooldown List (respects Scent of Blood AoE gate + Predictive & Encounter holds)
  local scent_gate = is_single or (not tal.scent_of_blood) or (scent_stacks >= math.min(20, 4 * math.max(1, targets.target_count)))

  if ctx.cooldowns.major_ttd_ok and scent_gate then
    if ctx.prediction.hold_major_cds then
      reject("deathmark", ctx.prediction.hold_reason_code or "PRED_HOLD_CD", ctx.prediction.hold_reason or "Predictive Engine holding major CD")
      reject("kingsbane", ctx.prediction.hold_reason_code or "PRED_HOLD_CD", ctx.prediction.hold_reason or "Predictive Engine holding major CD")
    else
      -- Deathmark: bleeds active, Kingsbane ready <=2s, Envenom buff >2s (or burst vulnerability active)
      if cs:is_learned(Spells.SPELLS.DEATHMARK) and cd.deathmark and cd.deathmark.ready then
        local kb_rem = cd.kingsbane and cd.kingsbane.remains or 0
        local kb_aligned = (not tal.kingsbane) or (spec_cfg.syncKingsbaneWithDeathmark == false) or (kb_rem <= 2.0)
        if garrote_rem > 0 and rupture_rem > 0 and kb_aligned and envenom_rem > 2.0 then
          return finish(build_rec(cs, Spells.SPELLS.DEATHMARK, target.unit, "deathmark", "cooldown",
            "ASSA_CD_DEATHMARK_SYNC",
            string.format("Garrote (%.1fs) + Rupture (%.1fs) active, Kingsbane aligned (%.1fs), Envenom (%.1fs)", garrote_rem, rupture_rem, kb_rem, envenom_rem),
            0.97))
        else
          reject("deathmark", "ASSA_CD_DEATHMARK_SETUP", "Waiting for Garrote + Rupture + Envenom >2s + Kingsbane alignment")
        end
      end

      -- On-use Trinkets & Offensive Racials during Deathmark or Vulnerability
      if deathmark_up or (ctx.encounter and ctx.encounter.flags and ctx.encounter.flags.vulnerability_active) then
        if rot_cfg.useTrinkets ~= false then
          if ctx.cooldowns.trinket1 and ctx.cooldowns.trinket1.ready then
            return finish({
              action_id = "trinket1",
              item_id = ctx.cooldowns.trinket1.item_id,
              spell_id = 0,
              spell_name = "Trinket 1",
              category = "item",
              target = p.unit,
              reason_code = "ASSA_TRINKET1_DEATHMARK",
              reason = "Deathmark/Burst active -> use Trinket 1 off-GCD",
              confidence = 0.95,
              off_gcd = true,
            })
          end
          if ctx.cooldowns.trinket2 and ctx.cooldowns.trinket2.ready then
            return finish({
              action_id = "trinket2",
              item_id = ctx.cooldowns.trinket2.item_id,
              spell_id = 0,
              spell_name = "Trinket 2",
              category = "item",
              target = p.unit,
              reason_code = "ASSA_TRINKET2_DEATHMARK",
              reason = "Deathmark/Burst active -> use Trinket 2 off-GCD",
              confidence = 0.94,
              off_gcd = true,
            })
          end
        end
        if rot_cfg.useRacials ~= false and ctx.cooldowns.racials then
          for i = 1, #ctx.cooldowns.racials do
            local r = ctx.cooldowns.racials[i]
            if r.ready then
              return finish(build_rec(cs, r.spell_id, p.unit, r.key, "cooldown",
                "ASSA_RACIAL_DEATHMARK", r.name .. " synced with Deathmark burst", 0.93, { off_gcd = true }))
            end
          end
        end
      end

      -- Kingsbane: bleeds active, Deathmark active or >52s CD, Envenom up; routes Caustic Spatter in AoE
      if tal.kingsbane and cd.kingsbane and cd.kingsbane.ready then
        local dm_rem = cd.deathmark and cd.deathmark.remains or 999
        if garrote_rem > 0 and rupture_rem > 0 and (deathmark_up or dm_rem > 52 or spec_cfg.syncKingsbaneWithDeathmark == false) and envenom_rem > 0 then
          local kb_target = cs_target or target
          local kb_rcode = "ASSA_CD_KINGSBANE"
          local kb_reason = string.format("Bleeds + Envenom active (%s)", deathmark_up and "synced with Deathmark" or string.format("Deathmark CD %.0fs", dm_rem))
          local kb_extra = nil
          if cs_target then
            local is_anchor = (cs_mode == "anchor")
            kb_rcode = is_anchor and "ASSA_CD_KINGSBANE_CAUSTIC_ANCHOR" or "ASSA_CD_KINGSBANE_CAUSTIC_APPLY"
            kb_reason = string.format("%s; Caustic Spatter %s on %s", kb_reason, is_anchor and "anchor" or "apply", kb_target.name)
            kb_extra = { target_name = kb_target.name, caustic_spatter_target = kb_target.name }
          end
          return finish(build_rec(cs, Spells.SPELLS.KINGSBANE, kb_target.unit, "kingsbane", "cooldown",
            kb_rcode, kb_reason, 0.96, kb_extra))
        else
          reject("kingsbane", "ASSA_CD_KINGSBANE_HOLD", "Holding Kingsbane for Deathmark sync or active bleeds + Envenom")
        end
      end

      -- Vanish for Improved Garrote snapshotting
      if spec_cfg.useVanishOffensively ~= false and not p.stealthed and tal.improved_garrote
          and cd.vanish and cd.vanish.ready and garrote_pmult <= 1.0 then
        local dm_rem = cd.deathmark and cd.deathmark.remains or 999
        if is_single and (deathmark_up or dm_rem > (target.ttd - 10)) and not (ctx.encounter and ctx.encounter.flags and ctx.encounter.flags.add_spawn_soon) then
          return finish(build_rec(cs, Spells.SPELLS.VANISH, p.unit, "vanish_improved_garrote", "cooldown",
            "ASSA_CD_VANISH_ST", "Vanish for Improved Garrote snapshot during Deathmark/end-of-fight", 0.91, { off_gcd = true }))
        elseif not is_single and targets.global_ttd >= 20 and garrote_rem < 6 then
          return finish(build_rec(cs, Spells.SPELLS.VANISH, p.unit, "vanish_aoe_garrote", "cooldown",
            "ASSA_CD_VANISH_AOE", "Vanish in sustained AoE to refresh Improved Garrote spread", 0.89, { off_gcd = true }))
        end
      end
    end
  else
    if not ctx.cooldowns.major_ttd_ok then
      reject("deathmark", "TTD_TOO_LOW", string.format("Target/global TTD %.1fs below major CD threshold", ctx.cooldowns.effective_ttd))
    elseif not scent_gate then
      reject("deathmark", "SCENT_OF_BLOOD_RAMP", string.format("Waiting for Scent of Blood stacks (%d) in AoE", scent_stacks))
    end
  end

  -- 7. Core DoTs: Improved Garrote -> Normal Garrote -> Rupture (uses tal.garrote_energy_cost: 35 w/ MID1 4pc)
  if (imp_garrote or p.stealthed) and (garrote_pmult <= 1.0 or garrote_rem <= (14 + (tal.razor_wire and 6 or 0) + (is_single and 0 or 4)))
      and cd.garrote and cd.garrote.ready and p.energy >= garrote_cost then
    return finish(build_rec(cs, Spells.SPELLS.GARROTE, target.unit, "garrote_empowered", "dot",
      "ASSA_DOT_GARROTE_EMPOWERED", "Applying/extending Improved Garrote empowered bleed", 0.95))
  end

  if p.cp_deficit >= 1 and (garrote_pmult <= 1.0 or not is_single) and cs:is_refreshable(garrote_rem, 18, pandemic_ratio)
      and (target.ttd - garrote_rem) > min_dot_ttd and cd.garrote and cd.garrote.ready and p.energy >= garrote_cost then
    return finish(build_rec(cs, Spells.SPELLS.GARROTE, target.unit, "garrote", "dot",
      "ASSA_DOT_GARROTE_REFRESH", string.format("Garrote refreshable (%.1fs rem, TTD %.1fs)", garrote_rem, target.ttd), 0.92))
  end

  if p.cp >= min_fin_cp and cs:is_refreshable(rupture_rem, tal.rupture_base_dur, pandemic_ratio)
      and (target.ttd - rupture_rem) > min_dot_ttd and (not darkest_night or rupture_rem <= 0) and p.energy >= 25 then
    return finish(build_rec(cs, Spells.SPELLS.RUPTURE, target.unit, "rupture", "dot",
      "ASSA_DOT_RUPTURE_REFRESH", string.format("Rupture refreshable at %d CP (%.1fs rem, TTD %.1fs)", p.cp, rupture_rem, target.ttd), 0.93))
  end

  -- Multi-dot Garrote/Rupture fallback if Crimson Tempest is not talented
  if not tal.crimson_tempest and not is_single then
    for i = 1, #melee_enemies do
      local e = melee_enemies[i]
      if e ~= target and (e.ttd >= min_dot_ttd) then
        local r_g = cs:debuff_remains(e.debuffs, Spells.DEBUFFS.GARROTE)
        if cs:is_refreshable(r_g, 18, pandemic_ratio) and cd.garrote and cd.garrote.ready and p.energy >= garrote_cost then
          return finish(build_rec(cs, Spells.SPELLS.GARROTE, e.unit, "garrote_multidot", "dot",
            "ASSA_DOT_GARROTE_CYCLE", string.format("Multi-dot Garrote on %s (%.1fs rem)", e.name, r_g), 0.87, { target_name = e.name }))
        end
        local r_r = cs:debuff_remains(e.debuffs, Spells.DEBUFFS.RUPTURE)
        if p.cp >= min_fin_cp and cs:is_refreshable(r_r, tal.rupture_base_dur, pandemic_ratio) and p.energy >= 25 then
          return finish(build_rec(cs, Spells.SPELLS.RUPTURE, e.unit, "rupture_multidot", "dot",
            "ASSA_DOT_RUPTURE_CYCLE", string.format("Multi-dot Rupture on %s (%.1fs rem)", e.name, r_r), 0.86, { target_name = e.name }))
        end
      end
    end
  end

  -- 8. Predictive Add-Spawn Pool Gate (only pool if we aren't about to overcap!)
  if ctx.prediction.pool_resources and not ctx.res_pred.overcap_risk and p.cp < p.max_cp then
    reject("early_spend", ctx.prediction.pool_reason_code, "Holding CP/Energy for imminent priority add spawn")
  end

  -- 9. Spend vs Build threshold (7 CP when Darkest Night is up, else 5+ CP)
  local should_spend = (not darkest_night and p.cp >= min_fin_cp)
    or (darkest_night and spec_cfg.darkestNightSevenCp ~= false and p.cp_deficit == 0)
    or (darkest_night and spec_cfg.darkestNightSevenCp == false and p.cp >= min_fin_cp)

  if should_spend then
    local mid2_boost_active = mid2_2pc and (envenom_rem >= 1.5)
    local mid2_note = mid2_boost_active and " [MID2 2pc +10% Envenom / +3% all dmg active]" or ""
    local env_target = cs_target or target

    local function make_envenom(action_id, default_rcode, default_reason, conf)
      local rcode = default_rcode
      local rmsg = default_reason
      local extra = nil
      if cs_target then
        local is_anchor = (cs_mode == "anchor")
        rcode = is_anchor and "ASSA_SPEND_ENVENOM_CAUSTIC_ANCHOR" or "ASSA_SPEND_ENVENOM_CAUSTIC_APPLY"
        rmsg = string.format("%s; Caustic Spatter %s on %s", rmsg, is_anchor and "anchor" or "apply", env_target.name)
        extra = { target_name = env_target.name, caustic_spatter_target = env_target.name }
      end
      if mid2_boost_active then
        extra = extra or {}
        extra.mid2_2pc_active = true
        rmsg = rmsg .. mid2_note
      end
      return finish(build_rec(cs, Spells.SPELLS.ENVENOM, env_target.unit, action_id, "finisher",
        rcode, rmsg, conf, extra))
    end

    if darkest_night and p.cp_deficit == 0 and p.energy >= 35 then
      local dn_reason = string.format("7-CP Darkest Night empowered Envenom (%d/%d CP)", p.cp, p.max_cp)
      local dn_extra = nil
      if cs_target then
        dn_reason = string.format("%s; Caustic Spatter %s on %s", dn_reason, (cs_mode == "anchor") and "anchor" or "apply", env_target.name)
        dn_extra = { target_name = env_target.name, caustic_spatter_target = env_target.name }
      end
      if mid2_boost_active then
        dn_extra = dn_extra or {}
        dn_extra.mid2_2pc_active = true
        dn_reason = dn_reason .. mid2_note
      end
      return finish(build_rec(cs, Spells.SPELLS.ENVENOM, env_target.unit, "envenom_darkest_night", "finisher",
        "ASSA_SPEND_ENVENOM_DARKEST_NIGHT", dn_reason, 0.98, dn_extra))
    end

    local chain_win = spec_cfg.envenomChainWindowSec or 1.2
    local eff_chain_win = mid2_2pc and math.max(chain_win, 1.5) or chain_win
    if envenom_rem <= eff_chain_win or deathmark_up then
      if p.energy >= 35 then
        return make_envenom("envenom_chain", "ASSA_SPEND_ENVENOM_CHAIN",
          deathmark_up and "Deathmark active -> Envenom burst spend" or string.format("Chaining Envenom (%.2fs buff rem)", envenom_rem),
          0.94)
      end
    elseif p.energy_pct > 70 or targets.global_ttd < 15 then
      if p.energy >= 35 then
        return make_envenom("envenom_overcap", "ASSA_SPEND_ENVENOM_OVERCAP",
          string.format("Energy at %.0f%% -> Envenom to prevent overcap", p.energy_pct), 0.91)
      end
    elseif p.energy_pct > 30 and (target.ttd < 12 or targets.target_count >= 4) and p.energy >= 35 then
      return make_envenom("envenom_aoe_cycle", "ASSA_SPEND_ENVENOM_AOE",
        "AoE/short-TTD Envenom spend to keep buffs rolling", 0.89)
    elseif rot_cfg.allowPooling == false and p.energy >= 35 then
      return make_envenom("envenom_no_pool", "ASSA_SPEND_ENVENOM_NO_POOL",
        "Pooling disabled -> immediate Envenom spend", 0.90)
    else
      local pool_extra = mid2_boost_active and { mid2_2pc_active = true } or nil
      reject("envenom", "ASSA_POOLING_ENVENOM", string.format("Pooling Energy (%.0f%%) while Envenom buff has %.1fs rem", p.energy_pct, envenom_rem))
      return finish(build_rec(cs, 0, target.unit, "pool_energy", "pool",
        "ASSA_POOL_FOR_ENVENOM_CHAIN",
        string.format("Pooling Energy (%.0f%%) to chain Envenom cleanly (%.1fs rem)%s", p.energy_pct, envenom_rem, mid2_note),
        0.85, pool_extra))
    end
  end

  -- 10. Generators
  -- Midnight Crimson Tempest AoE bleed-spreading generator (target_if=max:dot.rupture.remains)
  if not is_single and tal.crimson_tempest and spec_cfg.crimsonTempestSpread ~= false then
    if (garrote_count < targets.target_count or rupture_count < targets.target_count)
        and (rupture_rem > 5 or ctx.res_pred.regen_per_sec > 40) and p.energy >= 45 then
      return finish(build_rec(cs, Spells.SPELLS.CRIMSON_TEMPEST, ct_target.unit, "crimson_tempest", "builder",
        "ASSA_GEN_CRIMSON_TEMPEST_SPREAD",
        string.format("Crimson Tempest spreading bleeds (%d/%d Garrote, %d/%d Rupture; anchor %s)", garrote_count, targets.target_count, rupture_count, targets.target_count, ct_target.name),
        0.95, { target_name = ct_target.name }))
    end
  end

  -- Deathstalker ST Shiv / Fan of Knives 6->7 CP precision trick
  if is_single and tal.toxic_stiletto and tal.darkest_night and cd.shiv and cd.shiv.ready and p.energy >= 20 then
    return finish(build_rec(cs, Spells.SPELLS.SHIV, target.unit, "shiv_st", "builder",
      "ASSA_GEN_SHIV_ST", "Toxic Stiletto + Deathstalker Shiv on CD", 0.90))
  end
  if is_single and darkest_night and p.cp_deficit == 1 and p.energy >= 35 then
    return finish(build_rec(cs, Spells.SPELLS.FAN_OF_KNIVES, target.unit, "fok_darkest_night_1cp", "builder",
      "ASSA_GEN_FOK_1CP_CAP", "At 6/7 CP with Darkest Night -> 1-CP Fan of Knives avoids waste", 0.92))
  end

  local fok_thresh = 1 + ((tal.blindside and not tal.clear_the_witnesses) and 1 or 0)
  if targets.target_count > fok_thresh then
    if p.energy >= 35 then
      return finish(build_rec(cs, Spells.SPELLS.FAN_OF_KNIVES, target.unit, "fan_of_knives", "builder",
        "ASSA_GEN_FOK_AOE", string.format("AoE builder Fan of Knives (%d targets > %d threshold)", targets.target_count, fok_thresh), 0.91))
    end
  else
    if (p.stealthed or blindside) and p.energy >= 50 then
      return finish(build_rec(cs, Spells.SPELLS.AMBUSH, target.unit, "ambush", "builder",
        "ASSA_GEN_AMBUSH", blindside and "Blindside proc -> Ambush" or "Stealthed -> Ambush", 0.92))
    end
    if p.energy >= 50 then
      return finish(build_rec(cs, Spells.SPELLS.MUTILATE, target.unit, "mutilate", "builder",
        "ASSA_GEN_MUTILATE", string.format("Building Combo Points (%d/%d CP)", p.cp, p.max_cp), 0.90))
    end
  end

  -- 11. Graceful Energy Starvation / Wait
  return finish(build_rec(cs, 0, target.unit, "wait_energy", "pool",
    "ASSA_WAIT_ENERGY", string.format("Waiting for Energy (%d/%d, regen %.1f/s)", p.energy, p.max_energy, ctx.res_pred.regen_per_sec), 0.88))
end

function M.build_descriptor(adapter)
  local class_id = 4
  local spec_id = 1
  if adapter and type(adapter.class_ids) == "function" then
    local cids = adapter:class_ids()
    if type(cids) == "table" and type(cids.ROGUE) == "number" then
      class_id = cids.ROGUE
    end
  end
  if adapter and type(adapter.spec_enum) == "function" then
    local se = adapter:spec_enum()
    if se and se.get_spec_id_from_enum and se.spec_enum and se.spec_enum.ASSASSINATION_ROGUE then
      local ok, id = pcall(se.get_spec_id_from_enum, se.spec_enum.ASSASSINATION_ROGUE)
      if ok and type(id) == "number" and id > 0 then
        spec_id = id
      end
    end
  end

  return {
    key = M.SPEC_KEY,
    id = M.SPEC_KEY,
    class_id = class_id,
    spec_id = spec_id,
    spec_name = M.SPEC_NAME,
    role = M.ROLE,
    contract_version = M.CONTRACT_VERSION,
    spell_registry = M.spell_registry,
    talent_registry = M.talent_registry,
    watched_cooldowns = M.watched_cooldowns,
    cooldown_sync_pairs = M.cooldown_sync_pairs,
    defensive_kit = M.defensive_kit,
    interrupt_kit = M.interrupt_kit,
    resource_model = M.resource_model,
    combat_state_hooks = M.combat_state_hooks,
    telemetry_auras = M.telemetry_auras,
    count_active_bleeds = M.count_active_bleeds,
    config_defaults = M.config_defaults,
    validate_config = M.validate_config,
    has_venomous_wounds = true,
    recommend = M.recommend,
  }
end

return M
