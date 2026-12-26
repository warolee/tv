--[[ SylvanasHealingSuite — core/runtime_manager.lua
     Central 10-layer Runtime Orchestrator (H-12).
     Coordinates API acquisition, CombatState, GroupState, EncounterState,
     HealthAnalysis, ManaModel, CooldownAnalysis, PredictionEngine,
     Mistweaver (Contract v3), RecommendationEngine, Profiles, DrawEngine,
     and Telemetry with decoupled analysis/draw intervals and fault isolation.

     SAFETY INVARIANT:
       Strictly informational / manual-control only. Zero cast execution.
       Drawing failures are isolated in pcall and NEVER clear or interrupt
       analytical recommendations. Analysis errors replace `last_rec` with
       fail-safe `RUNTIME_ERROR` so stale advice is never displayed.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util               = require("core/util")
local Config             = require("core/config")
local Persistence        = require("core/persistence")
local SpecRegistry       = require("core/spec_registry")
local Profiler           = require("core/profiler")
local APICapabilities    = require("core/api_capabilities")
local Specs              = require("specs/init")

local CombatState        = require("engine/combat_state")
local GroupState         = require("engine/group_state")
local EncounterState     = require("engine/encounter_state")
local EncounterIntel     = require("engine/encounter_intelligence")
local HealthAnalysis     = require("engine/health_analysis")
local ManaModel          = require("engine/mana_model")
local CooldownAnalysis   = require("engine/cooldown_analysis")
local PredictionEngine   = require("engine/prediction_engine")
local RecommendationEngine = require("engine/recommendation_engine")

local EncounterSchema    = require("drawing/encounter_schema")
local DrawEngine         = require("drawing/draw_engine")
local S2Encounters       = require("data/encounters_midnight_s2")
local S3Encounters       = require("data/encounters_midnight_s3_ptr")

local ProfileManager     = require("profiles/profile_manager")
local Telemetry          = require("telemetry/telemetry")
local ExecutionEngine    = require("execution/execution_engine")

local M = {}

local function fallback_clock_sec()
  if type(os) == "table" and type(os.clock) == "function" then
    return os.clock()
  end
  return 0
end

local function safe_now_sec(adapter)
  if adapter ~= nil and type(adapter.now) == "function" then
    local ok, v = pcall(adapter.now, adapter)
    if ok and type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
      return v
    end
  end
  return fallback_clock_sec()
end

local function safe_now_us(adapter)
  if adapter ~= nil and type(adapter.now_us) == "function" then
    local ok, v = pcall(adapter.now_us, adapter)
    if ok and type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
      return v
    end
  end
  return fallback_clock_sec() * 1e6
end

local function make_fail_safe_rec(action_id, reason_code, reason_text)
  return {
    manual_control = true,
    action_id = action_id,
    spell_id = 0,
    spell_name = "",
    category = "idle",
    target = nil,
    target_name = "",
    reason_code = reason_code,
    reason = reason_text,
    confidence = 0,
    uncertainty = 1,
    confidence_band = "very_low",
    unknown_factors = { reason_code },
    alternatives_rejected = {},
    encounter_overrides = {},
    horizon_impact = {},
    eval_time_us = 0,
  }
end

local function compile_encounter_libs()
  local merged = {}
  local raw_s2 = (type(S2Encounters) == "table" and (S2Encounters.encounters or S2Encounters)) or {}
  local raw_s3 = (type(S3Encounters) == "table" and (S3Encounters.encounters or S3Encounters)) or {}
  for i = 1, #raw_s2 do merged[#merged + 1] = raw_s2[i] end
  for i = 1, #raw_s3 do merged[#merged + 1] = raw_s3[i] end
  local ok_lib, compiled = pcall(EncounterSchema.compile_library, merged)
  if ok_lib and type(compiled) == "table" then
    return compiled
  end
  return nil
end

local function register_encounter_defs(encounter_state, defs, skip_experimental)
  if type(defs) ~= "table" or type(encounter_state.register_encounter) ~= "function" then
    return
  end
  local arr = defs.encounters or defs
  for i = 1, #arr do
    local d = arr[i]
    if type(d) == "table" and (not skip_experimental or (d.experimental ~= true and d.season ~= "season3")) then
      pcall(encounter_state.register_encounter, encounter_state, d)
    end
  end
end

local function has_interval_elapsed(last_sec, now_sec, interval_ms)
  if interval_ms <= 0 or last_sec == nil then
    return true
  end
  local dt = now_sec - last_sec
  if dt < 0 then
    -- Backward clock jump: re-run immediately rather than stalling indefinitely
    return true
  end
  return (dt * 1000) >= interval_ms
end

function M.new(adapter, opts)
  opts = type(opts) == "table" and opts or {}

  local cfg = opts.config or Config.new()
  local persistence = opts.persistence or Persistence.new(adapter, cfg)
  if not opts.config and not opts.skip_load then
    pcall(persistence.load, persistence)
  end
  -- Enforce manual-control invariant even if a caller injected a tampered table
  cfg.manualControlOnly = true

  local registry = opts.registry or SpecRegistry.new()
  if type(Specs) == "table" and type(Specs.register_all) == "function" then
    pcall(Specs.register_all, registry, adapter)
  end

  local profiler = opts.profiler or Profiler.new(256)
  local combat_state = CombatState.new(adapter)
  local group_state = GroupState.new(adapter)
  local encounter_state = EncounterState.new(adapter)
  local encounter_intel = EncounterIntel.new()
  local health_analysis = HealthAnalysis.new()
  local mana_model = ManaModel.new()
  local cooldown_analysis = CooldownAnalysis.new()
  local prediction_engine = PredictionEngine.new()
  local recommendation_engine = RecommendationEngine.new()
  local profile_manager = ProfileManager.new()
  local telemetry = Telemetry.new(cfg)
  local execution_engine = opts.execution_engine or ExecutionEngine.new(opts.execution_opts)

  local compiled_lib = compile_encounter_libs()
  local draw_engine = DrawEngine.new(adapter, { library = compiled_lib })

  register_encounter_defs(encounter_state, S2Encounters, false)
  if Config.is_season3_active(cfg) then
    register_encounter_defs(encounter_state, S3Encounters, false)
  end
  pcall(encounter_state.bind_adapter, encounter_state, adapter)

  local rm = {
    adapter = adapter,
    config = cfg,
    persistence = persistence,
    registry = registry,
    profiler = profiler,
    combat_state = combat_state,
    group_state = group_state,
    encounter_state = encounter_state,
    encounter_intel = encounter_intel,
    health_analysis = health_analysis,
    mana_model = mana_model,
    cooldown_analysis = cooldown_analysis,
    prediction_engine = prediction_engine,
    recommendation_engine = recommendation_engine,
    draw_engine = draw_engine,
    profile_manager = profile_manager,
    telemetry = telemetry,
    execution_engine = execution_engine,
    encounter_library = compiled_lib,
    active_spec = nil,
    analysis_enabled = (cfg.runtime and cfg.runtime.enabled ~= false),
    last_rec = nil,
    last_analysis = nil,
    last_draw = nil,
    last_execution = nil,
    last_err = nil,
    on_profile_applied = opts.on_profile_applied,
    _ui_sync_fn = nil,
    _active_spec_key = nil,
    _last_analysis_at = nil,
    _last_draw_at = nil,
    _last_s3_registered = Config.is_season3_active(cfg),
    _last_draw_err_seq = 0,
    _prev_in_combat = false,
    _last_instance_id = nil,
    _last_map_id = nil,
    _unloaded = false,
    _state_rev = 0,
    _spec_ctx = {},
    _rec_ctx = {},
    _profile_ctx = {},
    _tel_ctx = {},
    _draw_ctx = {},
    _bundle = {},
  }

  local function sync_season_encounters()
    local s3 = Config.is_season3_active(rm.config)
    if s3 ~= rm._last_s3_registered then
      rm._last_s3_registered = s3
      if rm.encounter_state and type(rm.encounter_state.clear_encounters) == "function" then
        rm.encounter_state:clear_encounters()
      end
      register_encounter_defs(rm.encounter_state, S2Encounters, false)
      if s3 then
        register_encounter_defs(rm.encounter_state, S3Encounters, false)
      end
    end
  end

  local function resolve_active_spec()
    local me = rm.adapter and rm.adapter.get_local_player and Util.safe_method(rm.adapter, "get_local_player", nil) or nil
    local cid = me and rm.adapter.get_class_id and Util.safe_method1(rm.adapter, "get_class_id", me, nil) or nil
    local sid = me and rm.adapter.get_specialization_id and Util.safe_method1(rm.adapter, "get_specialization_id", me, nil) or nil
    local spec = nil
    if cid ~= nil and sid ~= nil then
      spec = rm.registry:resolve(cid, sid)
    end
    local key = spec and (spec.id or spec.key) or nil
    if key ~= rm._active_spec_key then
      rm._active_spec_key = key
      rm.active_spec = spec
      rm.registry:set_active(spec)
      local hooks = spec and spec.combat_state_hooks or nil
      if rm.combat_state and rm.combat_state.set_spec_hooks then
        rm.combat_state:set_spec_hooks(hooks)
      end
      if rm.draw_engine and type(rm.draw_engine.clear) == "function" then
        rm.draw_engine:clear()
      end
    end
    return spec
  end

  resolve_active_spec()

  function rm:set_ui_sync(fn)
    self._ui_sync_fn = (type(fn) == "function") and fn or nil
  end

  function rm:degraded_capabilities(force_refresh)
    if self.adapter and type(self.adapter.degraded_capabilities) == "function" then
      local ok, res = pcall(self.adapter.degraded_capabilities, self.adapter, force_refresh)
      if ok and type(res) == "table" then
        return res
      end
    end
    return {}
  end

  function rm:apply_profile(name)
    local ok, err = Config.apply_profile(self.config, name)
    if not ok then
      return false, err
    end
    if self.profile_manager and self.profile_manager.set_override then
      self.profile_manager:set_override(name)
    end
    if self.persistence and self.persistence.mark_dirty and self.adapter and self.adapter.now then
      pcall(self.persistence.mark_dirty, self.persistence, Util.safe_method(self.adapter, "now", 0))
    end
    if type(self.on_profile_applied) == "function" then
      pcall(self.on_profile_applied, name, self.config)
    end
    return true, nil
  end

  function rm:on_spell_cast(spell_id, caster, target)
    if type(spell_id) == "table" then
      local payload = spell_id
      spell_id = payload.spell_id or payload.id
      caster = payload.caster
      target = payload.target
    end
    local t_now = safe_now_sec(self.adapter)
    if self.combat_state and self.combat_state.on_spell_cast then
      pcall(self.combat_state.on_spell_cast, self.combat_state, spell_id, caster, target)
    end
    if self.execution_engine and self.execution_engine.on_spell_cast then
      pcall(self.execution_engine.on_spell_cast, self.execution_engine, spell_id, caster, target, t_now)
    end
    if self.telemetry and self.telemetry.record_cast then
      local sname = (self.adapter and self.adapter.get_spell_name)
        and Util.safe_method1(self.adapter, "get_spell_name", spell_id, "") or ""
      local tname = (type(target) == "table" or type(target) == "userdata")
        and Util.safe_method(target, "get_name", "") or ""
      pcall(self.telemetry.record_cast, self.telemetry, spell_id, sname, tname, t_now, "callback")
    end
  end

  function rm:on_legit_spell_cast(spell_id, caster, target)
    self:on_spell_cast(spell_id, caster, target)
    if self.execution_engine and self.execution_engine.on_legit_spell_cast then
      local sid = type(spell_id) == "table" and (spell_id.spell_id or spell_id.id) or spell_id
      local t_now = safe_now_sec(self.adapter)
      pcall(self.execution_engine.on_legit_spell_cast, self.execution_engine, sid, t_now, self.config)
    end
  end

  function rm:preflight()
    local notes = {}
    local caps = {}
    if self.adapter and type(self.adapter.capabilities) == "function" then
      local ok, res = pcall(self.adapter.capabilities, self.adapter, true)
      if ok and type(res) == "table" then caps = res end
    end
    local cap_counts = APICapabilities.summary_counts()
    notes[#notes + 1] = string.format(
      "API catalog: documented=%d, verified_offline=%d, verified_live=%d, inferred=%d, optional=%d, unavailable=%d, pending_live=%d",
      cap_counts.documented or 0, cap_counts.verified_offline or 0, cap_counts.verified_live or 0,
      cap_counts.inferred or 0, cap_counts.optional or 0, cap_counts.unavailable or 0,
      cap_counts.pending_live_validation or 0
    )
    notes[#notes + 1] = string.format(
      "Healing Contract v%d | Manual Control Only: %s | Season Mode: %s",
      SpecRegistry.contract_version(),
      tostring(self.config.manualControlOnly == true),
      Config.is_season3_active(self.config) and "season3_ptr (experimental)" or "season2_live"
    )
    local specs_list = self.registry:list()
    local valid_c, invalid_c = 0, 0
    local spec_statuses = {}
    for i = 1, #specs_list do
      local entry = specs_list[i]
      local key = entry.id or entry.key
      local full_spec = (key and self.registry:get(key)) or entry
      local ok_s, errs = SpecRegistry.validate_spec(full_spec)
      spec_statuses[#spec_statuses + 1] = {
        key = entry.key or entry.id,
        valid = ok_s,
        errors = errs,
      }
      if ok_s then
        valid_c = valid_c + 1
      else
        invalid_c = invalid_c + 1
        notes[#notes + 1] = string.format("Spec invalid (%s): %s", tostring(entry.key or entry.id), table.concat(errs, "; "))
      end
    end
    notes[#notes + 1] = string.format("Specs validated: %d valid, %d invalid", valid_c, invalid_c)
    local degraded = self:degraded_capabilities()
    if #degraded > 0 then
      local names = {}
      for i = 1, #degraded do
        local d = degraded[i]
        if type(d) == "table" then
          names[#names + 1] = tostring(d.capability or d.name or "unknown")
        else
          names[#names + 1] = tostring(d)
        end
      end
      notes[#notes + 1] = "Degraded capabilities: " .. table.concat(names, ", ")
    end
    return notes, caps, {
      contract_version = SpecRegistry.contract_version(),
      specs = spec_statuses,
      valid_specs = valid_c,
      invalid_specs = invalid_c,
      degraded_capabilities = degraded,
      api_catalog_counts = cap_counts,
      manual_control_only = true,
    }
  end

  local function run_analysis_inner(self)
    self.config.manualControlOnly = true
    sync_season_encounters()
    local active_spec = resolve_active_spec()
    local cfg = self.config

    -- Fetch enemies once per tick and share between CombatState and EncounterState
    local me = self.adapter and Util.safe_method(self.adapter, "get_local_player", nil) or nil
    local ppos = me and Util.safe_method(me, "get_position", nil) or nil
    local enemies = nil
    if self.adapter and type(self.adapter.get_enemy_list_around) == "function" and ppos ~= nil then
      local ok_e, elist = pcall(self.adapter.get_enemy_list_around, self.adapter, ppos, cfg.runtime.scanRange or 60, false, false)
      if ok_e and type(elist) == "table" then
        enemies = elist
      end
    end

    local combat = self.combat_state:capture(cfg, self.adapter, enemies)
    local now = combat.now or Util.safe_method(self.adapter, "now", 0)

    -- Zoning cleanup: reset encounter timers and transient visuals when instance/map changes
    local cur_inst_id, cur_map_id = nil, nil
    if self.adapter and type(self.adapter.get_instance_context) == "function" then
      local ok_ic, ic = pcall(self.adapter.get_instance_context, self.adapter)
      if ok_ic and type(ic) == "table" then
        cur_inst_id = ic.instance_id
        cur_map_id = ic.map_id
      end
    end
    if cur_inst_id == nil and self.adapter and self.adapter.get_instance_id then
      cur_inst_id = Util.safe_method(self.adapter, "get_instance_id", nil)
    end
    if cur_map_id == nil and self.adapter and self.adapter.get_map_id then
      cur_map_id = Util.safe_method(self.adapter, "get_map_id", nil)
    end
    if (self._last_instance_id ~= nil and cur_inst_id ~= nil and cur_inst_id ~= self._last_instance_id)
        or (self._last_map_id ~= nil and cur_map_id ~= nil and cur_map_id ~= self._last_map_id) then
      if self.encounter_intel and type(self.encounter_intel.on_encounter_end) == "function" then
        self.encounter_intel:on_encounter_end(now, "zone_change")
        if self.telemetry and self.telemetry.record_encounter_history then
          local sum = self.encounter_intel:post_combat_summary()
          if sum then pcall(self.telemetry.record_encounter_history, self.telemetry, sum) end
        end
      end
      if self.encounter_state and type(self.encounter_state.on_encounter_end) == "function" then
        self.encounter_state:on_encounter_end()
      end
      if self.draw_engine and type(self.draw_engine.clear) == "function" then
        self.draw_engine:clear()
      end
    end
    if cur_inst_id ~= nil then self._last_instance_id = cur_inst_id end
    if cur_map_id ~= nil then self._last_map_id = cur_map_id end

    if combat.in_combat ~= self._prev_in_combat then
      local was_in_combat = self._prev_in_combat
      self._prev_in_combat = combat.in_combat == true
      self.mana_model:on_combat_change(self._prev_in_combat, now)
      self.health_analysis:on_combat_change(self._prev_in_combat, now)
      self.cooldown_analysis:on_combat_change(self._prev_in_combat, now)
      if was_in_combat and not self._prev_in_combat then
        if self.encounter_intel and type(self.encounter_intel.on_encounter_end) == "function" then
          self.encounter_intel:on_encounter_end(now, "combat_end")
          if self.telemetry and self.telemetry.record_encounter_history then
            local sum = self.encounter_intel:post_combat_summary()
            if sum then pcall(self.telemetry.record_encounter_history, self.telemetry, sum) end
          end
        end
        if self.encounter_state and type(self.encounter_state.on_encounter_end) == "function" then
          self.encounter_state:on_encounter_end()
        end
        if self.draw_engine and type(self.draw_engine.clear) == "function" then
          self.draw_engine:clear()
        end
      end
    end

    local roster = self.group_state:scan(cfg, active_spec, self.adapter, self.combat_state)
    local encounter = self.encounter_state:update(cfg, self.adapter, combat.pos or ppos, enemies)
    local health = self.health_analysis:analyze(roster, combat, encounter, cfg)
    local expected_rem = (type(encounter) == "table" and encounter.estimated_remaining_sec) or nil
    local mana = self.mana_model:update(combat, cfg, active_spec, self.adapter, expected_rem)
    local cooldowns = self.cooldown_analysis:evaluate(combat, encounter, active_spec, cfg, self.adapter)
    local encounter_intel = nil
    if self.encounter_intel and type(self.encounter_intel.process) == "function" then
      local ok_ei, ei = pcall(self.encounter_intel.process, self.encounter_intel, encounter, cooldowns, roster, combat, cfg, now)
      if ok_ei and type(ei) == "table" then
        encounter_intel = ei
        if type(encounter) == "table" then
          encounter.cooldown_plan = ei.cooldown_plan
          encounter.cooldown_gaps_count = ei.cooldown_gaps_count
          encounter.pre_ramp_active = ei.pre_ramp_active
          encounter.deduped_count = ei.deduped_count
          encounter.intel = ei
        end
      end
    end
    local prediction = self.prediction_engine:predict(roster, health, mana, encounter, cfg)

    local spec_ctx = self._spec_ctx
    spec_ctx.adapter = self.adapter
    spec_ctx.combat_state = self.combat_state
    spec_ctx.combat = combat
    spec_ctx.roster = roster
    spec_ctx.group_state = self.group_state
    spec_ctx.encounter = encounter
    spec_ctx.health = health
    spec_ctx.mana = mana
    spec_ctx.cooldowns = cooldowns
    spec_ctx.prediction = prediction
    spec_ctx.cfg = cfg
    spec_ctx.now = now
    spec_ctx.spec_diag = nil

    local spec_diag = nil
    if active_spec and type(active_spec.analyze) == "function" then
      local ok_a, res_a = pcall(active_spec.analyze, spec_ctx)
      if ok_a and type(res_a) == "table" then
        spec_diag = res_a
      end
    end
    spec_ctx.spec_diag = spec_diag

    local rec_ctx = self._rec_ctx
    rec_ctx.active_spec = active_spec
    rec_ctx.combat = combat
    rec_ctx.combat_state = self.combat_state
    rec_ctx.roster = roster
    rec_ctx.encounter = encounter
    rec_ctx.health = health
    rec_ctx.mana = mana
    rec_ctx.cooldowns = cooldowns
    rec_ctx.prediction = prediction
    rec_ctx.spec_diag = spec_diag
    rec_ctx.cfg = cfg
    rec_ctx.adapter = self.adapter
    rec_ctx.now = now

    local rec = self.recommendation_engine:synthesize(rec_ctx)
    rec.manual_control = true
    if rec.generated_at == nil then
      rec.generated_at = now
    end

    local profile_ctx = self._profile_ctx
    profile_ctx.adapter = self.adapter
    profile_ctx.combat = combat
    profile_ctx.roster = roster
    profile_ctx.encounter = encounter
    profile_ctx.health = health
    profile_ctx.mana = mana
    profile_ctx.cooldowns = cooldowns
    profile_ctx.prediction = prediction
    profile_ctx.spec_diag = spec_diag
    profile_ctx.rec = rec
    profile_ctx.now = now

    local profile_report = self.profile_manager:evaluate(profile_ctx, cfg)

    local bundle = self._bundle
    bundle.combat = combat
    bundle.roster = roster
    bundle.encounter = encounter
    bundle.encounter_intel = encounter_intel
    bundle.health = health
    bundle.mana = mana
    bundle.cooldowns = cooldowns
    bundle.prediction = prediction
    bundle.profile_report = profile_report
    bundle.spec_diag = spec_diag
    bundle.rec = rec
    bundle.active_spec = active_spec
    bundle.now = now
    bundle.execution = nil

    if self.execution_engine and type(self.execution_engine.evaluate_and_execute) == "function" then
      local ok_ex, ex_res = pcall(self.execution_engine.evaluate_and_execute, self.execution_engine, rec, bundle, cfg, self.adapter, now)
      if ok_ex and type(ex_res) == "table" then
        bundle.execution = ex_res
      end
    end

    return bundle
  end

  function rm:tick_analysis(force)
    if self._unloaded then
      local unl = make_fail_safe_rec("suite_unloaded", "SUITE_UNLOADED", "Healing suite has been unloaded.")
      self.last_rec = unl
      self.last_analysis = nil
      self.last_execution = nil
      return unl
    end
    if self._ui_sync_fn then
      pcall(self._ui_sync_fn)
    end
    local cfg = self.config
    local enabled = (cfg.runtime and cfg.runtime.enabled ~= false) and (self.analysis_enabled ~= false)
    if not enabled then
      local dis = make_fail_safe_rec("suite_disabled", "SUITE_DISABLED", "Healing suite analysis is disabled.")
      self.last_rec = dis
      self.last_analysis = nil
      self.last_execution = nil
      self.last_err = nil
      return dis
    end

    local now = safe_now_sec(self.adapter)
    local interval_ms = Util.safe_num(cfg.runtime and cfg.runtime.analysisIntervalMs, 50)
    if not force and not has_interval_elapsed(self._last_analysis_at, now, interval_ms) then
      return self.last_rec
    end
    self._last_analysis_at = now

    local t0 = safe_now_us(self.adapter)
    local ok, bundle_or_err = pcall(run_analysis_inner, self)
    local elapsed_us = math.max(0, safe_now_us(self.adapter) - t0)
    self.profiler:record("analysis", elapsed_us)

    if not ok then
      local err_msg = tostring(bundle_or_err)
      self.last_err = err_msg
      local err_rec = make_fail_safe_rec("runtime_error", "RUNTIME_ERROR", "Analysis error: " .. err_msg)
      self.last_rec = err_rec
      self.last_analysis = nil
      self.last_execution = nil
      if self.telemetry and self.telemetry.record_api_failure then
        pcall(self.telemetry.record_api_failure, self.telemetry, "runtime_analysis", err_msg, now)
      end
      if self.adapter and self.adapter.log_error then
        local a = self.adapter
        Util.throttle_error("runtime_analysis", err_msg, {
          now = function() return now end,
          throttle = 5.0,
          warn = function(m) pcall(a.log_error, a, m) end,
        })
      end
      return err_rec
    end

    self._state_rev = self._state_rev + 1
    self.last_err = nil
    bundle_or_err.rec.eval_time_us = elapsed_us
    self.last_analysis = bundle_or_err
    self.last_rec = bundle_or_err.rec
    self.last_execution = bundle_or_err.execution

    if self.telemetry and self.telemetry.record then
      local tel_ctx = self._tel_ctx
      tel_ctx.t = bundle_or_err.now
      tel_ctx.cfg = cfg
      tel_ctx.combat = bundle_or_err.combat
      tel_ctx.roster = bundle_or_err.roster
      tel_ctx.health = bundle_or_err.health
      tel_ctx.mana = bundle_or_err.mana
      tel_ctx.cooldowns = bundle_or_err.cooldowns
      tel_ctx.encounter = bundle_or_err.encounter
      tel_ctx.prediction = bundle_or_err.prediction
      tel_ctx.rec = bundle_or_err.rec
      tel_ctx.active_spec = bundle_or_err.active_spec
      tel_ctx.analysis_us = elapsed_us
      tel_ctx.execution = bundle_or_err.execution
      pcall(self.telemetry.record, self.telemetry, tel_ctx)
    end
    if bundle_or_err.execution and self.telemetry and self.telemetry.record_execution then
      pcall(self.telemetry.record_execution, self.telemetry, bundle_or_err.execution)
    end

    if self.persistence and self.persistence.maybe_flush then
      pcall(self.persistence.maybe_flush, self.persistence, bundle_or_err.now)
    end

    return bundle_or_err.rec
  end

  function rm:tick_draw(force)
    if self._unloaded then
      return { ok = true, skipped = true, reason = "unloaded" }
    end
    local cfg = self.config
    if not (cfg.drawing and cfg.drawing.enabled == true) then
      return { ok = true, skipped = true, reason = "drawing_disabled" }
    end
    local a = self.last_analysis
    if a ~= nil then
      if a.active_spec == nil then
        if self.draw_engine and type(self.draw_engine.clear) == "function" then
          self.draw_engine:clear()
        end
        return { ok = true, skipped = true, reason = "inactive_spec" }
      end
      if a.combat and (a.combat.dead == true or a.combat.ghost == true) then
        if self.draw_engine and type(self.draw_engine.clear) == "function" then
          self.draw_engine:clear()
        end
        return { ok = true, skipped = true, reason = "player_dead" }
      end
    end
    local now = safe_now_sec(self.adapter)
    local interval_ms = Util.safe_num(cfg.runtime and cfg.runtime.drawIntervalMs, 33)
    if not force and not has_interval_elapsed(self._last_draw_at, now, interval_ms) then
      return self.last_draw
    end
    self._last_draw_at = now

    local draw_ctx = self._draw_ctx
    draw_ctx.now = now
    draw_ctx.state_rev = self._state_rev
    draw_ctx.roster = a and a.roster or nil
    draw_ctx.timers = a and a.encounter and a.encounter.timers or nil
    draw_ctx.damage_timeline = a and a.encounter and a.encounter.damage_timeline or nil
    draw_ctx.encounter_id = a and a.encounter and a.encounter.encounter_id or nil
    draw_ctx.instance_name = a and a.encounter and a.encounter.instance_name or nil
    draw_ctx.encounter = a and a.encounter or nil
    draw_ctx.encounter_intel = a and a.encounter_intel or nil
    draw_ctx.cooldowns = a and a.cooldowns or nil
    draw_ctx.mana = a and a.mana or nil
    draw_ctx.health = a and a.health or nil
    draw_ctx.prediction = a and a.prediction or nil
    draw_ctx.execution = a and a.execution or nil
    draw_ctx.spec_diag = a and a.spec_diag or nil
    draw_ctx.player_pos = a and a.combat and a.combat.pos or nil
    draw_ctx.player = a and a.combat and a.combat.player or nil
    draw_ctx.cfg = cfg

    local t0 = safe_now_us(self.adapter)
    local ok, res = pcall(self.draw_engine.render, self.draw_engine, draw_ctx, cfg)
    local elapsed_us = math.max(0, safe_now_us(self.adapter) - t0)
    self.profiler:record("draw", elapsed_us)

    if self.telemetry and self.telemetry.record_latency then
      pcall(self.telemetry.record_latency, self.telemetry, "draw", elapsed_us)
    end

    if not ok then
      local err_msg = tostring(res)
      self.last_draw = { ok = false, err = err_msg, elapsed_us = elapsed_us }
      if self.telemetry and self.telemetry.record_draw_failure then
        pcall(self.telemetry.record_draw_failure, self.telemetry, "draw_engine", err_msg, now)
      end
      return self.last_draw
    end

    if type(res) == "table" and res.ok == false and res.err ~= nil then
      if self.telemetry and self.telemetry.record_draw_failure then
        pcall(self.telemetry.record_draw_failure, self.telemetry, "draw_engine", tostring(res.err), now)
      end
    end
    if type(res) == "table" then
      res.elapsed_us = elapsed_us
    end
    self.last_draw = res
    return res
  end

  function rm:tick(force)
    local rec = self:tick_analysis(force)
    local drw = self:tick_draw(force)
    return rec, drw
  end

  function rm:on_unload()
    self._unloaded = true
    if self.execution_engine and type(self.execution_engine.on_unload) == "function" then
      pcall(self.execution_engine.on_unload, self.execution_engine)
    end
    if self.persistence and self.persistence.flush_now then
      pcall(self.persistence.flush_now, self.persistence)
    end
    if self.adapter and type(self.adapter.unregister_addon_bridges) == "function" then
      pcall(self.adapter.unregister_addon_bridges, self.adapter)
    end
    if self.encounter_intel and type(self.encounter_intel.reset) == "function" then
      pcall(self.encounter_intel.reset, self.encounter_intel)
    end
    if self.encounter_state and type(self.encounter_state.reset) == "function" then
      pcall(self.encounter_state.reset, self.encounter_state)
    end
    if self.draw_engine and type(self.draw_engine.clear) == "function" then
      pcall(self.draw_engine.clear, self.draw_engine)
    end
    self.last_analysis = nil
    self.last_execution = nil
    self.last_rec = make_fail_safe_rec("suite_unloaded", "SUITE_UNLOADED", "Healing suite has been unloaded.")
    self.last_draw = { ok = true, skipped = true, reason = "unloaded" }
  end

  return rm
end

return M
