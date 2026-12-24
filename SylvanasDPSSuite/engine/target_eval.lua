--[[ SylvanasDPSSuite — engine/target_eval.lua
     Target Evaluation Engine: filters valid hostile & friendly units from
     `APIAdapter:get_all_objects()`, computes melee/AoE cluster counts,
     per-unit & global TTD, priority target selection, DoT-spread scoring,
     and ally triage list for Tricks of the Trade / future Healer modules. ]]

local M = {}

local function safe(fn, fallback)
  local ok, v = pcall(fn)
  if ok and v ~= nil then return v end
  return fallback
end

local function dist_3d(a, b)
  if not (a and b and a.x and b.x) then return 999 end
  local dx = a.x - b.x
  local dy = a.y - b.y
  local dz = (a.z or 0) - (b.z or 0)
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local HP_HISTORY_TTL_SEC = 30.0

local function normalize_cast_times(raw_start, raw_end, now, game_time_ms)
  local s = tonumber(raw_start) or 0
  local e = tonumber(raw_end) or 0
  if s <= 0 or e <= s then
    return s, e
  end
  local has_distinct_ms = type(game_time_ms) == "number" and math.abs(game_time_ms - now * 1000) > 1000
  if has_distinct_ms and math.abs(e - game_time_ms) < math.abs(e - now) then
    return now + (s - game_time_ms) / 1000, now + (e - game_time_ms) / 1000
  elseif e > 1e7 and now < 1e7 then
    return s / 1000, e / 1000
  end
  return s, e
end

function M.new(adapter)
  local te = {
    _hp_history = {}, -- [unit_key] = { first_t, first_hp, last_t, last_hp }
    _last_prune_at = 0,
  }

  function te:_prune_hp_history(now)
    for key, hist in pairs(self._hp_history) do
      if not hist or (now - (hist.last_t or 0)) > HP_HISTORY_TTL_SEC or now < (hist.last_t or 0) then
        self._hp_history[key] = nil
      end
    end
    self._last_prune_at = now
  end

  function te:_estimate_ttd(unit, hp, max_hp, now)
    local api_ttd = adapter:get_time_to_die_unit(unit)
    if api_ttd then
      return api_ttd
    end
    if adapter:is_dummy(unit) then
      return 999
    end
    local key = tostring(unit)
    local hist = self._hp_history[key]
    if not hist or hp > hist.last_hp or now < hist.last_t or (now - hist.last_t) > HP_HISTORY_TTL_SEC then
      hist = { first_t = now, first_hp = hp, last_t = now, last_hp = hp }
      self._hp_history[key] = hist
      return (safe(function() return unit:is_boss() end, false)) and 120 or 30
    end
    local dt = now - hist.first_t
    local lost = hist.first_hp - hp
    hist.last_t = now
    hist.last_hp = hp
    if dt >= 1.5 and lost > 0 then
      local dps = lost / dt
      if dps > 0 then
        return math.max(1, hp / dps)
      end
    end
    return (safe(function() return unit:is_boss() end, false)) and 120 or 30
  end

  function te:_build_enemy_entry(unit, me, me_pos, now, game_time_ms, aura_cache_fn)
    local hp = safe(function() return unit:get_health() end, 1)
    local max_hp = safe(function() return unit:get_max_health() end, 1)
    if max_hp <= 0 then max_hp = 1 end
    local pos = safe(function() return unit:get_position() end, nil)
    local br_me = safe(function() return me:get_bounding_radius() end, 0.5)
    local br_u  = safe(function() return unit:get_bounding_radius() end, 0.5)
    local raw_dist = dist_3d(me_pos, pos)
    local edge_dist = math.max(0, raw_dist - br_me - br_u)
    local debuffs = aura_cache_fn(unit, "debuff")
    local buffs   = aura_cache_fn(unit, "buff")
    local is_casting = safe(function() return unit:is_casting_spell() end, false)
    local is_channeling = safe(function() return unit:is_channelling_spell() end, false)
    local cast_id = 0
    local raw_start, raw_end = 0, 0
    if is_casting then
      cast_id = safe(function() return unit:get_active_spell_id() end, 0)
      raw_start = safe(function() return unit:get_active_spell_cast_start_time() end, 0)
      raw_end = safe(function() return unit:get_active_spell_cast_end_time() end, 0)
    elseif is_channeling then
      cast_id = safe(function() return unit:get_active_channel_spell_id() end, 0)
      raw_start = safe(function()
        if unit.get_active_channel_cast_start_time then return unit:get_active_channel_cast_start_time() end
        return unit.get_active_spell_cast_start_time and unit:get_active_spell_cast_start_time() or 0
      end, 0)
      raw_end = safe(function()
        if unit.get_active_channel_cast_end_time then return unit:get_active_channel_cast_end_time() end
        return unit.get_active_spell_cast_end_time and unit:get_active_spell_cast_end_time() or 0
      end, 0)
    end
    local cast_start, cast_end = normalize_cast_times(raw_start, raw_end, now, game_time_ms)
    return {
      unit = unit,
      key = tostring(unit),
      name = safe(function() return unit:get_name() end, "Unknown"),
      npc_id = safe(function() return unit:get_npc_id() end, 0),
      hp = hp,
      max_hp = max_hp,
      hp_pct = (hp / max_hp) * 100,
      is_boss = safe(function() return unit:is_boss() end, false),
      is_dummy = adapter:is_dummy(unit),
      in_combat = safe(function() return unit:is_in_combat() end, false),
      dist = raw_dist,
      melee_dist = edge_dist,
      pos = pos,
      ttd = self:_estimate_ttd(unit, hp, max_hp, now),
      debuffs = debuffs,
      buffs = buffs,
      is_casting = is_casting,
      is_channeling = is_channeling,
      cast_spell_id = cast_id,
      cast_start = cast_start,
      cast_end = cast_end,
      interruptable = safe(function() return unit:is_active_spell_interruptable() end, false),
    }
  end

  function te:evaluate(snap, cfg)
    local me = snap.player.unit
    local me_pos = snap.player.position
    local now = snap.now
    local game_time_ms = snap.game_time_ms
    if (now - (self._last_prune_at or 0)) >= 10.0 or now < (self._last_prune_at or 0) then
      self:_prune_hp_history(now)
    end
    local max_range = (cfg.runtime and cfg.runtime.maxTargetRange) or 40
    local melee_range = (cfg.runtime and cfg.runtime.meleeRange) or 6.5
    local aoe_radius = (cfg.runtime and cfg.runtime.aoeScanRadius) or 10.0

    local enemies = {}
    local allies  = {}
    local seen = {}

    local function consider_enemy(u)
      if not u or seen[u] then return end
      local ok_v = safe(function() return (not u.is_valid or u:is_valid()) and (not u.is_unit or u:is_unit()) end, false)
      if not ok_v then return end
      if safe(function() return u:is_dead() end, true) then return end
      local hostile = safe(function() return u:can_attack(me) end, false)
      if not hostile then return end
      -- Skip damage-immune or break-on-damage CC targets
      local immune = safe(function() return u.is_damage_immune and u.DMG and u:is_damage_immune(u.DMG.ANY) end, false)
      local cc_weak = safe(function() return u.is_cc_weak and u:is_cc_weak() end, false)
      if immune or cc_weak then return end

      local entry = self:_build_enemy_entry(u, me, me_pos, now, game_time_ms, snap.aura_cache_fn)
      if entry.dist <= max_range then
        seen[u] = true
        enemies[#enemies + 1] = entry
      end
    end

    local ts = adapter:get_ts_targets()
    if ts then
      for i = 1, #ts do
        consider_enemy(ts[i])
      end
    end

    local all_objs = adapter:get_all_objects()
    for i = 1, #all_objs do
      local o = all_objs[i]
      if o and o ~= me then
        local is_u = safe(function() return (not o.is_valid or o:is_valid()) and (not o.is_unit or o:is_unit()) end, false)
        if is_u and not safe(function() return o:is_dead() end, true) then
          if safe(function() return o:can_attack(me) end, false) then
            consider_enemy(o)
          elseif safe(function() return o:is_friend_with(me) end, false) then
            local hp = safe(function() return o:get_health() end, 1)
            local mhp = safe(function() return o:get_max_health() end, 1)
            if mhp <= 0 then mhp = 1 end
            local inc = adapter:get_incoming_damage(o, 3.0)
            allies[#allies + 1] = {
              unit = o,
              name = safe(function() return o:get_name() end, "Ally"),
              hp_pct = (hp / mhp) * 100,
              incoming_pct = (inc / mhp) * 100,
              is_tank = adapter:is_tank(o),
              dist = dist_3d(me_pos, safe(function() return o:get_position() end, nil)),
            }
          end
        end
      end
    end

    local melee_enemies = {}
    local aoe_enemies = {}
    for i = 1, #enemies do
      local e = enemies[i]
      if e.melee_dist <= melee_range then
        melee_enemies[#melee_enemies + 1] = e
      end
      if e.melee_dist <= aoe_radius then
        aoe_enemies[#aoe_enemies + 1] = e
      end
    end

    -- Priority target selection
    local prio_mode = (cfg.rotation and cfg.rotation.priorityTargetMode) or "smart"
    local cur_target = snap.player.target
    local primary = nil
    for i = 1, #enemies do
      if enemies[i].unit == cur_target then
        primary = enemies[i]
        break
      end
    end
    if not primary or prio_mode ~= "current" then
      local best = primary
      for i = 1, #enemies do
        local e = enemies[i]
        if e.melee_dist <= melee_range or not best then
          if prio_mode == "lowest_hp" then
            if not best or e.hp < best.hp then best = e end
          elseif prio_mode == "highest_hp" then
            if not best or e.hp > best.hp then best = e end
          elseif prio_mode == "smart" then
            -- Prefer current target if in melee, else boss/highest TTD in melee
            if not best or (best.melee_dist > melee_range and e.melee_dist <= melee_range) then
              best = e
            elseif e.is_boss and not best.is_boss and e.melee_dist <= melee_range then
              best = e
            end
          end
        end
      end
      primary = best
    end

    local global_ttd = adapter:get_time_to_die_global()
    if not global_ttd then
      local max_ttd = 0
      for i = 1, #enemies do
        if enemies[i].ttd > max_ttd then max_ttd = enemies[i].ttd end
      end
      global_ttd = max_ttd > 0 and max_ttd or (primary and primary.ttd or 0)
    end

    local rot_mode = (cfg.rotation and cfg.rotation.mode) or "auto"
    local aoe_thresh = (cfg.rotation and cfg.rotation.aoeThreshold) or 2
    local target_count = #aoe_enemies
    local is_aoe = false
    if rot_mode == "aoe" then
      is_aoe = true
    elseif rot_mode == "single_target" then
      is_aoe = false
    else
      is_aoe = target_count >= aoe_thresh
    end

    -- Sort allies for healer triage / Tricks of the Trade
    table.sort(allies, function(a, b)
      if a.is_tank ~= b.is_tank then return a.is_tank end
      return a.hp_pct < b.hp_pct
    end)

    return {
      enemies = enemies,
      melee_enemies = melee_enemies,
      aoe_enemies = aoe_enemies,
      allies = allies,
      primary = primary,
      target_count = target_count,
      melee_count = #melee_enemies,
      is_aoe = is_aoe,
      global_ttd = global_ttd,
    }
  end

  --- Find best enemy missing or needing refresh of `debuff_id_or_list`.
  function te:find_dot_target(enemies, debuff_id_or_list, base_dur, ratio, min_ttd, combat_state)
    local best = nil
    local best_rem = 1e9
    for i = 1, #enemies do
      local e = enemies[i]
      if e.ttd >= (min_ttd or 8) then
        local rem = combat_state:debuff_remains(e.debuffs, debuff_id_or_list)
        if combat_state:is_refreshable(rem, base_dur, ratio) then
          if rem < best_rem then
            best_rem = rem
            best = e
          end
        end
      end
    end
    return best, best_rem
  end

  return te
end

return M
