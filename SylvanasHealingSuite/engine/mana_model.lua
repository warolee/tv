--[[ SylvanasHealingSuite — engine/mana_model.lua
     Layer 5b: Specialization-independent rolling mana burn & sustainability
     model over configurable manaWindowSec (default 20s). Supports pull-by-pull
     reset, backward clock guards, optional spec mana_model_hooks (zero spec
     hardcoding), time_to_oom_sec across {1,3,5,10,30}s + encounter duration,
     and explicit uncertainty bands ("unknown" when samples are insufficient).
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")

local M = {}

local MAX_SAMPLES = 120
local DEFAULT_MANA_WINDOW_SEC = 20.0
local DEFAULT_HORIZONS = { 1, 3, 5, 10, 30 }
local MIN_SAMPLES_FOR_RATE = 2
local MIN_SAMPLES_FOR_SUSTAIN = 3
local MIN_SPAN_FOR_SUSTAIN = 1.5

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function normalize_horizons(cfg)
  local raw = (type(cfg) == "table" and type(cfg.prediction) == "table") and cfg.prediction.horizons or nil
  local out = {}
  if type(raw) == "table" then
    for i = 1, #raw do
      local h = raw[i]
      if is_finite(h) and h > 0 then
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

local function invoke_warn(adapter, msg)
  adapter:log_warning(msg)
end

local function invoke_hook(fn, combat, st, cfg)
  return fn(combat, st, cfg)
end

local function make_err_ctx(adapter, now)
  return {
    now = function() return now end,
    warn = function(msg)
      if adapter and type(adapter.log_warning) == "function" then
        pcall(invoke_warn, adapter, msg)
      end
    end,
  }
end

function M.new()
  local inst = {
    _samples = Util.new_ring_buffer(MAX_SAMPLES),
    _last_now = 0,
    _last_in_combat = false,
    _pull_start_mana = nil,
    _pull_start_at = nil,
    _result = nil,
  }

  function inst:reset()
    self._samples:clear()
    self._last_now = 0
    self._last_in_combat = false
    self._pull_start_mana = nil
    self._pull_start_at = nil
    self._result = nil
  end

  function inst:on_combat_change(in_combat, now_override)
    local now = (now_override ~= nil) and Util.safe_num(now_override, self._last_now) or self._last_now
    if in_combat then
      self._samples:clear()
      self._pull_start_mana = nil
      self._pull_start_at = now
    end
    self._last_in_combat = (in_combat == true)
  end

  function inst:sample_count()
    return self._samples:count()
  end

  --- Update rolling mana model and compute sustainability projections.
  function inst:update(combat, cfg, active_spec, adapter, expected_remaining_sec)
    local now = (type(combat) == "table" and is_finite(combat.now)) and combat.now or self._last_now
    local mana = (type(combat) == "table") and math.max(0, Util.safe_num(combat.mana, 0)) or 0
    local max_mana = (type(combat) == "table") and math.max(0, Util.safe_num(combat.max_mana, 0)) or 0
    local mana_pct = (max_mana > 0) and Util.clamp((mana / max_mana) * 100, 0, 100) or 0
    local in_combat = (type(combat) == "table" and combat.in_combat == true)

    -- Pull-by-pull reset on combat entry
    if in_combat and not self._last_in_combat then
      self._samples:clear()
      self._pull_start_mana = mana
      self._pull_start_at = now
    end
    self._last_in_combat = in_combat

    -- Backward clock guard
    if now < self._last_now then
      self._samples:clear()
      self._pull_start_mana = mana
      self._pull_start_at = now
    end
    self._last_now = now

    if self._pull_start_mana == nil then
      self._pull_start_mana = mana
      self._pull_start_at = now
    end

    local pred_cfg = (type(cfg) == "table" and type(cfg.prediction) == "table") and cfg.prediction or nil
    local mana_window = math.max(2.0, Util.safe_num(pred_cfg and pred_cfg.manaWindowSec, DEFAULT_MANA_WINDOW_SEC))
    local profile_name = (type(cfg) == "table" and cfg.activeProfile) or "mythic_plus"
    local prof = (type(cfg) == "table" and type(cfg.profiles) == "table" and cfg.profiles[profile_name]) or nil
    local reserve_pct = Util.clamp(Util.safe_num(prof and prof.manaReservePct, 20), 0, 100)

    -- Record sample (skip duplicate exact timestamp unless first)
    local latest = self._samples:latest()
    if latest == nil or now > latest.t then
      self._samples:push({ t = now, mana = mana, max_mana = max_mana, pct = mana_pct })
    elseif now == latest.t then
      latest.mana = mana
      latest.max_mana = max_mana
      latest.pct = mana_pct
    end

    -- Collect in-window samples
    local all = self._samples:to_array()
    local cutoff = now - mana_window
    local win = {}
    for i = 1, #all do
      local s = all[i]
      if s.t >= cutoff then
        win[#win + 1] = s
      end
    end

    local n = #win
    local raw_mana_per_sec = 0
    local raw_pct_per_sec = 0
    local span_sec = 0
    local rate_variance = 0

    if n >= MIN_SAMPLES_FOR_RATE then
      local first = win[1]
      local last = win[n]
      span_sec = last.t - first.t
      if span_sec > 0.001 then
        raw_mana_per_sec = (first.mana - last.mana) / span_sec
        raw_pct_per_sec = (first.pct - last.pct) / span_sec
        -- Estimate variance between first-half and second-half burn rates
        if n >= 4 then
          local mid = math.floor(n / 2)
          local m_pt = win[mid]
          local dt1 = m_pt.t - first.t
          local dt2 = last.t - m_pt.t
          if dt1 > 0.05 and dt2 > 0.05 then
            local r1 = (first.pct - m_pt.pct) / dt1
            local r2 = (m_pt.pct - last.pct) / dt2
            rate_variance = math.abs(r2 - r1)
          end
        end
      end
    end

    -- Optional spec mana_model_hooks (zero spec hardcoding)
    local regen_mana = 0
    local regen_pct = 0
    local regen_label = ""
    local cost_discount = 0
    local burn_mult = 1.0
    local hooks = nil
    if type(active_spec) == "table" and active_spec.mana_model_hooks ~= nil then
      local raw_h = active_spec.mana_model_hooks
      if type(raw_h) == "function" then
        local ok_h, res_h = pcall(invoke_hook, raw_h, combat, self._result, cfg)
        if ok_h and type(res_h) == "table" then
          hooks = res_h
        elseif not ok_h then
          Util.throttle_error("mana_model.hooks", res_h, make_err_ctx(adapter, now))
        end
      elseif type(raw_h) == "table" then
        hooks = raw_h
      end
    end

    if hooks ~= nil then
      if type(hooks.regen_potential) == "function" then
        local ok_r, rv = pcall(invoke_hook, hooks.regen_potential, combat, self._result, cfg)
        if ok_r then
          if type(rv) == "number" then
            regen_mana = math.max(0, Util.safe_num(rv, 0))
            if max_mana > 0 then regen_pct = (regen_mana / max_mana) * 100 end
          elseif type(rv) == "table" then
            regen_mana = math.max(0, Util.safe_num(rv.mana, 0))
            regen_pct = math.max(0, Util.safe_num(rv.pct, (max_mana > 0) and ((regen_mana / max_mana) * 100) or 0))
            if regen_mana <= 0 and regen_pct > 0 and max_mana > 0 then
              regen_mana = max_mana * (regen_pct / 100)
            end
            if type(rv.label) == "string" then regen_label = rv.label end
          end
        else
          Util.throttle_error("mana_model.regen_potential", rv, make_err_ctx(adapter, now))
        end
      end
      if type(hooks.cost_discount_pct) == "function" then
        local ok_d, dv = pcall(invoke_hook, hooks.cost_discount_pct, combat, self._result, cfg)
        if ok_d then
          local dnum = math.max(0, Util.safe_num(dv, 0))
          if dnum > 1 then dnum = dnum * 0.01 end
          cost_discount = Util.clamp(dnum, 0, 0.95)
        else
          Util.throttle_error("mana_model.cost_discount_pct", dv, make_err_ctx(adapter, now))
        end
      end
      if type(hooks.effective_burn_multiplier) == "function" then
        local ok_m, mv = pcall(invoke_hook, hooks.effective_burn_multiplier, combat, self._result, cfg)
        if ok_m then
          burn_mult = math.max(0, Util.safe_num(mv, 1.0))
        else
          Util.throttle_error("mana_model.effective_burn_multiplier", mv, make_err_ctx(adapter, now))
        end
      end
    end

    -- Apply cost discount & multiplier ONLY to positive burn (spending)
    local net_mana_per_sec = raw_mana_per_sec
    local net_pct_per_sec = raw_pct_per_sec
    if raw_mana_per_sec > 0 then
      net_mana_per_sec = raw_mana_per_sec * (1 - cost_discount) * burn_mult
      net_pct_per_sec = raw_pct_per_sec * (1 - cost_discount) * burn_mult
    end

    -- Expected remaining encounter duration
    local enc_rem = Util.safe_num(expected_remaining_sec, nil)
    local has_enc_rem = (enc_rem ~= nil and enc_rem > 0)
    if not has_enc_rem then
      if profile_name == "raid" then
        enc_rem = 300.0
      else
        enc_rem = 90.0
      end
    end

    -- Time to OOM (available pool includes verified spec regen potential)
    local available_mana = mana + regen_mana
    local sufficient_samples = (n >= MIN_SAMPLES_FOR_SUSTAIN and span_sec >= MIN_SPAN_FOR_SUSTAIN)
    local time_to_oom_sec = nil
    local is_regenerating = false
    if n >= MIN_SAMPLES_FOR_RATE and span_sec > 0.001 then
      if net_mana_per_sec > 0.001 then
        time_to_oom_sec = math.max(0, available_mana / net_mana_per_sec)
      else
        is_regenerating = true
        time_to_oom_sec = nil
      end
    end

    -- Uncertainty calculation
    local unknown_factors = {}
    local window_cov = Util.clamp(span_sec / mana_window, 0, 1)
    local uncertainty
    if n < MIN_SAMPLES_FOR_RATE or span_sec <= 0.001 then
      uncertainty = 0.95
      unknown_factors[#unknown_factors + 1] = "insufficient_mana_samples"
    else
      uncertainty = 0.15 + 0.45 * (1 - window_cov) + math.min(0.25, rate_variance * 0.08)
      if not sufficient_samples then
        uncertainty = math.max(uncertainty, 0.70)
        unknown_factors[#unknown_factors + 1] = "short_mana_window"
      end
    end
    if not has_enc_rem then
      uncertainty = uncertainty + 0.10
      unknown_factors[#unknown_factors + 1] = "estimated_encounter_duration"
    end
    uncertainty = Util.clamp(uncertainty, 0.05, 0.98)

    -- Projections across configured horizons {1, 3, 5, 10, 30}s
    local horizons = normalize_horizons(cfg)
    local projections = {}
    local oom_within = {}
    for i = 1, #horizons do
      local h = horizons[i]
      local proj_mana = available_mana - (net_mana_per_sec * h)
      local max_ref = (max_mana > 0) and max_mana or 1
      local proj_pct
      if max_mana > 0 then
        proj_pct = Util.clamp((proj_mana / max_ref) * 100, 0, 100)
      else
        proj_pct = 0
      end
      local raw_proj_mana = Util.clamp(mana - (net_mana_per_sec * h), 0, (max_mana > 0) and max_mana or mana)
      local raw_proj_pct = (max_mana > 0) and Util.clamp((raw_proj_mana / max_ref) * 100, 0, 100) or 0
      local will_oom = (time_to_oom_sec ~= nil and time_to_oom_sec <= h)
      oom_within[h] = will_oom
      projections[h] = {
        horizon_sec = h,
        projected_mana = raw_proj_mana,
        projected_mana_pct = raw_proj_pct,
        projected_with_regen_pct = proj_pct,
        will_oom = will_oom,
        time_to_oom_sec = time_to_oom_sec,
      }
    end

    local end_mana = available_mana - (net_mana_per_sec * enc_rem)
    local projected_end_pct = (max_mana > 0) and Util.clamp((end_mana / max_mana) * 100, 0, 100) or 0

    local sustainable
    if not sufficient_samples then
      sustainable = "unknown"
    elseif max_mana <= 0 then
      sustainable = "unknown"
    elseif is_regenerating or projected_end_pct >= reserve_pct then
      sustainable = true
    else
      sustainable = false
    end

    local res = {
      mana = mana,
      max_mana = max_mana,
      mana_pct = mana_pct,
      raw_mana_per_sec = raw_mana_per_sec,
      raw_pct_per_sec = raw_pct_per_sec,
      mana_per_sec = net_mana_per_sec,
      net_mana_per_sec = net_mana_per_sec,
      pct_per_sec = net_pct_per_sec,
      net_pct_per_sec = net_pct_per_sec,
      regen_potential_mana = regen_mana,
      regen_potential_pct = regen_pct,
      regen_potential_label = regen_label,
      cost_discount = cost_discount,
      burn_multiplier = burn_mult,
      reserve_pct = reserve_pct,
      below_reserve = (mana_pct <= reserve_pct),
      is_regenerating = is_regenerating,
      time_to_oom_sec = time_to_oom_sec,
      encounter_remaining_sec = enc_rem,
      encounter_duration_estimated = (not has_enc_rem),
      projected_end_mana_pct = projected_end_pct,
      sustainable = sustainable,
      sample_count = n,
      window_sec = mana_window,
      window_span_sec = span_sec,
      window_coverage = window_cov,
      mana_burn_uncertainty = uncertainty,
      confidence = Util.round(1.0 - uncertainty, 4),
      unknown_factors = unknown_factors,
      projections = projections,
      oom_within_horizon = oom_within,
      updated_at = now,
    }
    self._result = res
    return res
  end

  return inst
end

return M
