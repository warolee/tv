--[[ SylvanasHealingSuite — profiles/mythic_plus_profile.lua
     5-player Mythic+ analytical profile.
     Provides tank survivability summary, bounded member health trends (<= 5),
     group damage pattern classification, bounded pull-by-pull mana tracking
     (<= 25 pulls), dispel highlights, non-fabricated interrupt/CC stop cues,
     observed melee uptime / fistweaving contribution estimate, dungeon timeline,
     and cooldown utilization summary.
     Zero global game-client references, zero boss-mod globals, zero cast calls,
     zero hardcoded specialization spell IDs.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Config = require("core/config")
local Util = require("core/util")

local M = {}

local MAX_DISPLAY_MEMBERS = 5
local MAX_PULL_HISTORY = 25
local MAX_DISPEL_HIGHLIGHTS = 16
local MAX_TIMELINE_EVENTS = 16
local MAX_INTERRUPT_ENTRIES = 12

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function extract_now(ctx, combat, roster)
  if type(ctx) == "table" and is_finite(ctx.now) then
    return ctx.now
  end
  if type(combat) == "table" and is_finite(combat.now) then
    return combat.now
  end
  if type(roster) == "table" and is_finite(roster.updated_at) then
    return roster.updated_at
  end
  return 0
end

local function extract_mana_pct(ctx, combat, mana)
  if type(mana) == "table" and is_finite(mana.mana_pct) then
    return Util.clamp(mana.mana_pct, 0, 100), true
  end
  if type(combat) == "table" and is_finite(combat.mana_pct) then
    return Util.clamp(combat.mana_pct, 0, 100), true
  end
  if type(combat) == "table" and is_finite(combat.mana) and is_finite(combat.max_mana) and combat.max_mana > 0 then
    return Util.clamp((combat.mana / combat.max_mana) * 100, 0, 100), true
  end
  if type(ctx) == "table" and is_finite(ctx.mana_pct) then
    return Util.clamp(ctx.mana_pct, 0, 100), true
  end
  return nil, false
end

local function urgency_for_member(m, trend_slope, emergency_pct, tank_pct)
  if m.dead or m.ghost then
    return "dead"
  end
  if m.connected == false then
    return "disconnected"
  end
  local hp_pct = Util.safe_num(m.hp_pct, 100)
  local is_tank = (m.role == "tank")
  local thresh_high = is_tank and tank_pct or (emergency_pct + 15)
  local inc_ratio = (m.incoming_damage_known == true and is_finite(m.max_hp) and m.max_hp > 0)
    and (Util.safe_num(m.incoming_damage, 0) / m.max_hp) or 0

  if hp_pct <= emergency_pct or (hp_pct <= (emergency_pct + 12) and trend_slope <= -8.0) or inc_ratio >= 0.45 then
    return "critical"
  end
  if hp_pct <= thresh_high or trend_slope <= -5.0 or inc_ratio >= 0.25 then
    return "high"
  end
  if hp_pct < 85 or trend_slope <= -1.5 or (type(m.dispellable_debuffs) == "table" and #m.dispellable_debuffs > 0) then
    return "medium"
  end
  return "low"
end

local function compute_member_risk_score(m, trend_slope, urgency)
  if urgency == "dead" then
    return -10
  end
  if urgency == "disconnected" then
    return -20
  end
  local hp_pct = Util.safe_num(m.hp_pct, 100)
  local score = (100 - hp_pct) * 1.2
  if m.role == "tank" then
    score = score + 18
  elseif m.role == "healer" then
    score = score + 10
  end
  if trend_slope < 0 then
    score = score + math.min(40, (-trend_slope) * 4.0)
  end
  if m.incoming_damage_known == true and is_finite(m.max_hp) and m.max_hp > 0 then
    score = score + math.min(35, (Util.safe_num(m.incoming_damage, 0) / m.max_hp) * 100)
  end
  if type(m.dispellable_debuffs) == "table" and #m.dispellable_debuffs > 0 then
    score = score + 12
  end
  if m.in_range == false then
    score = score - 5
  end
  return Util.round(score, 2)
end

local function compare_member_trend(a, b)
  if a.risk_score ~= b.risk_score then
    return a.risk_score > b.risk_score
  end
  if a.hp_pct ~= b.hp_pct then
    return a.hp_pct < b.hp_pct
  end
  return a.key < b.key
end

local function compare_interrupt(a, b)
  if a.eta_sec ~= b.eta_sec then
    return a.eta_sec < b.eta_sec
  end
  if a.severity_rank ~= b.severity_rank then
    return a.severity_rank > b.severity_rank
  end
  return a.name < b.name
end

local function severity_rank(sev)
  if sev == "critical" then return 4 end
  if sev == "high" then return 3 end
  if sev == "medium" then return 2 end
  return 1
end

local function build_tank_summary(roster, health, encounter, prof)
  local ts = (type(health) == "table" and type(health.tank_survivability) == "table") and health.tank_survivability or nil
  local tank_member = ts and ts.lowest_tank or nil
  if tank_member == nil and type(roster) == "table" and type(roster.tanks) == "table" and #roster.tanks > 0 then
    tank_member = roster.tanks[1]
  end

  local next_tb = (type(encounter) == "table") and encounter.next_tank_buster or nil
  local tb_imminent = (type(next_tb) == "table" and is_finite(next_tb.eta_sec) and next_tb.eta_sec >= 0 and next_tb.eta_sec <= 4.0)

  if (ts == nil or ts.has_tank ~= true) and tank_member == nil then
    return {
      has_tank = false,
      key = "",
      name = "",
      hp_pct = 0,
      effective_hp = 0,
      effective_hp_pct = 0,
      trend_pct_per_sec = 0,
      incoming_damage = 0,
      incoming_damage_known = false,
      incoming_heals = nil,
      incoming_heals_known = false,
      incoming_spike = false,
      tank_buster_imminent = tb_imminent,
      tank_buster_eta_sec = tb_imminent and next_tb.eta_sec or nil,
      absorb_covered = false,
      shield_amount = 0,
      shield_pct_of_max = 0,
      survival_sec = nil,
      risk_level = "none",
      urgency = "none",
    }
  end

  local max_hp = (tank_member ~= nil) and Util.safe_num(tank_member.max_hp, 0) or 0
  local shield = (tank_member ~= nil) and math.max(0, Util.safe_num(tank_member.shield, 0)) or 0
  local shield_pct = (max_hp > 0) and ((shield / max_hp) * 100) or 0
  local hp_pct = (ts ~= nil and is_finite(ts.hp_pct)) and ts.hp_pct or Util.safe_num(tank_member and tank_member.hp_pct, 0)
  local ehp = (ts ~= nil and is_finite(ts.effective_hp)) and ts.effective_hp or Util.safe_num(tank_member and tank_member.effective_hp, 0)
  local ehp_pct = (ts ~= nil and is_finite(ts.effective_hp_pct)) and ts.effective_hp_pct or Util.safe_num(tank_member and tank_member.effective_hp_pct, hp_pct)
  local trend_slope = (ts ~= nil and is_finite(ts.trend_pct_per_sec)) and ts.trend_pct_per_sec or 0
  local inc_dmg = (ts ~= nil and is_finite(ts.incoming_damage)) and ts.incoming_damage or Util.safe_num(tank_member and tank_member.incoming_damage, 0)
  local inc_known = (ts ~= nil and ts.incoming_damage_known == true) or (tank_member ~= nil and tank_member.incoming_damage_known == true)
  local inc_ratio = (inc_known and max_hp > 0) and (inc_dmg / max_hp) or 0
  local absorb_cov = (ts ~= nil and ts.has_mitigation_or_absorb == true)
    or (shield > 0)
    or (tank_member ~= nil and (tank_member.absorb_buff_count or 0) > 0)

  local incoming_spike = (inc_known and inc_ratio >= 0.25) or (trend_slope <= -8.0) or tb_imminent
  local risk = (ts ~= nil and type(ts.risk_level) == "string") and ts.risk_level or "low"
  local urgency = risk
  local emergency_pct = Util.safe_num(prof and prof.emergencyHpPct, 38)
  local tank_thresh = Util.safe_num(prof and prof.tankHpPct, 55)
  local surv_sec = ts and ts.survival_sec or nil
  if hp_pct <= emergency_pct or (surv_sec ~= nil and surv_sec <= 3.0) then
    urgency = "critical"
  elseif tb_imminent and hp_pct <= (tank_thresh + 15) then
    urgency = "critical"
  elseif (incoming_spike and urgency == "low") or (hp_pct <= tank_thresh) then
    urgency = "high"
  elseif incoming_spike and urgency == "medium" then
    urgency = "high"
  end

  return {
    has_tank = true,
    key = (ts and ts.key) or (tank_member and tank_member.key) or "",
    name = (ts and ts.name) or (tank_member and tank_member.name) or "",
    hp_pct = hp_pct,
    effective_hp = ehp,
    effective_hp_pct = ehp_pct,
    trend_pct_per_sec = trend_slope,
    incoming_damage = inc_dmg,
    incoming_damage_known = inc_known,
    incoming_heals = (tank_member ~= nil and tank_member.incoming_heals_known == true) and tank_member.incoming_heals or nil,
    incoming_heals_known = (tank_member ~= nil and tank_member.incoming_heals_known == true),
    incoming_spike = incoming_spike,
    tank_buster_imminent = tb_imminent,
    tank_buster_eta_sec = tb_imminent and next_tb.eta_sec or nil,
    absorb_covered = absorb_cov,
    shield_amount = shield,
    shield_pct_of_max = Util.round(shield_pct, 2),
    survival_sec = surv_sec,
    risk_level = risk,
    urgency = urgency,
  }
end

local function build_member_trends(roster, health, prof)
  local members = (type(roster) == "table" and type(roster.members) == "table") and roster.members or {}
  local trends = (type(health) == "table" and type(health.trends) == "table") and health.trends or {}
  local emergency_pct = Util.safe_num(prof and prof.emergencyHpPct, 38)
  local tank_pct = Util.safe_num(prof and prof.tankHpPct, 55)

  local all = {}
  local injured_below_95 = 0
  local injured_below_90 = 0
  local injured_below_65 = 0
  local non_tank_losing = 0
  local members_losing_slow = 0

  for i = 1, #members do
    local m = members[i]
    if type(m) == "table" then
      local tr = trends[m.key]
      local pct_s = (tr ~= nil and is_finite(tr.pct_per_sec)) and tr.pct_per_sec or 0
      local hp_s = (tr ~= nil and is_finite(tr.hp_per_sec)) and tr.hp_per_sec or 0
      local tr_samples = (tr ~= nil and is_finite(tr.samples)) and tr.samples or 0
      local disp_n = (type(m.dispellable_debuffs) == "table") and #m.dispellable_debuffs or 0
      local urg = urgency_for_member(m, pct_s, emergency_pct, tank_pct)
      local risk_score = compute_member_risk_score(m, pct_s, urg)

      if not m.dead and not m.ghost and m.connected ~= false then
        local hp_pct = Util.safe_num(m.hp_pct, 100)
        if hp_pct < 95 then injured_below_95 = injured_below_95 + 1 end
        if hp_pct < 90 then injured_below_90 = injured_below_90 + 1 end
        if hp_pct <= 65 then injured_below_65 = injured_below_65 + 1 end
        if pct_s <= -0.5 and pct_s > -5.0 then
          members_losing_slow = members_losing_slow + 1
        end
        if m.role ~= "tank" and pct_s <= -3.5 then
          non_tank_losing = non_tank_losing + 1
        end
      end

      all[#all + 1] = {
        key = tostring(m.key or m.name or i),
        name = tostring(m.name or m.key or ""),
        role = tostring(m.role or "unknown"),
        hp = Util.safe_num(m.hp, 0),
        max_hp = Util.safe_num(m.max_hp, 0),
        hp_pct = Util.safe_num(m.hp_pct, 0),
        effective_hp = Util.safe_num(m.effective_hp, Util.safe_num(m.hp, 0)),
        effective_hp_pct = Util.safe_num(m.effective_hp_pct, Util.safe_num(m.hp_pct, 0)),
        shield = math.max(0, Util.safe_num(m.shield, 0)),
        trend_pct_per_sec = pct_s,
        trend_hp_per_sec = hp_s,
        trend_samples = tr_samples,
        incoming_damage = Util.safe_num(m.incoming_damage, 0),
        incoming_damage_known = (m.incoming_damage_known == true),
        incoming_heals = (m.incoming_heals_known == true) and m.incoming_heals or nil,
        incoming_heals_known = (m.incoming_heals_known == true),
        hot_count = Util.safe_num(m.hot_count, 0),
        hot_min_remaining = Util.safe_num(m.hot_min_remaining, 0),
        dispellable_count = disp_n,
        in_range = (m.in_range ~= false),
        in_los = (m.in_los ~= false),
        connected = (m.connected ~= false),
        connection_source = tostring(m.connection_source or "unknown"),
        subgroup = Util.safe_num(m.subgroup, 1),
        subgroup_source = tostring(m.subgroup_source or "unknown"),
        dead = (m.dead == true or m.ghost == true),
        risk_score = risk_score,
        urgency = urg,
      }
    end
  end

  if #all > 1 then
    table.sort(all, compare_member_trend)
  end

  local capped = {}
  local limit = math.min(#all, MAX_DISPLAY_MEMBERS)
  for i = 1, limit do
    capped[i] = all[i]
  end

  return capped, {
    total_evaluated = #all,
    truncated = (#all > MAX_DISPLAY_MEMBERS),
    injured_below_95 = injured_below_95,
    injured_below_90 = injured_below_90,
    injured_below_65 = injured_below_65,
    non_tank_losing = non_tank_losing,
    members_losing_slow = members_losing_slow,
  }
end

local function classify_damage_pattern(in_combat, health, encounter, tank_summary, member_stats, dispel_count)
  local spike = (type(health) == "table" and type(health.group_spike) == "table") and health.group_spike or nil
  local losing_count = spike and Util.safe_num(spike.losing_count, 0) or 0
  local losing_frac = spike and Util.safe_num(spike.fraction_losing, 0) or 0
  local group_pct_s = (type(health) == "table") and Util.safe_num(health.group_pct_per_sec, 0) or 0
  local imminent_raid = (spike ~= nil and spike.imminent_raid_damage == true)
  local raid_eta = spike and spike.imminent_eta_sec or nil
  if not imminent_raid and type(encounter) == "table" and type(encounter.next_raid_damage) == "table" then
    local eta = encounter.next_raid_damage.eta_sec
    if is_finite(eta) and eta >= 0 and eta <= 4.0 then
      imminent_raid = true
      raid_eta = eta
    end
  end

  local tb_imminent = (tank_summary ~= nil and tank_summary.tank_buster_imminent == true)
  local tb_eta = tank_summary and tank_summary.tank_buster_eta_sec or nil
  local tank_pressure = (tank_summary ~= nil and tank_summary.has_tank and tank_summary.incoming_spike)
  local injured_95 = member_stats.injured_below_95
  local injured_90 = member_stats.injured_below_90
  local injured_65 = member_stats.injured_below_65

  local pattern = "steady"
  local reason = "Sustained moderate or stable combat damage."
  local conf = 0.65

  if (not in_combat) and injured_95 == 0 and (not imminent_raid) and (not tb_imminent) and losing_count == 0 then
    pattern = "idle"
    reason = "Out of combat with no active or imminent damage."
    conf = 0.90
  elseif (losing_frac >= 0.40 and losing_count >= 2)
      or imminent_raid
      or (injured_65 >= 3 and group_pct_s <= -2.0) then
    pattern = "burst_aoe"
    if imminent_raid then
      reason = "Imminent raid/party AoE event within 4s window."
      conf = 0.85
    else
      reason = string.format("%d members rapidly losing HP (%.0f%% of group).", losing_count, losing_frac * 100)
      conf = 0.80
    end
  elseif (tb_imminent or (tank_pressure and (tank_summary.urgency == "critical" or tank_summary.urgency == "high")))
      and member_stats.non_tank_losing <= 1 then
    pattern = "tank_buster"
    if tb_imminent then
      reason = "Imminent tank-buster mechanic with stable party members."
      conf = 0.84
    else
      reason = "Concentrated tank damage spike while party remains stable."
      conf = 0.78
    end
  elseif (injured_90 >= 2 and (group_pct_s <= -0.8 or member_stats.members_losing_slow >= 2))
      or (dispel_count >= 2 and injured_90 >= 1 and in_combat) then
    pattern = "rot_damage"
    reason = string.format("Multi-target sustained rot (%d injured <90%%, group slope %.2f%%/s).", injured_90, group_pct_s)
    conf = 0.74
  elseif not in_combat then
    pattern = "steady"
    reason = "Out of combat with residual injury requiring top-off."
    conf = 0.65
  end

  return pattern, {
    classification = pattern,
    reason = reason,
    confidence = conf,
    members_losing_hp = losing_count,
    fraction_losing = losing_frac,
    injured_below_90 = injured_90,
    injured_below_65 = injured_65,
    group_pct_per_sec = group_pct_s,
    imminent_raid_eta_sec = raid_eta,
    imminent_tank_buster_eta_sec = tb_eta,
  }
end

local function build_dispel_highlights(health, prof)
  local enabled = (prof == nil) or (prof.dispelAlert ~= false)
  local q = (type(health) == "table" and type(health.dispel_queue) == "table") and health.dispel_queue or {}
  local items = {}
  local dangerous_count = 0
  local limit = math.min(#q, MAX_DISPEL_HIGHLIGHTS)

  for i = 1, limit do
    local d = q[i]
    if type(d) == "table" then
      local prio = Util.safe_num(d.priority, 0)
      local hp_pct = Util.safe_num(d.hp_pct, 100)
      local rem = Util.safe_num(d.remaining, 0)
      local role = tostring(d.role or "unknown")
      local dtype = tostring(d.dispel_type or "unknown")
      local is_dangerous = (role == "tank") or (role == "healer") or (hp_pct <= 65)
        or (dtype == "magic") or (rem > 0 and rem < 4.0) or (prio >= 65)
      local urgency = "medium"
      if (role == "tank" and hp_pct <= 70) or hp_pct <= 45 or prio >= 80 then
        urgency = "critical"
      elseif is_dangerous then
        urgency = "high"
      end
      if is_dangerous then
        dangerous_count = dangerous_count + 1
      end
      items[#items + 1] = {
        key = tostring(d.key or ""),
        name = tostring(d.name or ""),
        role = role,
        hp_pct = hp_pct,
        spell_id = Util.safe_num(d.spell_id, 0),
        debuff_name = tostring(d.debuff_name or ""),
        dispel_type = dtype,
        remaining = rem,
        stacks = Util.safe_num(d.stacks, 0),
        priority = prio,
        in_range = (d.in_range ~= false),
        in_los = (d.in_los ~= false),
        is_dangerous = is_dangerous,
        urgency = urgency,
      }
    end
  end

  return {
    enabled = enabled,
    total_count = #q,
    dangerous_count = dangerous_count,
    truncated = (#q > MAX_DISPEL_HIGHLIGHTS),
    entries = items,
  }
end

local function build_interrupt_awareness(encounter)
  if type(encounter) ~= "table" or type(encounter.active_casts) ~= "table" then
    return {
      data_source = "unavailable",
      active_cast_count = 0,
      interruptable_count = 0,
      cc_stop_candidate_count = 0,
      interrupt_targets = {},
      cc_stop_candidates = {},
      kick_readiness_source = "unavailable",
    }
  end

  local casts = encounter.active_casts
  local interrupts = {}
  local cc_stops = {}

  for i = 1, #casts do
    local c = casts[i]
    if type(c) == "table" then
      local entry = {
        name = tostring(c.name or "EnemyCast"),
        spell_id = Util.safe_num(c.spell_id, 0),
        unit_name = tostring(c.unit_name or ""),
        npc_id = Util.safe_num(c.npc_id, 0),
        is_boss = (c.is_boss == true),
        is_channel = (c.is_channel == true),
        interruptable = (c.interruptable == true),
        eta_sec = Util.safe_num(c.eta_sec, 0),
        duration = Util.safe_num(c.duration, 0),
        category = tostring(c.category or "unknown"),
        severity = tostring(c.severity or "low"),
        severity_rank = severity_rank(c.severity),
        source = tostring(c.source or "enemy_cast"),
      }
      if c.interruptable == true then
        interrupts[#interrupts + 1] = entry
      elseif c.is_boss ~= true then
        entry.note = "non_interruptable_non_boss_cast_verify_cc_immunity"
        cc_stops[#cc_stops + 1] = entry
      end
    end
  end

  if #interrupts > 1 then
    table.sort(interrupts, compare_interrupt)
  end
  if #cc_stops > 1 then
    table.sort(cc_stops, compare_interrupt)
  end

  for i = #interrupts, MAX_INTERRUPT_ENTRIES + 1, -1 do
    interrupts[i] = nil
  end
  for i = #cc_stops, MAX_INTERRUPT_ENTRIES + 1, -1 do
    cc_stops[i] = nil
  end

  return {
    data_source = (#casts > 0) and "encounter_state_active_casts" or "encounter_state_empty",
    active_cast_count = #casts,
    interruptable_count = #interrupts,
    cc_stop_candidate_count = #cc_stops,
    interrupt_targets = interrupts,
    cc_stop_candidates = cc_stops,
    kick_readiness_source = "unavailable",
  }
end

local function build_melee_fistweaving_summary(combat, spec_diag, prof)
  local melee_pct = 0
  local melee_time = 0
  local combat_elapsed = 0
  local in_melee = false
  local last_pull_pct = 0
  local has_combat_data = (type(combat) == "table")

  if has_combat_data then
    combat_elapsed = math.max(0, Util.safe_num(combat.combat_elapsed_sec, 0))
    melee_time = math.max(0, Util.safe_num(combat.melee_time_sec, 0))
    if is_finite(combat.melee_uptime_pct) then
      melee_pct = Util.clamp(combat.melee_uptime_pct, 0, 100)
    elseif is_finite(combat.melee_uptime) then
      local raw_u = combat.melee_uptime
      melee_pct = Util.clamp((raw_u <= 1.0) and (raw_u * 100) or raw_u, 0, 100)
    elseif combat_elapsed > 0 then
      melee_pct = Util.clamp((melee_time / combat_elapsed) * 100, 0, 100)
    end
    in_melee = (combat.in_melee_range == true)
    if is_finite(combat.last_pull_melee_uptime) then
      local lu = combat.last_pull_melee_uptime
      last_pull_pct = Util.clamp((lu <= 1.0) and (lu * 100) or lu, 0, 100)
    end
  end

  local target_frac = Util.clamp(Util.safe_num(prof and prof.meleeUptimeTarget, 0.65), 0, 1)
  local target_pct = target_frac * 100
  local fw = (type(spec_diag) == "table" and type(spec_diag.fistweaving) == "table") and spec_diag.fistweaving or nil

  local transfer_mult = nil
  local active_transfer = false
  local fw_enabled = false
  local enemy_count = 0
  if fw ~= nil then
    fw_enabled = (fw.enabled ~= false)
    if is_finite(fw.estimated_transfer_mult) then
      transfer_mult = fw.estimated_transfer_mult
    elseif is_finite(fw.transfer_pct) then
      transfer_mult = fw.transfer_pct * 0.01
    end
    active_transfer = (fw.jadefire_teachings_active == true) or (fw.ancient_teachings_active == true)
    enemy_count = math.max(0, Util.safe_num(fw.enemy_count, 0))
    if not in_melee and fw.in_melee == true then
      in_melee = true
    end
  end

  -- Honest DPS/healing-transfer estimate derived ONLY from observed uptime & spec multiplier
  local contribution_index = nil
  if transfer_mult ~= nil then
    contribution_index = Util.round((melee_pct * 0.01) * transfer_mult, 3)
  end

  return {
    measurement_mode = "observed_uptime_estimated",
    exact_combat_log = false,
    has_combat_data = has_combat_data,
    in_melee_range = in_melee,
    melee_time_sec = melee_time,
    combat_elapsed_sec = combat_elapsed,
    melee_uptime_pct = Util.round(melee_pct, 2),
    last_pull_melee_uptime_pct = Util.round(last_pull_pct, 2),
    target_melee_uptime_pct = Util.round(target_pct, 2),
    meets_target = (melee_pct >= target_pct),
    fistweaving_reported = (fw ~= nil),
    fistweaving_enabled = fw_enabled,
    active_damage_to_heal_buff = active_transfer,
    estimated_transfer_mult = transfer_mult,
    estimated_contribution_index = contribution_index,
    enemy_count_in_context = enemy_count,
    exact_dps_available = false,
  }
end

local function build_dungeon_timeline(encounter, env, s3_active)
  local events = {}
  local has_data = false
  if type(encounter) == "table" and type(encounter.damage_timeline) == "table" then
    local tl = encounter.damage_timeline
    has_data = (encounter.has_timeline_data == true) or (#tl > 0)
    local limit = math.min(#tl, MAX_TIMELINE_EVENTS)
    for i = 1, limit do
      local ev = tl[i]
      if type(ev) == "table" then
        events[#events + 1] = {
          name = tostring(ev.name or ""),
          spell_id = Util.safe_num(ev.spell_id, 0),
          category = tostring(ev.category or "unknown"),
          severity = tostring(ev.severity or "low"),
          eta_sec = Util.safe_num(ev.eta_sec, 0),
          duration = Util.safe_num(ev.duration, 0),
          source = tostring(ev.source or "unknown"),
          confidence = Util.safe_num(ev.confidence, 0.5),
          space = "screen",
          position_known = false,
          experimental = s3_active,
        }
      end
    end
  end

  local matched = (type(env) == "table") and env.matched_instance or nil
  return {
    season_mode = s3_active and "season3_ptr" or "season2_live",
    season3_active = s3_active,
    experimental = s3_active or (matched ~= nil and matched.experimental == true),
    instance_name = (type(env) == "table" and env.instance_name ~= "" and env.instance_name)
      or (matched and matched.instance_name) or "",
    keystone_level = (type(env) == "table") and Util.safe_num(env.keystone_level, 0) or 0,
    mythic_scaling = (type(env) == "table") and Util.safe_num(env.mythic_scaling, 1.0) or 1.0,
    instance_season_match = (type(env) == "table" and env.instance_season_match) or "unmatched",
    season_mismatch = (type(env) == "table" and env.season_mismatch == true),
    known_instance = (matched ~= nil),
    known_phases = (matched ~= nil and type(matched.phases) == "table") and matched.phases or {},
    has_timeline_data = has_data,
    event_count = #events,
    events = events,
    next_raid_damage = (type(encounter) == "table") and encounter.next_raid_damage or nil,
    next_tank_buster = (type(encounter) == "table") and encounter.next_tank_buster or nil,
    next_dispel_event = (type(encounter) == "table") and encounter.next_dispel_event or nil,
    next_heal_absorb = (type(encounter) == "table") and encounter.next_heal_absorb or nil,
  }
end

local function build_cooldown_summary(cooldowns)
  if type(cooldowns) ~= "table" then
    return {
      available_count = 0,
      learned_count = 0,
      total_watched = 0,
      avg_utilization_pct = 0,
      total_drift_sec = 0,
      combat_elapsed_sec = 0,
      next_major_ready = nil,
      entries = {},
    }
  end
  local entries = {}
  local raw = (type(cooldowns.entries) == "table") and cooldowns.entries or {}
  for i = 1, #raw do
    local e = raw[i]
    if type(e) == "table" then
      entries[#entries + 1] = {
        spell_id = Util.safe_num(e.spell_id, 0),
        name = tostring(e.name or ""),
        category = tostring(e.category or "healing"),
        learned = (e.learned == true),
        available = (e.available == true),
        remaining_cd = Util.safe_num(e.remaining_cd, 0),
        charges = Util.safe_num(e.charges, 0),
        max_charges = Util.safe_num(e.max_charges, 1),
        utilization_pct = Util.safe_num(e.utilization_pct, 0),
        drift_sec = Util.safe_num(e.drift_sec, 0),
        times_used = Util.safe_num(e.times_used, 0),
        should_hold = (e.should_hold == true),
        window_eta = e.window_eta,
        window_name = e.window_name,
        ready_before_event = e.ready_before_event,
      }
    end
  end
  local next_major = nil
  if type(cooldowns.next_major_ready) == "table" then
    local nm = cooldowns.next_major_ready
    next_major = {
      spell_id = Util.safe_num(nm.spell_id, 0),
      name = tostring(nm.name or ""),
      category = tostring(nm.category or ""),
    }
  end
  return {
    available_count = Util.safe_num(cooldowns.available_count, 0),
    learned_count = Util.safe_num(cooldowns.learned_count, 0),
    total_watched = Util.safe_num(cooldowns.total_watched, #entries),
    avg_utilization_pct = Util.safe_num(cooldowns.avg_utilization_pct, 0),
    total_drift_sec = Util.safe_num(cooldowns.total_drift_sec, 0),
    combat_elapsed_sec = Util.safe_num(cooldowns.combat_elapsed_sec, 0),
    next_major_ready = next_major,
    entries = entries,
  }
end

local function copy_pull_record(p)
  if type(p) ~= "table" then
    return nil
  end
  return {
    pull_id = p.pull_id,
    in_combat = p.in_combat,
    start_at = p.start_at,
    end_at = p.end_at,
    duration_sec = p.duration_sec,
    start_mana_pct = p.start_mana_pct,
    current_mana_pct = p.current_mana_pct,
    end_mana_pct = p.end_mana_pct,
    min_mana_pct = p.min_mana_pct,
    mana_spent_pct = p.mana_spent_pct,
    peak_drop_pct = p.peak_drop_pct,
    mana_recovered_pct = p.mana_recovered_pct,
    net_mana_delta_pct = p.net_mana_delta_pct,
    mana_data_known = p.mana_data_known,
  }
end

--- Create a new 5-player Mythic+ analytical profile instance.
function M.new()
  local inst = {
    _pull_history = Util.new_ring_buffer(MAX_PULL_HISTORY),
    _pull_seq = 0,
    _in_combat = false,
    _current_pull = nil,
    _last_pull = nil,
    _last_now = 0,
    _last_result = nil,
  }

  local function start_pull(self_inst, now, mana_pct, mana_known)
    self_inst._pull_seq = self_inst._pull_seq + 1
    local start_m = mana_known and Util.clamp(mana_pct, 0, 100) or nil
    self_inst._current_pull = {
      pull_id = self_inst._pull_seq,
      in_combat = true,
      start_at = now,
      end_at = nil,
      duration_sec = 0,
      start_mana_pct = start_m,
      current_mana_pct = start_m,
      end_mana_pct = nil,
      min_mana_pct = start_m,
      mana_spent_pct = 0,
      peak_drop_pct = 0,
      mana_recovered_pct = 0,
      net_mana_delta_pct = 0,
      mana_data_known = (start_m ~= nil),
    }
  end

  local function update_pull_metrics(pull, now, mana_pct, mana_known)
    if pull == nil then
      return
    end
    if is_finite(now) and now >= pull.start_at then
      pull.duration_sec = now - pull.start_at
    end
    if mana_known then
      local mp = Util.clamp(mana_pct, 0, 100)
      if pull.start_mana_pct == nil then
        pull.start_mana_pct = mp
        pull.min_mana_pct = mp
        pull.mana_data_known = true
      end
      pull.current_mana_pct = mp
      if pull.min_mana_pct == nil or mp < pull.min_mana_pct then
        pull.min_mana_pct = mp
      end
      local delta = mp - pull.start_mana_pct
      pull.net_mana_delta_pct = Util.round(delta, 2)
      pull.mana_spent_pct = Util.round(math.max(0, pull.start_mana_pct - mp), 2)
      pull.peak_drop_pct = Util.round(math.max(0, pull.start_mana_pct - pull.min_mana_pct), 2)
      pull.mana_recovered_pct = Util.round(math.max(0, mp - pull.min_mana_pct), 2)
    end
  end

  local function finalize_pull(self_inst, now, mana_pct, mana_known)
    local pull = self_inst._current_pull
    if pull == nil then
      return
    end
    update_pull_metrics(pull, now, mana_pct, mana_known)
    pull.in_combat = false
    pull.end_at = (is_finite(now) and now >= pull.start_at) and now or pull.start_at
    pull.end_mana_pct = pull.current_mana_pct
    local snap = copy_pull_record(pull)
    self_inst._pull_history:push(snap)
    self_inst._last_pull = snap
    self_inst._current_pull = nil
  end

  function inst:reset()
    self._pull_history:clear()
    self._pull_seq = 0
    self._in_combat = false
    self._current_pull = nil
    self._last_pull = nil
    self._last_now = 0
    self._last_result = nil
  end

  --- Handle explicit combat enter/exit transitions for pull-by-pull mana tracking.
  function inst:on_combat_change(in_combat, now, mana_pct)
    local t = is_finite(now) and now or self._last_now
    if t < self._last_now then
      t = self._last_now
    end
    self._last_now = t
    local active = (in_combat == true)
    local has_mana = is_finite(mana_pct)

    if active and not self._in_combat then
      self._in_combat = true
      start_pull(self, t, mana_pct, has_mana)
    elseif (not active) and self._in_combat then
      self._in_combat = false
      finalize_pull(self, t, mana_pct, has_mana)
    elseif active and self._current_pull ~= nil then
      update_pull_metrics(self._current_pull, t, mana_pct, has_mana)
    end
  end

  function inst:get_pull_history()
    local raw = self._pull_history:to_array()
    local out = {}
    for i = 1, #raw do
      out[i] = copy_pull_record(raw[i])
    end
    return out
  end

  function inst:get_last_result()
    return self._last_result
  end

  --- Evaluate the 5-player Mythic+ profile for the current tick.
  function inst:evaluate(ctx, cfg)
    local c = (type(ctx) == "table") and ctx or {}
    local active_cfg = (type(cfg) == "table") and cfg or c.cfg
    local prof = (type(active_cfg) == "table" and type(active_cfg.profiles) == "table" and type(active_cfg.profiles.mythic_plus) == "table")
      and active_cfg.profiles.mythic_plus or nil

    local roster = c.roster or c.group
    local combat = c.combat
    local health = c.health
    local mana = c.mana
    local cooldowns = c.cooldowns
    local encounter = c.encounter
    local prediction = c.prediction
    local env = c.environment
    local spec_diag = c.spec_diag or c.active_spec_diag or c.spec_analysis

    local now = extract_now(c, combat, roster)
    if now < self._last_now then
      -- Backward clock guard: clamp pull end cleanly without negative durations
      self._last_now = now
      if self._current_pull ~= nil then
        self._current_pull.start_at = now
      end
    else
      self._last_now = now
    end

    local in_combat = (type(combat) == "table" and combat.in_combat == true)
    local mana_pct, mana_known = extract_mana_pct(c, combat, mana)

    if in_combat and not self._in_combat then
      self._in_combat = true
      start_pull(self, now, mana_pct, mana_known)
    elseif (not in_combat) and self._in_combat then
      self._in_combat = false
      finalize_pull(self, now, mana_pct, mana_known)
    elseif in_combat and self._current_pull ~= nil then
      update_pull_metrics(self._current_pull, now, mana_pct, mana_known)
    end

    local s3_active = Config.is_season3_active(active_cfg)
    if type(env) == "table" and env.season3_active ~= nil then
      s3_active = (env.season3_active == true)
    end
    local season_mode = s3_active and "season3_ptr" or "season2_live"

    local tank_summary = build_tank_summary(roster, health, encounter, prof)
    local member_trends, member_stats = build_member_trends(roster, health, prof)
    local dispels = build_dispel_highlights(health, prof)
    local damage_pattern, damage_details = classify_damage_pattern(
      in_combat,
      health,
      encounter,
      tank_summary,
      member_stats,
      dispels.total_count
    )
    local interrupts = build_interrupt_awareness(encounter)
    local melee_fw = build_melee_fistweaving_summary(combat, spec_diag, prof)
    local timeline = build_dungeon_timeline(encounter, env, s3_active)
    local cd_summary = build_cooldown_summary(cooldowns)

    local subgroup_source = (type(roster) == "table" and type(roster.subgroup_source) == "string")
      and roster.subgroup_source or ((type(env) == "table" and env.subgroup_source) or "unknown")
    local connection_source = (type(roster) == "table" and type(roster.connection_source) == "string")
      and roster.connection_source or ((type(env) == "table" and env.connection_source) or "unknown")
    local has_incoming_heals = (type(roster) == "table" and roster.has_incoming_heals == true)
    local has_heal_absorbs = (type(roster) == "table" and roster.has_heal_absorbs == true)
    local inc_source = (type(health) == "table" and type(health.incoming_damage) == "table" and health.incoming_damage.data_source)
      or "unavailable"

    local unknown_factors = {}
    if type(prediction) == "table" and type(prediction.unknown_factors) == "table" then
      for i = 1, #prediction.unknown_factors do
        unknown_factors[#unknown_factors + 1] = prediction.unknown_factors[i]
      end
    else
      if not has_incoming_heals then
        unknown_factors[#unknown_factors + 1] = "missing_other_healer_incoming_heals"
      end
      if not has_heal_absorbs then
        unknown_factors[#unknown_factors + 1] = "heal_absorbs_unavailable"
      end
      if inc_source == "unavailable" then
        unknown_factors[#unknown_factors + 1] = "health_prediction_unavailable"
      end
    end

    local pull_history = self:get_pull_history()
    local avg_pull_spend = 0
    local spend_samples = 0
    for i = 1, #pull_history do
      if pull_history[i].mana_data_known then
        avg_pull_spend = avg_pull_spend + pull_history[i].mana_spent_pct
        spend_samples = spend_samples + 1
      end
    end
    if spend_samples > 0 then
      avg_pull_spend = Util.round(avg_pull_spend / spend_samples, 2)
    end

    local mana_tracking = {
      current_mana_pct = mana_known and Util.round(mana_pct, 2) or nil,
      mana_data_known = mana_known,
      reserve_pct = Util.safe_num(prof and prof.manaReservePct, 20),
      below_reserve = (mana_known and mana_pct <= Util.safe_num(prof and prof.manaReservePct, 20)),
      net_pct_per_sec = (type(mana) == "table" and is_finite(mana.net_pct_per_sec)) and mana.net_pct_per_sec or 0,
      time_to_oom_sec = (type(mana) == "table") and mana.time_to_oom_sec or nil,
      sustainable = (type(mana) == "table" and mana.sustainable ~= nil) and mana.sustainable or "unknown",
      current_pull = copy_pull_record(self._current_pull),
      last_pull = copy_pull_record(self._last_pull),
      pull_count = #pull_history,
      max_pull_history = MAX_PULL_HISTORY,
      avg_mana_spent_per_pull_pct = avg_pull_spend,
      pull_history = pull_history,
    }

    local res = {
      profile = "mythic_plus",
      season_mode = season_mode,
      season3_active = s3_active,
      experimental = s3_active or timeline.experimental,
      in_combat = in_combat,
      roster_size = (type(roster) == "table" and Util.safe_num(roster.total_members, roster.size or 0)) or 0,
      subgroup_source = subgroup_source,
      connection_source = connection_source,
      has_native_subgroups = (type(roster) == "table" and roster.has_native_subgroups == true),
      has_native_connection = (type(roster) == "table" and roster.has_native_connection == true),
      has_incoming_heals = has_incoming_heals,
      has_heal_absorbs = has_heal_absorbs,
      incoming_damage_source = inc_source,
      tank_survivability = tank_summary,
      member_trends = member_trends,
      member_trends_total = member_stats.total_evaluated,
      member_trends_truncated = member_stats.truncated,
      damage_pattern = damage_pattern,
      damage_pattern_details = damage_details,
      mana_tracking = mana_tracking,
      dispel_highlights = dispels,
      interrupt_awareness = interrupts,
      melee_fistweaving = melee_fw,
      dungeon_timeline = timeline,
      cooldown_summary = cd_summary,
      unknown_factors = unknown_factors,
      updated_at = now,
    }
    self._last_result = res
    return res
  end

  return inst
end

return M
