--[[ SylvanasDPSSuite — engine/rotation_engine.lua
     Rotation Recommendation Engine: orchestrates Interrupts, Defensives,
     Encounter overrides, PredictiveEngine, and the active Specialization
     module into a single explainable Recommendation object with rejected
     alternatives, confidence, and optional SimC APL parity metadata. ]]

local M = {}

function M.new(deps)
  local re = {
    _adapter = deps.adapter,
    _combat_state = deps.combat_state,
    _target_eval = deps.target_eval,
    _resource_pred = deps.resource_pred,
    _cooldown_mgr = deps.cooldown_mgr,
    _movement = deps.movement,
    _encounter = deps.encounter,
    _defensive = deps.defensive,
    _interrupt = deps.interrupt,
    _predictive = deps.predictive,
    _registry = deps.registry,
  }

  local function make_idle(reason_code, reason, extra)
    local rec = {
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
    }
    if extra then
      for k, v in pairs(extra) do rec[k] = v end
    end
    return rec
  end

  function re:evaluate(cfg, snap)
    local t0_us = self._adapter:now_us()
    if not snap then
      return make_idle("NO_PLAYER", "Local player unavailable (loading screen or invalid)")
    end
    if not snap.player.dismount_ready then
      return make_idle("MOUNTED_OR_DISMOUNT_GRACE", "Player mounted or within dismount grace window")
    end

    local targets = self._target_eval:evaluate(snap, cfg)
    local active_spec = self._registry:resolve(snap.player.class_id, snap.player.spec_id)
    if not active_spec then
      return make_idle("UNSUPPORTED_SPEC", string.format(
        "No registered module for class_id=%d spec_id=%d", snap.player.class_id, snap.player.spec_id
      ), { targets = targets })
    end

    local encounter = self._encounter:evaluate(snap, targets, cfg)
    local movement  = self._movement:evaluate(snap, targets, cfg)
    local watched   = active_spec.watched_cooldowns and active_spec.watched_cooldowns() or {}
    local cooldowns = self._cooldown_mgr:evaluate(snap, targets, cfg, watched)

    local active_bleeds = active_spec.count_active_bleeds and active_spec.count_active_bleeds(snap, targets, self._combat_state) or 0
    local res_pred = self._resource_pred:predict(snap, targets, cfg, {
      active_bleeds = active_bleeds,
      has_venomous_wounds = active_spec.has_venomous_wounds,
    })

    local sync_pairs = active_spec.cooldown_sync_pairs and active_spec.cooldown_sync_pairs() or nil
    local prediction = self._predictive:evaluate(snap, targets, res_pred, cooldowns, encounter, cfg, sync_pairs)

    -- Interrupt & Defensive checks (highest priority when active in combat)
    local int_kit = active_spec.interrupt_kit and active_spec.interrupt_kit() or nil
    local def_kit = active_spec.defensive_kit and active_spec.defensive_kit() or nil
    local int_rec, int_conflict = self._interrupt:evaluate(snap, targets, cfg, self._combat_state, int_kit)
    local def_rec = self._defensive:evaluate(snap, encounter, cfg, self._combat_state, def_kit)

    local ctx = {
      adapter = self._adapter,
      config = cfg,
      snap = snap,
      combat_state = self._combat_state,
      targets = targets,
      res_pred = res_pred,
      cooldowns = cooldowns,
      movement = movement,
      encounter = encounter,
      prediction = prediction,
      interrupt_conflict = int_conflict,
      telemetry_auras = active_spec.telemetry_auras and active_spec.telemetry_auras() or nil,
    }

    local rec, spec_diag = active_spec.recommend(ctx)
    local rejected = (rec and rec.alternatives_rejected) or (spec_diag and spec_diag.rejected) or {}

    -- Priority preemption: Interrupt > Urgent Defensive > Offensive Spec Recommendation
    if int_rec then
      if rec and rec.action_id ~= "wait" then
        rejected[#rejected + 1] = {
          action_id = rec.action_id,
          reason_code = "PREEMPTED_BY_INTERRUPT",
          reason = "Preempted by interrupt: " .. int_rec.reason,
        }
      end
      rec = int_rec
    elseif def_rec and snap.in_combat then
      if rec and rec.action_id ~= "wait" then
        rejected[#rejected + 1] = {
          action_id = rec.action_id,
          reason_code = "PREEMPTED_BY_DEFENSIVE",
          reason = "Preempted by defensive mitigation: " .. def_rec.reason,
        }
      end
      rec = def_rec
    elseif not rec then
      rec = make_idle("NO_VALID_ACTION", "No valid offensive or utility action available")
    end

    rec.alternatives_rejected = rejected
    rec.encounter_overrides = encounter.overrides or {}
    if int_conflict then
      rec.encounter_overrides[#rec.encounter_overrides + 1] = int_conflict
    end
    rec.spec_key = active_spec.key
    rec.spec_name = active_spec.spec_name
    rec.hero_tree = spec_diag and spec_diag.hero_tree or "unknown"
    rec.apl_parity = spec_diag and spec_diag.apl_parity or nil
    rec.unsupported_expressions = (spec_diag and spec_diag.unsupported_expressions) or {}
    rec.context_summary = {
      in_combat = snap.in_combat,
      is_aoe = targets.is_aoe,
      target_count = targets.target_count,
      primary_name = targets.primary and targets.primary.name or "None",
      primary_ttd = targets.primary and targets.primary.ttd or 0,
      energy = snap.player.energy,
      max_energy = snap.player.max_energy,
      cp = snap.player.cp,
      max_cp = snap.player.max_cp,
      stealthed = snap.player.stealthed,
      in_melee = movement.in_melee,
    }
    rec.eval_time_us = math.max(0, self._adapter:now_us() - t0_us)

    return rec, ctx
  end

  return re
end

return M
