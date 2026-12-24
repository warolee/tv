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

function M.new()
  local inst = {
    _hp_trends = {},
    _trend_count = 0,
    _last_now = 0,
    _hp_samples_scratch = {},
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
    _result = nil,
  }

  for g = 1, MAX_SUBGROUPS do
    inst._subgroup_health[g] = init_subgroup_summary(g)
  end

  local function prune_trends(now)
    for k, tr in pairs(inst._hp_trends) do
      if now < tr.last_at or (now - tr.last_at) > TREND_TTL_SEC then
        inst._hp_trends[k] = nil
        inst._trend_count = math.max(0, inst._trend_count - 1)
      end
    end
  end

  local function evict_oldest_trend()
    local drop_k = nil
    local oldest = math.huge
    for k, tr in pairs(inst._hp_trends) do
      if tr.last_at < oldest or (tr.last_at == oldest and k < tostring(drop_k)) then
        drop_k = k
        oldest = tr.last_at
      end
    end
    if drop_k ~= nil then
      inst._hp_trends[drop_k] = nil
      inst._trend_count = math.max(0, inst._trend_count - 1)
    end
  end

  function inst:reset()
    clear_table(self._hp_trends)
    self._trend_count = 0
    self._last_now = 0
    self._eff_stats.observed_effective_hp = 0
    self._eff_stats.estimated_overheal_hp = 0
    self._eff_stats.sample_count = 0
    self._eff_stats.capped_events = 0
    clear_array(self._dispel_queue)
    clear_array(self._most_injured)
    self._result = nil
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
      -- Backward clock jump: reset trend timestamps safely to prevent bogus slopes
      clear_table(self._hp_trends)
      self._trend_count = 0
    end
    self._last_now = now
    prune_trends(now)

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
      s.size = 0
      s.alive_count = 0
      s.min_hp_pct = 100
      s.mean_hp_pct = 100
      s.deficit_pct = 0
      s.total_missing_hp = 0
      s.below_80 = 0
      s.below_50 = 0
      s.hot_covered = 0
      s.injured_count = 0
      sg_sum[g] = 0
    end

    clear_array(self._hp_samples_scratch)
    clear_array(self._dispel_queue)
    clear_array(self._most_injured)

    local members = (type(roster) == "table" and type(roster.members) == "table") and roster.members or {}
    local member_count = #members

    local alive_count = 0
    local min_hp_pct = 100
    local sum_hp_pct = 0
    local min_ehp_pct = 100
    local sum_ehp_pct = 0
    local sum_weight = 0
    local sum_weighted_deficit = 0
    local total_hp = 0
    local total_max_hp = 0
    local total_missing_hp = 0
    local total_shield = 0
    local c90, c80, c65, c50, c35 = 0, 0, 0, 0, 0

    local inc_total, inc_phys, inc_mag = 0, 0, 0
    local inc_known_count, inc_unknown_count = 0, 0

    local hot_covered_count = 0
    local expiring_soon_count = 0
    local shield_covered_count = 0

    local losing_count = 0
    local sum_pct_per_sec = 0
    local sum_hp_per_sec = 0
    local sum_variance = 0
    local trend_sample_units = 0

    local lowest_member = nil
    local lowest_tank = nil
    local lowest_tank_ehp_pct = math.huge

    local last_cast = (type(combat) == "table") and combat.last_cast or nil
    local recent_player_cast = (type(last_cast) == "table" and is_finite(last_cast.at)
      and now >= last_cast.at and (now - last_cast.at) <= RECENT_CAST_ATTRIBUTION_SEC)
    local eff = self._eff_stats

    local dispel_n = 0
    local injured_n = 0

    for i = 1, member_count do
      local m = members[i]
      if m ~= nil then
        local g = m.subgroup or 1
        if g < 1 then g = 1 elseif g > MAX_SUBGROUPS then g = MAX_SUBGROUPS end
        local sg = sg_health[g]
        sg.size = sg.size + 1

        if not m.dead and not m.ghost then
          alive_count = alive_count + 1
          local hp = m.hp or 0
          local max_hp = m.max_hp or 0
          local hp_pct = m.hp_pct or 0
          local shield = m.shield or 0
          local ehp = m.effective_hp or (hp + shield)
          local ehp_pct = m.effective_hp_pct or hp_pct
          local missing = math.max(0, max_hp - hp)

          total_hp = total_hp + hp
          total_max_hp = total_max_hp + max_hp
          total_missing_hp = total_missing_hp + missing
          total_shield = total_shield + shield
          sum_hp_pct = sum_hp_pct + hp_pct
          sum_ehp_pct = sum_ehp_pct + ehp_pct
          self._hp_samples_scratch[alive_count] = hp_pct

          if hp_pct < min_hp_pct then
            min_hp_pct = hp_pct
            lowest_member = m
          elseif lowest_member == nil then
            min_hp_pct = hp_pct
            lowest_member = m
          end
          if ehp_pct < min_ehp_pct then
            min_ehp_pct = ehp_pct
          end

          local w = ROLE_WEIGHTS[m.role] or 1.0
          sum_weight = sum_weight + w
          sum_weighted_deficit = sum_weighted_deficit + w * (100 - hp_pct)

          if hp_pct <= 90 then c90 = c90 + 1 end
          if hp_pct <= 80 then c80 = c80 + 1 end
          if hp_pct <= 65 then c65 = c65 + 1 end
          if hp_pct <= 50 then c50 = c50 + 1 end
          if hp_pct <= 35 then c35 = c35 + 1 end

          if hp_pct < 99.5 then
            injured_n = injured_n + 1
            self._most_injured[injured_n] = m
          end

          -- Subgroup stats
          sg.alive_count = sg.alive_count + 1
          sg_sum[g] = sg_sum[g] + hp_pct
          sg.total_missing_hp = sg.total_missing_hp + missing
          if hp_pct < sg.min_hp_pct then sg.min_hp_pct = hp_pct end
          if hp_pct <= 80 then sg.below_80 = sg.below_80 + 1 end
          if hp_pct <= 50 then sg.below_50 = sg.below_50 + 1 end
          if hp_pct < 99.5 then sg.injured_count = sg.injured_count + 1 end

          -- Incoming damage
          if m.incoming_damage_known == true then
            inc_known_count = inc_known_count + 1
            inc_total = inc_total + (m.incoming_damage or 0)
            inc_phys = inc_phys + (m.incoming_damage_physical or 0)
            inc_mag = inc_mag + (m.incoming_damage_magical or 0)
          else
            inc_unknown_count = inc_unknown_count + 1
          end

          -- HoT & absorb coverage
          local has_hot = ((m.hot_count or 0) > 0)
          if has_hot then
            hot_covered_count = hot_covered_count + 1
            sg.hot_covered = sg.hot_covered + 1
            if m.hot_min_remaining and m.hot_min_remaining > 0 and m.hot_min_remaining <= EXPIRING_SOON_SEC then
              expiring_soon_count = expiring_soon_count + 1
            end
          end
          if shield > 0 or (m.absorb_buff_count or 0) > 0 then
            shield_covered_count = shield_covered_count + 1
          end

          -- Bounded per-unit EWMA HP trend (hard cap <= 64)
          local key = m.key
          local tr = self._hp_trends[key]
          if tr == nil then
            if self._trend_count >= MAX_HP_TRENDS then
              evict_oldest_trend()
            end
            tr = {
              last_hp = hp,
              last_hp_pct = hp_pct,
              last_at = now,
              hp_per_sec = 0,
              pct_per_sec = 0,
              variance = 0,
              samples = 1,
            }
            self._hp_trends[key] = tr
            self._trend_count = self._trend_count + 1
          else
            local dt = now - tr.last_at
            if dt > 0.001 then
              local dhp = hp - tr.last_hp
              local dpct = hp_pct - tr.last_hp_pct
              local inst_pct_s = dpct / dt
              local inst_hp_s = dhp / dt
              if math.abs(inst_pct_s) <= 200 then
                local alpha = Util.clamp(dt / trend_window, 0.05, 0.85)
                local diff_pct = inst_pct_s - tr.pct_per_sec
                tr.hp_per_sec = tr.hp_per_sec * (1 - alpha) + inst_hp_s * alpha
                tr.pct_per_sec = tr.pct_per_sec * (1 - alpha) + inst_pct_s * alpha
                tr.variance = tr.variance * (1 - alpha) + (diff_pct * diff_pct) * alpha
                tr.samples = tr.samples + 1
              end

              -- Honest observed-delta healing & overhealing estimate
              if dhp > 0 and (recent_player_cast or has_hot) then
                eff.observed_effective_hp = eff.observed_effective_hp + dhp
                eff.sample_count = eff.sample_count + 1
              elseif dhp == 0 and hp >= max_hp and max_hp > 0 and (has_hot or (recent_player_cast and last_cast.target == m.unit)) then
                -- Conservative estimate: cap-tick when still receiving active HoT/cast
                eff.capped_events = eff.capped_events + 1
                eff.estimated_overheal_hp = eff.estimated_overheal_hp + (max_hp * 0.015)
                eff.sample_count = eff.sample_count + 1
              end

              tr.last_hp = hp
              tr.last_hp_pct = hp_pct
              tr.last_at = now
            end
          end

          sum_pct_per_sec = sum_pct_per_sec + tr.pct_per_sec
          sum_hp_per_sec = sum_hp_per_sec + tr.hp_per_sec
          sum_variance = sum_variance + tr.variance
          if tr.samples >= 2 then
            trend_sample_units = trend_sample_units + 1
          end
          if tr.pct_per_sec < -SPIKE_PCT_PER_SEC then
            losing_count = losing_count + 1
          end

          -- Tank survivability tracking
          if m.role == "tank" and m.connected ~= false then
            if ehp_pct < lowest_tank_ehp_pct then
              lowest_tank_ehp_pct = ehp_pct
              lowest_tank = m
            end
          end

          -- Dispel queue entries
          local dlist = m.dispellable_debuffs
          if type(dlist) == "table" and #dlist > 0 then
            local role_bonus = 10
            if m.role == "tank" then role_bonus = 30
            elseif m.role == "healer" then role_bonus = 25 end
            local hp_bonus = (100 - hp_pct) * 0.4
            local range_bonus = (m.in_range and 15 or 0) + (m.in_los and 5 or 0)
            for di = 1, #dlist do
              local d = dlist[di]
              local dt_bonus = DISPEL_TYPE_BONUS[d.dispel_type] or 5
              local exp_bonus = (d.remaining > 0 and d.remaining < 4.0) and 5 or 0
              dispel_n = dispel_n + 1
              local de = self._dispel_pool[dispel_n]
              if de == nil then
                de = {}
                self._dispel_pool[dispel_n] = de
              end
              de.member = m
              de.key = m.key
              de.name = m.name
              de.role = m.role
              de.hp_pct = hp_pct
              de.in_range = m.in_range
              de.in_los = m.in_los
              de.spell_id = d.spell_id
              de.debuff_name = d.name
              de.dispel_type = d.dispel_type
              de.remaining = d.remaining
              de.stacks = d.stacks
              de.priority = role_bonus + hp_bonus + range_bonus + dt_bonus + exp_bonus
              self._dispel_queue[dispel_n] = de
            end
          end
        end
      end
    end

    -- Finalize subgroup summaries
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
        sg.min_hp_pct = 0
        sg.mean_hp_pct = 0
        sg.deficit_pct = 0
      end
    end

    -- Median HP%
    local median_hp_pct = 0
    if alive_count > 0 then
      table.sort(self._hp_samples_scratch)
      local mid = math.floor((alive_count + 1) / 2)
      if (alive_count % 2) == 1 then
        median_hp_pct = self._hp_samples_scratch[mid]
      else
        median_hp_pct = (self._hp_samples_scratch[mid] + self._hp_samples_scratch[mid + 1]) * 0.5
      end
    end

    if dispel_n > 1 then
      table.sort(self._dispel_queue, compare_dispel)
    end
    if injured_n > 1 then
      table.sort(self._most_injured, compare_injured)
    end
    -- Trim most_injured to top 5 to keep output concise
    for k = injured_n, 6, -1 do
      self._most_injured[k] = nil
    end

    local mean_hp_pct = (alive_count > 0) and (sum_hp_pct / alive_count) or 0
    local mean_ehp_pct = (alive_count > 0) and (sum_ehp_pct / alive_count) or 0
    local weighted_deficit = (sum_weight > 0) and (sum_weighted_deficit / sum_weight) or 0
    local group_pct_s = (alive_count > 0) and (sum_pct_per_sec / alive_count) or 0
    local group_var = (alive_count > 0) and (sum_variance / alive_count) or 0

    -- Incoming damage data source
    local inc_source = "unavailable"
    if inc_known_count > 0 and inc_unknown_count == 0 then
      inc_source = "health_prediction"
    elseif inc_known_count > 0 then
      inc_source = "partial_health_prediction"
    end

    -- Tank survivability summary
    local tank_surv
    if lowest_tank ~= nil then
      local t_tr = self._hp_trends[lowest_tank.key]
      local t_slope = t_tr and t_tr.pct_per_sec or 0
      local t_hp_s = t_tr and t_tr.hp_per_sec or 0
      local t_surv_sec = nil
      if t_hp_s < -1 then
        t_surv_sec = math.max(0, (lowest_tank.effective_hp or lowest_tank.hp) / (-t_hp_s))
      end
      local risk = "low"
      if lowest_tank.hp_pct <= emergency_thresh or (t_surv_sec ~= nil and t_surv_sec <= 3.0) then
        risk = "critical"
      elseif lowest_tank.hp_pct <= tank_hp_thresh or (t_surv_sec ~= nil and t_surv_sec <= 6.0) then
        risk = "high"
      elseif lowest_tank.hp_pct <= 75 or (lowest_tank.incoming_damage_known and lowest_tank.max_hp > 0 and (lowest_tank.incoming_damage / lowest_tank.max_hp) >= 0.25) then
        risk = "medium"
      end
      tank_surv = {
        has_tank = true,
        lowest_tank = lowest_tank,
        key = lowest_tank.key,
        name = lowest_tank.name,
        hp_pct = lowest_tank.hp_pct,
        effective_hp = lowest_tank.effective_hp,
        effective_hp_pct = lowest_tank.effective_hp_pct,
        trend_pct_per_sec = t_slope,
        incoming_damage = lowest_tank.incoming_damage,
        incoming_damage_known = lowest_tank.incoming_damage_known,
        has_mitigation_or_absorb = (lowest_tank.has_absorb == true),
        survival_sec = t_surv_sec,
        risk_level = risk,
      }
    else
      tank_surv = {
        has_tank = false,
        lowest_tank = nil,
        key = "",
        name = "",
        hp_pct = 0,
        effective_hp = 0,
        effective_hp_pct = 0,
        trend_pct_per_sec = 0,
        incoming_damage = 0,
        incoming_damage_known = false,
        has_mitigation_or_absorb = false,
        survival_sec = nil,
        risk_level = "none",
      }
    end

    -- Group-wide damage spike detection
    local losing_frac = (alive_count > 0) and (losing_count / alive_count) or 0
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

    -- Overhealing / efficiency summary
    local total_est = eff.observed_effective_hp + eff.estimated_overheal_hp
    local eff_pct = (total_est > 0) and Util.clamp((eff.observed_effective_hp / total_est) * 100, 0, 100) or 100
    local ovh_pct = (total_est > 0) and Util.clamp((eff.estimated_overheal_hp / total_est) * 100, 0, 100) or 0

    local hot_cov_pct = (alive_count > 0) and ((hot_covered_count / alive_count) * 100) or 0

    local res = {
      alive_count = alive_count,
      min_hp_pct = (alive_count > 0) and min_hp_pct or 0,
      mean_hp_pct = mean_hp_pct,
      median_hp_pct = median_hp_pct,
      min_effective_hp_pct = (alive_count > 0) and min_ehp_pct or 0,
      mean_effective_hp_pct = mean_ehp_pct,
      weighted_deficit = weighted_deficit,
      total_hp = total_hp,
      total_max_hp = total_max_hp,
      total_missing_hp = total_missing_hp,
      total_shield = total_shield,
      lowest_member = lowest_member,
      most_injured = self._most_injured,
      injured_counts = {
        [90] = c90,
        [80] = c80,
        [65] = c65,
        [50] = c50,
        [35] = c35,
      },
      subgroup_health = sg_health,
      worst_subgroup = worst_sg,
      worst_subgroup_deficit_pct = (worst_sg ~= nil) and worst_sg_def or 0,
      incoming_damage = {
        total_incoming = inc_total,
        physical = inc_phys,
        magical = inc_mag,
        known_count = inc_known_count,
        unknown_count = inc_unknown_count,
        data_source = inc_source,
      },
      incoming_damage_known = (inc_known_count > 0),
      hot_covered_count = hot_covered_count,
      hot_coverage_pct = hot_cov_pct,
      expiring_soon_count = expiring_soon_count,
      shield_covered_count = shield_covered_count,
      hot_coverage = {
        hot_covered_count = hot_covered_count,
        alive_count = alive_count,
        hot_coverage_pct = hot_cov_pct,
        expiring_soon_count = expiring_soon_count,
        shield_covered_count = shield_covered_count,
        total_shield = total_shield,
      },
      healing_efficiency = {
        measurement_mode = "observed_delta_estimated",
        exact_combat_log = false,
        observed_effective_hp = eff.observed_effective_hp,
        estimated_overheal_hp = eff.estimated_overheal_hp,
        estimated_overheal_pct = ovh_pct,
        efficiency_pct = eff_pct,
        capped_events = eff.capped_events,
        sample_count = eff.sample_count,
      },
      trends = self._hp_trends,
      trend_count = self._trend_count,
      trend_sample_count = trend_sample_units,
      group_pct_per_sec = group_pct_s,
      group_hp_per_sec = sum_hp_per_sec,
      group_trend_variance = group_var,
      members_losing_hp = losing_count,
      tank_survivability = tank_surv,
      group_spike = {
        active = spike_active,
        fraction_losing = losing_frac,
        losing_count = losing_count,
        threshold_pct_per_sec = SPIKE_PCT_PER_SEC,
        imminent_raid_damage = imminent_raid,
        imminent_eta_sec = imminent_raid and next_raid.eta_sec or nil,
        severity = spike_sev,
      },
      dispel_queue = self._dispel_queue,
      updated_at = now,
    }
    self._result = res
    return res
  end

  return inst
end

return M
