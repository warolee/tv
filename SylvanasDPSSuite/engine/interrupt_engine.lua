--[[ SylvanasDPSSuite — engine/interrupt_engine.lua
     Interrupt Recommendation Engine: scans nearby enemies for interruptible
     casts/channels, applies configurable cast-progress delay, priority spell
     filters, and warns when player channeling conflicts with interrupts.
     Supports both generalized `kit.stops` arrays (Contract v2) and legacy flat
     fields (`kick_id`, `kick_name`, `kick_range`, `cheap_shot_id`, `kidney_shot_id`). ]]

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

local function resolve_id(combat_state, id_or_list)
  if type(id_or_list) == "number" then
    return id_or_list
  end
  if combat_state and type(combat_state.resolve_spell_id) == "function" then
    return combat_state:resolve_spell_id(id_or_list)
  end
  if type(id_or_list) == "table" then
    return id_or_list[1]
  end
  return nil
end

local function ordered_stops(stops)
  local n = #stops
  if n <= 1 then
    return stops
  end
  local sorted = true
  local prev_prio = stops[1].priority or 0
  for i = 2, n do
    local p = stops[i].priority or 0
    if p > prev_prio then
      sorted = false
      break
    end
    prev_prio = p
  end
  if sorted then
    return stops
  end
  local copy = {}
  for i = 1, n do
    copy[i] = stops[i]
  end
  table.sort(copy, function(a, b)
    local pa = a.priority or 0
    local pb = b.priority or 0
    if pa ~= pb then
      return pa > pb
    end
    return (a.action_id or "") < (b.action_id or "")
  end)
  return copy
end

function M.new(adapter)
  local ie = {}

  function ie:evaluate(snap, targets, cfg, combat_state, kit)
    local ic = cfg.interrupts or {}
    if ic.enabled == false then
      return nil, nil
    end
    local k = kit or DEFAULT_KIT
    local now = snap.now
    local max_range = k.scan_range or ic.maxRange or 10
    local min_pct = ic.kickDelayPct or 35
    local spec_prio = k.priority_casts

    local best_target = nil
    local best_score  = -1
    local best_progress = 0

    for i = 1, #(targets.enemies or {}) do
      local e = targets.enemies[i]
      if (e.is_casting or e.is_channeling) and e.interruptable and e.melee_dist <= max_range then
        local is_prio = (M.PRIORITY_CASTS[e.cast_spell_id] == true)
          or (type(spec_prio) == "table" and spec_prio[e.cast_spell_id] == true)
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

    -- Generalized v2 stops array path
    if type(k.stops) == "table" and #k.stops > 0 then
      local stops = ordered_stops(k.stops)
      local p = snap.player
      for i = 1, #stops do
        local stop = stops[i]
        if stop then
          local stop_cat = stop.category or "kick"
          local is_cc = (stop_cat ~= "kick" and stop_cat ~= "interrupt")
          local range = stop.range or k.kick_range or 6.5
          local allowed = best_target.melee_dist <= range

          if allowed and is_cc then
            if stop.require_stun_backup ~= false and not ic.useStunBackup then
              allowed = false
            elseif stop.requires_not_boss ~= false and best_target.is_boss then
              allowed = false
            end
          elseif allowed and not is_cc then
            if stop.requires_not_boss == true and best_target.is_boss then
              allowed = false
            end
          end

          if allowed and stop.requires_stealth == true and not p.stealthed then
            allowed = false
          end
          if allowed and stop.min_energy and (p.energy or 0) < stop.min_energy then
            allowed = false
          end
          if allowed and stop.min_cp and (p.cp or 0) < stop.min_cp then
            allowed = false
          end
          if allowed and stop.min_mana and (p.mana or 0) < stop.min_mana then
            allowed = false
          end

          if allowed then
            local raw_id = stop.spell_id
            if raw_id == nil then raw_id = stop.id end
            local sid = resolve_id(combat_state, raw_id)
            if sid and sid > 0 and combat_state:is_learned(sid) and adapter:get_spell_cooldown(sid) <= 0.1 then
              local cond_ok = true
              if type(stop.condition) == "function" then
                cond_ok = stop.condition(snap, best_target, cfg, combat_state, stop) == true
              end
              if cond_ok then
                local sname = stop.spell_name or stop.name or "Interrupt"
                local rcode = stop.reason_code or (is_cc and ("INT_" .. string.upper(stop_cat) .. "_STOP") or "INT_KICK_CAST")
                local rmsg
                if is_cc then
                  rmsg = string.format("Interrupt unavailable; stopping cast on %s with %s", best_target.name, sname)
                else
                  rmsg = string.format("Interrupting %s (spell %d, %.0f%% cast)", best_target.name, best_target.cast_spell_id or 0, best_progress)
                end
                return {
                  action_id = stop.action_id or (is_cc and (stop_cat .. "_stop") or "kick"),
                  spell_id = sid,
                  spell_name = sname,
                  category = "interrupt",
                  stop_category = stop_cat,
                  target = best_target.unit,
                  target_name = best_target.name,
                  reason_code = rcode,
                  reason = rmsg,
                  confidence = stop.confidence or (is_cc and 0.82 or 0.98),
                  off_gcd = (stop.off_gcd == true),
                }, conflict
              end
            end
          end
        end
      end
      return nil, conflict
    end

    -- Legacy flat-field path
    local kick_id = k.kick_id
    local kick_range = k.kick_range or 6.5
    local kick_ready = kick_id and combat_state:is_learned(kick_id) and adapter:get_spell_cooldown(kick_id) <= 0.1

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
