--[[ SylvanasHealingSuite — engine/recommendation_engine.lua
     Layer 8: Specialization-independent recommendation synthesizer.
     Combines health, mana, cooldowns, prediction, encounter, and active_spec
     advisory output into ranked manual-control recommendations.
     SAFETY BOUNDARY: manual_control = true is hard-enforced on every output.
     Zero cast APIs exist anywhere in this module. Never emits stale advice.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")

local M = {}

local MAX_REJECTED = 8

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function band_for_confidence(conf)
  if conf >= 0.75 then return "high" end
  if conf >= 0.55 then return "medium" end
  if conf >= 0.35 then return "low" end
  return "very_low"
end

local function now_us(adapter)
  if adapter ~= nil and type(adapter.now_us) == "function" then
    local ok, us = pcall(adapter.now_us, adapter)
    if ok and is_finite(us) then
      return us
    end
  end
  if type(os) == "table" and type(os.clock) == "function" then
    return os.clock() * 1e6
  end
  return 0
end

local function copy_array(src, max_len)
  local out = {}
  if type(src) ~= "table" then
    return out
  end
  local n = #src
  if max_len ~= nil and n > max_len then
    n = max_len
  end
  for i = 1, n do
    out[i] = src[i]
  end
  return out
end

local function build_horizon_impact(prediction)
  local impact = {
    primary_horizon_sec = 5,
    projected_group_hp_pct = nil,
    members_at_risk = 0,
    lowest_member_survival_sec = nil,
    by_horizon = {},
  }
  if type(prediction) ~= "table" then
    return impact
  end
  local prim = prediction.primary
  if type(prim) == "table" then
    impact.primary_horizon_sec = prim.horizon_sec or prediction.primary_horizon or 5
    impact.projected_group_hp_pct = prim.projected_group_hp_pct
    impact.members_at_risk = prim.members_at_risk or 0
    impact.lowest_member_survival_sec = prim.lowest_member_survival_sec
  end
  if type(prediction.by_horizon) == "table" and type(prediction.horizons) == "table" then
    for i = 1, #prediction.horizons do
      local h = prediction.horizons[i]
      local snap = prediction.by_horizon[h]
      if type(snap) == "table" then
        impact.by_horizon[h] = {
          projected_group_hp_pct = snap.projected_group_hp_pct,
          members_at_risk = snap.members_at_risk,
          confidence = snap.confidence,
        }
      end
    end
  end
  return impact
end

local function extract_uncertainty(prediction)
  if type(prediction) == "table" and type(prediction.primary) == "table" then
    local p = prediction.primary
    local unc = Util.clamp(Util.safe_num(p.uncertainty, 0.75), 0, 1)
    local conf = Util.clamp(Util.safe_num(p.confidence, 1 - unc), 0, 1)
    local band = (type(p.confidence_band) == "string") and p.confidence_band or band_for_confidence(conf)
    local unk = copy_array(p.unknown_factors)
    return conf, unc, band, unk
  end
  return 0.25, 0.75, "very_low", { "prediction_unavailable" }
end

local function resolve_member(group, target)
  if target == nil or type(group) ~= "table" then
    return nil
  end
  if type(target) == "table" and target.unit ~= nil and target.key ~= nil and group.by_key then
    return group.by_key[target.key] or target
  end
  if type(target) == "string" and type(group.by_key) == "table" then
    return group.by_key[target]
  end
  local members = group.members
  if type(members) == "table" then
    for i = 1, #members do
      local m = members[i]
      if m ~= nil and (m.unit == target or m == target) then
        return m
      end
    end
  end
  return nil
end

local function compare_candidates(a, b)
  if a.score ~= b.score then
    return a.score > b.score
  end
  if a.action_id ~= b.action_id then
    return a.action_id < b.action_id
  end
  return a.target_key < b.target_key
end

local function invoke_spec_recommend(fn, ctx)
  return fn(ctx)
end

local function invoke_warn(adapter, msg)
  adapter:log_warning(msg)
end

local function make_system_rec(opts, prediction, overrides, rejected, start_us, adapter)
  local conf, unc, band, unk = extract_uncertainty(prediction)
  if opts.confidence ~= nil then
    conf = math.min(conf, Util.clamp(opts.confidence, 0, 1))
    unc = Util.clamp(1 - conf, 0, 1)
    band = band_for_confidence(conf)
  end
  local end_us = now_us(adapter)
  local elapsed = end_us - start_us
  if not is_finite(elapsed) or elapsed < 0 then
    elapsed = 0
  end
  local rec = {
    manual_control = true,
    action_id = opts.action_id or "none",
    spell_id = opts.spell_id or 0,
    spell_name = opts.spell_name or "",
    category = opts.category or "system",
    target = opts.target,
    target_key = opts.target_key or "",
    target_name = opts.target_name or "",
    reason_code = opts.reason_code or "IDLE",
    reason = opts.reason or "",
    score = opts.score or 0,
    confidence = Util.round(conf, 4),
    uncertainty = Util.round(unc, 4),
    confidence_band = band,
    unknown_factors = unk,
    alternatives_rejected = copy_array(rejected, MAX_REJECTED),
    encounter_overrides = copy_array(overrides),
    horizon_impact = build_horizon_impact(prediction),
    eval_time_us = elapsed,
  }
  rec.ranked = {
    {
      manual_control = true,
      action_id = rec.action_id,
      spell_id = rec.spell_id,
      spell_name = rec.spell_name,
      category = rec.category,
      target = rec.target,
      target_key = rec.target_key,
      target_name = rec.target_name,
      reason_code = rec.reason_code,
      reason = rec.reason,
      score = rec.score,
      confidence = rec.confidence,
      uncertainty = rec.uncertainty,
      confidence_band = rec.confidence_band,
    },
  }
  return rec
end

local function extract_raw_candidates(spec_res)
  if type(spec_res) ~= "table" then
    return {}
  end
  if #spec_res > 0 and type(spec_res[1]) == "table" then
    return spec_res
  end
  if type(spec_res.candidates) == "table" and #spec_res.candidates > 0 then
    return spec_res.candidates
  end
  if type(spec_res.recommendations) == "table" and #spec_res.recommendations > 0 then
    return spec_res.recommendations
  end
  if type(spec_res.primary) == "table" then
    local list = { spec_res.primary }
    if type(spec_res.alternatives) == "table" then
      for i = 1, #spec_res.alternatives do
        list[#list + 1] = spec_res.alternatives[i]
      end
    end
    return list
  end
  if spec_res.action_id ~= nil or spec_res.spell_id ~= nil or spec_res.reason_code ~= nil then
    return { spec_res }
  end
  return {}
end

local function push_rejected(rejected, cand, reason)
  if #rejected >= MAX_REJECTED then
    return
  end
  local action_id = (type(cand) == "table" and type(cand.action_id) == "string") and cand.action_id or "unknown"
  local spell_id = (type(cand) == "table") and Util.safe_num(cand.spell_id, 0) or 0
  local spell_name = (type(cand) == "table" and type(cand.spell_name) == "string") and cand.spell_name or ""
  rejected[#rejected + 1] = {
    action_id = action_id,
    spell_id = spell_id,
    spell_name = spell_name,
    reason = tostring(reason),
  }
end

function M.new()
  local inst = {
    _last_rec = nil,
  }

  function inst:reset()
    self._last_rec = nil
  end

  function inst:last()
    return self._last_rec
  end

  --- Synthesize ranked manual-control recommendations from all engine layers.
  function inst:synthesize(ctx)
    local c = (type(ctx) == "table") and ctx or {}
    local adapter = c.adapter
    local start_us = now_us(adapter)
    local combat = c.combat
    local group = c.group or c.roster
    local encounter = c.encounter
    local health = c.health
    local mana = c.mana
    local cooldowns = c.cooldowns
    local prediction = c.prediction
    local active_spec = c.active_spec
    local cfg = c.cfg

    local profile_name = (type(cfg) == "table" and cfg.activeProfile) or "mythic_plus"
    local prof = (type(cfg) == "table" and type(cfg.profiles) == "table" and cfg.profiles[profile_name]) or nil
    local hold_ttd = math.max(0, Util.safe_num(prof and prof.cooldownHoldTtdSec, 10))
    local mean_hp = (type(health) == "table") and Util.safe_num(health.mean_hp_pct, 100) or 100

    local encounter_overrides = {}
    local raid_imminent = false
    local raid_hold_window = false
    local raid_ev_name = ""
    local tb_imminent = false
    local dispel_ev_imminent = false

    if type(encounter) == "table" then
      local nr = encounter.next_raid_damage
      if type(nr) == "table" and is_finite(nr.eta_sec) then
        raid_ev_name = (type(nr.name) == "string") and nr.name or "raid_damage"
        if nr.eta_sec <= 3.0 then
          raid_imminent = true
          encounter_overrides[#encounter_overrides + 1] = "raid_damage_imminent:" .. raid_ev_name
        elseif nr.eta_sec <= hold_ttd and mean_hp > 75 then
          raid_hold_window = true
          encounter_overrides[#encounter_overrides + 1] = "hold_major_cd_for:" .. raid_ev_name
        end
      end
      local ntb = encounter.next_tank_buster
      if type(ntb) == "table" and is_finite(ntb.eta_sec) and ntb.eta_sec <= 3.5 then
        tb_imminent = true
        encounter_overrides[#encounter_overrides + 1] = "tank_buster_imminent:" .. tostring(ntb.name or "tank_buster")
      end
      local nd = encounter.next_dispel_event
      if type(nd) == "table" and is_finite(nd.eta_sec) and nd.eta_sec <= 5.0
          and type(health) == "table" and type(health.dispel_queue) == "table" and #health.dispel_queue > 0 then
        dispel_ev_imminent = true
        encounter_overrides[#encounter_overrides + 1] = "dispel_window:" .. tostring(nd.name or "dispel")
      end
    end

    local rejected = {}

    -- Guard 1: no active spec
    if type(active_spec) ~= "table" or type(active_spec.recommend) ~= "function" then
      local rec = make_system_rec({
        action_id = "none",
        spell_id = 0,
        spell_name = "",
        category = "system",
        reason_code = "NO_ACTIVE_SPEC",
        reason = "No active healer specialization is registered or resolved.",
        confidence = 0,
      }, prediction, encounter_overrides, rejected, start_us, adapter)
      self._last_rec = rec
      return rec
    end

    -- Guard 2: player dead/ghost
    if type(combat) == "table" and (combat.dead == true or combat.ghost == true) then
      local rec = make_system_rec({
        action_id = "none",
        spell_id = 0,
        spell_name = "",
        category = "system",
        reason_code = "PLAYER_DEAD",
        reason = "Local player is dead or ghost.",
      }, prediction, encounter_overrides, rejected, start_us, adapter)
      self._last_rec = rec
      return rec
    end

    -- Guard 3: empty/dead roster
    if type(group) ~= "table" or (group.size or 0) == 0 or (group.alive_count or 0) == 0 then
      local rec = make_system_rec({
        action_id = "none",
        spell_id = 0,
        spell_name = "",
        category = "system",
        reason_code = "NO_VALID_TARGET",
        reason = "No valid alive group members available.",
      }, prediction, encounter_overrides, rejected, start_us, adapter)
      self._last_rec = rec
      return rec
    end

    -- Call spec.recommend(ctx) inside fault boundary using pooled _spec_ctx
    local spec_ctx = self._spec_ctx
    if spec_ctx == nil then
      spec_ctx = {}
      self._spec_ctx = spec_ctx
    end
    spec_ctx.combat = combat
    spec_ctx.combat_state = c.combat_state
    spec_ctx.group = group
    spec_ctx.roster = group
    spec_ctx.encounter = encounter
    spec_ctx.health = health
    spec_ctx.mana = mana
    spec_ctx.cooldowns = cooldowns
    spec_ctx.prediction = prediction
    spec_ctx.spec_diag = c.spec_diag
    spec_ctx.cfg = cfg
    spec_ctx.adapter = adapter
    spec_ctx.profile = c.profile
    spec_ctx.now = c.now

    local ok_sp, spec_res = pcall(invoke_spec_recommend, active_spec.recommend, spec_ctx)
    if not ok_sp then
      Util.throttle_error("recommendation_engine.spec_recommend", spec_res, {
        now = function() return (combat and combat.now) or 0 end,
        warn = function(msg)
          if adapter and type(adapter.log_warning) == "function" then
            pcall(invoke_warn, adapter, msg)
          end
        end,
      })
      local rec = make_system_rec({
        action_id = "none",
        spell_id = 0,
        spell_name = "",
        category = "system",
        reason_code = "SPEC_ERROR",
        reason = "Active spec recommend() failed: " .. string.sub(tostring(spec_res), 1, 120),
        confidence = 0,
      }, prediction, encounter_overrides, rejected, start_us, adapter)
      self._last_rec = rec
      return rec
    end

    local raw_cands = extract_raw_candidates(spec_res)
    if #raw_cands == 0 then
      local rec = make_system_rec({
        action_id = "wait",
        spell_id = 0,
        spell_name = "",
        category = "idle",
        reason_code = "NO_VALID_TARGET",
        reason = "No actionable healing recommendation emitted for current state.",
      }, prediction, encounter_overrides, rejected, start_us, adapter)
      self._last_rec = rec
      return rec
    end

    local pred_conf, pred_unc, pred_band, pred_unk = extract_uncertainty(prediction)
    local valid_cands = {}
    local best_oor_cand = nil
    local best_oor_member = nil

    for i = 1, #raw_cands do
      local raw = raw_cands[i]
      if type(raw) == "table" then
        local action_id = (type(raw.action_id) == "string" and raw.action_id ~= "") and raw.action_id
          or ("spell_" .. tostring(Util.safe_num(raw.spell_id, i)))
        local spell_id = Util.safe_num(raw.spell_id, 0)
        local spell_name = (type(raw.spell_name) == "string") and raw.spell_name or ""
        local category = (type(raw.category) == "string" and raw.category ~= "") and raw.category or "healing"
        local score = Util.safe_num(raw.score or raw.priority, 100 - i)
        local target_obj = raw.target
        local target_member = resolve_member(group, target_obj)
        local target_unit = (target_member ~= nil) and target_member.unit or target_obj
        local target_key = (target_member ~= nil) and (target_member.key or "") or (type(raw.target_key) == "string" and raw.target_key or "")
        local target_name = (target_member ~= nil) and (target_member.name or "") or (type(raw.target_name) == "string" and raw.target_name or "")
        local max_range = Util.safe_num(raw.spell_range or raw.max_range, 0)

        local is_valid_cand = true
        local reject_reason = nil

        if raw.requires_target == true and target_unit == nil then
          is_valid_cand = false
          reject_reason = "NO_VALID_TARGET"
        elseif target_member ~= nil then
          if (target_member.dead == true or target_member.ghost == true) and raw.allow_dead ~= true then
            is_valid_cand = false
            reject_reason = "target_dead"
          elseif target_member.connected == false then
            is_valid_cand = false
            reject_reason = "target_disconnected"
          elseif target_member.in_los == false then
            is_valid_cand = false
            reject_reason = "OUT_OF_LOS"
          elseif (target_member.in_range == false) or (max_range > 0 and is_finite(target_member.dist) and target_member.dist > max_range) then
            is_valid_cand = false
            reject_reason = "OUT_OF_RANGE"
            if best_oor_cand == nil or score > best_oor_cand.score then
              best_oor_cand = {
                action_id = action_id,
                spell_id = spell_id,
                spell_name = spell_name,
                category = category,
                score = score,
                target = target_unit,
                target_key = target_key,
                target_name = target_name,
              }
              best_oor_member = target_member
            end
          end
        end

        if is_valid_cand then
          -- Encounter-aware score adjustments
          if raid_imminent and (category == "aoe" or category == "raid" or category == "cooldown" or category == "major") then
            score = score + 25
          elseif raid_hold_window and raw.holdable == true and category ~= "emergency" then
            score = score - 40
          end
          if tb_imminent and (category == "tank" or category == "external" or category == "defensive") then
            score = score + 25
          end
          if dispel_ev_imminent and category == "dispel" then
            score = score + 20
          end

          -- Calibrated confidence: forecast/override recommendations clamp strictly to pred_conf;
          -- reactive 0-second observed-state actions weight observed certainty higher than 5s forecasts.
          local raw_conf = is_finite(raw.confidence) and Util.clamp(raw.confidence, 0, 1) or pred_conf
          local is_forecast_driven = (#encounter_overrides > 0)
            or (category == "proactive" or category == "precast" or category == "hold")
          local conf
          if is_forecast_driven then
            conf = math.min(pred_conf, raw_conf)
          else
            local roster_degraded = (type(group) == "table" and group.degraded == true)
            local target_stale = (target_member ~= nil and target_member.stale == true)
            local obs_penalty = (roster_degraded and 0.12 or 0) + (target_stale and 0.15 or 0)
            conf = Util.clamp(0.75 * raw_conf + 0.25 * pred_conf - obs_penalty, 0.05, 0.99)
          end
          local unc = Util.clamp(1 - conf, 0, 1)
          local band = band_for_confidence(conf)
          local unk = copy_array(pred_unk)
          if type(raw.unknown_factors) == "table" then
            local seen = {}
            for ui = 1, #unk do seen[unk[ui]] = true end
            for ui = 1, #raw.unknown_factors do
              local f = raw.unknown_factors[ui]
              if type(f) == "string" and not seen[f] then
                seen[f] = true
                unk[#unk + 1] = f
              end
            end
          end

          -- Hard-enforce manual_control = true and preserve spec-level diagnostics
          valid_cands[#valid_cands + 1] = {
            manual_control = true,
            action_id = action_id,
            spell_id = spell_id,
            spell_name = spell_name,
            category = category,
            target = target_unit,
            target_key = target_key,
            target_name = target_name,
            reason_code = (type(raw.reason_code) == "string" and raw.reason_code ~= "") and raw.reason_code or "SPEC_ADVICE",
            reason = (type(raw.reason) == "string") and raw.reason or "",
            score = score,
            confidence = Util.round(conf, 4),
            uncertainty = Util.round(unc, 4),
            confidence_band = band,
            unknown_factors = unk,
            priority_tier = raw.priority_tier,
            mistweaver_diag = raw.mistweaver_diag,
            spec_diag = raw.spec_diag,
            season_mode = raw.season_mode,
            season3_active = raw.season3_active,
            warnings = raw.warnings,
            execution_meta = raw.execution_meta,
            spec_alternatives_rejected = raw.alternatives_rejected,
          }
        else
          push_rejected(rejected, {
            action_id = action_id,
            spell_id = spell_id,
            spell_name = spell_name,
          }, reject_reason)
        end
      end
    end

    if #valid_cands == 0 then
      if best_oor_cand ~= nil then
        local tname = best_oor_cand.target_name ~= "" and best_oor_cand.target_name or "target"
        local dist_txt = (best_oor_member and is_finite(best_oor_member.dist))
          and string.format(" (%.1fy)", best_oor_member.dist) or ""
        local rec = make_system_rec({
          action_id = best_oor_cand.action_id,
          spell_id = best_oor_cand.spell_id,
          spell_name = best_oor_cand.spell_name,
          category = best_oor_cand.category,
          target = best_oor_cand.target,
          target_key = best_oor_cand.target_key,
          target_name = best_oor_cand.target_name,
          reason_code = "OUT_OF_RANGE",
          reason = "Best target " .. tname .. " is out of range" .. dist_txt .. ".",
          score = best_oor_cand.score,
        }, prediction, encounter_overrides, rejected, start_us, adapter)
        rec.generated_at = c.now
        self._last_rec = rec
        return rec
      end

      local rec = make_system_rec({
        action_id = "none",
        spell_id = 0,
        spell_name = "",
        category = "system",
        reason_code = "NO_VALID_TARGET",
        reason = "All candidate recommendations were filtered out (dead, disconnected, or missing target).",
      }, prediction, encounter_overrides, rejected, start_us, adapter)
      rec.generated_at = c.now
      self._last_rec = rec
      return rec
    end

    if #valid_cands > 1 then
      table.sort(valid_cands, compare_candidates)
    end

    for i = 2, #valid_cands do
      local alt = valid_cands[i]
      push_rejected(rejected, alt, "lower_priority_score")
    end

    local top = valid_cands[1]
    if type(top.spec_alternatives_rejected) == "table" then
      local srej = top.spec_alternatives_rejected
      for si = 1, #srej do
        if #rejected >= MAX_REJECTED then
          break
        end
        local item = srej[si]
        if type(item) == "table" then
          push_rejected(rejected, {
            action_id = item.action_id,
            spell_id = item.spell_id,
            spell_name = item.spell_name,
          }, item.reason or "spec_rejected")
        end
      end
    end

    local end_us = now_us(adapter)
    local elapsed = end_us - start_us
    if not is_finite(elapsed) or elapsed < 0 then
      elapsed = 0
    end

    local result = {
      manual_control = true,
      action_id = top.action_id,
      spell_id = top.spell_id,
      spell_name = top.spell_name,
      category = top.category,
      target = top.target,
      target_key = top.target_key,
      target_name = top.target_name,
      reason_code = top.reason_code,
      reason = top.reason,
      score = top.score,
      confidence = top.confidence,
      uncertainty = top.uncertainty,
      confidence_band = top.confidence_band,
      unknown_factors = top.unknown_factors,
      priority_tier = top.priority_tier,
      mistweaver_diag = top.mistweaver_diag,
      spec_diag = top.spec_diag,
      season_mode = top.season_mode,
      season3_active = top.season3_active,
      warnings = top.warnings,
      execution_meta = top.execution_meta,
      generated_at = c.now,
      alternatives_rejected = rejected,
      encounter_overrides = encounter_overrides,
      horizon_impact = build_horizon_impact(prediction),
      eval_time_us = elapsed,
      ranked = valid_cands,
    }

    self._last_rec = result
    return result
  end

  return inst
end

return M
