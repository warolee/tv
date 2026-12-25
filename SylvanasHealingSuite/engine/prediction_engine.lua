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
    _base_unknowns = {},
    _union_unknowns = {},
    _by_horizon = {},
    _snapshots = {},
    _snap_pool = {},
    _at_risk_pool = {},
    _unk_pool = {},
    _cached_horizons = nil,
    _cached_raw_horizons = nil,
  }

  function inst:reset()
    self._result = nil
    self._cached_horizons = nil
    self._cached_raw_horizons = nil
  end

  --- Compute horizon projections across configured {1, 3, 5, 10, 30}s windows.
  function inst:predict(roster, health, mana, encounter, cfg)
    local pred_cfg = (type(cfg) == "table" and type(cfg.prediction) == "table") and cfg.prediction or nil
    local raw_h = pred_cfg and pred_cfg.horizons or nil
    local horizons = self._cached_horizons
    if horizons == nil or self._cached_raw_horizons ~= raw_h then
      horizons = normalize_horizons(cfg)
      self._cached_horizons = horizons
      self._cached_raw_horizons = raw_h
    end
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
        if (m.hot_count or 0) > 0 and type(m.hots) == "table" then
          for _, hot in pairs(m.hots) do
            if type(hot) == "table" and is_finite(hot.remaining) and hot.remaining > 0 then
              hot_n = hot_n + 1
              hot_rems[hot_n] = hot.remaining
            end
          end
        elseif m.hot_count == nil and type(m.hots) == "table" then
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

    local base_unknowns = self._base_unknowns
    local bu_n = 0
    if not has_incoming_heals then bu_n = bu_n + 1; base_unknowns[bu_n] = "missing_other_healer_incoming_heals" end
    if not has_heal_absorbs then bu_n = bu_n + 1; base_unknowns[bu_n] = "heal_absorbs_unavailable" end
    if inc_source == "unavailable" then
      bu_n = bu_n + 1; base_unknowns[bu_n] = "health_prediction_unavailable"
    elseif inc_source == "partial_health_prediction" then
      bu_n = bu_n + 1; base_unknowns[bu_n] = "partial_health_prediction"
    end
    if trend_samples < 3 then bu_n = bu_n + 1; base_unknowns[bu_n] = "insufficient_trend_samples" end
    if not has_timeline then bu_n = bu_n + 1; base_unknowns[bu_n] = "no_encounter_timers" end
    if mana_samples < 3 then bu_n = bu_n + 1; base_unknowns[bu_n] = "insufficient_mana_samples" end
    for i = #base_unknowns, bu_n + 1, -1 do base_unknowns[i] = nil end

    local union_unknowns = self._union_unknowns
    for i = 1, bu_n do union_unknowns[i] = base_unknowns[i] end
    local uu_n = bu_n

    local by_horizon = self._by_horizon
    local snapshots = self._snapshots
    local h_count = #horizons
    for i = #snapshots, h_count + 1, -1 do snapshots[i] = nil end

    local min_conf = 1.0
    local max_unc = 0.0
    local primary_h = horizons[1]
    local best_diff = math.huge
    local added_long = false
    local var_pen = math.min(0.18, math.sqrt(trend_var) / 50.0)
    local base_unc_add = (not has_heal_absorbs and 0.02 or 0)
      + (inc_source == "unavailable" and 0.14 or (inc_source == "partial_health_prediction" and 0.07 or 0))
      + (trend_samples < 3 and 0.14 or 0)
      + (not has_timeline and 0.08 or 0)
      + var_pen

    for hi = 1, h_count do
      local h = horizons[hi]
      local diff_5 = math.abs(h - 5)
      if diff_5 < best_diff then
        best_diff = diff_5
        primary_h = h
      end

      local eff_h = damping_horizon(h)
      local inc_scale = (h <= 3) and (h / 3.0) or 1.0

      local trend_delta_pct = group_pct_s * eff_h
      local inc_delta_pct = 0
      if inc_source ~= "unavailable" and total_inc > 0 and total_max_hp > 0 then
        inc_delta_pct = -((total_inc * inc_scale) / total_max_hp) * 100
      end
      local delta_pct
      if trend_delta_pct < 0 and inc_delta_pct < 0 then
        delta_pct = math.min(trend_delta_pct, inc_delta_pct)
      else
        delta_pct = trend_delta_pct + inc_delta_pct
      end
      local proj_group_hp_pct = (alive_count > 0) and Util.clamp(mean_hp_pct + delta_pct, 0, 100) or 0
      local proj_deficit = (alive_count > 0) and (100 - proj_group_hp_pct) or 0
      local proj_missing_hp = total_max_hp * (proj_deficit / 100)

      local at_risk_keys = self._at_risk_pool[h]
      if at_risk_keys == nil then
        at_risk_keys = {}
        self._at_risk_pool[h] = at_risk_keys
      end
      local prev_ar = #at_risk_keys
      local at_risk = 0
      local ar_n = 0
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
          if ar_n < MAX_AT_RISK_KEYS then
            ar_n = ar_n + 1
            at_risk_keys[ar_n] = a_keys[i]
          end
        end
      end
      for i = prev_ar, ar_n + 1, -1 do at_risk_keys[i] = nil end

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
        if hot_rems[i] <= h then hots_exp = hots_exp + 1 end
      end

      local tl_events = 0
      for i = 1, ev_n do
        if ev_etas[i] <= h then tl_events = tl_events + 1 end
      end

      local unknowns = self._unk_pool[h]
      if unknowns == nil then
        unknowns = {}
        self._unk_pool[h] = unknowns
      end
      local prev_u = #unknowns
      for ui = 1, bu_n do unknowns[ui] = base_unknowns[ui] end
      local u_n = bu_n
      if h >= 10 then
        u_n = u_n + 1
        unknowns[u_n] = "long_horizon_extrapolation"
        if not added_long then
          added_long = true
          uu_n = uu_n + 1
          union_unknowns[uu_n] = "long_horizon_extrapolation"
        end
      end
      for i = prev_u, u_n + 1, -1 do unknowns[i] = nil end

      local unc = 0.08 + 0.42 * (h / (h + 8.0)) + base_unc_add
      if not has_incoming_heals then
        unc = unc + 0.05 + 0.05 * math.min(1.0, h / 10.0)
      end
      unc = Util.clamp(unc, 0.05, 0.98)
      local conf = Util.round(Util.clamp(1.0 - unc, 0.02, 0.95), 4)
      local band = band_for_confidence(conf)

      if conf < min_conf then min_conf = conf end
      if unc > max_unc then max_unc = unc end

      local snap = self._snap_pool[h]
      if snap == nil then
        snap = {}
        self._snap_pool[h] = snap
      end
      snap.horizon_sec = h
      snap.projected_group_hp_pct = proj_group_hp_pct
      snap.projected_deficit = proj_deficit
      snap.projected_missing_hp = proj_missing_hp
      snap.members_at_risk = at_risk
      snap.at_risk_keys = at_risk_keys
      snap.lowest_member_survival_sec = lowest_survival_sec
      snap.has_survival_estimate = (lowest_survival_sec ~= nil)
      snap.projected_mana_pct = proj_mana_pct
      snap.hots_expiring_count = hots_exp
      snap.timeline_events_in_window = tl_events
      snap.uncertainty = Util.round(unc, 4)
      snap.confidence = conf
      snap.confidence_band = band
      snap.low_confidence_warning = (conf < min_conf_warn)
      snap.unknown_factors = unknowns
      by_horizon[h] = snap
      snapshots[hi] = snap
    end
    for i = #union_unknowns, uu_n + 1, -1 do union_unknowns[i] = nil end

    local res = self._result
    if res == nil then
      res = {}
      self._result = res
    end
    res.horizons = horizons
    res.by_horizon = by_horizon
    res.snapshots = snapshots
    res.primary_horizon = primary_h
    res.primary = by_horizon[primary_h]
    res.min_confidence = min_conf
    res.max_uncertainty = max_unc
    res.unknown_factors = union_unknowns
    res.updated_at = (type(roster) == "table" and roster.updated_at) or 0
    return res
  end

  return inst
end

return M
