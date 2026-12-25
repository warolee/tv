--[[ SylvanasHealingSuite — engine/health_analysis.lua
     Layer 5a: Specialization-independent group health, effective HP, bounded
     EWMA HP trends (cap <= 64, 30s TTL), incoming damage summary, HoT/shield
     coverage, honest observed-delta overhealing estimation (no fabricated combat
     log claims), tank survivability, group damage spike detection, per-subgroup
     summaries, and deterministic debuff/dispel priority queue.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")

local M = {}

local MAX_HP_TRENDS = 64
local TREND_TTL_SEC = 30.0
local EXPIRING_SOON_SEC = 3.0
local SPIKE_PCT_PER_SEC = 5.0
local RECENT_CAST_ATTRIBUTION_SEC = 2.5
local MAX_SUBGROUPS = 8

local ROLE_WEIGHTS = {
  tank = 1.35,
  healer = 1.15,
  dps = 1.0,
  unknown = 1.0,
}

local DISPEL_TYPE_BONUS = {
  magic = 12,
  disease = 8,
  poison = 8,
  curse = 6,
}

local function clear_table(t)
  for k in pairs(t) do
    t[k] = nil
  end
  return t
end

local function clear_array(t)
  for i = #t, 1, -1 do
    t[i] = nil
  end
  return t
end

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function compare_dispel(a, b)
  if a.priority ~= b.priority then
    return a.priority > b.priority
  end
  if a.hp_pct ~= b.hp_pct then
    return a.hp_pct < b.hp_pct
  end
  if a.key ~= b.key then
    return a.key < b.key
  end
  return a.spell_id < b.spell_id
end

local function compare_injured(a, b)
  if a.hp_pct ~= b.hp_pct then
    return a.hp_pct < b.hp_pct
  end
  return a.key < b.key
end

local function init_subgroup_summary(g)
  return {
    subgroup = g,
    size = 0,
    alive_count = 0,
    min_hp_pct = 100,
    mean_hp_pct = 100,
    deficit_pct = 0,
    total_missing_hp = 0,
    below_80 = 0,
    below_50 = 0,
    hot_covered = 0,
    injured_count = 0,
  }
end

local PRUNE_INTERVAL_TICKS = 64

local function prune_trends(inst, now)
  local trends = inst._hp_trends
  for k, tr in pairs(trends) do
    if now < tr.last_at or (now - tr.last_at) > TREND_TTL_SEC then
      trends[k] = nil
      inst._trend_count = math.max(0, inst._trend_count - 1)
    end
  end
end

local function evict_oldest_trend(inst)
  local trends = inst._hp_trends
  local drop_k = nil
  local oldest = math.huge
  for k, tr in pairs(trends) do
    if tr.last_at < oldest or (tr.last_at == oldest and k < tostring(drop_k)) then
      drop_k = k
      oldest = tr.last_at
    end
  end
  if drop_k ~= nil then
    trends[drop_k] = nil
    inst._trend_count = math.max(0, inst._trend_count - 1)
  end
end

local function reset_acc(acc)
  acc.alive_count = 0
  acc.min_hp_pct = 100
  acc.sum_hp_pct = 0
  acc.min_ehp_pct = 100
  acc.sum_ehp_pct = 0
  acc.sum_weight = 0
  acc.sum_weighted_deficit = 0
  acc.total_hp = 0
  acc.total_max_hp = 0
  acc.total_missing_hp = 0
  acc.total_shield = 0
  acc.c90 = 0; acc.c80 = 0; acc.c65 = 0; acc.c50 = 0; acc.c35 = 0
  acc.inc_total = 0; acc.inc_phys = 0; acc.inc_mag = 0
  acc.inc_known_count = 0; acc.inc_unknown_count = 0
  acc.hot_covered_count = 0; acc.expiring_soon_count = 0; acc.shield_covered_count = 0
  acc.losing_count = 0; acc.sum_pct_per_sec = 0; acc.sum_hp_per_sec = 0
  acc.sum_variance = 0; acc.trend_sample_units = 0
  acc.lowest_member = nil; acc.lowest_tank = nil; acc.lowest_tank_ehp_pct = math.huge
  acc.dispel_n = 0; acc.injured_n = 0
end

local function ha_pass_hp(inst, members, member_count)
  local acc = inst._acc
  local sg_health = inst._subgroup_health
  local sg_sum = inst._sg_sum
  local samples = inst._hp_samples_scratch
  local most_inj = inst._most_injured
  for i = 1, member_count do
    local m = members[i]
    if m ~= nil then
      local g = m.subgroup or 1
      if g < 1 then g = 1 elseif g > MAX_SUBGROUPS then g = MAX_SUBGROUPS end
      local sg = sg_health[g]
      sg.size = sg.size + 1
      if not m.dead and not m.ghost then
        local alive_n = acc.alive_count + 1
        acc.alive_count = alive_n
        local hp = m.hp or 0
        local max_hp = m.max_hp or 0
        local hp_pct = m.hp_pct or 0
        local shield = m.shield or 0
        local ehp_pct = m.effective_hp_pct or hp_pct
        local missing = max_hp - hp
        if missing < 0 then missing = 0 end
        acc.total_hp = acc.total_hp + hp
        acc.total_max_hp = acc.total_max_hp + max_hp
        acc.total_missing_hp = acc.total_missing_hp + missing
        acc.total_shield = acc.total_shield + shield
        acc.sum_hp_pct = acc.sum_hp_pct + hp_pct
        acc.sum_ehp_pct = acc.sum_ehp_pct + ehp_pct
        samples[alive_n] = hp_pct
        if acc.lowest_member == nil or hp_pct < acc.min_hp_pct then
          acc.min_hp_pct = hp_pct
          acc.lowest_member = m
        end
        if ehp_pct < acc.min_ehp_pct then acc.min_ehp_pct = ehp_pct end
        local w = ROLE_WEIGHTS[m.role] or 1.0
        acc.sum_weight = acc.sum_weight + w
        acc.sum_weighted_deficit = acc.sum_weighted_deficit + w * (100 - hp_pct)
        if hp_pct <= 90 then acc.c90 = acc.c90 + 1 end
        if hp_pct <= 80 then acc.c80 = acc.c80 + 1 end
        if hp_pct <= 65 then acc.c65 = acc.c65 + 1 end
        if hp_pct <= 50 then acc.c50 = acc.c50 + 1 end
        if hp_pct <= 35 then acc.c35 = acc.c35 + 1 end
        if hp_pct < 99.5 then
          acc.injured_n = acc.injured_n + 1
          most_inj[acc.injured_n] = m
          sg.injured_count = sg.injured_count + 1
        end
        sg.alive_count = sg.alive_count + 1
        sg_sum[g] = sg_sum[g] + hp_pct
        sg.total_missing_hp = sg.total_missing_hp + missing
        if hp_pct < sg.min_hp_pct then sg.min_hp_pct = hp_pct end
        if hp_pct <= 80 then sg.below_80 = sg.below_80 + 1 end
        if hp_pct <= 50 then sg.below_50 = sg.below_50 + 1 end
        if m.incoming_damage_known == true then
          acc.inc_known_count = acc.inc_known_count + 1
          acc.inc_total = acc.inc_total + (m.incoming_damage or 0)
          acc.inc_phys = acc.inc_phys + (m.incoming_damage_physical or 0)
          acc.inc_mag = acc.inc_mag + (m.incoming_damage_magical or 0)
        else
          acc.inc_unknown_count = acc.inc_unknown_count + 1
        end
        if (m.hot_count or 0) > 0 then
          acc.hot_covered_count = acc.hot_covered_count + 1
          sg.hot_covered = sg.hot_covered + 1
          if m.hot_min_remaining and m.hot_min_remaining > 0 and m.hot_min_remaining <= EXPIRING_SOON_SEC then
            acc.expiring_soon_count = acc.expiring_soon_count + 1
          end
        end
        if shield > 0 or (m.absorb_buff_count or 0) > 0 then
          acc.shield_covered_count = acc.shield_covered_count + 1
        end
        if m.role == "tank" and m.connected ~= false and ehp_pct < acc.lowest_tank_ehp_pct then
          acc.lowest_tank_ehp_pct = ehp_pct
          acc.lowest_tank = m
        end
      end
    end
  end
end

local function ha_pass_trends(inst, members, member_count, now, trend_window, recent_cast, last_cast_target)
  local acc = inst._acc
  local trends = inst._hp_trends
  local eff = inst._eff_stats
  local seq = inst._tick_seq
  for i = 1, member_count do
    local m = members[i]
    if m ~= nil and not m.dead and not m.ghost then
      local hp = m.hp or 0
      local max_hp = m.max_hp or 0
      local hp_pct = m.hp_pct or 0
      local key = m.key
      local tr = trends[key]
      if tr == nil then
        if inst._trend_count >= MAX_HP_TRENDS then
          evict_oldest_trend(inst)
        end
        tr = {
          last_hp = hp, last_hp_pct = hp_pct, last_at = now,
          hp_per_sec = 0, pct_per_sec = 0, variance = 0, samples = 1, seen_seq = seq,
        }
        trends[key] = tr
        inst._trend_count = inst._trend_count + 1
      else
        tr.seen_seq = seq
        local dt = now - tr.last_at
        if dt > 0.001 then
          local dhp = hp - tr.last_hp
          local inst_pct_s = (hp_pct - tr.last_hp_pct) / dt
          if math.abs(inst_pct_s) <= 200 then
            local alpha = Util.clamp(dt / trend_window, 0.05, 0.85)
            local one_minus = 1 - alpha
            local diff_pct = inst_pct_s - tr.pct_per_sec
            tr.hp_per_sec = tr.hp_per_sec * one_minus + (dhp / dt) * alpha
            tr.pct_per_sec = tr.pct_per_sec * one_minus + inst_pct_s * alpha
            tr.variance = tr.variance * one_minus + (diff_pct * diff_pct) * alpha
            tr.samples = tr.samples + 1
          end
          local has_hot = ((m.hot_count or 0) > 0)
          if dhp > 0 and (recent_cast or has_hot) then
            eff.observed_effective_hp = eff.observed_effective_hp + dhp
            eff.sample_count = eff.sample_count + 1
          elseif dhp == 0 and hp >= max_hp and max_hp > 0 and (has_hot or (recent_cast and last_cast_target == m.unit)) then
            eff.capped_events = eff.capped_events + 1
            eff.estimated_overheal_hp = eff.estimated_overheal_hp + (max_hp * 0.015)
            eff.sample_count = eff.sample_count + 1
          end
          tr.last_hp = hp
          tr.last_hp_pct = hp_pct
          tr.last_at = now
        end
      end
      acc.sum_pct_per_sec = acc.sum_pct_per_sec + tr.pct_per_sec
      acc.sum_hp_per_sec = acc.sum_hp_per_sec + tr.hp_per_sec
      acc.sum_variance = acc.sum_variance + tr.variance
      if tr.samples >= 2 then acc.trend_sample_units = acc.trend_sample_units + 1 end
      if tr.pct_per_sec < -SPIKE_PCT_PER_SEC then acc.losing_count = acc.losing_count + 1 end
    end
  end
end

local function ha_pass_dispels(inst, members, member_count)
  local acc = inst._acc
  local dpool = inst._dispel_pool
  local dqueue = inst._dispel_queue
  for i = 1, member_count do
    local m = members[i]
    if m ~= nil and not m.dead and not m.ghost then
      local dlist = m.dispellable_debuffs
      if type(dlist) == "table" and #dlist > 0 then
        local hp_pct = m.hp_pct or 0
        local role_bonus = 10
        if m.role == "tank" then role_bonus = 30
        elseif m.role == "healer" then role_bonus = 25 end
        local base_bonus = role_bonus + (100 - hp_pct) * 0.4 + (m.in_range and 15 or 0) + (m.in_los and 5 or 0)
        for di = 1, #dlist do
          local d = dlist[di]
          local dt_bonus = DISPEL_TYPE_BONUS[d.dispel_type] or 5
          local exp_bonus = (d.remaining > 0 and d.remaining < 4.0) and 5 or 0
          local n = acc.dispel_n + 1
          acc.dispel_n = n
          local de = dpool[n]
          if de == nil then de = {}; dpool[n] = de end
          de.member = m; de.key = m.key; de.name = m.name; de.role = m.role
          de.hp_pct = hp_pct; de.in_range = m.in_range; de.in_los = m.in_los
          de.spell_id = d.spell_id; de.debuff_name = d.name; de.dispel_type = d.dispel_type
          de.remaining = d.remaining; de.stacks = d.stacks
          de.priority = base_bonus + dt_bonus + exp_bonus
          dqueue[n] = de
        end
      end
    end
  end
end

local function ha_finalize(inst, now, encounter, tank_hp_thresh, emergency_thresh)
  local acc = inst._acc
  local alive_count = acc.alive_count
  local sg_health = inst._subgroup_health
  local sg_sum = inst._sg_sum
  local worst_sg = nil
  local worst_sg_def = -1
  for g = 1, MAX_SUBGROUPS do
    local sg = sg_health[g]
    if sg.alive_count > 0 then
      sg.mean_hp_pct = sg_sum[g] / sg.alive_count
      sg.deficit_pct = 100 - sg.mean_hp_pct
      if sg.deficit_pct > worst_sg_def then
        worst_sg_def = sg.deficit_pct
        worst_sg = sg
      end
    else
      sg.min_hp_pct = 0; sg.mean_hp_pct = 0; sg.deficit_pct = 0
    end
  end

  local median_hp_pct = 0
  if alive_count > 0 then
    local samples = inst._hp_samples_scratch
    table.sort(samples)
    local mid = math.floor((alive_count + 1) / 2)
    if (alive_count % 2) == 1 then
      median_hp_pct = samples[mid]
    else
      median_hp_pct = (samples[mid] + samples[mid + 1]) * 0.5
    end
  end

  if acc.dispel_n > 1 then table.sort(inst._dispel_queue, compare_dispel) end
  if acc.injured_n > 1 then table.sort(inst._most_injured, compare_injured) end
  for k = acc.injured_n, 6, -1 do inst._most_injured[k] = nil end

  local res = inst._result
  local mean_hp_pct = (alive_count > 0) and (acc.sum_hp_pct / alive_count) or 0
  local inc_source = "unavailable"
  if acc.inc_known_count > 0 and acc.inc_unknown_count == 0 then
    inc_source = "health_prediction"
  elseif acc.inc_known_count > 0 then
    inc_source = "partial_health_prediction"
  end

  local ts = res.tank_survivability
  local lowest_tank = acc.lowest_tank
  if lowest_tank ~= nil then
    local t_tr = inst._hp_trends[lowest_tank.key]
    local t_slope = t_tr and t_tr.pct_per_sec or 0
    local t_hp_s = t_tr and t_tr.hp_per_sec or 0
    local t_surv_sec = (t_hp_s < -1) and math.max(0, (lowest_tank.effective_hp or lowest_tank.hp) / (-t_hp_s)) or nil
    local risk = "low"
    if lowest_tank.hp_pct <= emergency_thresh or (t_surv_sec ~= nil and t_surv_sec <= 3.0) then
      risk = "critical"
    elseif lowest_tank.hp_pct <= tank_hp_thresh or (t_surv_sec ~= nil and t_surv_sec <= 6.0) then
      risk = "high"
    elseif lowest_tank.hp_pct <= 75 or (lowest_tank.incoming_damage_known and lowest_tank.max_hp > 0 and (lowest_tank.incoming_damage / lowest_tank.max_hp) >= 0.25) then
      risk = "medium"
    end
    ts.has_tank = true; ts.lowest_tank = lowest_tank; ts.key = lowest_tank.key; ts.name = lowest_tank.name
    ts.hp_pct = lowest_tank.hp_pct; ts.effective_hp = lowest_tank.effective_hp; ts.effective_hp_pct = lowest_tank.effective_hp_pct
    ts.trend_pct_per_sec = t_slope; ts.incoming_damage = lowest_tank.incoming_damage
    ts.incoming_damage_known = lowest_tank.incoming_damage_known
    ts.has_mitigation_or_absorb = (lowest_tank.has_absorb == true)
    ts.survival_sec = t_surv_sec; ts.risk_level = risk
  else
    ts.has_tank = false; ts.lowest_tank = nil; ts.key = ""; ts.name = ""
    ts.hp_pct = 0; ts.effective_hp = 0; ts.effective_hp_pct = 0; ts.trend_pct_per_sec = 0
    ts.incoming_damage = 0; ts.incoming_damage_known = false; ts.has_mitigation_or_absorb = false
    ts.survival_sec = nil; ts.risk_level = "none"
  end

  local losing_frac = (alive_count > 0) and (acc.losing_count / alive_count) or 0
  local next_raid = (type(encounter) == "table") and encounter.next_raid_damage or nil
  local imminent_raid = (next_raid ~= nil and is_finite(next_raid.eta_sec) and next_raid.eta_sec <= 4.0)
  local spike_active = (losing_frac >= 0.35) or imminent_raid
  local spike_sev = "none"
  if losing_frac >= 0.60 or (imminent_raid and mean_hp_pct < 60) then
    spike_sev = "critical"
  elseif losing_frac >= 0.40 or (imminent_raid and next_raid.eta_sec <= 2.5) then
    spike_sev = "high"
  elseif spike_active then
    spike_sev = "medium"
  end

  local eff = inst._eff_stats
  local total_est = eff.observed_effective_hp + eff.estimated_overheal_hp
  local eff_pct = (total_est > 0) and Util.clamp((eff.observed_effective_hp / total_est) * 100, 0, 100) or 100
  local ovh_pct = (total_est > 0) and Util.clamp((eff.estimated_overheal_hp / total_est) * 100, 0, 100) or 0
  local hot_cov_pct = (alive_count > 0) and ((acc.hot_covered_count / alive_count) * 100) or 0

  res.alive_count = alive_count
  res.min_hp_pct = (alive_count > 0) and acc.min_hp_pct or 0
  res.mean_hp_pct = mean_hp_pct
  res.median_hp_pct = median_hp_pct
  res.min_effective_hp_pct = (alive_count > 0) and acc.min_ehp_pct or 0
  res.mean_effective_hp_pct = (alive_count > 0) and (acc.sum_ehp_pct / alive_count) or 0
  res.weighted_deficit = (acc.sum_weight > 0) and (acc.sum_weighted_deficit / acc.sum_weight) or 0
  res.total_hp = acc.total_hp
  res.total_max_hp = acc.total_max_hp
  res.total_missing_hp = acc.total_missing_hp
  res.total_shield = acc.total_shield
  res.lowest_member = acc.lowest_member
  res.most_injured = inst._most_injured

  local ic = res.injured_counts
  ic[90] = acc.c90; ic[80] = acc.c80; ic[65] = acc.c65; ic[50] = acc.c50; ic[35] = acc.c35

  res.subgroup_health = sg_health
  res.worst_subgroup = worst_sg
  res.worst_subgroup_deficit_pct = (worst_sg ~= nil) and worst_sg_def or 0

  local inc = res.incoming_damage
  inc.total_incoming = acc.inc_total; inc.physical = acc.inc_phys; inc.magical = acc.inc_mag
  inc.known_count = acc.inc_known_count; inc.unknown_count = acc.inc_unknown_count; inc.data_source = inc_source
  res.incoming_damage_known = (acc.inc_known_count > 0)

  res.hot_covered_count = acc.hot_covered_count
  res.hot_coverage_pct = hot_cov_pct
  res.expiring_soon_count = acc.expiring_soon_count
  res.shield_covered_count = acc.shield_covered_count

  local hc = res.hot_coverage
  hc.hot_covered_count = acc.hot_covered_count; hc.alive_count = alive_count; hc.hot_coverage_pct = hot_cov_pct
  hc.expiring_soon_count = acc.expiring_soon_count; hc.shield_covered_count = acc.shield_covered_count; hc.total_shield = acc.total_shield

  local he = res.healing_efficiency
  he.measurement_mode = "observed_delta_estimated"; he.exact_combat_log = false
  he.observed_effective_hp = eff.observed_effective_hp; he.estimated_overheal_hp = eff.estimated_overheal_hp
  he.estimated_overheal_pct = ovh_pct; he.efficiency_pct = eff_pct
  he.capped_events = eff.capped_events; he.sample_count = eff.sample_count

  res.trends = inst._hp_trends
  res.trend_count = inst._trend_count
  res.trend_sample_count = acc.trend_sample_units
  res.group_pct_per_sec = (alive_count > 0) and (acc.sum_pct_per_sec / alive_count) or 0
  res.group_hp_per_sec = acc.sum_hp_per_sec
  res.group_trend_variance = (alive_count > 0) and (acc.sum_variance / alive_count) or 0
  res.members_losing_hp = acc.losing_count

  local gs = res.group_spike
  gs.active = spike_active; gs.fraction_losing = losing_frac; gs.losing_count = acc.losing_count
  gs.threshold_pct_per_sec = SPIKE_PCT_PER_SEC; gs.imminent_raid_damage = imminent_raid
  gs.imminent_eta_sec = imminent_raid and next_raid.eta_sec or nil; gs.severity = spike_sev

  res.dispel_queue = inst._dispel_queue
  res.updated_at = now
  return res
end

function M.new()
  local inst = {
    _hp_trends = {},
    _trend_count = 0,
    _tick_seq = 0,
    _last_now = 0,
    _hp_samples_scratch = {},
    _acc = {},
    _eff_stats = {
      observed_effective_hp = 0,
      estimated_overheal_hp = 0,
      sample_count = 0,
      capped_events = 0,
    },
    _subgroup_health = {},
    _sg_sum = { 0, 0, 0, 0, 0, 0, 0, 0 },
    _dispel_queue = {},
    _dispel_pool = {},
    _most_injured = {},
    _result = {
      injured_counts = {},
      incoming_damage = {},
      hot_coverage = {},
      healing_efficiency = {},
      tank_survivability = {},
      group_spike = {},
    },
  }

  for g = 1, MAX_SUBGROUPS do
    inst._subgroup_health[g] = init_subgroup_summary(g)
  end

  function inst:reset()
    clear_table(self._hp_trends)
    self._trend_count = 0
    self._tick_seq = 0
    self._last_now = 0
    self._eff_stats.observed_effective_hp = 0
    self._eff_stats.estimated_overheal_hp = 0
    self._eff_stats.sample_count = 0
    self._eff_stats.capped_events = 0
    clear_array(self._dispel_queue)
    clear_array(self._most_injured)
  end

  function inst:on_combat_change(in_combat, _now)
    if in_combat then
      self._eff_stats.observed_effective_hp = 0
      self._eff_stats.estimated_overheal_hp = 0
      self._eff_stats.sample_count = 0
      self._eff_stats.capped_events = 0
    end
  end

  function inst:trend_count()
    return self._trend_count
  end

  function inst:analyze(roster, combat, encounter, cfg)
    local now = 0
    if type(roster) == "table" and is_finite(roster.updated_at) then
      now = roster.updated_at
    elseif type(combat) == "table" and is_finite(combat.now) then
      now = combat.now
    end

    if now < self._last_now then
      clear_table(self._hp_trends)
      self._trend_count = 0
    end
    self._last_now = now
    self._tick_seq = self._tick_seq + 1
    if (self._tick_seq % PRUNE_INTERVAL_TICKS) == 0 then
      prune_trends(self, now)
    end

    local pred_cfg = (type(cfg) == "table" and type(cfg.prediction) == "table") and cfg.prediction or nil
    local trend_window = math.max(0.5, Util.safe_num(pred_cfg and pred_cfg.trendWindowSec, 8.0))
    local profile_name = (type(cfg) == "table" and cfg.activeProfile) or "mythic_plus"
    local prof = (type(cfg) == "table" and type(cfg.profiles) == "table" and cfg.profiles[profile_name]) or nil
    local tank_hp_thresh = Util.safe_num(prof and prof.tankHpPct, 55)
    local emergency_thresh = Util.safe_num(prof and prof.emergencyHpPct, 38)

    local sg_health = self._subgroup_health
    local sg_sum = self._sg_sum
    for g = 1, MAX_SUBGROUPS do
      local s = sg_health[g]
      s.size = 0; s.alive_count = 0; s.min_hp_pct = 100; s.mean_hp_pct = 100
      s.deficit_pct = 0; s.total_missing_hp = 0; s.below_80 = 0; s.below_50 = 0
      s.hot_covered = 0; s.injured_count = 0; sg_sum[g] = 0
    end

    clear_array(self._hp_samples_scratch)
    clear_array(self._dispel_queue)
    clear_array(self._most_injured)
    reset_acc(self._acc)

    local members = (type(roster) == "table" and type(roster.members) == "table") and roster.members or {}
    local member_count = #members

    local last_cast = (type(combat) == "table") and combat.last_cast or nil
    local recent_cast = (type(last_cast) == "table" and is_finite(last_cast.at)
      and now >= last_cast.at and (now - last_cast.at) <= RECENT_CAST_ATTRIBUTION_SEC)
    local last_cast_target = recent_cast and last_cast.target or nil

    ha_pass_hp(self, members, member_count)
    ha_pass_trends(self, members, member_count, now, trend_window, recent_cast, last_cast_target)
    ha_pass_dispels(self, members, member_count)
    return ha_finalize(self, now, encounter, tank_hp_thresh, emergency_thresh)
  end

  return inst
end

return M
