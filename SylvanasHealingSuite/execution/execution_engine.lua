--[[ SylvanasHealingSuite — execution/execution_engine.lua
     Specialization-independent Healing Execution Engine.
     Evaluates recommendations produced by RecommendationEngine against 12
     strict safety gates (lifecycle/pause/manual override, recommendation
     validity, staleness/clock integrity, secret-value guard, learned spell,
     target validity, range/LoS, resource/CD, GCD/cast/channel management,
     movement restriction, duplicate request prevention, and backend dispatch).
     Healing decisions remain completely decoupled from the execution backend.
     Zero hardcoded Mistweaver spell IDs.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")
local ExecutionAPI = require("execution/execution_api")
local ExecutionBackend = require("execution/execution_backend")

local M = {}

local MAX_HISTORY = 256
local MAX_FAILURES = 64
local MAX_DEDUPE = 64

local NON_EXEC_REASONS = {
  RUNTIME_ERROR = true,
  SUITE_DISABLED = true,
  SUITE_UNLOADED = true,
  OUT_OF_RANGE = true,
  NO_VALID_TARGET = true,
}

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function clear_table(t)
  for k in pairs(t) do
    t[k] = nil
  end
  return t
end

local function read_exec_cfg(cfg)
  local src = (type(cfg) == "table" and type(cfg.execution) == "table") and cfg.execution or {}
  local mode = src.mode
  if mode ~= "manual" and mode ~= "simulated" and mode ~= "live" then
    mode = "manual"
  end
  return {
    enabled = (src.enabled == true),
    mode = mode,
    backend = (type(src.backend) == "string" and src.backend ~= "") and src.backend or "auto",
    paused = (src.paused == true),
    pauseKeyVk = math.max(0, math.floor(Util.safe_num(src.pauseKeyVk, 0))),
    manualOverrideSec = math.max(0, Util.safe_num(src.manualOverrideSec, 0.75)),
    dedupeWindowSec = math.max(0, Util.safe_num(src.dedupeWindowSec, 0.20)),
    maxRecommendationAgeSec = math.max(0, Util.safe_num(src.maxRecommendationAgeSec, 0.25)),
    queueWindowSec = math.max(0, Util.safe_num(src.queueWindowSec, 0.15)),
    allowEmergencyPreempt = (src.allowEmergencyPreempt ~= false),
    cancelChannelOnEmergency = (src.cancelChannelOnEmergency ~= false),
    protectCelestialConduit = (src.protectCelestialConduit ~= false),
    requireInCombat = (src.requireInCombat == true),
    minConfidence = Util.clamp(Util.safe_num(src.minConfidence, 0.35), 0, 1),
  }
end

local function resolve_member_for_target(roster, target_obj, target_key, target_name)
  if type(roster) ~= "table" then
    return nil
  end
  if target_key ~= "" and type(roster.by_key) == "table" and roster.by_key[target_key] ~= nil then
    return roster.by_key[target_key]
  end
  local members = roster.members
  if type(members) ~= "table" then
    return nil
  end
  for i = 1, #members do
    local m = members[i]
    if type(m) == "table" then
      if (target_obj ~= nil and m.unit == target_obj)
          or (target_key ~= "" and m.key == target_key)
          or (target_name ~= "" and m.name == target_name) then
        return m
      end
    end
  end
  return nil
end

local function lookup_cooldown_entry(cooldowns, spell_id)
  if type(cooldowns) ~= "table" or spell_id <= 0 then
    return nil
  end
  if type(cooldowns.by_id) == "table" and cooldowns.by_id[spell_id] ~= nil then
    return cooldowns.by_id[spell_id]
  end
  local list = cooldowns.entries
  if type(list) == "table" then
    for i = 1, #list do
      local e = list[i]
      if type(e) == "table" and e.spell_id == spell_id then
        return e
      end
    end
  end
  return nil
end

local function get_channel_rule(meta, active_channel_id)
  if active_channel_id <= 0 or type(meta) ~= "table" then
    return nil
  end
  local rules = meta.channel_spell_rules
  if type(rules) == "table" then
    return rules[active_channel_id]
  end
  return nil
end

local function is_channel_protected_by_meta(meta, active_channel_id, combat, exec_cfg)
  if exec_cfg.protectCelestialConduit == false then
    return false
  end
  if type(combat) == "table" and combat.channel_protected == true then
    return true
  end
  local rule = get_channel_rule(meta, active_channel_id)
  if type(rule) == "table" and rule.protected == true then
    return true
  end
  if type(meta) == "table" and type(meta.protected_channel_ids) == "table" then
    if meta.protected_channel_ids[active_channel_id] == true then
      return true
    end
  end
  return false
end

function M.new(opts)
  opts = type(opts) == "table" and opts or {}

  local backends = {
    manual = ExecutionBackend.create_manual_backend(),
    simulated = ExecutionBackend.create_simulated_backend(opts.sim_opts),
    live = ExecutionBackend.create_live_backend(opts.live_opts),
  }
  if type(opts.backends) == "table" then
    for k, v in pairs(opts.backends) do
      if type(v) == "table" then
        backends[k] = v
      end
    end
  end

  local history = Util.new_ring_buffer(math.max(1, math.floor(Util.safe_num(opts.history_cap, MAX_HISTORY))))
  local failures = Util.new_ring_buffer(math.max(1, math.floor(Util.safe_num(opts.failure_cap, MAX_FAILURES))))
  local dedupe = {}
  local req_scratch = {}
  local diag_scratch = {}

  local eng = {
    _backends = backends,
    _history = history,
    _failures = failures,
    _dedupe = dedupe,
    _dedupe_count = 0,
    _paused = false,
    _pause_reason = nil,
    _unloaded = false,
    _override_until = 0,
    _override_reason = nil,
    _last_now = 0,
    _last_result = nil,
    _counts = {
      evaluated = 0,
      executed = 0,
      advisory = 0,
      rejected = 0,
      failed = 0,
      channel_cancellations = 0,
      manual_overrides = 0,
      fallbacks = 0,
    },
    _last_reject_reason = nil,
  }

  local function record_dedupe(key, now)
    if dedupe[key] == nil then
      if eng._dedupe_count >= MAX_DEDUPE then
        clear_table(dedupe)
        eng._dedupe_count = 0
      end
      eng._dedupe_count = eng._dedupe_count + 1
    end
    dedupe[key] = now
  end

  local function finish(status, reason_code, detail, opts_f)
    opts_f = opts_f or {}
    local res = {
      ok = (opts_f.ok == true),
      executed = (opts_f.executed == true),
      status = status,
      reason_code = reason_code,
      detail = tostring(detail or ""),
      mode = opts_f.mode or "manual",
      backend = opts_f.backend or "manual",
      transport = opts_f.transport or opts_f.backend or "manual",
      spell_id = opts_f.spell_id or 0,
      action_id = opts_f.action_id or "",
      target_key = opts_f.target_key or "",
      target_name = opts_f.target_name or "",
      channel_cancelled = (opts_f.channel_cancelled == true),
      fallback_reason = opts_f.fallback_reason,
      sim_seq = opts_f.sim_seq,
      at = opts_f.at or eng._last_now,
    }
    eng._last_result = res
    history:push(res)
    if status == "rejected" then
      eng._counts.rejected = eng._counts.rejected + 1
      eng._last_reject_reason = reason_code
    elseif status == "executed" then
      eng._counts.executed = eng._counts.executed + 1
    elseif status == "advisory" then
      eng._counts.advisory = eng._counts.advisory + 1
    elseif status == "failed" then
      eng._counts.failed = eng._counts.failed + 1
      eng._last_reject_reason = reason_code
      failures:push({
        t = res.at,
        reason_code = reason_code,
        detail = res.detail,
        spell_id = res.spell_id,
        backend = res.backend,
      })
    end
    return res
  end

  function eng:set_backend(name, backend)
    if type(name) == "string" and type(backend) == "table" then
      self._backends[name] = backend
      return true
    end
    return false
  end

  function eng:get_backend(name)
    return self._backends[name]
  end

  function eng:pause(reason)
    self._paused = true
    self._pause_reason = (type(reason) == "string" and reason ~= "") and reason or "user_paused"
    return true
  end

  function eng:resume()
    self._paused = false
    self._pause_reason = nil
    return true
  end

  function eng:is_paused()
    return self._paused == true
  end

  function eng:trigger_manual_override(now, duration_sec, reason)
    local t = is_finite(now) and now or self._last_now
    local dur = math.max(0, Util.safe_num(duration_sec, 0.75))
    self._override_until = math.max(self._override_until, t + dur)
    self._override_reason = (type(reason) == "string" and reason ~= "") and reason or "manual_input"
    self._counts.manual_overrides = self._counts.manual_overrides + 1
    return self._override_until
  end

  function eng:on_legit_spell_cast(spell_id, now, cfg)
    local ecfg = read_exec_cfg(cfg)
    local dur = ecfg.manualOverrideSec
    local reason = "legit_cast:" .. tostring(spell_id or 0)
    return self:trigger_manual_override(now, dur, reason)
  end

  function eng:on_spell_cast(_spell_id, _caster, _target, now)
    if is_finite(now) then
      self._last_now = now
    end
  end

  function eng:on_unload()
    self._unloaded = true
    self._paused = true
    self._pause_reason = "unloaded"
    clear_table(self._dedupe)
    self._dedupe_count = 0
  end

  function eng:reset()
    self._unloaded = false
    self._paused = false
    self._pause_reason = nil
    self._override_until = 0
    self._override_reason = nil
    self._last_now = 0
    self._last_result = nil
    self._last_reject_reason = nil
    clear_table(self._dedupe)
    self._dedupe_count = 0
    self._history:clear()
    self._failures:clear()
    for k in pairs(self._counts) do
      self._counts[k] = 0
    end
    for _, b in pairs(self._backends) do
      if type(b.reset) == "function" then
        pcall(b.reset, b)
      end
    end
  end

  function eng:get_history()
    return self._history:to_array()
  end

  function eng:get_failures()
    return self._failures:to_array()
  end

  function eng:get_diagnostics()
    local d = diag_scratch
    d.unloaded = self._unloaded
    d.paused = self._paused
    d.pause_reason = self._pause_reason
    d.override_until = self._override_until
    d.override_active = (self._last_now < self._override_until)
    d.override_reason = self._override_reason
    d.last_result = self._last_result
    d.last_reject_reason = self._last_reject_reason
    d.evaluated = self._counts.evaluated
    d.executed = self._counts.executed
    d.advisory = self._counts.advisory
    d.rejected = self._counts.rejected
    d.failed = self._counts.failed
    d.channel_cancellations = self._counts.channel_cancellations
    d.manual_overrides = self._counts.manual_overrides
    d.fallbacks = self._counts.fallbacks
    d.history_count = self._history:count()
    d.failure_count = self._failures:count()
    d.dedupe_count = self._dedupe_count
    d.live_available = (self._backends.live ~= nil and type(self._backends.live.available) == "function" and self._backends.live:available() == true)
    d.sim_state = (self._backends.simulated and type(self._backends.simulated.get_state) == "function")
      and self._backends.simulated:get_state() or nil
    return Util.shallow_copy(d)
  end

  --- Validate `rec` through all 12 safety gates and dispatch via selected backend.
  function eng:evaluate_and_execute(rec, bundle, cfg, adapter, now)
    self._counts.evaluated = self._counts.evaluated + 1
    local ecfg = read_exec_cfg(cfg)
    local mode = ecfg.enabled and ecfg.mode or "manual"
    local core_tbl = (type(adapter) == "table" and adapter._core) or nil
    local b = type(bundle) == "table" and bundle or {}
    local combat = type(b.combat) == "table" and b.combat or {}
    local roster = type(b.roster) == "table" and b.roster or {}
    local mana = type(b.mana) == "table" and b.mana or {}
    local cooldowns = type(b.cooldowns) == "table" and b.cooldowns or {}

    -- Gate 3 pre-check: clock finiteness
    if not is_finite(now) then
      return finish("rejected", "REJECT_CLOCK_ANOMALY", "Non-finite execution timestamp.", { mode = mode, at = self._last_now })
    end
    if now < self._last_now and (self._last_now - now) > 60 then
      clear_table(self._dedupe)
      self._dedupe_count = 0
      self._override_until = 0
    end
    self._last_now = now

    -- Gate 1: Lifecycle / Pause / Manual Override
    if self._unloaded then
      return finish("rejected", "REJECT_UNLOADED", "Execution engine unloaded.", { mode = mode, at = now })
    end
    if type(cfg) == "table" and type(cfg.runtime) == "table" and cfg.runtime.enabled == false then
      return finish("rejected", "REJECT_SUITE_DISABLED", "Suite runtime disabled.", { mode = mode, at = now })
    end
    if self._paused or ecfg.paused then
      return finish("rejected", "REJECT_PAUSED", self._pause_reason or "Execution paused.", { mode = mode, at = now })
    end
    if ecfg.pauseKeyVk > 0 then
      local key_down = false
      if adapter and type(adapter.is_key_pressed) == "function" then
        local ok_k, res_k = pcall(adapter.is_key_pressed, adapter, ecfg.pauseKeyVk)
        key_down = (ok_k and res_k == true)
      else
        local ok_k = ExecutionAPI.is_key_pressed({ core = core_tbl }, ecfg.pauseKeyVk)
        key_down = (ok_k == true)
      end
      if key_down then
        return finish("rejected", "REJECT_PAUSE_KEYBIND", "Pause keybind held.", { mode = mode, at = now })
      end
    end
    if now < self._override_until then
      return finish("rejected", "REJECT_MANUAL_OVERRIDE",
        "Manual override active (" .. tostring(self._override_reason or "manual") .. ").",
        { mode = mode, at = now })
    end
    if ecfg.requireInCombat and combat.in_combat ~= true then
      return finish("rejected", "REJECT_OUT_OF_COMBAT", "Execution restricted to combat.", { mode = mode, at = now })
    end

    -- Gate 2: Recommendation validity
    if type(rec) ~= "table" then
      return finish("rejected", "REJECT_INVALID_REC", "Recommendation missing or invalid.", { mode = mode, at = now })
    end
    local rcode = tostring(rec.reason_code or "")
    local action_id = tostring(rec.action_id or "")
    local sid = rec.spell_id
    if NON_EXEC_REASONS[rcode] then
      return finish("rejected", "REJECT_NON_EXECUTABLE_REASON", "Non-executable reason_code: " .. rcode, {
        mode = mode, action_id = action_id, at = now,
      })
    end

    -- Gate 4 (early secret check before comparing spell_id/target)
    if ExecutionAPI.is_secret(sid, core_tbl)
        or ExecutionAPI.is_secret(rec.target, core_tbl)
        or ExecutionAPI.is_secret(rec.target_name, core_tbl)
        or ExecutionAPI.is_secret(rec.pos, core_tbl) then
      return finish("rejected", "REJECT_SECRET_VALUE", "Blocked secret value in recommendation.", {
        mode = mode, action_id = action_id, at = now,
      })
    end

    local spell_id = math.floor(Util.safe_num(sid, 0))
    local category = tostring(rec.category or "")
    if category == "idle" or category == "system" or spell_id <= 0 then
      return finish("rejected", "REJECT_NON_EXECUTABLE_ACTION", "Action is idle/system or has no spell_id.", {
        mode = mode, spell_id = spell_id, action_id = action_id, at = now,
      })
    end

    local meta = type(rec.execution_meta) == "table" and rec.execution_meta or {}
    local is_emergency = (meta.emergency == true) or (category == "emergency") or (category == "raid_cd")
    local conf = Util.safe_num(rec.confidence, 0)
    if not is_emergency and conf < ecfg.minConfidence then
      return finish("rejected", "REJECT_LOW_CONFIDENCE",
        string.format("Confidence %.2f below minimum %.2f.", conf, ecfg.minConfidence),
        { mode = mode, spell_id = spell_id, action_id = action_id, at = now })
    end

    -- Gate 3: Staleness check
    local rec_at = rec.generated_at
    if rec_at ~= nil then
      if not is_finite(rec_at) then
        return finish("rejected", "REJECT_STALE_RECOMMENDATION", "Non-finite recommendation timestamp.", {
          mode = mode, spell_id = spell_id, action_id = action_id, at = now,
        })
      end
      local age = now - rec_at
      if age < -1.0 then
        return finish("rejected", "REJECT_CLOCK_ANOMALY",
          string.format("Recommendation timestamp in future (%.2fs).", -age),
          { mode = mode, spell_id = spell_id, action_id = action_id, at = now })
      end
      if age > ecfg.maxRecommendationAgeSec then
        return finish("rejected", "REJECT_STALE_RECOMMENDATION",
          string.format("Recommendation age %.3fs > max %.3fs.", age, ecfg.maxRecommendationAgeSec),
          { mode = mode, spell_id = spell_id, action_id = action_id, at = now })
      end
    end

    -- Gate 5: Spell availability & learned check
    if meta.unavailable == true then
      return finish("rejected", "REJECT_UNAVAILABLE_SPELL", "Spell marked unavailable for active spec/season.", {
        mode = mode, spell_id = spell_id, action_id = action_id, at = now,
      })
    end
    if adapter ~= nil then
      local has_ok = nil
      if type(adapter.has_spell) == "function" then
        local ok_hs, hs = pcall(adapter.has_spell, adapter, spell_id)
        if ok_hs and type(hs) == "boolean" then
          has_ok = hs
        end
      end
      if has_ok ~= true and type(adapter.is_spell_learned) == "function" then
        local ok_il, il = pcall(adapter.is_spell_learned, adapter, spell_id)
        if ok_il and type(il) == "boolean" then
          has_ok = (has_ok == true) or il
        end
      end
      if has_ok == false then
        return finish("rejected", "REJECT_SPELL_NOT_LEARNED",
          "Spell " .. tostring(spell_id) .. " not learned.",
          { mode = mode, spell_id = spell_id, action_id = action_id, at = now })
      end
    end

    -- Gate 6: Target validation
    local cast_type = tostring(meta.cast_type or "target")
    local target_obj = rec.target
    local target_key = tostring(rec.target_key or "")
    local target_name = tostring(rec.target_name or "")
    local target_pos = rec.pos or meta.pos
    local target_member = nil

    if cast_type == "self" then
      if target_obj == nil then
        target_obj = combat.player
      end
      target_key = (target_key ~= "") and target_key or "self"
      target_name = (target_name ~= "") and target_name or tostring(combat.player_name or "Self")
      if target_obj == nil then
        return finish("rejected", "REJECT_INVALID_TARGET", "Local player missing for self cast.", {
          mode = mode, spell_id = spell_id, action_id = action_id, at = now,
        })
      end
    elseif cast_type == "position" then
      if type(target_pos) ~= "table" and type(target_pos) ~= "userdata" then
        return finish("rejected", "REJECT_INVALID_POSITION", "Missing world position for position cast.", {
          mode = mode, spell_id = spell_id, action_id = action_id, at = now,
        })
      end
      if not (is_finite(target_pos.x) and is_finite(target_pos.y)) then
        return finish("rejected", "REJECT_INVALID_POSITION", "Non-finite position for position cast.", {
          mode = mode, spell_id = spell_id, action_id = action_id, at = now,
        })
      end
      target_key = (target_key ~= "") and target_key or "position"
    elseif cast_type == "enemy" then
      if target_obj == nil then
        return finish("rejected", "REJECT_INVALID_TARGET", "Enemy target missing.", {
          mode = mode, spell_id = spell_id, action_id = action_id, at = now,
        })
      end
      if target_key == "" then
        target_key = (target_name ~= "") and ("enemy:" .. target_name) or "enemy"
      end
      local is_dead = Util.safe_method(target_obj, "is_dead", false)
      if is_dead == true then
        return finish("rejected", "REJECT_TARGET_DEAD", "Enemy target is dead.", {
          mode = mode, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now,
        })
      end
    else
      target_member = resolve_member_for_target(roster, target_obj, target_key, target_name)
      if target_obj == nil and target_member ~= nil then
        target_obj = target_member.unit
      end
      if target_obj == nil then
        return finish("rejected", "REJECT_INVALID_TARGET", "Target unit missing.", {
          mode = mode, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now,
        })
      end
      if target_member ~= nil then
        target_key = (target_key ~= "") and target_key or tostring(target_member.key or "")
        target_name = (target_name ~= "") and target_name or tostring(target_member.name or "")
        if target_member.dead == true or target_member.ghost == true then
          return finish("rejected", "REJECT_TARGET_DEAD", "Target ally is dead/ghost.", {
            mode = mode, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now,
          })
        end
        if target_member.connected == false then
          return finish("rejected", "REJECT_TARGET_DISCONNECTED", "Target ally disconnected.", {
            mode = mode, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now,
          })
        end
      end
      if target_key == "" then
        target_key = (target_name ~= "") and target_name or tostring(spell_id)
      end
    end

    -- Gate 7: Range & Line-of-Sight
    local max_range = Util.safe_num(meta.range_yd, (cast_type == "enemy") and 5.0 or 40.0)
    if target_member ~= nil then
      if is_finite(target_member.dist) and max_range > 0 and target_member.dist > max_range then
        return finish("rejected", "REJECT_OUT_OF_RANGE",
          string.format("Target distance %.1fy > %.1fy.", target_member.dist, max_range),
          { mode = mode, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now })
      end
      if target_member.in_los == false then
        return finish("rejected", "REJECT_OUT_OF_LOS", "Target not in line of sight.", {
          mode = mode, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now,
        })
      end
    end

    -- Gate 8: Resource & Cooldown validation
    local cd_entry = lookup_cooldown_entry(cooldowns, spell_id)
    local charges = cd_entry and Util.safe_num(cd_entry.charges, 0) or 0
    local cd_rem = cd_entry and Util.safe_num(cd_entry.remaining, 0) or 0
    if cd_entry ~= nil then
      if charges <= 0 and cd_rem > ecfg.queueWindowSec then
        return finish("rejected", "REJECT_ON_COOLDOWN",
          string.format("Spell %d on cooldown (%.2fs remaining).", spell_id, cd_rem),
          { mode = mode, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now })
      end
    elseif adapter ~= nil and type(adapter.get_spell_cooldown) == "function" then
      local ok_cd, raw_cd = pcall(adapter.get_spell_cooldown, adapter, spell_id)
      if ok_cd and is_finite(raw_cd) and raw_cd > ecfg.queueWindowSec then
        local ch = 0
        if type(adapter.get_spell_charges) == "function" then
          local ok_ch, c1 = pcall(adapter.get_spell_charges, adapter, spell_id)
          if ok_ch and is_finite(c1) then ch = c1 end
        end
        if ch <= 0 then
          return finish("rejected", "REJECT_ON_COOLDOWN",
            string.format("Spell %d on cooldown (%.2fs remaining).", spell_id, raw_cd),
            { mode = mode, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now })
        end
      end
    end

    local mana_cost_pct = math.max(0, Util.safe_num(meta.mana_cost_pct, 0))
    if meta.free_proc == true then mana_cost_pct = 0 end
    local mana_pct = is_finite(mana.mana_pct) and mana.mana_pct or (is_finite(combat.mana_pct) and combat.mana_pct or nil)
    if mana_cost_pct > 0 and mana_pct ~= nil and mana_pct < mana_cost_pct then
      return finish("rejected", "REJECT_INSUFFICIENT_MANA",
        string.format("Mana %.1f%% < cost %.1f%%.", mana_pct, mana_cost_pct),
        { mode = mode, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now })
    end

    -- Resolve target backend before channel preemption
    local chosen_name = mode
    local fallback_reason = nil
    local backend = self._backends[chosen_name]
    if chosen_name == "live" and (backend == nil or type(backend.available) ~= "function" or backend:available() ~= true) then
      chosen_name = "manual"
      fallback_reason = "live_backend_unavailable"
      backend = self._backends.manual
      self._counts.fallbacks = self._counts.fallbacks + 1
    end
    if backend == nil then
      backend = self._backends.manual
      chosen_name = "manual"
    end

    -- Gate 9: GCD, Casting & Channel management
    local cast_rem = Util.safe_num(combat.cast_remaining, 0)
    if combat.casting == true and cast_rem > ecfg.queueWindowSec then
      return finish("rejected", "REJECT_CASTING",
        string.format("Already casting (%.2fs left).", cast_rem),
        { mode = mode, backend = chosen_name, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now })
    end
    local gcd_rem = Util.safe_num(combat.gcd, 0)
    if gcd_rem > ecfg.queueWindowSec and meta.off_gcd ~= true then
      return finish("rejected", "REJECT_ON_GCD",
        string.format("On GCD (%.2fs left).", gcd_rem),
        { mode = mode, backend = chosen_name, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now })
    end

    local channel_cancelled = false
    local same_target_channel_instant = false
    if combat.channeling == true then
      local ch_sid = math.floor(Util.safe_num(combat.channel_spell_id, 0))
      local rule = get_channel_rule(meta, ch_sid)
      if meta.allows_instant_during_channel == true or (type(rule) == "table" and rule.allow_instant == true) then
        same_target_channel_instant = true
      elseif is_channel_protected_by_meta(meta, ch_sid, combat, ecfg) and not (is_emergency and meta.bypass_channel_protection == true) then
        return finish("rejected", "REJECT_CHANNEL_PROTECTED",
          "Protected channel active (" .. tostring(ch_sid) .. ").",
          { mode = mode, backend = chosen_name, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now })
      elseif is_emergency and ecfg.cancelChannelOnEmergency and meta.emergency_cancellable ~= false then
        if chosen_name ~= "manual" and type(backend.cancel_channel) == "function" then
          local ok_c, cres = pcall(backend.cancel_channel, backend, now, "emergency_preempt")
          if ok_c and type(cres) == "table" and cres.cancelled == true then
            channel_cancelled = true
            self._counts.channel_cancellations = self._counts.channel_cancellations + 1
          end
        end
      else
        return finish("rejected", "REJECT_CHANNELING",
          "Channel active (" .. tostring(ch_sid) .. ").",
          { mode = mode, backend = chosen_name, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now })
      end
    end

    -- Gate 10: Movement restriction
    if combat.moving == true and meta.cast_while_moving == false then
      return finish("rejected", "REJECT_MOVING", "Spell cannot be cast while moving.", {
        mode = mode, backend = chosen_name, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now,
      })
    end

    -- Gate 11: Duplicate request prevention
    local dedupe_key = tostring(spell_id) .. ":" .. target_key
    local last_t = dedupe[dedupe_key]
    if last_t ~= nil and (now - last_t) >= 0 and (now - last_t) < ecfg.dedupeWindowSec then
      if not (is_emergency and ecfg.allowEmergencyPreempt) then
        return finish("rejected", "REJECT_DUPLICATE_REQUEST",
          string.format("Duplicate request within %.2fs window.", ecfg.dedupeWindowSec),
          { mode = mode, backend = chosen_name, spell_id = spell_id, action_id = action_id, target_key = target_key, target_name = target_name, at = now })
      end
    end

    -- Gate 12: Backend dispatch (pooled scratch request table)
    local req = req_scratch
    req.spell_id = spell_id
    req.action_id = action_id
    req.cast_type = cast_type
    req.target = target_obj
    req.target_key = target_key
    req.target_name = target_name
    req.pos = target_pos
    req.reason_code = rcode
    req.emergency = is_emergency
    req.off_gcd = (meta.off_gcd == true)
    req.cast_sec = Util.safe_num(meta.cast_sec, 0)
    req.channel_sec = Util.safe_num(meta.channel_sec, 0)
    req.cooldown_sec = Util.safe_num(meta.cooldown_sec, 0)
    req.charges = charges
    req.same_target_channel_instant = same_target_channel_instant
    req.izi_opts = meta.izi_opts

    local ok_exec, exec_res = pcall(backend.execute, backend, req, now, ecfg.backend)
    if not ok_exec or type(exec_res) ~= "table" then
      return finish("failed", "EXEC_BACKEND_ERROR", tostring(exec_res), {
        mode = mode, backend = chosen_name, spell_id = spell_id, action_id = action_id,
        target_key = target_key, target_name = target_name, channel_cancelled = channel_cancelled,
        fallback_reason = fallback_reason, at = now,
      })
    end

    if exec_res.executed == true then
      record_dedupe(dedupe_key, now)
      return finish("executed", exec_res.status or "EXECUTED", exec_res.detail, {
        ok = true, executed = true, mode = mode, backend = chosen_name,
        transport = exec_res.transport or chosen_name,
        spell_id = spell_id, action_id = action_id,
        target_key = target_key, target_name = target_name,
        channel_cancelled = channel_cancelled, fallback_reason = fallback_reason,
        sim_seq = exec_res.seq, at = now,
      })
    end

    if chosen_name == "manual" or exec_res.status == "manual_advisory" then
      return finish("advisory", fallback_reason and "FALLBACK_MANUAL_ADVISORY" or "MANUAL_ADVISORY", exec_res.detail, {
        ok = true, executed = false, mode = mode, backend = chosen_name,
        transport = exec_res.transport or "manual",
        spell_id = spell_id, action_id = action_id,
        target_key = target_key, target_name = target_name,
        channel_cancelled = channel_cancelled, fallback_reason = fallback_reason, at = now,
      })
    end

    return finish("failed", string.upper(tostring(exec_res.status or "DISPATCH_FAILED")), exec_res.detail, {
      ok = false, executed = false, mode = mode, backend = chosen_name,
      transport = exec_res.transport or chosen_name,
      spell_id = spell_id, action_id = action_id,
      target_key = target_key, target_name = target_name,
      channel_cancelled = channel_cancelled, fallback_reason = fallback_reason, at = now,
    })
  end

  return eng
end

return M
