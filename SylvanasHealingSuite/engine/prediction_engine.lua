--[[ SylvanasHealingSuite — engine/prediction_engine.lua
     Layer 7: Multi-horizon healing outcome predictor across {1, 3, 5, 10, 30}s
     (read from cfg.prediction.horizons, finite-guarded).
     Explicitly reports uncertainty, confidence, confidence_band, and
     unknown_factors on EVERY horizon. Never fabricates unavailable incoming
     damage or other healers' incoming heals.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")

local M = {}

local DEFAULT_HORIZONS = { 1, 3, 5, 10, 30 }
local MAX_AT_RISK_KEYS = 8

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function normalize_horizons(cfg)
  local raw = (type(cfg) == "table" and type(cfg.prediction) == "table") and cfg.prediction.horizons or nil
  local out = {}
  local seen = {}
  if type(raw) == "table" then
    for i = 1, #raw do
      local h = raw[i]
      if is_finite(h) and h > 0 and not seen[h] then
        seen[h] = true
        out[#out + 1] = h
      end
    end
  end
  if #out == 0 then
    for i = 1, #DEFAULT_HORIZONS do
      out[i] = DEFAULT_HORIZONS[i]
    end
  else
    table.sort(out)
  end
  return out
end

local function band_for_confidence(conf)
  if conf >= 0.75 then return "high" end
  if conf >= 0.55 then return "medium" end
  if conf >= 0.35 then return "low" end
  return "very_low"
end

local function damping_horizon(h)
  if h <= 5 then
    return h
  end
  return 5 + (h - 5) * 0.35
end

function M.new()
  local inst = {
    _result = nil,
    _alive_keys = {},
    _alive_hp_pct = {},
    _alive_slope = {},
    _alive_inc_pct = {},
    _hot_rems = {},
    _ev_etas = {},
  }

  function inst:reset()
    self._result = nil
    self._alive_keys = {}
    self._alive_hp_pct = {}
    self._alive_slope = {}
    self._alive_inc_pct = {}
    self._hot_rems = {}
    self._ev_etas = {}
  end

  --- Compute horizon projections across configured {1, 3, 5, 10, 30}s windows.
  function inst:predict(roster, health, mana, encounter, cfg)
    local horizons = normalize_horizons(cfg)
    local pred_cfg = (type(cfg) == "table" and type(cfg.prediction) == "table") and cfg.prediction or nil
    local min_conf_warn = Util.clamp(Util.safe_num(pred_cfg and pred_cfg.minConfidenceWarn, 0.55), 0, 1)
    local profile_name = (type(cfg) == "table" and cfg.activeProfile) or "mythic_plus"
    local prof = (type(cfg) == "table" and type(cfg.profiles) == "table" and cfg.profiles[profile_name]) or nil
    local emergency_pct = Util.safe_num(prof and prof.emergencyHpPct, 38)

    local members = (type(roster) == "table" and type(roster.members) == "table") and roster.members or {}
    local alive_count = (type(health) == "table") and Util.safe_num(health.alive_count, 0) or 0
    local mean_hp_pct = (type(health) == "table") and Util.safe_num(health.mean_hp_pct, 0) or 0
    local total_max_hp = (type(health) == "table") and Util.safe_num(health.total_max_hp, 0) or 0
    local group_pct_s = (type(health) == "table") and Util.safe_num(health.group_pct_per_sec, 0) or 0
    local trend_var = (type(health) == "table") and math.max(0, Util.safe_num(health.group_trend_variance, 0)) or 0
    local trend_samples = (type(health) == "table") and Util.safe_num(health.trend_sample_count, 0) or 0
    local trends = (type(health) == "table" and type(health.trends) == "table") and health.trends or {}

    local inc_summary = (type(health) == "table" and type(health.incoming_damage) == "table") and health.incoming_damage or nil
    local inc_source = inc_summary and inc_summary.data_source or "unavailable"
    local total_inc = inc_summary and math.max(0, Util.safe_num(inc_summary.total_incoming, 0)) or 0

    local has_timeline = (type(encounter) == "table" and encounter.has_timeline_data == true)
    local has_heal_absorbs = (type(roster) == "table" and roster.has_heal_absorbs == true)
    local has_incoming_heals = (type(roster) == "table" and roster.has_incoming_heals == true)
    local mana_samples = (type(mana) == "table") and Util.safe_num(mana.sample_count, 0) or 0

    -- Single pass over members to precompute alive projection inputs, lowest survival, and HoT remaining times
    local a_keys = self._alive_keys
    local a_hp = self._alive_hp_pct
    local a_slope = self._alive_slope
    local a_inc = self._alive_inc_pct
    local hot_rems = self._hot_rems
    local a_n = 0
    local hot_n = 0
    local lowest_survival_sec = nil

    for i = 1, #members do
      local m = members[i]
      if m ~= nil and not m.dead and not m.ghost then
        if type(m.hots) == "table" then
          for _, hot in pairs(m.hots) do
            if type(hot) == "table" and is_finite(hot.remaining) and hot.remaining > 0 then
              hot_n = hot_n + 1
              hot_rems[hot_n] = hot.remaining
            end
          end
        end
        if m.connected ~= false then
          local tr = trends[m.key]
          local loss_hp_s = 0
          if tr ~= nil and is_finite(tr.hp_per_sec) and tr.hp_per_sec < -0.5 then
            loss_hp_s = -tr.hp_per_sec
          end
          local m_inc_pct_3s = 0
          if m.incoming_damage_known == true and is_finite(m.incoming_damage) and m.incoming_damage > 0 then
            local inc_rate = m.incoming_damage / 3.0
            if inc_rate > loss_hp_s then
              loss_hp_s = inc_rate
            end
            if (m.max_hp or 0) > 0 then
              m_inc_pct_3s = -(m.incoming_damage / m.max_hp) * 100
            end
          end
          if loss_hp_s > 0.5 then
            local pool = math.max(0, (m.hp or 0) + (m.shield or 0))
            local surv = pool / loss_hp_s
            if lowest_survival_sec == nil or surv < lowest_survival_sec then
              lowest_survival_sec = surv
            end
          end
          a_n = a_n + 1
          a_keys[a_n] = m.key
          a_hp[a_n] = m.hp_pct or 0
          a_slope[a_n] = (tr ~= nil and is_finite(tr.pct_per_sec)) and tr.pct_per_sec or 0
          a_inc[a_n] = m_inc_pct_3s
        end
      end
    end

    -- Precompute valid encounter timeline ETAs once outside the horizon loop
    local ev_etas = self._ev_etas
    local ev_n = 0
    if type(encounter) == "table" and type(encounter.damage_timeline) == "table" then
      local tl = encounter.damage_timeline
      for i = 1, #tl do
        local ev = tl[i]
        if ev ~= nil and is_finite(ev.eta_sec) and ev.eta_sec >= 0 then
          ev_n = ev_n + 1
          ev_etas[ev_n] = ev.eta_sec
        end
      end
    end

    -- Build shared unknown_factors baseline
    local base_unknowns = {}
    if not has_incoming_heals then
      base_unknowns[#base_unknowns + 1] = "missing_other_healer_incoming_heals"
    end
    if not has_heal_absorbs then
      base_unknowns[#base_unknowns + 1] = "heal_absorbs_unavailable"
    end
    if inc_source == "unavailable" then
      base_unknowns[#base_unknowns + 1] = "health_prediction_unavailable"
    elseif inc_source == "partial_health_prediction" then
      base_unknowns[#base_unknowns + 1] = "partial_health_prediction"
    end
    if trend_samples < 3 then
      base_unknowns[#base_unknowns + 1] = "insufficient_trend_samples"
    end
    if not has_timeline then
      base_unknowns[#base_unknowns + 1] = "no_encounter_timers"
    end
    if mana_samples < 3 then
      base_unknowns[#base_unknowns + 1] = "insufficient_mana_samples"
    end

    local by_horizon = {}
    local snapshots = {}
    local union_unknowns = {}
    local union_seen = {}
    for ui = 1, #base_unknowns do
      local f = base_unknowns[ui]
      union_unknowns[#union_unknowns + 1] = f
      union_seen[f] = true
    end

    local min_conf = 1.0
    local max_unc = 0.0
    local primary_h = horizons[1]
    local best_diff = math.huge

    for hi = 1, #horizons do
      local h = horizons[hi]
      local diff_5 = math.abs(h - 5)
      if diff_5 < best_diff then
        best_diff = diff_5
        primary_h = h
      end

      local eff_h = damping_horizon(h)
      local inc_scale = (h <= 3) and (h / 3.0) or 1.0

      -- Project group HP% using damped observed trend & known incoming damage only (never fabricate!)
      local trend_delta_pct = group_pct_s * eff_h
      local inc_delta_pct = 0
      if inc_source ~= "unavailable" and total_inc > 0 and total_max_hp > 0 then
        inc_delta_pct = -((total_inc * inc_scale) / total_max_hp) * 100
      end
      -- Take conservative delta without double-counting steep downward trend + incoming damage
      local delta_pct
      if trend_delta_pct < 0 and inc_delta_pct < 0 then
        delta_pct = math.min(trend_delta_pct, inc_delta_pct)
      else
        delta_pct = trend_delta_pct + inc_delta_pct
      end
      local proj_group_hp_pct = (alive_count > 0) and Util.clamp(mean_hp_pct + delta_pct, 0, 100) or 0
      local proj_deficit = (alive_count > 0) and (100 - proj_group_hp_pct) or 0
      local proj_missing_hp = total_max_hp * (proj_deficit / 100)

      -- Members projected <= emergencyPct at horizon h (using precomputed flat arrays)
      local at_risk = 0
      local at_risk_keys = {}
      for i = 1, a_n do
        local m_trend_pct = a_slope[i] * eff_h
        local m_inc_pct = a_inc[i] * inc_scale
        local m_delta
        if m_trend_pct < 0 and m_inc_pct < 0 then
          m_delta = math.min(m_trend_pct, m_inc_pct)
        else
          m_delta = m_trend_pct + m_inc_pct
        end
        local proj_m = Util.clamp(a_hp[i] + m_delta, 0, 100)
        if proj_m <= emergency_pct then
          at_risk = at_risk + 1
          if #at_risk_keys < MAX_AT_RISK_KEYS then
            at_risk_keys[#at_risk_keys + 1] = a_keys[i]
          end
        end
      end

      -- Projected mana %
      local proj_mana_pct = nil
      if type(mana) == "table" then
        local mp = mana.projections and mana.projections[h] or nil
        if mp ~= nil and is_finite(mp.projected_mana_pct) then
          proj_mana_pct = mp.projected_mana_pct
        elseif is_finite(mana.mana_pct) and is_finite(mana.net_pct_per_sec) then
          proj_mana_pct = Util.clamp(mana.mana_pct - (mana.net_pct_per_sec * h), 0, 100)
        elseif is_finite(mana.mana_pct) then
          proj_mana_pct = mana.mana_pct
        end
      end

      local hots_exp = 0
      for i = 1, hot_n do
        if hot_rems[i] <= h then
          hots_exp = hots_exp + 1
        end
      end

      local tl_events = 0
      for i = 1, ev_n do
        if ev_etas[i] <= h then
          tl_events = tl_events + 1
        end
      end

      -- Per-horizon unknown factors (copy baseline + long horizon flag)
      local unknowns = {}
      for ui = 1, #base_unknowns do
        unknowns[ui] = base_unknowns[ui]
      end
      if h >= 10 then
        unknowns[#unknowns + 1] = "long_horizon_extrapolation"
        if not union_seen["long_horizon_extrapolation"] then
          union_seen["long_horizon_extrapolation"] = true
          union_unknowns[#union_unknowns + 1] = "long_horizon_extrapolation"
        end
      end

      -- Monotonically increasing uncertainty with horizon h + missing data + variance
      local unc = 0.08 + 0.42 * (h / (h + 8.0))
      if not has_incoming_heals then
        unc = unc + 0.05 + 0.05 * math.min(1.0, h / 10.0)
      end
      if not has_heal_absorbs then
        unc = unc + 0.02
      end
      if inc_source == "unavailable" then
        unc = unc + 0.14
      elseif inc_source == "partial_health_prediction" then
        unc = unc + 0.07
      end
      if trend_samples < 3 then
        unc = unc + 0.14
      end
      if not has_timeline then
        unc = unc + 0.08
      end
      unc = unc + math.min(0.18, math.sqrt(trend_var) / 50.0)
      unc = Util.clamp(unc, 0.05, 0.98)
      local conf = Util.round(Util.clamp(1.0 - unc, 0.02, 0.95), 4)
      local band = band_for_confidence(conf)

      if conf < min_conf then min_conf = conf end
      if unc > max_unc then max_unc = unc end

      local snap = {
        horizon_sec = h,
        projected_group_hp_pct = proj_group_hp_pct,
        projected_deficit = proj_deficit,
        projected_missing_hp = proj_missing_hp,
        members_at_risk = at_risk,
        at_risk_keys = at_risk_keys,
        lowest_member_survival_sec = lowest_survival_sec,
        has_survival_estimate = (lowest_survival_sec ~= nil),
        projected_mana_pct = proj_mana_pct,
        hots_expiring_count = hots_exp,
        timeline_events_in_window = tl_events,
        uncertainty = Util.round(unc, 4),
        confidence = conf,
        confidence_band = band,
        low_confidence_warning = (conf < min_conf_warn),
        unknown_factors = unknowns,
      }
      by_horizon[h] = snap
      snapshots[hi] = snap
    end

    local res = {
      horizons = horizons,
      by_horizon = by_horizon,
      snapshots = snapshots,
      primary_horizon = primary_h,
      primary = by_horizon[primary_h],
      min_confidence = min_conf,
      max_uncertainty = max_unc,
      unknown_factors = union_unknowns,
      updated_at = (type(roster) == "table" and roster.updated_at) or 0,
    }
    self._result = res
    return res
  end

  return inst
end

return M
