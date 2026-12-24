--[[ SylvanasDPSSuite — core/runtime_manager.lua
     Runtime Manager: owns subsystem lifecycle, single-tick orchestration,
     Preflight capability auditing, optional assist cast dispatch, and unload flush. ]]

local Util            = require("core/util")
local Config          = require("core/config")
local Persistence     = require("core/persistence")
local ClassRegistry   = require("core/class_registry")
local CombatState     = require("engine/combat_state")
local TargetEval      = require("engine/target_eval")
local ResourcePred    = require("engine/resource_pred")
local CooldownMgr     = require("engine/cooldown_mgr")
local Movement        = require("engine/movement")
local EncounterEngine = require("engine/encounter_engine")
local DefensiveEngine = require("engine/defensive_engine")
local InterruptEngine = require("engine/interrupt_engine")
local PredictiveEngine= require("engine/predictive_engine")
local RotationEngine  = require("engine/rotation_engine")
local Telemetry       = require("telemetry/telemetry")
local Specs           = require("specs/init")

local M = {}

local function resolve_hook_table(hook)
  if type(hook) == "function" then
    return hook()
  elseif type(hook) == "table" then
    return hook
  end
  return nil
end

function M.new(adapter, initial_cfg)
  local cfg = Config.new(initial_cfg)
  local persist = Persistence.new(adapter, cfg)
  persist:load()

  local registry = ClassRegistry.new()
  Specs.register_all(registry, adapter)

  local combat_state = CombatState.new(adapter)
  local target_eval  = TargetEval.new(adapter)
  local resource_pred= ResourcePred.new()
  local cooldown_mgr = CooldownMgr.new(adapter)
  local movement     = Movement.new(adapter)
  local encounter    = EncounterEngine.new(adapter)
  local defensive    = DefensiveEngine.new(adapter)
  local interrupt    = InterruptEngine.new(adapter)
  local predictive   = PredictiveEngine.new()
  local telemetry    = Telemetry.new(cfg)

  -- Prime CombatState spec hooks immediately if the current player spec is already known
  if combat_state and type(combat_state.set_spec_hooks) == "function" then
    local me = adapter:get_local_player()
    if me and type(me.get_class) == "function" then
      local ok_c, cid = pcall(me.get_class, me)
      local sid = adapter:get_specialization_id(me)
      if ok_c and type(cid) == "number" and type(sid) == "number" then
        local init_spec = registry:resolve(cid, sid)
        combat_state:set_spec_hooks(init_spec and init_spec.combat_state_hooks or nil)
      end
    end
  end

  local rotation = RotationEngine.new({
    adapter = adapter,
    combat_state = combat_state,
    target_eval = target_eval,
    resource_pred = resource_pred,
    cooldown_mgr = cooldown_mgr,
    movement = movement,
    encounter = encounter,
    defensive = defensive,
    interrupt = interrupt,
    predictive = predictive,
    registry = registry,
  })

  local function make_system_idle(reason_code, reason)
    return {
      action_id = "wait",
      spell_id = 0,
      spell_name = "Wait",
      category = "wait",
      target = nil,
      reason_code = reason_code,
      reason = reason,
      confidence = 1.0,
      alternatives_rejected = {},
      encounter_overrides = {},
      unsupported_expressions = {},
      eval_time_us = 0,
    }
  end

  local rm = {
    adapter = adapter,
    config = cfg,
    persistence = persist,
    registry = registry,
    combat_state = combat_state,
    target_eval = target_eval,
    resource_pred = resource_pred,
    cooldown_mgr = cooldown_mgr,
    movement = movement,
    encounter = encounter,
    defensive = defensive,
    interrupt = interrupt,
    predictive = predictive,
    rotation = rotation,
    telemetry = telemetry,

    last_snap = nil,
    last_rec = nil,
    last_ctx = nil,
    assist_active = false,
    _next_eval_at = 0,
    _last_eval_at = 0,
    _last_assist_cast_at = 0,
  }

  local err_ctx = {
    now = function() return adapter:now() end,
    warn = function(msg) adapter:log_warning(msg) end,
    on_error = function(label, err) telemetry:record_error(label, err, adapter:now()) end,
  }

  function rm:install()
    encounter:install_bridges()
  end

  function rm:degraded_capabilities()
    if self.adapter and type(self.adapter.degraded_capabilities) == "function" then
      local ok, list = pcall(self.adapter.degraded_capabilities, self.adapter)
      if ok and type(list) == "table" then
        return list
      end
    end
    return {}
  end

  function rm:preflight()
    local caps = adapter:capabilities()
    local notes = {}
    local contract_ver = registry:contract_version()
    local spec_list = registry:list()
    local spec_statuses = {}
    local valid_count = 0
    local invalid_count = 0

    if not caps.object_manager then notes[#notes + 1] = "object_manager missing (idle)" end
    if not caps.spell_book then notes[#notes + 1] = "spell_book missing" end
    if not caps.health_prediction then notes[#notes + 1] = "health_prediction optional module absent (HP% defensive fallback active)" end
    if not caps.izi_sdk then notes[#notes + 1] = "izi_sdk absent (Core API fallback active)" end
    notes[#notes + 1] = string.format("Bridges: DBM=%s, BigWigs=%s", tostring(caps.dbm), tostring(caps.bigwigs))
    notes[#notes + 1] = string.format("Spec contract version: v%d", contract_ver)

    for i = 1, #spec_list do
      local entry = spec_list[i]
      local spec_tbl = registry:get(entry.key)
      local ok_spec, errs = registry:validate_spec(spec_tbl)
      spec_statuses[#spec_statuses + 1] = {
        key = entry.key,
        valid = ok_spec,
        contract_version = entry.contract_version,
        errors = errs,
      }
      if ok_spec then
        valid_count = valid_count + 1
      else
        invalid_count = invalid_count + 1
        notes[#notes + 1] = string.format("Spec invalid (%s): %s", entry.key, table.concat(errs, "; "))
      end
    end
    notes[#notes + 1] = string.format("Specs validated: %d valid, %d invalid", valid_count, invalid_count)

    local degraded = self:degraded_capabilities()
    local degraded_names = {}
    if #degraded > 0 then
      for i = 1, #degraded do
        local entry = degraded[i]
        if type(entry) == "table" then
          degraded_names[#degraded_names + 1] = tostring(entry.capability or entry.name or "unknown")
        else
          degraded_names[#degraded_names + 1] = tostring(entry)
        end
      end
    else
      for k, v in pairs(degraded) do
        if v then degraded_names[#degraded_names + 1] = tostring(k) end
      end
      table.sort(degraded_names)
    end
    if #degraded_names > 0 then
      notes[#notes + 1] = "Degraded capabilities: " .. table.concat(degraded_names, ", ")
    end

    local report = {
      contract_version = contract_ver,
      specs = spec_statuses,
      valid_specs = valid_count,
      invalid_specs = invalid_count,
      degraded_capabilities = degraded,
    }
    return notes, caps, report
  end

  function rm:on_spell_cast(spell_id, caster, target)
    Util.try("RuntimeManager.on_spell_cast", function()
      combat_state:on_spell_cast(spell_id, caster, target)
      local me = adapter:get_local_player()
      if me and caster == me and spell_id and spell_id > 0 then
        local now = adapter:now()
        local sname = adapter:get_spell_name(spell_id) or tostring(spell_id)
        local in_combat = self.last_snap and self.last_snap.in_combat == true
        telemetry:record_player_cast(spell_id, sname, now, in_combat)
        local active_spec = registry:active()
        local def_kit = active_spec and resolve_hook_table(active_spec.defensive_kit) or nil
        if defensive:is_defensive_spell(spell_id, def_kit) then
          defensive:mark_used(now, cfg)
        end
      end
    end, err_ctx)
  end

  function rm:execute_recommendation(rec, snap)
    -- Hard safety boundary: assist execution requires both explicit mode and live assist activation
    if cfg.runtime.executionMode ~= "assist" or self.assist_active ~= true then
      return false
    end
    if not rec or rec.category == "wait" or rec.category == "pool" then
      return false
    end
    local now = snap and snap.now or adapter:now()
    if now < self._last_assist_cast_at then
      self._last_assist_cast_at = 0
    end
    if (now - self._last_assist_cast_at) < 0.12 then
      return false
    end
    if rec.category == "item" and rec.item_id then
      if adapter:use_item(rec.item_id) then
        self._last_assist_cast_at = now
        return true
      end
      return false
    end
    if rec.spell_id and rec.spell_id > 0 then
      local opts = rec.off_gcd and { skip_gcd = true } or nil
      if adapter:cast_spell(rec.spell_id, rec.target, rec.reason, opts) then
        self._last_assist_cast_at = now
        if rec.category == "defensive" then
          defensive:mark_used(now, cfg)
        end
        return true
      end
    end
    return false
  end

  function rm:tick()
    local res_rec = nil
    local ok, err = Util.try("RuntimeManager.tick", function()
      persist:try_flush()
      if cfg.runtime.enabled == false then
        self.last_snap = nil
        self.last_ctx = nil
        self.last_rec = make_system_idle("SUITE_DISABLED", "SylvanasDPSSuite is disabled")
        res_rec = self.last_rec
        return
      end
      local now = adapter:now()
      local throttle_sec = (cfg.runtime.tickThrottleMs or 0) / 1000
      if throttle_sec > 0 then
        if now < self._last_eval_at then
          self._next_eval_at = 0
        end
        if now < self._next_eval_at and self.last_rec then
          res_rec = self.last_rec
          return
        end
        self._next_eval_at = now + throttle_sec
      end
      self._last_eval_at = now

      local snap = combat_state:capture(cfg)
      local rec, ctx = rotation:evaluate(cfg, snap)
      self.last_snap = snap
      self.last_rec = rec
      self.last_ctx = ctx
      telemetry:record_tick(snap, rec, ctx)

      if cfg.runtime.executionMode == "assist" and self.assist_active == true and rec then
        self:execute_recommendation(rec, snap)
      end
      res_rec = rec
    end, err_ctx)

    if not ok then
      self.last_snap = nil
      self.last_ctx = nil
      self.last_rec = make_system_idle("RUNTIME_ERROR", "Tick failed: " .. tostring(err))
      return self.last_rec
    end
    return res_rec or self.last_rec
  end

  function rm:on_unload()
    persist:flush_now()
  end

  return rm
end

return M
