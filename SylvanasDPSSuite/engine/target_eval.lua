--[[ SylvanasDPSSuite — engine/target_eval.lua
     Target Evaluation Engine: filters valid hostile & friendly units from
     `APIAdapter:get_all_objects()`, computes melee/AoE cluster counts,
     per-unit & global TTD, priority target selection, DoT-spread scoring,
     and ally triage list for Tricks of the Trade / future Healer modules. ]]

local Util = require("core/util")

local M = {}

local safe_method  = Util.safe_method
local safe_method1 = Util.safe_method1
local safe_num     = Util.safe_num

local HP_HISTORY_TTL_SEC     = 30.0
local HP_HISTORY_MAX_ENTRIES = 256

local function finite_num(v, fallback)
  if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
    return v
  end
  return fallback
end

local function is_indexable(u)
  local ut = type(u)
  return ut == "table" or ut == "userdata" or ut == "cdata"
end

local function call_optional_bool(obj, method_name)
  local fn = obj[method_name]
  if fn == nil then return true end
  if type(fn) ~= "function" then return false end
  return fn(obj) and true or false
end

-- Returns: 0=skip, 1=hostile(non-immune/non-cc-weak), 2=friendly
local function classify_obj_fast(u, me, check_friend)
  local fv = u.is_valid
  if fv ~= nil and (type(fv) ~= "function" or not fv(u)) then return 0 end
  local fu = u.is_unit
  if fu ~= nil and (type(fu) ~= "function" or not fu(u)) then return 0 end
  if u:is_dead() then return 0 end
  if u:can_attack(me) then
    local fi = u.is_damage_immune
    local dmg = u.DMG
    if type(fi) == "function" and dmg and dmg.ANY ~= nil and fi(u, dmg.ANY) then
      return 0
    end
    local fc = u.is_cc_weak
    if type(fc) == "function" and fc(u) then
      return 0
    end
    return 1
  end
  if check_friend and u:is_friend_with(me) then
    return 2
  end
  return 0
end

local function is_valid_unit(u)
  if u == nil or not is_indexable(u) then return false end
  local ok1, v1 = pcall(call_optional_bool, u, "is_valid")
  if not ok1 or not v1 then return false end
  local ok2, v2 = pcall(call_optional_bool, u, "is_unit")
  if not ok2 or not v2 then return false end
  return true
end

local function check_damage_immune(u)
  local fn = u.is_damage_immune
  if type(fn) ~= "function" then return false end
  local dmg = u.DMG
  if dmg and dmg.ANY ~= nil then
    return fn(u, dmg.ANY) and true or false
  end
  return false
end

local function classify_obj(u, me, check_friend)
  if u == nil or not is_indexable(u) then return 0 end
  local ok, kind = pcall(classify_obj_fast, u, me, check_friend)
  if ok then return kind end
  -- Fault-isolated slow path
  if not is_valid_unit(u) or safe_method(u, "is_dead", true) then
    return 0
  end
  if safe_method1(u, "can_attack", me, false) == true then
    local ok_imm, imm = pcall(check_damage_immune, u)
    if (ok_imm and imm) or (safe_method(u, "is_cc_weak", false) == true) then
      return 0
    end
    return 1
  end
  if check_friend and safe_method1(u, "is_friend_with", me, false) == true then
    return 2
  end
  return 0
end

local function read_enemy_fast(unit)
  local pos = unit:get_position()
  local br_u = unit:get_bounding_radius()
  local hp = unit:get_health()
  local max_hp = unit:get_max_health()
  local is_casting = unit:is_casting_spell()
  local is_channeling = unit:is_channelling_spell()
  local cast_id, raw_start, raw_end = 0, 0, 0
  if is_casting then
    cast_id = unit:get_active_spell_id()
    raw_start = unit:get_active_spell_cast_start_time()
    raw_end = unit:get_active_spell_cast_end_time()
  elseif is_channeling then
    cast_id = unit:get_active_channel_spell_id()
    local fcs = unit.get_active_channel_cast_start_time
    if type(fcs) == "function" then
      raw_start = fcs(unit)
    else
      raw_start = unit:get_active_spell_cast_start_time()
    end
    local fce = unit.get_active_channel_cast_end_time
    if type(fce) == "function" then
      raw_end = fce(unit)
    else
      raw_end = unit:get_active_spell_cast_end_time()
    end
  end
  local name = unit:get_name()
  local npc_id = unit:get_npc_id()
  local is_boss = unit:is_boss()
  local in_combat = unit:is_in_combat()
  local interruptable = unit:is_active_spell_interruptable()
  return pos, br_u, hp, max_hp, is_casting, is_channeling,
    cast_id, raw_start, raw_end, name, npc_id, is_boss, in_combat, interruptable
end

local function read_ally_fast(o)
  return o:get_health(), o:get_max_health(), o:get_name(), o:get_position()
end

local function dist_3d(a, b)
  if not (a and b) then return 999 end
  local ax, ay, bx, by = a.x, a.y, b.x, b.y
  local huge = math.huge
  if type(ax) ~= "number" or ax ~= ax or ax == huge or ax == -huge
      or type(ay) ~= "number" or ay ~= ay or ay == huge or ay == -huge
      or type(bx) ~= "number" or bx ~= bx or bx == huge or bx == -huge
      or type(by) ~= "number" or by ~= by or by == huge or by == -huge then
    return 999
  end
  local az = a.z
  local bz = b.z
  if az == nil then
    az = 0
  elseif type(az) ~= "number" or az ~= az or az == huge or az == -huge then
    return 999
  end
  if bz == nil then
    bz = 0
  elseif type(bz) ~= "number" or bz ~= bz or bz == huge or bz == -huge then
    return 999
  end
  local dx = ax - bx
  local dy = ay - by
  local dz = az - bz
  local d2 = dx * dx + dy * dy + dz * dz
  if d2 ~= d2 or d2 == huge or d2 == -huge or d2 < 0 then
    return 999
  end
  local d = math.sqrt(d2)
  if d ~= d or d == huge or d == -huge then
    return 999
  end
  return d
end

local function normalize_cast_times(raw_start, raw_end, now, game_time_ms)
  local s = safe_num(tonumber(raw_start), 0)
  local e = safe_num(tonumber(raw_end), 0)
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

local function compare_allies(a, b)
  if a.is_tank ~= b.is_tank then return a.is_tank end
  local ah = a.hp_pct
  local bh = b.hp_pct
  if ah ~= ah then return false end
  if bh ~= bh then return true end
  return ah < bh
end

local function compare_hist_oldest(a, b)
  return a.last_t < b.last_t
end

function M.new(adapter)
  local te = {
    _hp_history = {}, -- [unit_key] = { first_t, first_hp, last_t, last_hp }
    _hp_history_count = 0,
    _last_prune_at = 0,
  }

  function te:reset()
    self._hp_history = {}
    self._hp_history_count = 0
    self._last_prune_at = 0
  end

  function te:_prune_hp_history(now)
    local hist_map = self._hp_history
    local count = 0
    for key, hist in pairs(hist_map) do
      if not hist or (now - (hist.last_t or 0)) > HP_HISTORY_TTL_SEC or now < (hist.last_t or 0) then
        hist_map[key] = nil
      else
        count = count + 1
      end
    end
    if count > HP_HISTORY_MAX_ENTRIES then
      local items = {}
      local n = 0
      for key, hist in pairs(hist_map) do
        n = n + 1
        items[n] = { key = key, last_t = (hist and hist.last_t) or 0 }
      end
      table.sort(items, compare_hist_oldest)
      local to_evict = count - HP_HISTORY_MAX_ENTRIES
      for i = 1, to_evict do
        hist_map[items[i].key] = nil
      end
      count = HP_HISTORY_MAX_ENTRIES
    end
    self._hp_history_count = count
    self._last_prune_at = now
  end

  function te:_evict_one_oldest_hp_history()
    local oldest_key = nil
    local oldest_t = math.huge
    for key, hist in pairs(self._hp_history) do
      local t = (hist and hist.last_t) or 0
      if t < oldest_t then
        oldest_t = t
        oldest_key = key
      end
    end
    if oldest_key ~= nil then
      self._hp_history[oldest_key] = nil
      if self._hp_history_count > 0 then
        self._hp_history_count = self._hp_history_count - 1
      end
    end
  end

  function te:_estimate_ttd(unit, hp, max_hp, now, is_boss_opt, key_opt)
    local api_ttd = adapter:get_time_to_die_unit(unit)
    if api_ttd then
      return api_ttd
    end
    if adapter:is_dummy(unit) then
      return 999
    end
    local key = key_opt or tostring(unit)
    local hist = self._hp_history[key]
    if not hist or hp > hist.last_hp or now < hist.last_t or (now - hist.last_t) > HP_HISTORY_TTL_SEC then
      if not hist then
        if self._hp_history_count >= HP_HISTORY_MAX_ENTRIES then
          self:_prune_hp_history(now)
          if self._hp_history_count >= HP_HISTORY_MAX_ENTRIES then
            self:_evict_one_oldest_hp_history()
          end
        end
        self._hp_history[key] = { first_t = now, first_hp = hp, last_t = now, last_hp = hp }
        self._hp_history_count = self._hp_history_count + 1
      else
        hist.first_t = now
        hist.first_hp = hp
        hist.last_t = now
        hist.last_hp = hp
      end
      local is_boss = is_boss_opt
      if is_boss == nil then
        is_boss = safe_method(unit, "is_boss", false) == true
      end
      return is_boss and 120 or 30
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
    local is_boss = is_boss_opt
    if is_boss == nil then
      is_boss = safe_method(unit, "is_boss", false) == true
    end
    return is_boss and 120 or 30
  end

  function te:_build_enemy_entry(unit, me, me_pos, now, game_time_ms, aura_cache_fn, br_me, cs_ref, max_range)
    local ok_f, pos, br_u, hp, max_hp, is_casting, is_channeling,
      cast_id, raw_start, raw_end, name, npc_id, is_boss, in_combat, interruptable
      = pcall(read_enemy_fast, unit)

    local raw_dist
    if ok_f then
      raw_dist = dist_3d(me_pos, pos)
      if max_range and raw_dist > max_range then
        return nil
      end
      br_u = finite_num(br_u, 0.5)
      hp = finite_num(hp, 1)
      max_hp = finite_num(max_hp, 1)
      is_casting = (is_casting == true)
      is_channeling = (is_channeling == true)
      cast_id = finite_num(cast_id, 0)
      raw_start = finite_num(raw_start, 0)
      raw_end = finite_num(raw_end, 0)
      if name == nil then name = "Unknown" end
      npc_id = finite_num(npc_id, 0)
      is_boss = (is_boss == true)
      in_combat = (in_combat == true)
      interruptable = (interruptable == true)
    else
      pos = safe_method(unit, "get_position", nil)
      raw_dist = dist_3d(me_pos, pos)
      if max_range and raw_dist > max_range then
        return nil
      end
      br_u = safe_num(safe_method(unit, "get_bounding_radius", 0.5), 0.5)
      hp = safe_num(safe_method(unit, "get_health", 1), 1)
      max_hp = safe_num(safe_method(unit, "get_max_health", 1), 1)
      is_casting = safe_method(unit, "is_casting_spell", false) == true
      is_channeling = safe_method(unit, "is_channelling_spell", false) == true
      cast_id = 0
      raw_start, raw_end = 0, 0
      if is_casting then
        cast_id = safe_num(safe_method(unit, "get_active_spell_id", 0), 0)
        raw_start = safe_num(safe_method(unit, "get_active_spell_cast_start_time", 0), 0)
        raw_end = safe_num(safe_method(unit, "get_active_spell_cast_end_time", 0), 0)
      elseif is_channeling then
        cast_id = safe_num(safe_method(unit, "get_active_channel_spell_id", 0), 0)
        local cs_t = safe_method(unit, "get_active_channel_cast_start_time", nil)
        if cs_t == nil then
          cs_t = safe_method(unit, "get_active_spell_cast_start_time", 0)
        end
        raw_start = safe_num(cs_t, 0)
        local ce_t = safe_method(unit, "get_active_channel_cast_end_time", nil)
        if ce_t == nil then
          ce_t = safe_method(unit, "get_active_spell_cast_end_time", 0)
        end
        raw_end = safe_num(ce_t, 0)
      end
      name = safe_method(unit, "get_name", "Unknown")
      if name == nil then name = "Unknown" end
      npc_id = safe_num(safe_method(unit, "get_npc_id", 0), 0)
      is_boss = safe_method(unit, "is_boss", false) == true
      in_combat = safe_method(unit, "is_in_combat", false) == true
      interruptable = safe_method(unit, "is_active_spell_interruptable", false) == true
    end

    if br_me == nil then
      br_me = safe_num(safe_method(me, "get_bounding_radius", 0.5), 0.5)
    end
    local edge_dist = raw_dist - br_me - br_u
    if edge_dist < 0 then edge_dist = 0 end
    if max_hp <= 0 then max_hp = 1 end

    local debuffs, buffs
    if cs_ref and cs_ref.index_unit_auras then
      debuffs = cs_ref:index_unit_auras(unit, now, "debuff", game_time_ms)
      buffs   = cs_ref:index_unit_auras(unit, now, "buff", game_time_ms)
    elseif aura_cache_fn then
      debuffs = aura_cache_fn(unit, "debuff")
      buffs   = aura_cache_fn(unit, "buff")
    else
      debuffs = {}
      buffs   = {}
    end

    local cast_start, cast_end = raw_start, raw_end
    if raw_start > 0 and raw_end > raw_start then
      cast_start, cast_end = normalize_cast_times(raw_start, raw_end, now, game_time_ms)
    end
    local key = tostring(unit)

    return {
      unit = unit,
      key = key,
      name = name,
      npc_id = npc_id,
      hp = hp,
      max_hp = max_hp,
      hp_pct = (hp / max_hp) * 100,
      is_boss = is_boss,
      is_dummy = adapter:is_dummy(unit),
      in_combat = in_combat,
      dist = raw_dist,
      melee_dist = edge_dist,
      pos = pos,
      ttd = self:_estimate_ttd(unit, hp, max_hp, now, is_boss, key),
      debuffs = debuffs,
      buffs = buffs,
      is_casting = is_casting,
      is_channeling = is_channeling,
      cast_spell_id = cast_id,
      cast_start = cast_start,
      cast_end = cast_end,
      interruptable = interruptable,
    }
  end

  function te:_add_enemy_classified(u, me, me_pos, now, game_time_ms, aura_cache_fn, br_me, cs_ref, max_range, seen, enemies)
    local entry = self:_build_enemy_entry(u, me, me_pos, now, game_time_ms, aura_cache_fn, br_me, cs_ref, max_range)
    if entry and entry.dist <= max_range then
      seen[u] = true
      enemies[#enemies + 1] = entry
    else
      seen[u] = false
    end
  end

  function te:evaluate(snap, cfg, combat_state)
    local me = snap.player.unit
    local me_pos = snap.player.position
    local br_me = safe_num(safe_method(me, "get_bounding_radius", 0.5), 0.5)
    local now = snap.now
    local game_time_ms = snap.game_time_ms
    local cs_ref = combat_state or snap._combat_state
    local aura_cache_fn = snap.aura_cache_fn

    if (now - (self._last_prune_at or 0)) >= 10.0
        or now < (self._last_prune_at or 0)
        or self._hp_history_count > HP_HISTORY_MAX_ENTRIES then
      self:_prune_hp_history(now)
    end

    local max_range = (cfg.runtime and cfg.runtime.maxTargetRange) or 40
    local melee_range = (cfg.runtime and cfg.runtime.meleeRange) or 6.5
    local aoe_radius = (cfg.runtime and cfg.runtime.aoeScanRadius) or 10.0

    local enemies = {}
    local allies  = {}
    local seen = {}

    local ts = adapter:get_ts_targets()
    if ts then
      for i = 1, #ts do
        local u = ts[i]
        if u and seen[u] == nil then
          if classify_obj(u, me, false) == 1 then
            self:_add_enemy_classified(u, me, me_pos, now, game_time_ms, aura_cache_fn, br_me, cs_ref, max_range, seen, enemies)
          else
            seen[u] = false
          end
        end
      end
    end

    local all_objs = adapter:get_all_objects()
    for i = 1, #all_objs do
      local o = all_objs[i]
      if o and o ~= me and seen[o] == nil then
        local kind = classify_obj(o, me, true)
        if kind == 1 then
          self:_add_enemy_classified(o, me, me_pos, now, game_time_ms, aura_cache_fn, br_me, cs_ref, max_range, seen, enemies)
        elseif kind == 2 then
          seen[o] = false
          local ok_a, hp, mhp, aname, apos = pcall(read_ally_fast, o)
          if ok_a then
            hp = finite_num(hp, 1)
            mhp = finite_num(mhp, 1)
            if aname == nil then aname = "Ally" end
          else
            hp = safe_num(safe_method(o, "get_health", 1), 1)
            mhp = safe_num(safe_method(o, "get_max_health", 1), 1)
            aname = safe_method(o, "get_name", "Ally")
            if aname == nil then aname = "Ally" end
            apos = safe_method(o, "get_position", nil)
          end
          if mhp <= 0 then mhp = 1 end
          local inc = finite_num(adapter:get_incoming_damage(o, 3.0), 0)
          allies[#allies + 1] = {
            unit = o,
            name = aname,
            hp_pct = (hp / mhp) * 100,
            incoming_pct = (inc / mhp) * 100,
            is_tank = adapter:is_tank(o),
            dist = dist_3d(me_pos, apos),
          }
        else
          seen[o] = false
        end
      end
    end

    local melee_enemies = {}
    local aoe_enemies = {}
    local n_enemies = #enemies
    for i = 1, n_enemies do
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
    for i = 1, n_enemies do
      if enemies[i].unit == cur_target then
        primary = enemies[i]
        break
      end
    end
    if not primary or prio_mode ~= "current" then
      local best = primary
      for i = 1, n_enemies do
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
      for i = 1, n_enemies do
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

    -- Sort allies for healer triage / Tricks of the Trade (skip when <= 1)
    if #allies > 1 then
      table.sort(allies, compare_allies)
    end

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
    local req_ttd = min_ttd or 8
    for i = 1, #enemies do
      local e = enemies[i]
      if e.ttd >= req_ttd then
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
