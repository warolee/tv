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
local Assassination   = require("specs/rogue/assassination")

local M = {}

function M.new(adapter, initial_cfg)
  local cfg = Config.new(initial_cfg)
  local persist = Persistence.new(adapter, cfg)
  persist:load()

  local registry = ClassRegistry.new()
  local class_ids = adapter:class_ids()
  local spec_enum = adapter:spec_enum()
  local assa_spec_id = 1
  if spec_enum and spec_enum.get_spec_id_from_enum and spec_enum.spec_enum and spec_enum.spec_enum.ASSASSINATION_ROGUE then
    local ok, id = pcall(spec_enum.get_spec_id_from_enum, spec_enum.spec_enum.ASSASSINATION_ROGUE)
    if ok and type(id) == "number" and id > 0 then assa_spec_id = id end
  end

  registry:register({
    key = "rogue_assassination",
    class_id = class_ids.ROGUE or 4,
    spec_id = assa_spec_id,
    spec_name = "Assassination Rogue",
    role = "dps",
    watched_cooldowns = Assassination.watched_cooldowns,
    count_active_bleeds = Assassination.count_active_bleeds,
    has_venomous_wounds = true,
    recommend = Assassination.recommend,
  })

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

  function rm:preflight()
    local caps = adapter:capabilities()
    local notes = {}
    if not caps.object_manager then notes[#notes + 1] = "object_manager missing (idle)" end
    if not caps.spell_book then notes[#notes + 1] = "spell_book missing" end
    if not caps.health_prediction then notes[#notes + 1] = "health_prediction optional module absent (HP% defensive fallback active)" end
    if not caps.izi_sdk then notes[#notes + 1] = "izi_sdk absent (Core API fallback active)" end
    notes[#notes + 1] = string.format("Bridges: DBM=%s, BigWigs=%s", tostring(caps.dbm), tostring(caps.bigwigs))
    return notes, caps
  end

  function rm:on_spell_cast(spell_id, caster, target)
    Util.try("RuntimeManager.on_spell_cast", function()
      combat_state:on_spell_cast(spell_id, caster, target)
      local me = adapter:get_local_player()
      if me and caster == me and spell_id and spell_id > 0 then
        local sname = adapter:get_spell_name(spell_id) or tostring(spell_id)
        telemetry:record_player_cast(spell_id, sname, adapter:now())
      end
    end, err_ctx)
  end

  function rm:execute_recommendation(rec, snap)
    if not rec or rec.category == "wait" or rec.category == "pool" then
      return false
    end
    local now = snap and snap.now or adapter:now()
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
    local res_rec
    Util.try("RuntimeManager.tick", function()
      persist:try_flush()
      if cfg.runtime.enabled == false then
        return
      end
      local now = adapter:now()
      local throttle_sec = (cfg.runtime.tickThrottleMs or 0) / 1000
      if throttle_sec > 0 and now < self._next_eval_at then
        res_rec = self.last_rec
        return
      end
      if throttle_sec > 0 then
        self._next_eval_at = now + throttle_sec
      end

      local snap = combat_state:capture(cfg)
      local rec, ctx = rotation:evaluate(cfg, snap)
      self.last_snap = snap
      self.last_rec = rec
      self.last_ctx = ctx
      telemetry:record_tick(snap, rec, ctx)

      if cfg.runtime.executionMode == "assist" and self.assist_active and rec then
        self:execute_recommendation(rec, snap)
      end
      res_rec = rec
    end, err_ctx)
    return res_rec or self.last_rec
  end

  function rm:on_unload()
    persist:flush_now()
  end

  return rm
end

return M
