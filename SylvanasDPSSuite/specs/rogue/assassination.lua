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
    FEINT            = Spells.SPELLS.FEINT[1],
    CLOAK_OF_SHADOWS = Spells.SPELLS.CLOAK_OF_SHADOWS[1],
    EVASION          = Spells.SPELLS.EVASION[1],
    CRIMSON_VIAL     = Spells.SPELLS.CRIMSON_VIAL[1],
  }
end

function M.interrupt_kit()
  return {
    kick_id        = Spells.SPELLS.KICK[1],
    kick_name      = "Kick",
    kick_range     = 6.5,
    cheap_shot_id  = Spells.SPELLS.CHEAP_SHOT[1],
    kidney_shot_id = Spells.SPELLS.KIDNEY_SHOT[1],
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
    },
  }
end

function M.count_active_bleeds(snap, targets, combat_state)
  local count = 0
  for i = 1, #(targets.enemies or {}) do
    local deb = targets.enemies[i].debuffs
    if combat_state:has_debuff(deb, Spells.DEBUFFS.GARROTE) then count = count + 1 end
    if combat_state:has_debuff(deb, Spells.DEBUFFS.RUPTURE) then count = count + 1 end
  end
  return count
end

--- SimC APL token resolver mapped onto live/predicted Brain context.
local function apl_resolver(ident, ctx)
  local snap = ctx.snap
  local p = snap.player
  local cs = ctx.combat_state
  local t = ctx.targets.primary
  local deb = t and t.debuffs or {}
  local tal = ctx.talents
  local cd = ctx.cooldowns.spells
  local act = ctx._current_action

  if ident == "stealthed.rogue" then return p.stealthed and 1 or 0, true end
  if ident == "combo_points" then return p.cp, true end
  if ident == "combo_points.deficit" then return p.cp_deficit, true end
  if ident == "energy" then return p.energy, true end
  if ident == "energy.pct" then return p.energy_pct, true end
  if ident == "energy.regen_combined" then return ctx.res_pred.regen_per_sec, true end
  if ident == "spell_targets.fan_of_knives" then return math.max(1, ctx.targets.target_count), true end
  if ident == "target.time_to_die" then return t and t.ttd or 0, true end
  if ident == "fight_remains" then return ctx.targets.global_ttd or 0, true end
  if ident == "main_hand.dagger" or ident == "off_hand.dagger" then return 1, true end

  -- Buffs
  if ident == "buff.darkest_night.up" then return cs:has_buff(snap, Spells.BUFFS.DARKEST_NIGHT) and 1 or 0, true end
  if ident == "buff.improved_garrote.up" then return cs:has_buff(snap, Spells.BUFFS.IMPROVED_GARROTE) and 1 or 0, true end
  if ident == "buff.envenom.up" then return cs:has_buff(snap, Spells.BUFFS.ENVENOM) and 1 or 0, true end
  if ident == "buff.envenom.remains" then return cs:buff_remains(snap, Spells.BUFFS.ENVENOM), true end
  if ident == "buff.deathmark.up" then return cs:has_debuff(deb, Spells.DEBUFFS.DEATHMARK) and 1 or 0, true end
  if ident == "buff.scent_of_blood.stack" then return cs:buff_stacks(snap, Spells.BUFFS.SCENT_OF_BLOOD), true end

  -- DoTs
  local garrote_rem = cs:debuff_remains(deb, Spells.DEBUFFS.GARROTE)
  local rupture_rem = cs:debuff_remains(deb, Spells.DEBUFFS.RUPTURE)
  if ident == "dot.garrote.ticking" then return garrote_rem > 0 and 1 or 0, true end
  if ident == "dot.garrote.remains" then return garrote_rem, true end
  if ident == "dot.garrote.pmultiplier" then return t and cs:get_dot_pmultiplier(t.unit, 703, garrote_rem) or 1.0, true end
  if ident == "dot.rupture.ticking" then return rupture_rem > 0 and 1 or 0, true end
  if ident == "dot.rupture.remains" then return rupture_rem, true end
  if ident == "dot.deathmark.ticking" then return cs:has_debuff(deb, Spells.DEBUFFS.DEATHMARK) and 1 or 0, true end
  if ident == "active_dot.garrote" then return ctx.bleed_counts.garrote, true end
  if ident == "active_dot.rupture" then return ctx.bleed_counts.rupture, true end

  -- Action-scoped DoT tokens (SimC resolves unqualified remains/pmultiplier/refreshable to current action)
  if ident == "remains" then
    if act == "rupture" then return rupture_rem, true end
    if act == "crimson_tempest" then return cs:debuff_remains(deb, Spells.DEBUFFS.CRIMSON_TEMPEST), true end
    return garrote_rem, true
  end
  if ident == "pmultiplier" then
    if act == "rupture" then return 1.0, true end
    return t and cs:get_dot_pmultiplier(t.unit, 703, garrote_rem) or 1.0, true
  end
  if ident == "refreshable" then
    local ratio = (ctx.config and ctx.config.rotation and ctx.config.rotation.pandemicRatio) or 0.30
    if act == "rupture" then
      return cs:is_refreshable(rupture_rem, tal.rupture_base_dur, ratio) and 1 or 0, true
    elseif act == "crimson_tempest" then
      local cr = cs:debuff_remains(deb, Spells.DEBUFFS.CRIMSON_TEMPEST)
      return cs:is_refreshable(cr, 12, ratio) and 1 or 0, true
    end
    return cs:is_refreshable(garrote_rem, 18, ratio) and 1 or 0, true
  end

  -- Cooldowns
  if ident == "cooldown.kingsbane.remains" then return cd.kingsbane and cd.kingsbane.remains or 999, true end
  if ident == "cooldown.deathmark.remains" then return cd.deathmark and cd.deathmark.remains or 999, true end

  -- Talents
  if ident == "talent.blindside" then return tal.blindside and 1 or 0, true end
  if ident == "talent.improved_ambush" then return tal.improved_ambush and 1 or 0, true end
  if ident == "talent.shrouded_suffocation" then return tal.shrouded_suffocation and 1 or 0, true end
  if ident == "talent.scent_of_blood" then return tal.scent_of_blood and 1 or 0, true end
  if ident == "talent.scent_of_blood.rank" then return tal.scent_of_blood and 2 or 0, true end
  if ident == "talent.improved_garrote" then return tal.improved_garrote and 1 or 0, true end
  if ident == "talent.razor_wire" then return tal.razor_wire and 1 or 0, true end
  if ident == "talent.toxic_stiletto" then return tal.toxic_stiletto and 1 or 0, true end
  if ident == "talent.darkest_night" then return tal.darkest_night and 1 or 0, true end
  if ident == "talent.clear_the_witnesses" then return tal.clear_the_witnesses and 1 or 0, true end

  -- Theoretical SimC raid_event tokens bridged via EncounterEngine when available
  if ident == "raid_event.adds.in" then
    local up = ctx.encounter and ctx.encounter.upcoming or {}
    for i = 1, #up do
      if up[i].category == "add_spawn" then return up[i].in_sec, true end
    end
    return 999, false, "simc_theoretical_raid_event_adds_in"
  end
  if ident == "raid_event.adds.remains" then
    return 0, false, "simc_theoretical_raid_event_adds_remains"
  end

  return 0, false, "unmapped_simc_token"
end

function M.recommend(ctx)
  local snap = ctx.snap
  local p = snap.player
  local cs = ctx.combat_state
  local targets = ctx.targets
  local cfg = ctx.config
  local spec_cfg = (cfg.specs and cfg.specs.rogue_assassination) or {}
  local tal = Talents.detect(cs, snap)
  local cd = ctx.cooldowns.spells
  local rejected = {}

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
          { hero_tree = tal.hero_tree, rejected = rejected }
      end
      if spec_cfg.lethalOffPoison == "amplifying" and cs:is_learned(Spells.SPELLS.AMPLIFYING_POISON)
          and cs:buff_remains(snap, Spells.BUFFS.AMPLIFYING_POISON_WPN) < 120 then
        return build_rec(cs, Spells.SPELLS.AMPLIFYING_POISON, p.unit, "apply_amplifying_poison", "utility",
          "ASSA_OOC_AMPLIFYING_POISON", "Amplifying Poison missing or < 2m remaining", 0.99),
          { hero_tree = tal.hero_tree, rejected = rejected }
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
          { hero_tree = tal.hero_tree, rejected = rejected }
      end
    end

    if spec_cfg.autoStealthOoc ~= false and not p.stealthed and cs:is_learned(Spells.SPELLS.STEALTH)
        and ctx.adapter:get_spell_cooldown(Spells.SPELLS.STEALTH[1]) <= 0.1 then
      return build_rec(cs, Spells.SPELLS.STEALTH, p.unit, "stealth", "utility",
        "ASSA_OOC_STEALTH", "Entering Stealth out of combat for Improved Garrote / Ambush opener", 0.95),
        { hero_tree = tal.hero_tree, rejected = rejected }
    end
  end

  local target = targets.primary
  if not target then
    return nil, { hero_tree = tal.hero_tree, rejected = rejected }
  end

  -- Count bleeds across AoE targets
  local garrote_count, rupture_count = 0, 0
  for i = 1, #(targets.aoe_enemies or {}) do
    local d = targets.aoe_enemies[i].debuffs
    if cs:has_debuff(d, Spells.DEBUFFS.GARROTE) then garrote_count = garrote_count + 1 end
    if cs:has_debuff(d, Spells.DEBUFFS.RUPTURE) then rupture_count = rupture_count + 1 end
  end

  -- Optional SimC APL Parity check (runs in Diagnostics / offline verification)
  local apl_parity, unsupported_exprs = nil, {}
  if cfg.rotation.useAplDiagnostics ~= false then
    local apl_ctx = {
      config = cfg,
      snap = snap,
      combat_state = cs,
      targets = targets,
      res_pred = ctx.res_pred,
      cooldowns = ctx.cooldowns,
      encounter = ctx.encounter,
      talents = tal,
      bleed_counts = { garrote = garrote_count, rupture = rupture_count },
    }
    local ev = APLEngine.new_evaluator(apl_resolver)
    local hit = ev:run(COMPILED_APL, apl_ctx, function(act)
      if act == "kick" then return false end -- Handled by InterruptEngine
      if act == "stealth" then return not p.stealthed and not snap.in_combat end
      if act == "deathmark" then return cd.deathmark and cd.deathmark.ready and cs:is_learned(Spells.SPELLS.DEATHMARK) end
      if act == "kingsbane" then return cd.kingsbane and cd.kingsbane.ready and cs:is_learned(Spells.SPELLS.KINGSBANE) end
      if act == "vanish" then return cd.vanish and cd.vanish.ready and cs:is_learned(Spells.SPELLS.VANISH) end
      if act == "garrote" then return cd.garrote and cd.garrote.ready and cs:is_learned(Spells.SPELLS.GARROTE) and p.energy >= 45 end
      if act == "thistle_tea" then return cd.thistle_tea and cd.thistle_tea.ready and cs:is_learned(Spells.SPELLS.THISTLE_TEA) end
      if act == "crimson_tempest" then return cs:is_learned(Spells.SPELLS.CRIMSON_TEMPEST) and p.energy >= 45 end
      if act == "shiv" then return cd.shiv and cd.shiv.ready and cs:is_learned(Spells.SPELLS.SHIV) and p.energy >= 20 end
      if act == "ambush" then return p.stealthed or cs:has_buff(snap, Spells.BUFFS.BLINDSIDE) end
      return true
    end)
    apl_parity = hit and { action = hit.action, list = hit.list, raw = hit.raw } or nil
    unsupported_exprs = ev:unsupported_list()
  end

  local function finish(rec)
    return rec, {
      hero_tree = tal.hero_tree,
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

  local deb = target.debuffs
  local garrote_rem  = cs:debuff_remains(deb, Spells.DEBUFFS.GARROTE)
  local rupture_rem  = cs:debuff_remains(deb, Spells.DEBUFFS.RUPTURE)
  local deathmark_up = cs:has_debuff(deb, Spells.DEBUFFS.DEATHMARK)
  local envenom_rem  = cs:buff_remains(snap, Spells.BUFFS.ENVENOM)
  local imp_garrote  = cs:has_buff(snap, Spells.BUFFS.IMPROVED_GARROTE)
  local darkest_night = cs:has_buff(snap, Spells.BUFFS.DARKEST_NIGHT)
  local blindside    = cs:has_buff(snap, Spells.BUFFS.BLINDSIDE)
  local garrote_pmult = cs:get_dot_pmultiplier(target.unit, 703, garrote_rem)
  local is_single    = not targets.is_aoe
  local min_dot_ttd  = cfg.rotation.minTtdDotApplySec or 10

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
  local scent_stacks = cs:buff_stacks(snap, Spells.BUFFS.SCENT_OF_BLOOD)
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
        if cfg.rotation.useTrinkets ~= false then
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
        if cfg.rotation.useRacials ~= false and ctx.cooldowns.racials then
          for i = 1, #ctx.cooldowns.racials do
            local r = ctx.cooldowns.racials[i]
            if r.ready then
              return finish(build_rec(cs, r.spell_id, p.unit, r.key, "cooldown",
                "ASSA_RACIAL_DEATHMARK", r.name .. " synced with Deathmark burst", 0.93, { off_gcd = true }))
            end
          end
        end
      end

      -- Kingsbane: bleeds active, Deathmark active or >52s CD, Envenom up
      if tal.kingsbane and cd.kingsbane and cd.kingsbane.ready then
        local dm_rem = cd.deathmark and cd.deathmark.remains or 999
        if garrote_rem > 0 and rupture_rem > 0 and (deathmark_up or dm_rem > 52 or spec_cfg.syncKingsbaneWithDeathmark == false) and envenom_rem > 0 then
          return finish(build_rec(cs, Spells.SPELLS.KINGSBANE, target.unit, "kingsbane", "cooldown",
            "ASSA_CD_KINGSBANE",
            string.format("Bleeds + Envenom active (%s)", deathmark_up and "synced with Deathmark" or string.format("Deathmark CD %.0fs", dm_rem)),
            0.96))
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

  -- 7. Core DoTs: Improved Garrote -> Normal Garrote -> Rupture
  if (imp_garrote or p.stealthed) and (garrote_pmult <= 1.0 or garrote_rem <= (14 + (tal.razor_wire and 6 or 0) + (is_single and 0 or 4)))
      and cd.garrote and cd.garrote.ready and p.energy >= 45 then
    return finish(build_rec(cs, Spells.SPELLS.GARROTE, target.unit, "garrote_empowered", "dot",
      "ASSA_DOT_GARROTE_EMPOWERED", "Applying/extending Improved Garrote empowered bleed", 0.95))
  end

  if p.cp_deficit >= 1 and (garrote_pmult <= 1.0 or not is_single) and cs:is_refreshable(garrote_rem, 18, cfg.rotation.pandemicRatio)
      and (target.ttd - garrote_rem) > min_dot_ttd and cd.garrote and cd.garrote.ready and p.energy >= 45 then
    return finish(build_rec(cs, Spells.SPELLS.GARROTE, target.unit, "garrote", "dot",
      "ASSA_DOT_GARROTE_REFRESH", string.format("Garrote refreshable (%.1fs rem, TTD %.1fs)", garrote_rem, target.ttd), 0.92))
  end

  if p.cp >= (spec_cfg.minFinisherCp or 5) and cs:is_refreshable(rupture_rem, tal.rupture_base_dur, cfg.rotation.pandemicRatio)
      and (target.ttd - rupture_rem) > min_dot_ttd and (not darkest_night or rupture_rem <= 0) and p.energy >= 25 then
    return finish(build_rec(cs, Spells.SPELLS.RUPTURE, target.unit, "rupture", "dot",
      "ASSA_DOT_RUPTURE_REFRESH", string.format("Rupture refreshable at %d CP (%.1fs rem, TTD %.1fs)", p.cp, rupture_rem, target.ttd), 0.93))
  end

  -- Multi-dot Garrote/Rupture fallback if Crimson Tempest is not talented
  if not tal.crimson_tempest and not is_single then
    for i = 1, #(targets.melee_enemies or {}) do
      local e = targets.melee_enemies[i]
      if e ~= target and (e.ttd >= min_dot_ttd) then
        local r_g = cs:debuff_remains(e.debuffs, Spells.DEBUFFS.GARROTE)
        if cs:is_refreshable(r_g, 18, cfg.rotation.pandemicRatio) and cd.garrote and cd.garrote.ready and p.energy >= 45 then
          return finish(build_rec(cs, Spells.SPELLS.GARROTE, e.unit, "garrote_multidot", "dot",
            "ASSA_DOT_GARROTE_CYCLE", string.format("Multi-dot Garrote on %s (%.1fs rem)", e.name, r_g), 0.87))
        end
        local r_r = cs:debuff_remains(e.debuffs, Spells.DEBUFFS.RUPTURE)
        if p.cp >= 5 and cs:is_refreshable(r_r, tal.rupture_base_dur, cfg.rotation.pandemicRatio) and p.energy >= 25 then
          return finish(build_rec(cs, Spells.SPELLS.RUPTURE, e.unit, "rupture_multidot", "dot",
            "ASSA_DOT_RUPTURE_CYCLE", string.format("Multi-dot Rupture on %s (%.1fs rem)", e.name, r_r), 0.86))
        end
      end
    end
  end

  -- 8. Predictive Add-Spawn Pool Gate (only pool if we aren't about to overcap!)
  if ctx.prediction.pool_resources and not ctx.res_pred.overcap_risk and p.cp < p.max_cp then
    reject("early_spend", ctx.prediction.pool_reason_code, "Holding CP/Energy for imminent priority add spawn")
  end

  -- 9. Spend vs Build threshold (7 CP when Darkest Night is up, else 5+ CP)
  local should_spend = (not darkest_night and p.cp >= (spec_cfg.minFinisherCp or 5))
    or (darkest_night and spec_cfg.darkestNightSevenCp ~= false and p.cp_deficit == 0)
    or (darkest_night and spec_cfg.darkestNightSevenCp == false and p.cp >= (spec_cfg.minFinisherCp or 5))

  if should_spend then
    if darkest_night and p.cp_deficit == 0 and p.energy >= 35 then
      return finish(build_rec(cs, Spells.SPELLS.ENVENOM, target.unit, "envenom_darkest_night", "finisher",
        "ASSA_SPEND_ENVENOM_DARKEST_NIGHT", string.format("7-CP Darkest Night empowered Envenom (%d/%d CP)", p.cp, p.max_cp), 0.98))
    end
    local chain_win = spec_cfg.envenomChainWindowSec or 1.2
    if envenom_rem <= chain_win or deathmark_up then
      if p.energy >= 35 then
        return finish(build_rec(cs, Spells.SPELLS.ENVENOM, target.unit, "envenom_chain", "finisher",
          "ASSA_SPEND_ENVENOM_CHAIN",
          deathmark_up and "Deathmark active -> Envenom burst spend" or string.format("Chaining Envenom (%.2fs buff rem)", envenom_rem),
          0.94))
      end
    elseif p.energy_pct > 70 or targets.global_ttd < 15 then
      if p.energy >= 35 then
        return finish(build_rec(cs, Spells.SPELLS.ENVENOM, target.unit, "envenom_overcap", "finisher",
          "ASSA_SPEND_ENVENOM_OVERCAP", string.format("Energy at %.0f%% -> Envenom to prevent overcap", p.energy_pct), 0.91))
      end
    elseif p.energy_pct > 30 and (target.ttd < 12 or targets.target_count >= 4) and p.energy >= 35 then
      return finish(build_rec(cs, Spells.SPELLS.ENVENOM, target.unit, "envenom_aoe_cycle", "finisher",
        "ASSA_SPEND_ENVENOM_AOE", "AoE/short-TTD Envenom spend to keep buffs rolling", 0.89))
    elseif cfg.rotation.allowPooling == false and p.energy >= 35 then
      return finish(build_rec(cs, Spells.SPELLS.ENVENOM, target.unit, "envenom_no_pool", "finisher",
        "ASSA_SPEND_ENVENOM_NO_POOL", "Pooling disabled -> immediate Envenom spend", 0.90))
    else
      reject("envenom", "ASSA_POOLING_ENVENOM", string.format("Pooling Energy (%.0f%%) while Envenom buff has %.1fs rem", p.energy_pct, envenom_rem))
      return finish(build_rec(cs, 0, target.unit, "pool_energy", "pool",
        "ASSA_POOL_FOR_ENVENOM_CHAIN", string.format("Pooling Energy (%.0f%%) to chain Envenom cleanly (%.1fs rem)", p.energy_pct, envenom_rem), 0.85))
    end
  end

  -- 10. Generators
  -- Midnight Crimson Tempest AoE bleed-spreading generator
  if not is_single and tal.crimson_tempest and spec_cfg.crimsonTempestSpread ~= false then
    if (garrote_count < targets.target_count or rupture_count < targets.target_count)
        and (rupture_rem > 5 or ctx.res_pred.regen_per_sec > 40) and p.energy >= 45 then
      return finish(build_rec(cs, Spells.SPELLS.CRIMSON_TEMPEST, target.unit, "crimson_tempest", "builder",
        "ASSA_GEN_CRIMSON_TEMPEST_SPREAD",
        string.format("Crimson Tempest spreading bleeds (%d/%d Garrote, %d/%d Rupture)", garrote_count, targets.target_count, rupture_count, targets.target_count),
        0.95))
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

return M
