--[[ SylvanasHealingSuite — execution/execution_backend.lua
     Pluggable spell execution backends decoupled from healing decisions:
       1. manual    — safe advisory-only default (never casts)
       2. simulated — deterministic offline execution simulator with virtual
                      GCD/cast/channel/cooldown tracking & bounded cast log
       3. live      — documented Sylvanas transport dispatcher
                      (spell_queue -> izi_sdk -> core.input) with secret-value
                      guards and strict fail-closed behavior.
     Zero hardcoded Mistweaver spell IDs.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")
local ExecutionAPI = require("execution/execution_api")

local M = {}

local SIM_LOG_CAP = 256
local SIM_CD_CAP = 64

local function clear_table(t)
  for k in pairs(t) do
    t[k] = nil
  end
  return t
end

--- Safe default manual backend: never executes game inputs.
function M.create_manual_backend()
  local b = {
    name = "manual",
    is_live = false,
  }

  function b:available()
    return true
  end

  function b:execute(_req, _now)
    return {
      ok = true,
      executed = false,
      status = "manual_advisory",
      transport = "manual",
      detail = "Manual control active — player executes spell.",
    }
  end

  function b:cancel_channel(_now, _reason)
    return {
      ok = true,
      cancelled = false,
      status = "manual_advisory",
    }
  end

  function b:reset()
    return true
  end

  return b
end

--- Deterministic offline execution simulator.
function M.create_simulated_backend(opts)
  opts = type(opts) == "table" and opts or {}
  local default_gcd = math.max(0, Util.safe_num(opts.gcd_sec, 1.5))
  local casts = Util.new_ring_buffer(math.max(1, math.floor(Util.safe_num(opts.log_cap, SIM_LOG_CAP))))
  local state = {
    gcd_until = 0,
    casting_until = 0,
    channeling_until = 0,
    channel_spell_id = 0,
    channel_target_key = "",
    spell_cds = {},
    cd_count = 0,
    cancellations = 0,
    total_executed = 0,
    seq = 0,
    last_now = 0,
  }

  local b = {
    name = "simulated",
    is_live = false,
    sim_state = state,
  }

  local function track_cd(spell_id, until_t)
    if state.spell_cds[spell_id] == nil then
      if state.cd_count >= SIM_CD_CAP then
        clear_table(state.spell_cds)
        state.cd_count = 0
      end
      state.cd_count = state.cd_count + 1
    end
    state.spell_cds[spell_id] = until_t
  end

  function b:available()
    return true
  end

  function b:execute(req, now)
    local t = Util.safe_num(now, state.last_now)
    if t < state.last_now and (state.last_now - t) > 60 then
      state.gcd_until = 0
      state.casting_until = 0
      state.channeling_until = 0
      state.channel_spell_id = 0
      state.channel_target_key = ""
      clear_table(state.spell_cds)
      state.cd_count = 0
    end
    state.last_now = t

    if type(req) ~= "table" then
      return {
        ok = false,
        executed = false,
        status = "invalid_request",
        transport = "simulated",
        detail = "Simulation request must be a table.",
      }
    end

    local sid = math.floor(Util.safe_num(req.spell_id, 0))
    if sid <= 0 then
      return {
        ok = false,
        executed = false,
        status = "invalid_spell_id",
        transport = "simulated",
        detail = "Missing positive spell_id.",
      }
    end

    local cd_until = state.spell_cds[sid] or 0
    if t < cd_until and (tonumber(req.charges) or 0) <= 0 then
      return {
        ok = false,
        executed = false,
        status = "sim_on_cooldown",
        transport = "simulated",
        detail = string.format("Spell %d on simulated CD (%.2fs left).", sid, cd_until - t),
      }
    end

    if t < state.casting_until then
      return {
        ok = false,
        executed = false,
        status = "sim_casting",
        transport = "simulated",
        detail = string.format("Simulated cast active (%.2fs left).", state.casting_until - t),
      }
    end

    local same_target_instant = (req.same_target_channel_instant == true)
      and (t < state.channeling_until)
      and (req.target_key == state.channel_target_key or state.channel_target_key == "")
    if t < state.channeling_until and not same_target_instant then
      return {
        ok = false,
        executed = false,
        status = "sim_channeling",
        transport = "simulated",
        detail = string.format("Simulated channel active (%.2fs left).", state.channeling_until - t),
      }
    end

    if t < state.gcd_until and req.off_gcd ~= true then
      return {
        ok = false,
        executed = false,
        status = "sim_on_gcd",
        transport = "simulated",
        detail = string.format("Simulated GCD active (%.2fs left).", state.gcd_until - t),
      }
    end

    local cast_sec = math.max(0, Util.safe_num(req.cast_sec, 0))
    local channel_sec = math.max(0, Util.safe_num(req.channel_sec, 0))
    local gcd_sec = (req.off_gcd == true) and 0 or math.max(0, Util.safe_num(req.gcd_sec, default_gcd))
    local cd_sec = math.max(0, Util.safe_num(req.cooldown_sec, 0))

    if gcd_sec > 0 then
      state.gcd_until = math.max(state.gcd_until, t + gcd_sec)
    end
    if cast_sec > 0 then
      state.casting_until = t + cast_sec
    end
    if channel_sec > 0 then
      state.channeling_until = t + channel_sec
      state.channel_spell_id = sid
      state.channel_target_key = tostring(req.target_key or "")
    end
    if cd_sec > 0 then
      track_cd(sid, t + cd_sec)
    end

    state.seq = state.seq + 1
    state.total_executed = state.total_executed + 1
    casts:push({
      seq = state.seq,
      t = Util.round(t, 4),
      spell_id = sid,
      action_id = tostring(req.action_id or ""),
      cast_type = tostring(req.cast_type or "target"),
      target_key = tostring(req.target_key or ""),
      target_name = tostring(req.target_name or ""),
      reason_code = tostring(req.reason_code or ""),
      emergency = (req.emergency == true),
      off_gcd = (req.off_gcd == true),
      same_target_channel_instant = same_target_instant,
    })

    return {
      ok = true,
      executed = true,
      status = "simulated_executed",
      transport = "simulated",
      seq = state.seq,
      detail = "Executed deterministically in simulated backend.",
    }
  end

  function b:cancel_channel(now, reason)
    local t = Util.safe_num(now, state.last_now)
    if t < state.channeling_until or state.channel_spell_id > 0 then
      local cancelled_sid = state.channel_spell_id
      state.channeling_until = 0
      state.channel_spell_id = 0
      state.channel_target_key = ""
      state.cancellations = state.cancellations + 1
      return {
        ok = true,
        cancelled = true,
        status = "sim_channel_cancelled",
        spell_id = cancelled_sid,
        reason = tostring(reason or "manual"),
      }
    end
    return {
      ok = true,
      cancelled = false,
      status = "sim_no_channel",
    }
  end

  function b:get_state()
    local cds = {}
    for k, v in pairs(state.spell_cds) do
      cds[k] = v
    end
    return {
      gcd_until = state.gcd_until,
      casting_until = state.casting_until,
      channeling_until = state.channeling_until,
      channel_spell_id = state.channel_spell_id,
      channel_target_key = state.channel_target_key,
      spell_cds = cds,
      cancellations = state.cancellations,
      total_executed = state.total_executed,
      seq = state.seq,
    }
  end

  function b:get_log()
    return casts:to_array()
  end

  function b:reset()
    state.gcd_until = 0
    state.casting_until = 0
    state.channeling_until = 0
    state.channel_spell_id = 0
    state.channel_target_key = ""
    clear_table(state.spell_cds)
    state.cd_count = 0
    state.cancellations = 0
    state.total_executed = 0
    state.seq = 0
    state.last_now = 0
    casts:clear()
    return true
  end

  return b
end

--- Live Project Sylvanas backend (priority: spell_queue -> izi_sdk -> core.input).
function M.create_live_backend(opts)
  opts = type(opts) == "table" and opts or {}
  local probe = opts.probe or ExecutionAPI.probe(opts)
  local preferred = tostring(opts.preferred or "auto")

  local b = {
    name = "live",
    is_live = true,
    _probe = probe,
    _preferred = preferred,
  }

  function b:set_preferred(pref)
    self._preferred = tostring(pref or "auto")
  end

  function b:refresh_probe(new_opts)
    self._probe = ExecutionAPI.probe(new_opts or opts)
    return self._probe
  end

  function b:get_caps()
    return Util.shallow_copy(self._probe.caps)
  end

  function b:available()
    local caps = self._probe and self._probe.caps
    if type(caps) ~= "table" then
      return false
    end
    return caps.spell_queue_target == true
      or caps.spell_queue_position == true
      or caps.izi_sdk == true
      or caps.core_cast_target == true
      or caps.core_cast_position == true
  end

  function b:execute(req, _now, pref_override)
    local refs = self._probe and self._probe.refs or {}
    local caps = self._probe and self._probe.caps or {}
    local pref = tostring(pref_override or self._preferred or "auto")
    if pref == "manual" or pref == "simulated" then
      pref = "auto"
    end

    if type(req) ~= "table" then
      return {
        ok = false,
        executed = false,
        status = "invalid_request",
        transport = "live",
        detail = "Live request must be a table.",
      }
    end

    local sid = req.spell_id
    local c = refs.core
    if ExecutionAPI.is_secret(sid, c) or ExecutionAPI.is_secret(req.target, c) or ExecutionAPI.is_secret(req.pos, c) then
      return {
        ok = false,
        executed = false,
        status = "secret_value_blocked",
        transport = "live",
        detail = "Blocked dispatch containing WoW secret value.",
      }
    end

    local cast_type = req.cast_type or "target"
    local prio = req.emergency and 1 or 2
    local reason_msg = tostring(req.reason_code or req.action_id or "heal")

    local try_order
    if pref == "spell_queue" then
      try_order = { "spell_queue" }
    elseif pref == "izi_sdk" then
      try_order = { "izi_sdk" }
    elseif pref == "core_input" then
      try_order = { "core_input" }
    else
      try_order = { "spell_queue", "izi_sdk", "core_input" }
    end

    local last_err = "backend_unavailable"
    for i = 1, #try_order do
      local tname = try_order[i]
      if cast_type == "position" then
        if tname == "spell_queue" and caps.spell_queue_position then
          local ok, err = ExecutionAPI.queue_spell_position(refs, sid, req.pos, prio, reason_msg)
          if ok then
            return { ok = true, executed = true, status = "live_dispatched", transport = "spell_queue", detail = "Queued position spell." }
          end
          last_err = err or "transport_error"
        elseif tname == "core_input" and caps.core_cast_position then
          local ok, err = ExecutionAPI.cast_position_spell(refs, sid, req.pos)
          if ok then
            return { ok = true, executed = true, status = "live_dispatched", transport = "core_input", detail = "Dispatched position spell." }
          end
          last_err = err or "transport_error"
        end
      else
        if tname == "spell_queue" and caps.spell_queue_target then
          local ok, err = ExecutionAPI.queue_spell_target(refs, sid, req.target, prio, reason_msg)
          if ok then
            return { ok = true, executed = true, status = "live_dispatched", transport = "spell_queue", detail = "Queued target spell." }
          end
          last_err = err or "transport_error"
        elseif tname == "izi_sdk" and caps.izi_sdk then
          local ok, err = ExecutionAPI.izi_cast_safe(refs, sid, req.target, reason_msg, req.izi_opts)
          if ok then
            return { ok = true, executed = true, status = "live_dispatched", transport = "izi_sdk", detail = "Dispatched via izi_sdk:cast_safe." }
          end
          last_err = err or "transport_error"
        elseif tname == "core_input" and caps.core_cast_target then
          local ok, err = ExecutionAPI.cast_target_spell(refs, sid, req.target)
          if ok then
            return { ok = true, executed = true, status = "live_dispatched", transport = "core_input", detail = "Dispatched via core.input.cast_target_spell." }
          end
          last_err = err or "transport_error"
        end
      end
      if last_err == "secret_value_blocked" then
        return {
          ok = false,
          executed = false,
          status = "secret_value_blocked",
          transport = tname,
          detail = "Blocked dispatch containing WoW secret value.",
        }
      end
    end

    local status = (last_err == "transport_error" or last_err == "transport_rejected")
      and last_err or "backend_unavailable"
    return {
      ok = false,
      executed = false,
      status = status,
      transport = "live",
      detail = "Live execution could not dispatch (" .. tostring(last_err) .. ").",
    }
  end

  function b:cancel_channel(_now, reason)
    local refs = self._probe and self._probe.refs or {}
    local caps = self._probe and self._probe.caps or {}
    if not caps.core_cancel_spells then
      return { ok = false, cancelled = false, status = "backend_unavailable" }
    end
    local ok, err = ExecutionAPI.cancel_spells(refs)
    if ok then
      return { ok = true, cancelled = true, status = "live_channel_cancelled", reason = tostring(reason or "emergency") }
    end
    return { ok = false, cancelled = false, status = err or "transport_error" }
  end

  function b:reset()
    return true
  end

  return b
end

return M
