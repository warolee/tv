--[[ SylvanasDPSSuite — engine/interrupt_engine.lua
     Interrupt Recommendation Engine: scans nearby enemies for interruptible
     casts/channels, applies configurable cast-progress delay, priority spell
     filters, and warns when player channeling conflicts with interrupts. ]]

local M = {}

local DEFAULT_KIT = {
  kick_id = 1766,
  kick_name = "Kick",
  kick_range = 6.5,
  cheap_shot_id = 1833,
  kidney_shot_id = 408,
}

--- High-priority dungeon/raid interrupt spell IDs (extensible).
M.PRIORITY_CASTS = {
  [481215] = true, -- Void Volley
}

function M.new(adapter)
  local ie = {}

  function ie:evaluate(snap, targets, cfg, combat_state, kit)
    local ic = cfg.interrupts or {}
    if ic.enabled == false then
      return nil, nil
    end
    local k = kit or DEFAULT_KIT
    local kick_id = k.kick_id
    local kick_range = k.kick_range or 6.5
    local now = snap.now
    local max_range = ic.maxRange or 10
    local min_pct = ic.kickDelayPct or 35
    local kick_ready = kick_id and combat_state:is_learned(kick_id) and adapter:get_spell_cooldown(kick_id) <= 0.1

    local best_target = nil
    local best_score  = -1
    local best_progress = 0

    for i = 1, #(targets.enemies or {}) do
      local e = targets.enemies[i]
      if (e.is_casting or e.is_channeling) and e.interruptable and e.melee_dist <= max_range then
        local is_prio = M.PRIORITY_CASTS[e.cast_spell_id] == true
        if not ic.priorityOnly or is_prio then
          local progress = 100
          if e.is_casting and e.cast_end > e.cast_start then
            progress = ((now - e.cast_start) / (e.cast_end - e.cast_start)) * 100
          end
          if progress >= min_pct or e.is_channeling or is_prio then
            local score = (is_prio and 100 or 50) + progress
            if score > best_score then
              best_score = score
              best_target = e
              best_progress = progress
            end
          end
        end
      end
    end

    if not best_target then
      return nil, nil
    end

    local conflict = snap.player.channeling and {
      reason_code = "INT_CHANNEL_CONFLICT",
      message = string.format("Player channeling conflicts with interrupting %s", best_target.name),
    } or nil

    if kick_ready and best_target.melee_dist <= kick_range then
      return {
        action_id = "kick",
        spell_id = kick_id,
        spell_name = k.kick_name or "Interrupt",
        category = "interrupt",
        target = best_target.unit,
        target_name = best_target.name,
        reason_code = "INT_KICK_CAST",
        reason = string.format("Interrupting %s (spell %d, %.0f%% cast)", best_target.name, best_target.cast_spell_id or 0, best_progress),
        confidence = 0.98,
        off_gcd = true,
      }, conflict
    end

    if ic.useStunBackup and best_target.melee_dist <= kick_range and not best_target.is_boss then
      if k.cheap_shot_id and snap.player.stealthed and combat_state:is_learned(k.cheap_shot_id) and snap.player.energy >= 40 then
        return {
          action_id = "cheap_shot_stop",
          spell_id = k.cheap_shot_id,
          spell_name = "Cheap Shot",
          category = "interrupt",
          target = best_target.unit,
          target_name = best_target.name,
          reason_code = "INT_CHEAP_SHOT_STOP",
          reason = string.format("Kick unavailable; stopping cast on %s with Cheap Shot", best_target.name),
          confidence = 0.85,
          off_gcd = false,
        }, conflict
      elseif k.kidney_shot_id and snap.player.cp >= 1 and combat_state:is_learned(k.kidney_shot_id) and adapter:get_spell_cooldown(k.kidney_shot_id) <= 0.1 then
        return {
          action_id = "kidney_shot_stop",
          spell_id = k.kidney_shot_id,
          spell_name = "Kidney Shot",
          category = "interrupt",
          target = best_target.unit,
          target_name = best_target.name,
          reason_code = "INT_KIDNEY_SHOT_STOP",
          reason = string.format("Kick on CD; stopping cast on %s with Kidney Shot", best_target.name),
          confidence = 0.82,
          off_gcd = false,
        }, conflict
      end
    end

    return nil, conflict
  end

  return ie
end

return M
