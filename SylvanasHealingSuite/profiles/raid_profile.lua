--[[ SylvanasHealingSuite — profiles/raid_profile.lua
     Up to 40-player Raid analytical profile.
     Provides multi-horizon raid damage forecasting, 5-player subgroup health
     analysis (explicitly preserving virtual vs native subgroup_source),
     spec-agnostic HoT coverage visualization feed, cooldown-to-timeline mapping,
     phase awareness, encounter-wide mana sustainability, role distribution,
     position/range cluster summary (with explicit positions_known count),
     mechanic visual feed, and bounded post-encounter reports (<= 20).
     Zero global game-client references, zero boss-mod globals, zero cast calls,
     zero hardcoded specialization spell IDs.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Config = require("core/config")
local Util = require("core/util")

local M = {}

local MAX_SUBGROUPS = 8
local MAX_ENCOUNTER_HISTORY = 20
local MAX_HOT_CANDIDATES = 8
local MAX_EXPIRING_MEMBERS = 10
local MAX_OOR_LIST = 10
local MAX_TIMELINE_MAPPINGS = 16
local MAX_VISUAL_ALERTS = 24
local HOT_EXPIRING_SEC = 4.0

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function has_valid_pos(m)
  if type(m) ~= "table" then
    return false
  end
  if m.pos_valid == false then
    return false
  end
  local p = m.pos
  if type(p) ~= "table" then
    return false
  end
  return is_finite(p.x) and is_finite(p.y)
end

local function dist_between_pos(a, b)
  local dx = a.x - b.x
  local dy = a.y - b.y
  local az = is_finite(a.z) and a.z or 0
  local bz = is_finite(b.z) and b.z or 0
  local dz = az - bz
  return math.sqrt(dx * dx + dy * dy + dz * dz)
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

local function copy_array(src, cap)
  local out = {}
  if type(src) ~= "table" then
    return out
  end
  local n = #src
  if cap ~= nil and n > cap then
    n = cap
  end
  for i = 1, n do
    out[i] = src[i]
  end
  return out
end

local function build_damage_forecast(prediction, roster, health)
  local has_incoming_heals = (type(roster) == "table" and roster.has_incoming_heals == true)
  local has_heal_absorbs = (type(roster) == "table" and roster.has_heal_absorbs == true)
  local inc_source = (type(health) == "table" and type(health.incoming_damage) == "table" and health.incoming_damage.data_source)
    or "unavailable"

  if type(prediction) ~= "table" then
    local fallback_unknowns = { "prediction_unavailable" }
    if not has_incoming_heals then fallback_unknowns[#fallback_unknowns + 1] = "missing_other_healer_incoming_heals" end
    if not has_heal_absorbs then fallback_unknowns[#fallback_unknowns + 1] = "heal_absorbs_unavailable" end
    if inc_source == "unavailable" then fallback_unknowns[#fallback_unknowns + 1] = "health_prediction_unavailable" end
    return {
      available = false,
      horizons = {},
      by_horizon = {},
      primary_horizon_sec = 5,
      worst_horizon_sec = nil,
      min_confidence = 0,
      max_uncertainty = 1.0,
      has_incoming_heals = has_incoming_heals,
      has_heal_absorbs = has_heal_absorbs,
      incoming_damage_source = inc_source,
      unknown_factors = fallback_unknowns,
    }
  end

  local h_list = (type(prediction.horizons) == "table") and prediction.horizons or { 1, 3, 5, 10, 30 }
  local by_h_src = (type(prediction.by_horizon) == "table") and prediction.by_horizon or {}
  local forecasts = {}
  local by_h = {}
  local worst_h = nil
  local worst_hp = math.huge

  for i = 1, #h_list do
    local h = h_list[i]
    local snap = by_h_src[h]
    if type(snap) == "table" then
      local item = {
        horizon_sec = Util.safe_num(snap.horizon_sec, h),
        projected_group_hp_pct = Util.safe_num(snap.projected_group_hp_pct, 0),
        projected_deficit = Util.safe_num(snap.projected_deficit, 0),
        projected_missing_hp = Util.safe_num(snap.projected_missing_hp, 0),
        members_at_risk = Util.safe_num(snap.members_at_risk, 0),
        lowest_member_survival_sec = snap.lowest_member_survival_sec,
        has_survival_estimate = (snap.has_survival_estimate == true),
        projected_mana_pct = snap.projected_mana_pct,
        hots_expiring_count = Util.safe_num(snap.hots_expiring_count, 0),
        timeline_events_in_window = Util.safe_num(snap.timeline_events_in_window, 0),
        confidence = Util.safe_num(snap.confidence, 0),
        uncertainty = Util.safe_num(snap.uncertainty, 1.0),
        confidence_band = tostring(snap.confidence_band or "very_low"),
        low_confidence_warning = (snap.low_confidence_warning == true),
        unknown_factors = copy_array(snap.unknown_factors),
      }
      forecasts[#forecasts + 1] = item
      by_h[h] = item
      if item.projected_group_hp_pct < worst_hp then
        worst_hp = item.projected_group_hp_pct
        worst_h = item.horizon_sec
      end
    end
  end

  return {
    available = (#forecasts > 0),
    horizons = forecasts,
    by_horizon = by_h,
    primary_horizon_sec = Util.safe_num(prediction.primary_horizon, 5),
    worst_horizon_sec = worst_h,
    min_confidence = Util.safe_num(prediction.min_confidence, 0),
    max_uncertainty = Util.safe_num(prediction.max_uncertainty, 1.0),
    has_incoming_heals = has_incoming_heals,
    has_heal_absorbs = has_heal_absorbs,
    incoming_damage_source = inc_source,
    unknown_factors = copy_array(prediction.unknown_factors),
  }
end

local function build_subgroup_analysis(roster, health, prof)
  local alert_pct = Util.safe_num(prof and prof.subgroupAlertPct, 35)
  local roster_sub_src = (type(roster) == "table" and type(roster.subgroup_source) == "string")
    and roster.subgroup_source or "unknown"
  local has_native = (type(roster) == "table" and roster.has_native_subgroups == true)
  local sg_health = (type(health) == "table" and type(health.subgroup_health) == "table") and health.subgroup_health or {}
  local sg_members = (type(roster) == "table" and type(roster.subgroups) == "table") and roster.subgroups or {}

  local out = {}
  local active_count = 0
  local alert_count = 0
  local worst = nil
  local worst_def = -1

  for g = 1, MAX_SUBGROUPS do
    local sh = sg_health[g]
    local rlist = sg_members[g]
    local native_n = 0
    local virtual_n = 0
    local size_from_roster = 0
    if type(rlist) == "table" then
      size_from_roster = #rlist
      for i = 1, #rlist do
        local m = rlist[i]
        if type(m) == "table" then
          if m.subgroup_source == "native" then
            native_n = native_n + 1
          else
            virtual_n = virtual_n + 1
          end
        end
      end
    end

    local sg_src = roster_sub_src
    if size_from_roster > 0 then
      if native_n == size_from_roster then
        sg_src = "native"
      elseif native_n > 0 then
        sg_src = "mixed"
      else
        sg_src = "virtual_index"
      end
    end

    local size = (type(sh) == "table") and Util.safe_num(sh.size, size_from_roster) or size_from_roster
    local alive = (type(sh) == "table") and Util.safe_num(sh.alive_count, 0) or 0
    local hot_cov = (type(sh) == "table") and Util.safe_num(sh.hot_covered, 0) or 0
    local mean_hp = (type(sh) == "table") and Util.safe_num(sh.mean_hp_pct, 0) or 0
    local min_hp = (type(sh) == "table") and Util.safe_num(sh.min_hp_pct, 0) or 0
    local deficit = (type(sh) == "table") and Util.safe_num(sh.deficit_pct, 0) or 0
    local missing_hp = (type(sh) == "table") and Util.safe_num(sh.total_missing_hp, 0) or 0
    local below_80 = (type(sh) == "table") and Util.safe_num(sh.below_80, 0) or 0
    local below_50 = (type(sh) == "table") and Util.safe_num(sh.below_50, 0) or 0
    local injured = (type(sh) == "table") and Util.safe_num(sh.injured_count, 0) or 0
    local hot_pct = (alive > 0) and ((hot_cov / alive) * 100) or 0
    local is_alert = (alive > 0 and deficit >= alert_pct)

    if alive > 0 then
      active_count = active_count + 1
      if deficit > worst_def then
        worst_def = deficit
        worst = g
      end
    end
    if is_alert then
      alert_count = alert_count + 1
    end

    out[g] = {
      subgroup = g,
      size = size,
      alive_count = alive,
      min_hp_pct = min_hp,
      mean_hp_pct = mean_hp,
      deficit_pct = deficit,
      total_missing_hp = missing_hp,
      below_80 = below_80,
      below_50 = below_50,
      hot_covered = hot_cov,
      hot_coverage_pct = Util.round(hot_pct, 2),
      injured_count = injured,
      alert = is_alert,
      subgroup_source = sg_src,
      is_virtual = (sg_src ~= "native"),
    }
  end

  local note = nil
  if roster_sub_src == "virtual_index" then
    note = "Subgroups 1..8 are deterministic virtual 5-player slices (native raid subgroup index unavailable)."
  elseif roster_sub_src == "mixed" then
    note = "Subgroups 1..8 contain a mix of native and virtual 5-player slice assignments."
  elseif roster_sub_src == "unknown" then
    note = "Subgroup provenance unavailable."
  end

  return {
    subgroups = out,
    subgroup_source = roster_sub_src,
    has_native_subgroups = has_native,
    is_virtual_subgroups = (roster_sub_src ~= "native"),
    subgroup_note = note,
    alert_threshold_pct = alert_pct,
    active_subgroup_count = active_count,
    alert_subgroup_count = alert_count,
    worst_subgroup = (worst ~= nil) and out[worst] or nil,
    worst_subgroup_index = worst,
  }
end

local function compare_hot_candidate(a, b)
  if a.priority ~= b.priority then
    return a.priority > b.priority
  end
  if a.hp_pct ~= b.hp_pct then
    return a.hp_pct < b.hp_pct
  end
  return a.key < b.key
end

local function build_hot_coverage_feed(roster, health, subgroup_analysis, prof)
  local members = (type(roster) == "table" and type(roster.members) == "table") and roster.members or {}
  local subgroup_source = subgroup_analysis.subgroup_source
  local alive_count = 0
  local covered_count = 0
  local expiring_under_4 = 0
  local expiring_list = {}
  local candidates = {}

  for i = 1, #members do
    local m = members[i]
    if type(m) == "table" and not m.dead and not m.ghost and m.connected ~= false then
      alive_count = alive_count + 1
      local has_hot = ((m.hot_count or 0) > 0)
      local min_rem = 0
      if is_finite(m.hot_min_remaining) and m.hot_min_remaining > 0 then
        min_rem = m.hot_min_remaining
      elseif type(m.hots) == "table" then
        local found = math.huge
        for _, h in pairs(m.hots) do
          if type(h) == "table" and is_finite(h.remaining) and h.remaining > 0 and h.remaining < found then
            found = h.remaining
          end
        end
        if found < math.huge then
          min_rem = found
        end
      end

      local expiring = false
      if has_hot then
        covered_count = covered_count + 1
        if min_rem > 0 and min_rem < HOT_EXPIRING_SEC then
          expiring = true
          expiring_under_4 = expiring_under_4 + 1
          if #expiring_list < MAX_EXPIRING_MEMBERS then
            expiring_list[#expiring_list + 1] = {
              key = tostring(m.key or ""),
              name = tostring(m.name or ""),
              role = tostring(m.role or "unknown"),
              subgroup = Util.safe_num(m.subgroup, 1),
              subgroup_source = tostring(m.subgroup_source or subgroup_source),
              remaining_sec = Util.round(min_rem, 2),
              hp_pct = Util.safe_num(m.hp_pct, 0),
            }
          end
        end
      end

      if (m.in_range ~= false) and (m.in_los ~= false) and ((not has_hot) or expiring) then
        local hp_pct = Util.safe_num(m.hp_pct, 100)
        local prio = (100 - hp_pct)
        if not has_hot then
          prio = prio + 100
        else
          prio = prio + 55 + (HOT_EXPIRING_SEC - min_rem) * 5
        end
        if m.role == "tank" then
          prio = prio + 12
        elseif m.role == "healer" then
          prio = prio + 6
        end
        candidates[#candidates + 1] = {
          key = tostring(m.key or ""),
          name = tostring(m.name or ""),
          role = tostring(m.role or "unknown"),
          subgroup = Util.safe_num(m.subgroup, 1),
          subgroup_source = tostring(m.subgroup_source or subgroup_source),
          hp_pct = hp_pct,
          has_hot = has_hot,
          expiring_under_4s = expiring,
          remaining_sec = min_rem,
          priority = Util.round(prio, 2),
        }
      end
    end
  end

  if #candidates > 1 then
    table.sort(candidates, compare_hot_candidate)
  end
  for i = #candidates, MAX_HOT_CANDIDATES + 1, -1 do
    candidates[i] = nil
  end
  if #expiring_list > 1 then
    table.sort(expiring_list, function(a, b)
      if a.remaining_sec ~= b.remaining_sec then
        return a.remaining_sec < b.remaining_sec
      end
      return a.key < b.key
    end)
  end

  -- Pick best candidate subgroup (alive > 0, lowest HoT coverage % then highest deficit %)
  local best_sg = nil
  local best_cov = math.huge
  local best_def = -1
  for g = 1, MAX_SUBGROUPS do
    local sg = subgroup_analysis.subgroups[g]
    if sg ~= nil and sg.alive_count > 0 then
      if sg.hot_coverage_pct < best_cov or (sg.hot_coverage_pct == best_cov and sg.deficit_pct > best_def) then
        best_cov = sg.hot_coverage_pct
        best_def = sg.deficit_pct
        best_sg = sg
      end
    end
  end

  local raw_target = math.max(1, math.floor(Util.safe_num(prof and prof.hotTargetCount, 8)))
  local target_count = (alive_count > 0) and math.min(raw_target, alive_count) or raw_target
  local cov_pct = (alive_count > 0) and ((covered_count / alive_count) * 100) or 0
  local engine_exp_3s = (type(health) == "table" and is_finite(health.expiring_soon_count)) and health.expiring_soon_count or 0

  return {
    covered_count = covered_count,
    alive_count = alive_count,
    coverage_pct = Util.round(cov_pct, 2),
    target_count = target_count,
    deficit_count = math.max(0, target_count - covered_count),
    expiring_threshold_sec = HOT_EXPIRING_SEC,
    expiring_under_4s_count = expiring_under_4,
    expiring_under_3s_count = engine_exp_3s,
    expiring_members = expiring_list,
    best_candidate_subgroup = (best_sg ~= nil) and {
      subgroup = best_sg.subgroup,
      subgroup_source = best_sg.subgroup_source,
      is_virtual = best_sg.is_virtual,
      hot_covered = best_sg.hot_covered,
      alive_count = best_sg.alive_count,
      hot_coverage_pct = best_sg.hot_coverage_pct,
      deficit_pct = best_sg.deficit_pct,
    } or nil,
    best_candidate_members = candidates,
    subgroup_source = subgroup_source,
    measurement_note = "spec_declared_hot_auras_only",
  }
end

local function cd_matches_event_category(cd_cat, ev_cat)
  if ev_cat == "tank_buster" then
    return cd_cat == "tank" or cd_cat == "external" or cd_cat == "defensive"
  end
  if ev_cat == "dispel" then
    return cd_cat == "dispel" or cd_cat == "raid"
  end
  if ev_cat == "raid_damage" or ev_cat == "heal_absorb" or ev_cat == "enrage" then
    return cd_cat == "raid" or cd_cat == "aoe" or cd_cat == "major" or cd_cat == "healing" or cd_cat == "throughput"
  end
  return true
end

local function build_cooldown_timeline(cooldowns, encounter)
  local cd_entries = {}
  local raw_cds = (type(cooldowns) == "table" and type(cooldowns.entries) == "table") and cooldowns.entries or {}
  for i = 1, #raw_cds do
    local e = raw_cds[i]
    if type(e) == "table" then
      cd_entries[#cd_entries + 1] = {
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

  local mappings = {}
  local tl = (type(encounter) == "table" and type(encounter.damage_timeline) == "table") and encounter.damage_timeline or {}
  for i = 1, #tl do
    if #mappings >= MAX_TIMELINE_MAPPINGS then
      break
    end
    local ev = tl[i]
    if type(ev) == "table" then
      local relevant = (ev.severity == "critical" or ev.severity == "high"
        or ev.category == "raid_damage" or ev.category == "tank_buster"
        or ev.category == "heal_absorb" or ev.category == "dispel")
      if relevant then
        local eta = Util.safe_num(ev.eta_sec, 0)
        local ready_now = {}
        local ready_in_time = {}
        local unavailable = {}
        local matched_any = false
        for ci = 1, #cd_entries do
          local cd = cd_entries[ci]
          if cd.learned and cd_matches_event_category(cd.category, ev.category) then
            matched_any = true
            if cd.available then
              ready_now[#ready_now + 1] = cd.name
              ready_in_time[#ready_in_time + 1] = cd.name
            elseif cd.remaining_cd <= eta then
              ready_in_time[#ready_in_time + 1] = cd.name
            else
              unavailable[#unavailable + 1] = cd.name
            end
          end
        end
        local status = "no_cooldowns_tracked"
        if matched_any then
          if #ready_now > 0 then
            status = "covered"
          elseif #ready_in_time > 0 then
            status = "tight"
          else
            status = "gap"
          end
        end
        mappings[#mappings + 1] = {
          event_name = tostring(ev.name or ""),
          category = tostring(ev.category or "unknown"),
          severity = tostring(ev.severity or "low"),
          eta_sec = eta,
          ready_now_cds = ready_now,
          ready_in_time_cds = ready_in_time,
          unavailable_cds = unavailable,
          coverage_status = status,
        }
      end
    end
  end

  return {
    available_count = (type(cooldowns) == "table") and Util.safe_num(cooldowns.available_count, 0) or 0,
    learned_count = (type(cooldowns) == "table") and Util.safe_num(cooldowns.learned_count, 0) or 0,
    total_watched = (type(cooldowns) == "table") and Util.safe_num(cooldowns.total_watched, #cd_entries) or #cd_entries,
    avg_utilization_pct = (type(cooldowns) == "table") and Util.safe_num(cooldowns.avg_utilization_pct, 0) or 0,
    total_drift_sec = (type(cooldowns) == "table") and Util.safe_num(cooldowns.total_drift_sec, 0) or 0,
    next_major_ready = (type(cooldowns) == "table" and type(cooldowns.next_major_ready) == "table")
      and {
        spell_id = Util.safe_num(cooldowns.next_major_ready.spell_id, 0),
        name = tostring(cooldowns.next_major_ready.name or ""),
        category = tostring(cooldowns.next_major_ready.category or ""),
      } or nil,
    cooldown_status = cd_entries,
    event_mappings = mappings,
  }
end

local function build_phase_awareness(encounter, env, now, s3_active)
  local phase = 1
  local changed_at = 0
  local reason = "initial"
  local enc_name = ""
  local boss_name = ""
  local boss_npc_id = 0
  local boss_hp_pct = nil

  if type(encounter) == "table" then
    phase = encounter.phase or 1
    changed_at = Util.safe_num(encounter.phase_changed_at, 0)
    reason = tostring(encounter.phase_reason or "initial")
    enc_name = tostring(encounter.encounter_name or "")
    boss_name = tostring(encounter.boss_name or "")
    boss_npc_id = Util.safe_num(encounter.boss_npc_id, 0)
    boss_hp_pct = encounter.boss_hp_pct
  end

  local matched = (type(env) == "table") and env.matched_instance or nil
  if enc_name == "" and matched ~= nil then
    enc_name = tostring(matched.instance_name or "")
  end

  return {
    phase = phase,
    phase_changed_at = changed_at,
    time_in_phase_sec = (now >= changed_at) and (now - changed_at) or 0,
    phase_reason = reason,
    encounter_name = enc_name,
    boss_name = boss_name,
    boss_npc_id = boss_npc_id,
    boss_hp_pct = boss_hp_pct,
    known_phases = (matched ~= nil and type(matched.phases) == "table") and matched.phases or {},
    season_mode = s3_active and "season3_ptr" or "season2_live",
    season3_active = s3_active,
    experimental = s3_active or (matched ~= nil and matched.experimental == true),
  }
end

local function build_mana_sustainability(mana, prof, ctx)
  local reserve = Util.safe_num(prof and prof.manaReservePct, 25)
  local fallback_rem = (type(ctx) == "table" and is_finite(ctx.expected_remaining_sec) and ctx.expected_remaining_sec > 0)
    and ctx.expected_remaining_sec or 300.0
  local fallback_est = not (type(ctx) == "table" and is_finite(ctx.expected_remaining_sec) and ctx.expected_remaining_sec > 0)

  if type(mana) ~= "table" then
    return {
      mana_pct = nil,
      net_mana_per_sec = 0,
      net_pct_per_sec = 0,
      regen_potential_mana = 0,
      regen_potential_pct = 0,
      regen_potential_label = "",
      reserve_pct = reserve,
      below_reserve = false,
      is_regenerating = false,
      time_to_oom_sec = nil,
      encounter_remaining_sec = fallback_rem,
      encounter_duration_estimated = fallback_est,
      projected_end_mana_pct = nil,
      sustainable = "unknown",
      confidence = 0,
      mana_burn_uncertainty = 1.0,
      unknown_factors = { "mana_model_unavailable" },
      projections = {},
    }
  end

  local proj_copy = {}
  if type(mana.projections) == "table" then
    for k, v in pairs(mana.projections) do
      if type(v) == "table" then
        proj_copy[k] = {
          horizon_sec = v.horizon_sec,
          projected_mana = v.projected_mana,
          projected_mana_pct = v.projected_mana_pct,
          projected_with_regen_pct = v.projected_with_regen_pct,
          will_oom = v.will_oom,
          time_to_oom_sec = v.time_to_oom_sec,
        }
      end
    end
  end

  return {
    mana_pct = is_finite(mana.mana_pct) and mana.mana_pct or nil,
    net_mana_per_sec = Util.safe_num(mana.net_mana_per_sec, 0),
    net_pct_per_sec = Util.safe_num(mana.net_pct_per_sec, 0),
    regen_potential_mana = Util.safe_num(mana.regen_potential_mana, 0),
    regen_potential_pct = Util.safe_num(mana.regen_potential_pct, 0),
    regen_potential_label = tostring(mana.regen_potential_label or ""),
    reserve_pct = Util.safe_num(mana.reserve_pct, reserve),
    below_reserve = (mana.below_reserve == true),
    is_regenerating = (mana.is_regenerating == true),
    time_to_oom_sec = mana.time_to_oom_sec,
    encounter_remaining_sec = Util.safe_num(mana.encounter_remaining_sec, fallback_rem),
    encounter_duration_estimated = (mana.encounter_duration_estimated ~= false),
    projected_end_mana_pct = mana.projected_end_mana_pct,
    sustainable = (mana.sustainable ~= nil) and mana.sustainable or "unknown",
    confidence = Util.safe_num(mana.confidence, 0),
    mana_burn_uncertainty = Util.safe_num(mana.mana_burn_uncertainty, 1.0),
    unknown_factors = copy_array(mana.unknown_factors),
    projections = proj_copy,
  }
end

local function new_role_bucket(role)
  return {
    role = role,
    count = 0,
    alive_count = 0,
    injured_count = 0,
    _hp_sum = 0,
    min_hp_pct = 100,
    mean_hp_pct = 0,
    total_missing_hp = 0,
    missing_hp_share_pct = 0,
    hot_covered_count = 0,
    hot_coverage_pct = 0,
    hot_share_pct = 0,
    shield_covered_count = 0,
    total_shield = 0,
    incoming_damage_total = 0,
    incoming_damage_known_count = 0,
  }
end

local function build_healing_distribution(roster)
  local buckets = {
    tank = new_role_bucket("tank"),
    healer = new_role_bucket("healer"),
    dps = new_role_bucket("dps"),
    unknown = new_role_bucket("unknown"),
  }
  local members = (type(roster) == "table" and type(roster.members) == "table") and roster.members or {}
  local total_missing = 0
  local total_hot_covered = 0

  for i = 1, #members do
    local m = members[i]
    if type(m) == "table" then
      local r = m.role
      if r ~= "tank" and r ~= "healer" and r ~= "dps" then
        r = "unknown"
      end
      local b = buckets[r]
      b.count = b.count + 1
      if not m.dead and not m.ghost then
        b.alive_count = b.alive_count + 1
        local hp = Util.safe_num(m.hp, 0)
        local max_hp = Util.safe_num(m.max_hp, 0)
        local hp_pct = Util.safe_num(m.hp_pct, 0)
        local missing = math.max(0, max_hp - hp)
        local shield = math.max(0, Util.safe_num(m.shield, 0))
        b._hp_sum = b._hp_sum + hp_pct
        if hp_pct < b.min_hp_pct then b.min_hp_pct = hp_pct end
        if hp_pct < 99.5 then b.injured_count = b.injured_count + 1 end
        b.total_missing_hp = b.total_missing_hp + missing
        total_missing = total_missing + missing
        if (m.hot_count or 0) > 0 then
          b.hot_covered_count = b.hot_covered_count + 1
          total_hot_covered = total_hot_covered + 1
        end
        if shield > 0 or (m.absorb_buff_count or 0) > 0 then
          b.shield_covered_count = b.shield_covered_count + 1
        end
        b.total_shield = b.total_shield + shield
        if m.incoming_damage_known == true then
          b.incoming_damage_known_count = b.incoming_damage_known_count + 1
          b.incoming_damage_total = b.incoming_damage_total + math.max(0, Util.safe_num(m.incoming_damage, 0))
        end
      end
    end
  end

  local roles = { "tank", "healer", "dps", "unknown" }
  for i = 1, #roles do
    local b = buckets[roles[i]]
    if b.alive_count > 0 then
      b.mean_hp_pct = Util.round(b._hp_sum / b.alive_count, 2)
      b.hot_coverage_pct = Util.round((b.hot_covered_count / b.alive_count) * 100, 2)
    else
      b.min_hp_pct = 0
      b.mean_hp_pct = 0
    end
    b.missing_hp_share_pct = (total_missing > 0) and Util.round((b.total_missing_hp / total_missing) * 100, 2) or 0
    b.hot_share_pct = (total_hot_covered > 0) and Util.round((b.hot_covered_count / total_hot_covered) * 100, 2) or 0
    b._hp_sum = nil
  end

  return {
    distribution_basis = "missing_hp_and_hot_coverage",
    exact_combat_log = false,
    total_missing_hp = total_missing,
    total_hot_covered = total_hot_covered,
    by_role = buckets,
  }
end

local function build_cluster_summary(roster)
  local members = (type(roster) == "table" and type(roster.members) == "table") and roster.members or {}
  local subgroup_source = (type(roster) == "table" and type(roster.subgroup_source) == "string")
    and roster.subgroup_source or "unknown"
  local connection_source = (type(roster) == "table" and type(roster.connection_source) == "string")
    and roster.connection_source or "unknown"

  local alive_count = 0
  local disconnected_count = 0
  local in_range_count = 0
  local out_of_range_count = 0
  local los_blocked_count = 0
  local positions_known = 0
  local positions_unknown = 0
  local oor_members = {}
  local los_members = {}
  local known_pts = {}
  local sg_pts = {}
  local sum_x, sum_y, sum_z = 0, 0, 0

  for i = 1, #members do
    local m = members[i]
    if type(m) == "table" then
      if m.connected == false then
        disconnected_count = disconnected_count + 1
      end
      if not m.dead and not m.ghost then
        alive_count = alive_count + 1
        if m.in_range ~= false then
          in_range_count = in_range_count + 1
          if m.connected ~= false and m.in_los == false then
            los_blocked_count = los_blocked_count + 1
            if #los_members < MAX_OOR_LIST then
              los_members[#los_members + 1] = {
                key = tostring(m.key or ""),
                name = tostring(m.name or ""),
                dist = Util.safe_num(m.dist, 0),
                subgroup = Util.safe_num(m.subgroup, 1),
              }
            end
          end
        elseif m.connected ~= false then
          out_of_range_count = out_of_range_count + 1
          if #oor_members < MAX_OOR_LIST then
            oor_members[#oor_members + 1] = {
              key = tostring(m.key or ""),
              name = tostring(m.name or ""),
              dist = Util.safe_num(m.dist, 0),
              subgroup = Util.safe_num(m.subgroup, 1),
            }
          end
        end

        if has_valid_pos(m) then
          positions_known = positions_known + 1
          local p = m.pos
          local z = is_finite(p.z) and p.z or 0
          sum_x = sum_x + p.x
          sum_y = sum_y + p.y
          sum_z = sum_z + z
          local g = Util.safe_num(m.subgroup, 1)
          if g < 1 then g = 1 elseif g > MAX_SUBGROUPS then g = MAX_SUBGROUPS end
          local rec = { x = p.x, y = p.y, z = z, sg = g, sg_src = tostring(m.subgroup_source or subgroup_source) }
          known_pts[positions_known] = rec
          if sg_pts[g] == nil then
            sg_pts[g] = {}
          end
          local arr = sg_pts[g]
          arr[#arr + 1] = rec
        else
          positions_unknown = positions_unknown + 1
        end
      end
    end
  end

  local centroid = nil
  local mean_dist = nil
  local max_dist = nil
  local max_pair_spread = nil
  if positions_known > 0 then
    centroid = {
      x = sum_x / positions_known,
      y = sum_y / positions_known,
      z = sum_z / positions_known,
    }
    local d_sum = 0
    local d_max = 0
    for i = 1, positions_known do
      local d = dist_between_pos(known_pts[i], centroid)
      d_sum = d_sum + d
      if d > d_max then d_max = d end
    end
    mean_dist = Util.round(d_sum / positions_known, 2)
    max_dist = Util.round(d_max, 2)

    if positions_known >= 2 then
      local pair_max = 0
      for i = 1, positions_known - 1 do
        local a = known_pts[i]
        for j = i + 1, positions_known do
          local d = dist_between_pos(a, known_pts[j])
          if d > pair_max then
            pair_max = d
          end
        end
      end
      max_pair_spread = Util.round(pair_max, 2)
    else
      max_pair_spread = 0
    end
  end

  -- Worst subgroup cluster spread over known positions only
  local worst_sg_spread = nil
  for g = 1, MAX_SUBGROUPS do
    local pts = sg_pts[g]
    if pts ~= nil and #pts >= 2 then
      local sx, sy, sz = 0, 0, 0
      local native_n = 0
      for i = 1, #pts do
        sx = sx + pts[i].x
        sy = sy + pts[i].y
        sz = sz + pts[i].z
        if pts[i].sg_src == "native" then native_n = native_n + 1 end
      end
      local c = { x = sx / #pts, y = sy / #pts, z = sz / #pts }
      local r_max = 0
      for i = 1, #pts do
        local d = dist_between_pos(pts[i], c)
        if d > r_max then r_max = d end
      end
      local sg_src = (native_n == #pts) and "native" or ((native_n > 0) and "mixed" or "virtual_index")
      if worst_sg_spread == nil or r_max > worst_sg_spread.max_radius_yd then
        worst_sg_spread = {
          subgroup = g,
          subgroup_source = sg_src,
          known_positions = #pts,
          max_radius_yd = Util.round(r_max, 2),
        }
      end
    end
  end

  return {
    total_members = #members,
    alive_count = alive_count,
    disconnected_count = disconnected_count,
    in_range_count = in_range_count,
    out_of_range_count = out_of_range_count,
    los_blocked_count = los_blocked_count,
    positions_known = positions_known,
    positions_unknown = positions_unknown,
    cluster_data_available = (positions_known >= 2),
    centroid = centroid,
    mean_dist_from_centroid_yd = mean_dist,
    max_dist_from_centroid_yd = max_dist,
    max_pair_spread_yd = max_pair_spread,
    worst_subgroup_spread = worst_sg_spread,
    out_of_range_members = oor_members,
    los_blocked_members = los_members,
    subgroup_source = subgroup_source,
    connection_source = connection_source,
  }
end

local function build_mechanic_visual_feed(encounter, ctx_visuals, s3_active)
  local alerts = {}
  local has_world_coords = false

  if type(ctx_visuals) == "table" then
    for i = 1, #ctx_visuals do
      if #alerts >= MAX_VISUAL_ALERTS then
        break
      end
      local v = ctx_visuals[i]
      if type(v) == "table" then
        local pos_known = (v.position_known == true and type(v.pos) == "table" and is_finite(v.pos.x) and is_finite(v.pos.y))
        if pos_known then has_world_coords = true end
        alerts[#alerts + 1] = {
          name = tostring(v.name or v.label or "Alert"),
          category = tostring(v.category or v.kind or "mechanic"),
          severity = tostring(v.severity or "medium"),
          eta_sec = is_finite(v.eta_sec) and v.eta_sec or nil,
          duration = Util.safe_num(v.duration, 0),
          source = tostring(v.source or "encounter_bridge"),
          confidence = Util.safe_num(v.confidence, 0.5),
          space = pos_known and tostring(v.space or "world") or "screen",
          position_known = pos_known,
          pos = pos_known and { x = v.pos.x, y = v.pos.y, z = is_finite(v.pos.z) and v.pos.z or 0 } or nil,
          experimental = s3_active or (v.experimental == true),
        }
      end
    end
  end

  if type(encounter) == "table" and type(encounter.damage_timeline) == "table" then
    local tl = encounter.damage_timeline
    for i = 1, #tl do
      if #alerts >= MAX_VISUAL_ALERTS then
        break
      end
      local ev = tl[i]
      if type(ev) == "table" then
        alerts[#alerts + 1] = {
          name = tostring(ev.name or "Mechanic"),
          category = tostring(ev.category or "unknown"),
          severity = tostring(ev.severity or "low"),
          eta_sec = Util.safe_num(ev.eta_sec, 0),
          duration = Util.safe_num(ev.duration, 0),
          source = tostring(ev.source or "encounter_state"),
          confidence = Util.safe_num(ev.confidence, 0.5),
          space = "screen",
          position_known = false,
          pos = nil,
          experimental = s3_active,
        }
      end
    end
  end

  return {
    alert_count = #alerts,
    has_world_coordinates = has_world_coords,
    season_mode = s3_active and "season3_ptr" or "season2_live",
    experimental = s3_active,
    recent_messages = (type(encounter) == "table" and type(encounter.recent_messages) == "table")
      and copy_array(encounter.recent_messages, 12) or {},
    alerts = alerts,
  }
end

local function new_enc_acc()
  return {
    active = false,
    started_at = 0,
    ended_at = 0,
    sample_count = 0,
    sum_group_hp_pct = 0,
    min_group_hp_pct = 100,
    sum_hot_cov_pct = 0,
    start_mana_pct = nil,
    end_mana_pct = nil,
    min_mana_pct = nil,
    mana_sustainable = "unknown",
    peak_members_at_risk = 0,
    peak_out_of_range = 0,
    peak_los_blocked = 0,
    roster_size_peak = 0,
    dead_count_end = 0,
    final_phase = 1,
    encounter_name = "",
    boss_name = "",
    instance_name = "",
    season_mode = "season2_live",
    season3_active = false,
    experimental = false,
    subgroup_source = "unknown",
    connection_source = "unknown",
    has_native_subgroups = false,
    has_native_connection = false,
    has_incoming_heals = false,
    has_heal_absorbs = false,
    cd_avg_util_pct = 0,
    cd_total_drift_sec = 0,
    cd_summary = {},
    healing_efficiency = nil,
    unknown_factors = {},
  }
end

local function copy_report(r)
  if type(r) ~= "table" then
    return nil
  end
  local out = Util.deep_copy(r)
  return out
end

--- Create a new up-to-40-player Raid analytical profile instance.
function M.new()
  local inst = {
    _encounter_history = Util.new_ring_buffer(MAX_ENCOUNTER_HISTORY),
    _report_seq = 0,
    _in_combat = false,
    _acc = new_enc_acc(),
    _last_now = 0,
    _last_report = nil,
    _last_result = nil,
  }

  local function begin_encounter(self_inst, now, ctx)
    local acc = new_enc_acc()
    acc.active = true
    acc.started_at = now
    local c = (type(ctx) == "table") and ctx or {}
    local mana_pct, mana_ok = extract_mana_pct(c, c.combat, c.mana)
    if mana_ok then
      acc.start_mana_pct = mana_pct
      acc.end_mana_pct = mana_pct
      acc.min_mana_pct = mana_pct
    end
    self_inst._acc = acc
  end

  local function update_accumulator(self_inst, now, ctx, res)
    local acc = self_inst._acc
    if not acc.active then
      begin_encounter(self_inst, now, ctx)
      acc = self_inst._acc
    end
    acc.ended_at = (now >= acc.started_at) and now or acc.started_at
    acc.sample_count = acc.sample_count + 1

    local c = (type(ctx) == "table") and ctx or {}
    local health = c.health
    local roster = c.roster or c.group
    local mean_hp = (type(health) == "table" and is_finite(health.mean_hp_pct)) and health.mean_hp_pct or 100
    acc.sum_group_hp_pct = acc.sum_group_hp_pct + mean_hp
    if mean_hp < acc.min_group_hp_pct then acc.min_group_hp_pct = mean_hp end

    acc.sum_hot_cov_pct = acc.sum_hot_cov_pct + res.hot_coverage_feed.coverage_pct

    local mana_pct, mana_ok = extract_mana_pct(c, c.combat, c.mana)
    if mana_ok then
      if acc.start_mana_pct == nil then acc.start_mana_pct = mana_pct end
      acc.end_mana_pct = mana_pct
      if acc.min_mana_pct == nil or mana_pct < acc.min_mana_pct then
        acc.min_mana_pct = mana_pct
      end
    end
    acc.mana_sustainable = res.mana_sustainability.sustainable

    local prim_h = res.damage_forecast.by_horizon[res.damage_forecast.primary_horizon_sec]
    if prim_h ~= nil and prim_h.members_at_risk > acc.peak_members_at_risk then
      acc.peak_members_at_risk = prim_h.members_at_risk
    end

    local cs = res.cluster_summary
    if cs.out_of_range_count > acc.peak_out_of_range then acc.peak_out_of_range = cs.out_of_range_count end
    if cs.los_blocked_count > acc.peak_los_blocked then acc.peak_los_blocked = cs.los_blocked_count end
    if cs.total_members > acc.roster_size_peak then acc.roster_size_peak = cs.total_members end
    acc.dead_count_end = (type(roster) == "table") and Util.safe_num(roster.dead_count, 0) or 0

    acc.final_phase = res.phase_awareness.phase
    if res.phase_awareness.encounter_name ~= "" then acc.encounter_name = res.phase_awareness.encounter_name end
    if res.phase_awareness.boss_name ~= "" then acc.boss_name = res.phase_awareness.boss_name end
    if type(c.environment) == "table" and type(c.environment.instance_name) == "string" and c.environment.instance_name ~= "" then
      acc.instance_name = c.environment.instance_name
    end

    acc.season_mode = res.season_mode
    acc.season3_active = res.season3_active
    acc.experimental = res.experimental
    acc.subgroup_source = res.subgroup_source
    acc.connection_source = res.connection_source
    acc.has_native_subgroups = res.has_native_subgroups
    acc.has_native_connection = res.has_native_connection
    acc.has_incoming_heals = res.has_incoming_heals
    acc.has_heal_absorbs = res.has_heal_absorbs

    acc.cd_avg_util_pct = res.cooldown_timeline.avg_utilization_pct
    acc.cd_total_drift_sec = res.cooldown_timeline.total_drift_sec
    acc.cd_summary = copy_array(res.cooldown_timeline.cooldown_status, 16)

    if type(health) == "table" and type(health.healing_efficiency) == "table" then
      acc.healing_efficiency = Util.deep_copy(health.healing_efficiency)
    end
    acc.unknown_factors = copy_array(res.damage_forecast.unknown_factors)
  end

  function inst:reset()
    self._encounter_history:clear()
    self._report_seq = 0
    self._in_combat = false
    self._acc = new_enc_acc()
    self._last_now = 0
    self._last_report = nil
    self._last_result = nil
  end

  --- Build and persist a bounded (<= 20) post-encounter performance report.
  function inst:build_encounter_report(ctx)
    local c = (type(ctx) == "table") and ctx or {}
    local acc = self._acc
    local now = extract_now(c, c.combat, c.roster or c.group)
    if now < self._last_now then
      now = self._last_now
    end
    local ended_at = now
    if acc.active and acc.ended_at > ended_at then
      ended_at = acc.ended_at
    end
    local started_at = acc.active and acc.started_at or ended_at
    local dur = (ended_at >= started_at) and (ended_at - started_at) or 0

    local roster = c.roster or c.group
    local encounter = c.encounter
    local health = c.health
    local mana = c.mana
    local cooldowns = c.cooldowns
    local env = c.environment

    local mana_end, mana_end_ok = extract_mana_pct(c, c.combat, mana)
    local start_m = acc.start_mana_pct
    local end_m = mana_end_ok and mana_end or acc.end_mana_pct
    local min_m = acc.min_mana_pct
    if mana_end_ok and (min_m == nil or mana_end < min_m) then
      min_m = mana_end
    end
    local spent_m = (start_m ~= nil and end_m ~= nil) and Util.round(math.max(0, start_m - end_m), 2) or 0

    local avg_hp = (acc.sample_count > 0) and Util.round(acc.sum_group_hp_pct / acc.sample_count, 2)
      or ((type(health) == "table" and is_finite(health.mean_hp_pct)) and Util.round(health.mean_hp_pct, 2) or 0)
    local min_hp = (acc.sample_count > 0) and Util.round(acc.min_group_hp_pct, 2)
      or ((type(health) == "table" and is_finite(health.min_hp_pct)) and Util.round(health.min_hp_pct, 2) or 0)
    local avg_hot = (acc.sample_count > 0) and Util.round(acc.sum_hot_cov_pct / acc.sample_count, 2)
      or ((type(health) == "table" and is_finite(health.hot_coverage_pct)) and Util.round(health.hot_coverage_pct, 2) or 0)

    local subgroup_source = (acc.sample_count > 0 and acc.subgroup_source ~= "unknown") and acc.subgroup_source
      or ((type(roster) == "table" and roster.subgroup_source) or "unknown")
    local connection_source = (acc.sample_count > 0 and acc.connection_source ~= "unknown") and acc.connection_source
      or ((type(roster) == "table" and roster.connection_source) or "unknown")
    local has_native_sub = acc.has_native_subgroups or (type(roster) == "table" and roster.has_native_subgroups == true)
    local has_native_conn = acc.has_native_connection or (type(roster) == "table" and roster.has_native_connection == true)
    local has_inc_heals = acc.has_incoming_heals or (type(roster) == "table" and roster.has_incoming_heals == true)
    local has_heal_abs = acc.has_heal_absorbs or (type(roster) == "table" and roster.has_heal_absorbs == true)

    local enc_name = acc.encounter_name
    if enc_name == "" and type(encounter) == "table" and type(encounter.encounter_name) == "string" then
      enc_name = encounter.encounter_name
    end
    local boss_name = acc.boss_name
    if boss_name == "" and type(encounter) == "table" and type(encounter.boss_name) == "string" then
      boss_name = encounter.boss_name
    end
    local inst_name = acc.instance_name
    if inst_name == "" and type(env) == "table" and type(env.instance_name) == "string" then
      inst_name = env.instance_name
    end

    local season_mode = acc.season_mode
    local s3_active = acc.season3_active
    local experimental = acc.experimental
    if type(env) == "table" and type(env.season_mode) == "string" then
      season_mode = env.season_mode
      s3_active = (env.season3_active == true)
      experimental = (env.experimental == true)
    end

    local notes = {}
    if subgroup_source ~= "native" then
      notes[#notes + 1] = "subgroup_indices_not_native:" .. subgroup_source
    end
    if connection_source ~= "native" then
      notes[#notes + 1] = "connection_state_not_native:" .. connection_source
    end
    if not has_inc_heals then
      notes[#notes + 1] = "incoming_heals_unavailable"
    end
    notes[#notes + 1] = "healing_efficiency_is_observed_delta_estimate"

    local eff = acc.healing_efficiency
    if eff == nil and type(health) == "table" and type(health.healing_efficiency) == "table" then
      eff = Util.deep_copy(health.healing_efficiency)
    end

    local cd_util = (acc.sample_count > 0) and acc.cd_avg_util_pct
      or ((type(cooldowns) == "table") and Util.safe_num(cooldowns.avg_utilization_pct, 0) or 0)
    local cd_drift = (acc.sample_count > 0) and acc.cd_total_drift_sec
      or ((type(cooldowns) == "table") and Util.safe_num(cooldowns.total_drift_sec, 0) or 0)

    self._report_seq = self._report_seq + 1
    local report = {
      report_id = self._report_seq,
      encounter_name = enc_name,
      boss_name = boss_name,
      instance_name = inst_name,
      season_mode = season_mode,
      season3_active = s3_active,
      experimental = experimental,
      started_at = started_at,
      ended_at = ended_at,
      duration_sec = Util.round(dur, 2),
      final_phase = (acc.sample_count > 0 and acc.final_phase) or ((type(encounter) == "table" and encounter.phase) or 1),
      roster_size_peak = math.max(acc.roster_size_peak, (type(roster) == "table" and Util.safe_num(roster.total_members, roster.size or 0)) or 0),
      subgroup_source = subgroup_source,
      connection_source = connection_source,
      has_native_subgroups = has_native_sub,
      has_native_connection = has_native_conn,
      has_incoming_heals = has_inc_heals,
      has_heal_absorbs = has_heal_abs,
      group_hp_avg_pct = avg_hp,
      group_hp_min_pct = min_hp,
      hot_coverage_avg_pct = avg_hot,
      mana_start_pct = start_m and Util.round(start_m, 2) or nil,
      mana_end_pct = end_m and Util.round(end_m, 2) or nil,
      mana_min_pct = min_m and Util.round(min_m, 2) or nil,
      mana_spent_pct = spent_m,
      mana_sustainable = acc.mana_sustainable,
      cooldown_avg_utilization_pct = Util.round(cd_util, 2),
      cooldown_total_drift_sec = Util.round(cd_drift, 2),
      cooldowns_summary = copy_array(acc.cd_summary, 16),
      healing_efficiency = eff,
      peak_members_at_risk = acc.peak_members_at_risk,
      peak_out_of_range = acc.peak_out_of_range,
      peak_los_blocked = acc.peak_los_blocked,
      dead_count_end = acc.dead_count_end,
      sample_count = acc.sample_count,
      unknown_factors = copy_array(acc.unknown_factors),
      data_honesty_notes = notes,
    }

    self._encounter_history:push(report)
    self._last_report = report
    self._acc.active = false
    return copy_report(report)
  end

  function inst:get_encounter_reports()
    local raw = self._encounter_history:to_array()
    local out = {}
    for i = 1, #raw do
      out[i] = copy_report(raw[i])
    end
    return out
  end

  function inst:get_last_report()
    return copy_report(self._last_report)
  end

  function inst:get_last_result()
    return self._last_result
  end

  --- Handle combat enter/exit transitions and auto-finalize bounded encounter reports.
  function inst:on_combat_change(in_combat, now, ctx)
    local t = is_finite(now) and now or self._last_now
    if t < self._last_now then
      t = self._last_now
    end
    self._last_now = t
    local active = (in_combat == true)

    if active and not self._in_combat then
      self._in_combat = true
      begin_encounter(self, t, ctx)
    elseif (not active) and self._in_combat then
      self._in_combat = false
      self:build_encounter_report(ctx)
    end
  end

  --- Evaluate the up-to-40-player Raid profile for the current tick.
  function inst:evaluate(ctx, cfg)
    local c = (type(ctx) == "table") and ctx or {}
    local active_cfg = (type(cfg) == "table") and cfg or c.cfg
    local prof = (type(active_cfg) == "table" and type(active_cfg.profiles) == "table" and type(active_cfg.profiles.raid) == "table")
      and active_cfg.profiles.raid or nil

    local roster = c.roster or c.group
    local combat = c.combat
    local health = c.health
    local mana = c.mana
    local cooldowns = c.cooldowns
    local encounter = c.encounter
    local prediction = c.prediction
    local env = c.environment

    local now = extract_now(c, combat, roster)
    if now < self._last_now then
      self._last_now = now
      if self._acc.active then
        self._acc.started_at = now
        self._acc.ended_at = now
      end
    else
      self._last_now = now
    end

    local in_combat = (type(combat) == "table" and combat.in_combat == true)
    local entered_combat = (in_combat and not self._in_combat)
    local exited_combat = ((not in_combat) and self._in_combat)

    if entered_combat then
      self._in_combat = true
      begin_encounter(self, now, c)
    end

    local s3_active = Config.is_season3_active(active_cfg)
    if type(env) == "table" and env.season3_active ~= nil then
      s3_active = (env.season3_active == true)
    end
    local season_mode = s3_active and "season3_ptr" or "season2_live"

    local forecast = build_damage_forecast(prediction, roster, health)
    local sg_analysis = build_subgroup_analysis(roster, health, prof)
    local hot_feed = build_hot_coverage_feed(roster, health, sg_analysis, prof)
    local cd_timeline = build_cooldown_timeline(cooldowns, encounter)
    local phase_info = build_phase_awareness(encounter, env, now, s3_active)
    local mana_sustain = build_mana_sustainability(mana, prof, c)
    local role_dist = build_healing_distribution(roster)
    local cluster = build_cluster_summary(roster)
    local visual_feed = build_mechanic_visual_feed(encounter, c.visual_events, s3_active)

    local subgroup_source = sg_analysis.subgroup_source
    local connection_source = cluster.connection_source
    local has_native_subgroups = sg_analysis.has_native_subgroups
    local has_native_connection = (type(roster) == "table" and roster.has_native_connection == true)
    local has_incoming_heals = forecast.has_incoming_heals
    local has_heal_absorbs = forecast.has_heal_absorbs

    local res = {
      profile = "raid",
      season_mode = season_mode,
      season3_active = s3_active,
      experimental = s3_active or phase_info.experimental,
      in_combat = in_combat,
      roster_size = (type(roster) == "table" and Util.safe_num(roster.total_members, roster.size or 0)) or 0,
      subgroup_source = subgroup_source,
      connection_source = connection_source,
      has_native_subgroups = has_native_subgroups,
      has_native_connection = has_native_connection,
      has_incoming_heals = has_incoming_heals,
      has_heal_absorbs = has_heal_absorbs,
      damage_forecast = forecast,
      subgroups = sg_analysis.subgroups,
      subgroup_analysis = sg_analysis,
      hot_coverage_feed = hot_feed,
      cooldown_timeline = cd_timeline,
      phase_awareness = phase_info,
      mana_sustainability = mana_sustain,
      healing_distribution = role_dist,
      cluster_summary = cluster,
      mechanic_visual_feed = visual_feed,
      encounter_report_count = self._encounter_history:count(),
      max_encounter_history = MAX_ENCOUNTER_HISTORY,
      unknown_factors = copy_array(forecast.unknown_factors),
      updated_at = now,
    }

    if in_combat then
      update_accumulator(self, now, c, res)
    elseif exited_combat then
      self._in_combat = false
      self:build_encounter_report(c)
      res.encounter_report_count = self._encounter_history:count()
    end

    self._last_result = res
    return res
  end

  return inst
end

return M
