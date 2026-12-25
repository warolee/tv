--[[ SylvanasHealingSuite — engine/combat_state.lua
     Layer 2: Normalized specialization-independent player combat state capture.
     Uses batched zero-closure fast-path pcall with per-field fault-isolated slow
     fallback, bounded talent cache (<= 16 entries, backward-clock guarded,
     preserves false), 5.0s equipped-item cache (invalidated on OOC or reset),
     and strict aura indexing without mixing debuffs/buffs on empty returns.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")

local M = {}

local MAX_TALENT_CACHE = 16
local DEFAULT_TALENT_TTL_SEC = 5.0
local EQUIPPED_CACHE_TTL_SEC = 5.0
local CALL_FAILED = {}

local function clear_table(t)
  for k in pairs(t) do
    t[k] = nil
  end
  return t
end

local function clear_array(t)
  for i = #t, 1, -1 do
    t[i] = nil
  end
  return t
end

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function is_pos_num(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge and v > 0
end

local function dist_3d_safe(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then
    return nil
  end
  local ax, ay, az = a.x, a.y, a.z
  local bx, by, bz = b.x, b.y, b.z
  if not (is_finite(ax) and is_finite(ay) and is_finite(bx) and is_finite(by)) then
    return nil
  end
  local z1 = is_finite(az) and az or 0
  local z2 = is_finite(bz) and bz or 0
  local dx = ax - bx
  local dy = ay - by
  local dz = z1 - z2
  local d = math.sqrt(dx * dx + dy * dy + dz * dz)
  if not is_finite(d) then
    return nil
  end
  return d
end

local function extract_aura_id(aura)
  local id = aura.spell_id
  if is_pos_num(id) then return id end
  id = aura.buff_id
  if is_pos_num(id) then return id end
  id = aura.id
  if is_pos_num(id) then return id end
  return nil
end

local function normalize_duration_and_remaining(aura, now, game_time_ms)
  local raw_dur = Util.safe_num(aura.duration, 0)
  if raw_dur < 0 then raw_dur = 0 end

  local exp_raw = aura.expire_time
  if not is_finite(exp_raw) then exp_raw = aura.expiration_time end
  if not is_finite(exp_raw) then exp_raw = aura.end_time end

  local now_s = Util.safe_num(now, 0)
  local gt_ms = Util.safe_num(game_time_ms, 0)
  if gt_ms <= 0 and now_s > 0 then
    gt_ms = now_s * 1000
  end

  local rem = 0
  local dur = raw_dur
  local exp_sec = 0
  local permanent = false

  if is_finite(exp_raw) and exp_raw > 0 then
    local is_ms = false
    if gt_ms > 10000 and now_s < (gt_ms * 0.1) and exp_raw > (gt_ms * 0.5) then
      is_ms = true
    elseif exp_raw > (now_s + 86400) then
      is_ms = true
    end
    if is_ms then
      rem = (exp_raw - gt_ms) * 0.001
      exp_sec = now_s + rem
      if dur > 0 and (dur > 86400 or (dur * 0.001) >= (rem - 1.0) and dur >= 1000) then
        dur = dur * 0.001
      end
    else
      rem = exp_raw - now_s
      exp_sec = exp_raw
      if dur > 86400 and rem >= 0 and (dur * 0.001) >= (rem - 1.0) then
        dur = dur * 0.001
      end
    end
  else
    local r_raw = aura.remaining
    if not is_finite(r_raw) then r_raw = aura.time_left end
    if is_finite(r_raw) then
      if r_raw > 86400 and (dur <= 0 or r_raw > (dur * 10)) then
        rem = r_raw * 0.001
      else
        rem = r_raw
      end
      exp_sec = now_s + math.max(0, rem)
      if dur > 86400 and (dur * 0.001) >= (rem - 1.0) then
        dur = dur * 0.001
      end
    elseif dur <= 0 then
      permanent = true
      rem = 0
    end
  end

  if rem < 0 then
    rem = 0
  end
  return dur, rem, exp_sec, permanent
end

--- Index a unit's buffs, debuffs, or all auras into a map keyed by spell_id.
--- If kind is "buff" or "debuff" and the primary getter succeeds with an empty
--- table, returns an empty map directly without falling back to get_auras().
function M.index_unit_auras(unit, now, kind, game_time_ms, out_map, out_list, local_player)
  local map = out_map
  if type(map) == "table" then
    clear_table(map)
  else
    map = {}
  end
  if type(out_list) == "table" then
    clear_array(out_list)
  end
  if unit == nil then
    return map
  end

  local k = kind or "buff"
  local raw_list = CALL_FAILED
  local used_fallback = false

  if k == "buff" then
    raw_list = Util.safe_method(unit, "get_buffs", CALL_FAILED)
    if raw_list == CALL_FAILED or type(raw_list) ~= "table" then
      raw_list = Util.safe_method(unit, "get_auras", CALL_FAILED)
      used_fallback = true
    end
  elseif k == "debuff" then
    raw_list = Util.safe_method(unit, "get_debuffs", CALL_FAILED)
    if raw_list == CALL_FAILED or type(raw_list) ~= "table" then
      raw_list = Util.safe_method(unit, "get_auras", CALL_FAILED)
      used_fallback = true
    end
  else
    raw_list = Util.safe_method(unit, "get_auras", CALL_FAILED)
  end

  if raw_list == CALL_FAILED or type(raw_list) ~= "table" then
    return map
  end

  M.index_aura_list(raw_list, now, k, game_time_ms, used_fallback, map, out_list, local_player)
  return map
end

local AURA_LIST_POOLS = setmetatable({}, { __mode = "k" })
local INDEXED_AURA_MAPS = setmetatable({}, { __mode = "k" })

--- Register an aura map as an indexed spell_id->aura record table (zero key overhead).
function M.mark_indexed_aura_map(map)
  if type(map) == "table" then
    INDEXED_AURA_MAPS[map] = true
  end
  return map
end

--- Return true when `map` is maintained by CombatState as a spell_id-keyed aura map.
function M.is_indexed_aura_map(map)
  return type(map) == "table" and INDEXED_AURA_MAPS[map] == true
end

--- Populate `out_map` (and optional `out_list`) from an already-fetched aura array.
--- Reuses pooled record tables keyed by `out_list` (in a weak map) to avoid GC churn
--- while keeping `out_list` a pure numeric array.
function M.index_aura_list(raw_list, now, kind, game_time_ms, filter_by_flag, out_map, out_list, local_player)
  local map = out_map
  local prev_list_n = 0
  if type(out_list) == "table" then
    prev_list_n = #out_list
  end
  if type(raw_list) == "table" and #raw_list == 0 and prev_list_n == 0
      and type(map) == "table" and type(out_list) == "table" and INDEXED_AURA_MAPS[map] then
    return map
  end
  if type(map) == "table" then
    if out_list ~= nil and INDEXED_AURA_MAPS[map] then
      for i = 1, prev_list_n do
        local old_rec = out_list[i]
        if old_rec ~= nil and old_rec.spell_id ~= nil then
          map[old_rec.spell_id] = nil
        end
      end
    else
      clear_table(map)
    end
  else
    map = {}
  end
  INDEXED_AURA_MAPS[map] = true
  if type(raw_list) ~= "table" then
    if out_list ~= nil then
      for i = prev_list_n, 1, -1 do
        out_list[i] = nil
      end
    end
    return map
  end

  local want_debuff = (kind == "debuff")
  local want_buff = (kind == "buff")
  local list_n = 0
  local pool = nil
  if type(out_list) == "table" then
    pool = AURA_LIST_POOLS[out_list]
    if pool == nil then
      pool = {}
      AURA_LIST_POOLS[out_list] = pool
    end
  end

  for i = 1, #raw_list do
    local aura = raw_list[i]
    if type(aura) == "table" then
      local is_debuff = (aura.is_debuff == true) or (aura.is_harmful == true) or (aura.debuff == true)
      local pass = true
      if filter_by_flag then
        if want_debuff and not is_debuff then
          pass = false
        elseif want_buff and is_debuff then
          pass = false
        end
      end
      if pass then
        local sid = extract_aura_id(aura)
        if sid ~= nil then
          local dur, rem, exp_sec, permanent = normalize_duration_and_remaining(aura, now, game_time_ms)
          local stacks = Util.safe_num(aura.stacks, nil)
          if stacks == nil then stacks = Util.safe_num(aura.count, 1) end
          if stacks < 0 then stacks = 0 end
          local rec = nil
          if pool ~= nil then
            list_n = list_n + 1
            rec = pool[list_n]
            if rec == nil then
              rec = {}
              pool[list_n] = rec
            end
            out_list[list_n] = rec
          else
            rec = {}
          end
          rec.spell_id = sid
          rec.buff_id = sid
          rec.name = (type(aura.name) == "string") and aura.name or ""
          rec.stacks = stacks
          rec.count = stacks
          rec.duration = dur
          rec.remaining = rem
          rec.expire_time = exp_sec
          rec.permanent = permanent
          rec.caster = aura.caster
          if aura.is_mine ~= nil then
            rec.is_mine = (aura.is_mine == true)
          elseif aura.caster ~= nil and local_player ~= nil then
            rec.is_mine = (aura.caster == local_player)
          else
            rec.is_mine = nil
          end
          rec.type = aura.type
          rec.type_name = aura.type_name
          rec.is_debuff = is_debuff or want_debuff
          rec.raw = aura
          local existing = map[sid]
          local replace = false
          if existing == nil then
            replace = true
          elseif rec.is_mine == true and existing.is_mine == false then
            replace = true
          elseif rec.is_mine == false and existing.is_mine == true then
            replace = false
          elseif rec.remaining > existing.remaining or (rec.permanent and not existing.permanent) then
            replace = true
          end
          if replace then
            map[sid] = rec
          end
        end
      end
    end
  end

  if out_list ~= nil and list_n < prev_list_n then
    for i = prev_list_n, list_n + 1, -1 do
      out_list[i] = nil
    end
  end

  return map
end

M.normalize_aura_remaining = normalize_duration_and_remaining

local function normalize_timestamp_remaining(end_raw, now_s, gt_ms)
  local e = Util.safe_num(end_raw, 0)
  if e <= 0 then
    return 0
  end
  local is_ms = false
  if gt_ms > 10000 and now_s < (gt_ms * 0.1) and e > (gt_ms * 0.5) then
    is_ms = true
  elseif e > (now_s + 86400) then
    is_ms = true
  end
  local rem
  if is_ms then
    local ref = (gt_ms > 0) and gt_ms or (now_s * 1000)
    rem = (e - ref) * 0.001
  else
    rem = e - now_s
  end
  if rem < 0 then
    return 0
  end
  return rem
end

--- Batched zero-closure fast-path reader for the local player unit.
local function read_player_fast(me, mana_pt)
  local valid = me:is_valid()
  local name = me:get_name()
  local class_id = me:get_class()
  local spec_id = me:get_specialization_id()
  local hp = me:get_health()
  local max_hp = me:get_max_health()
  local shield = 0
  if type(me.get_total_shield) == "function" then
    shield = me:get_total_shield()
  end
  local mana = me:get_power(mana_pt)
  local max_mana = me:get_max_power(mana_pt)
  local pos = me:get_position()
  local rot = me:get_rotation()
  local moving = me:is_moving()
  local mounted = me:is_mounted()
  local dead = me:is_dead()
  local ghost = me:is_ghost()
  local in_combat = me:is_in_combat()
  local casting = me:is_casting_spell()
  local channeling = me:is_channelling_spell()
  local cast_id = 0
  local cast_end = 0
  local cast_int = false
  if casting then
    cast_id = me:get_active_spell_id()
    cast_end = me:get_active_spell_cast_end_time()
    cast_int = me:is_active_spell_interruptable()
  end
  local chan_id = 0
  local chan_end = 0
  if channeling then
    chan_id = me:get_active_channel_spell_id()
    chan_end = me:get_active_channel_cast_end_time()
  end
  local target = me:get_target()
  local buffs = nil
  local has_buffs_fn = (type(me.get_buffs) == "function")
  if has_buffs_fn then
    buffs = me:get_buffs()
  end
  local debuffs = nil
  local has_debuffs_fn = (type(me.get_debuffs) == "function")
  if has_debuffs_fn then
    debuffs = me:get_debuffs()
  end
  return valid, name, class_id, spec_id, hp, max_hp, shield, mana, max_mana,
    pos, rot, moving, mounted, dead, ghost, in_combat, casting, channeling,
    cast_id, cast_end, cast_int, chan_id, chan_end, target,
    has_buffs_fn, buffs, has_debuffs_fn, debuffs
end

local function empty_state()
  return {
    player = nil,
    valid = false,
    name = "",
    class_id = 0,
    spec_id = 0,
    hp = 0,
    max_hp = 0,
    hp_pct = 0,
    shield = 0,
    effective_hp = 0,
    effective_hp_pct = 0,
    mana = 0,
    max_mana = 0,
    mana_pct = 0,
    pos = nil,
    rot = 0,
    moving = false,
    mounted = false,
    dead = false,
    ghost = false,
    in_combat = false,
    prev_in_combat = false,
    combat_changed = false,
    combat_entered_at = 0,
    combat_exited_at = 0,
    combat_elapsed_sec = 0,
    melee_time_sec = 0,
    melee_uptime = 0,
    melee_uptime_pct = 0,
    casting_time_sec = 0,
    moving_time_sec = 0,
    last_pull_combat_sec = 0,
    last_pull_melee_uptime = 0,
    casting = false,
    channeling = false,
    active_spell_id = 0,
    active_channel_spell_id = 0,
    cast_remaining = 0,
    channel_remaining = 0,
    cast_interruptable = false,
    target = nil,
    target_valid = false,
    target_hostile = false,
    target_dist = nil,
    in_melee_range = false,
    gcd = 1.0,
    ping_ms = 0,
    now = 0,
    game_time_ms = 0,
    buffs = {},
    debuffs = {},
    buff_list = {},
    debuff_list = {},
    equipped_items = {},
    enemies = nil,
    last_cast = nil,
    spec_data = nil,
    total_ticks = 0,
    degraded = false,
    fault_count = 0,
  }
end

local function invoke_hook_cast(fn, spell_id, caster, target, state, adapter)
  return fn(spell_id, caster, target, state, adapter)
end

local function invoke_hook_capture(fn, state, cfg, adapter)
  return fn(state, cfg, adapter)
end

local function invoke_hook_combat(fn, in_combat, now, state)
  return fn(in_combat, now, state)
end

local function invoke_warn(adapter, msg)
  adapter:log_warning(msg)
end

local function make_err_ctx(adapter, now)
  return {
    now = function() return now end,
    warn = function(msg)
      if adapter and type(adapter.log_warning) == "function" then
        pcall(invoke_warn, adapter, msg)
      end
    end,
  }
end

local function check_melee_range(adapter, me, pos, target, in_combat, melee_range, optional_enemies)
  if target ~= nil then
    local t_valid = Util.safe_method(target, "is_valid", false) == true
    local t_dead = Util.safe_method(target, "is_dead", false) == true
    local t_hostile = (Util.safe_method1(target, "is_enemy_with", me, false) == true)
      or (Util.safe_method1(me, "can_attack", target, false) == true)
    local t_pos = Util.safe_method(target, "get_position", nil)
    local d = dist_3d_safe(pos, t_pos)
    if t_valid and not t_dead and t_hostile then
      local in_melee = (d ~= nil and d <= melee_range)
      return true, true, d, in_melee
    end
    if t_valid then
      return true, false, d, false
    end
  end

  if in_combat and pos ~= nil then
    local enemies = optional_enemies
    if enemies == nil and adapter and type(adapter.get_enemy_list_around) == "function" then
      local ok, list = pcall(adapter.get_enemy_list_around, adapter, pos, melee_range, false, false)
      if ok and type(list) == "table" then
        enemies = list
      end
    end
    if type(enemies) == "table" then
      for i = 1, #enemies do
        local e = enemies[i]
        if e ~= nil then
          local ep = Util.safe_method(e, "get_position", nil)
          local ed = dist_3d_safe(pos, ep)
          if ed ~= nil and ed <= melee_range then
            return false, false, nil, true
          end
        end
      end
    end
  end

  return false, false, nil, false
end

function M.new(adapter)
  local inst = {
    _adapter = adapter,
    _state = empty_state(),
    _spec_hooks = nil,
    _talent_cache = {},
    _talent_cache_count = 0,
    _equipped_cache = {},
    _equipped_cached_at = -1e9,
    _equipped_valid = false,
    _last_now = 0,
    _last_sample_at = nil,
    _last_player = nil,
    _prev_in_combat = false,
    _fault_count = 0,
  }

  local function attach_state_delegates(st)
    if type(st) ~= "table" then return st end
    M.mark_indexed_aura_map(st.buffs)
    M.mark_indexed_aura_map(st.debuffs)
    st.get_talent_cache = function(_self, key, now_override)
      return inst:get_talent_cache(key, now_override)
    end
    st.set_talent_cache = function(_self, key, val, ttl_sec, now_override)
      return inst:set_talent_cache(key, val, ttl_sec, now_override)
    end
    return st
  end
  attach_state_delegates(inst._state)

  local function clear_equipped_cache()
    clear_table(inst._equipped_cache)
    inst._equipped_cached_at = -1e9
    inst._equipped_valid = false
  end

  local function clear_talent_cache()
    clear_table(inst._talent_cache)
    inst._talent_cache_count = 0
  end

  local function current_now()
    local a = inst._adapter
    if a and type(a.now) == "function" then
      local ok, n = pcall(a.now, a)
      if ok then
        return Util.safe_num(n, inst._last_now)
      end
    end
    return inst._last_now
  end

  --- Attach or clear specialization combat-state hooks. Passing nil performs a
  --- clean neutral reset so zero state bleeds through between specializations.
  function inst:set_spec_hooks(hooks)
    local prev = self._spec_hooks
    if prev and type(prev.on_reset) == "function" then
      pcall(prev.on_reset)
    end
    if type(hooks) == "table" then
      self._spec_hooks = hooks
    else
      self._spec_hooks = nil
    end
    clear_talent_cache()
    self._state.spec_data = nil
    self._state.last_cast = nil
  end

  --- Retrieve cached talent evaluation. Preserves boolean false on cache hit.
  --- Returns `(value, true)` on hit, or `(nil, false)` on miss/expiry/clock jump.
  function inst:get_talent_cache(key, now_override)
    if key == nil then
      return nil, false
    end
    local entry = self._talent_cache[key]
    if entry == nil then
      return nil, false
    end
    local now = (now_override ~= nil) and Util.safe_num(now_override, self._last_now) or current_now()
    if now < entry.created_at or now >= entry.expires_at then
      self._talent_cache[key] = nil
      self._talent_cache_count = math.max(0, self._talent_cache_count - 1)
      return nil, false
    end
    return entry.value, true
  end

  --- Store talent evaluation in bounded cache (hard cap <= 16). Preserves false.
  function inst:set_talent_cache(key, val, ttl_sec, now_override)
    if key == nil then
      return false
    end
    local now = (now_override ~= nil) and Util.safe_num(now_override, self._last_now) or current_now()
    local ttl
    if ttl_sec == nil then
      ttl = DEFAULT_TALENT_TTL_SEC
    else
      ttl = math.max(0, Util.safe_num(ttl_sec, DEFAULT_TALENT_TTL_SEC))
    end
    if ttl <= 0 then
      if self._talent_cache[key] ~= nil then
        self._talent_cache[key] = nil
        self._talent_cache_count = math.max(0, self._talent_cache_count - 1)
      end
      return false
    end

    local existing = self._talent_cache[key]
    if existing ~= nil then
      existing.value = val
      existing.created_at = now
      existing.expires_at = now + ttl
      return true
    end

    if self._talent_cache_count >= MAX_TALENT_CACHE then
      -- First evict any expired or clock-invalidated entries
      for k, e in pairs(self._talent_cache) do
        if now < e.created_at or now >= e.expires_at then
          self._talent_cache[k] = nil
          self._talent_cache_count = self._talent_cache_count - 1
        end
      end
    end
    if self._talent_cache_count >= MAX_TALENT_CACHE then
      -- Evict earliest-expiring entry deterministically
      local evict_key = nil
      local evict_exp = math.huge
      for k, e in pairs(self._talent_cache) do
        if e.expires_at < evict_exp or (e.expires_at == evict_exp and tostring(k) < tostring(evict_key)) then
          evict_key = k
          evict_exp = e.expires_at
        end
      end
      if evict_key ~= nil then
        self._talent_cache[evict_key] = nil
        self._talent_cache_count = self._talent_cache_count - 1
      end
    end

    self._talent_cache[key] = {
      value = val,
      created_at = now,
      expires_at = now + ttl,
    }
    self._talent_cache_count = self._talent_cache_count + 1
    return true
  end

  function inst:talent_cache_count()
    return self._talent_cache_count
  end

  function inst:invalidate_equipped_cache()
    clear_equipped_cache()
  end

  --- Fetch equipped item IDs with 5.0s TTL, backward-clock guard, and OOC invalidation.
  function inst:get_equipped_item_ids(me, now_override)
    local a = self._adapter
    local now = (now_override ~= nil) and Util.safe_num(now_override, self._last_now) or current_now()
    if self._equipped_valid then
      local age = now - self._equipped_cached_at
      if age >= 0 and age < EQUIPPED_CACHE_TTL_SEC then
        return self._equipped_cache
      end
    end
    clear_table(self._equipped_cache)
    if a and me ~= nil and type(a.get_equipped_item_ids) == "function" then
      local ok, items = pcall(a.get_equipped_item_ids, a, me)
      if ok and type(items) == "table" then
        for slot, id in pairs(items) do
          if is_pos_num(id) then
            self._equipped_cache[slot] = id
          end
        end
      end
    end
    self._equipped_cached_at = now
    self._equipped_valid = true
    return self._equipped_cache
  end

  --- Handle spell-cast event, delegating to guarded spec hook and logging warnings on throw.
  function inst:on_spell_cast(spell_id, caster, target)
    if type(spell_id) == "table" then
      local payload = spell_id
      spell_id = payload.spell_id or payload.id
      caster = payload.caster
      target = payload.target
    end
    local sid = Util.safe_num(spell_id, 0)
    local now = current_now()
    local st = self._state
    if caster == st.player or caster == "player" then
      st.last_cast = {
        spell_id = sid,
        caster = caster,
        target = target,
        at = now,
      }
    end
    local hooks = self._spec_hooks
    if hooks and type(hooks.on_spell_cast) == "function" then
      local ok, err = pcall(invoke_hook_cast, hooks.on_spell_cast, sid, caster, target, st, self._adapter)
      if not ok then
        self._fault_count = self._fault_count + 1
        st.fault_count = self._fault_count
        Util.throttle_error("combat_state.on_spell_cast", err, make_err_ctx(self._adapter, now))
        return false, err
      end
    end
    return true
  end

  --- Reset caches, uptime counters, and transient player combat state.
  function inst:reset()
    local hooks = self._spec_hooks
    if hooks and type(hooks.on_reset) == "function" then
      pcall(hooks.on_reset)
    end
    clear_talent_cache()
    clear_equipped_cache()
    self._state = empty_state()
    attach_state_delegates(self._state)
    self._last_now = 0
    self._last_sample_at = nil
    self._last_player = nil
    self._prev_in_combat = false
    self._fault_count = 0
  end

  function inst:get_state()
    return self._state
  end

  --- Capture normalized player state via batched zero-closure fast path + slow fallback.
  function inst:capture(cfg, override_adapter, optional_enemies)
    if override_adapter ~= nil then
      self._adapter = override_adapter
    end
    local a = self._adapter
    local st = self._state
    if a == nil then
      st.valid = false
      st.player = nil
      st.degraded = true
      return st
    end

    local ok_now, raw_now = pcall(a.now, a)
    local now = ok_now and Util.safe_num(raw_now, self._last_now) or self._last_now
    local gt_ms = now * 1000
    if type(a.game_time_ms) == "function" then
      local ok_gt, raw_gt = pcall(a.game_time_ms, a)
      if ok_gt then
        gt_ms = Util.safe_num(raw_gt, gt_ms)
      end
    end

    local backward_clock = (self._last_sample_at ~= nil and now < self._last_sample_at)
    if backward_clock then
      clear_equipped_cache()
    end
    local dt = 0
    if self._last_sample_at ~= nil and not backward_clock then
      dt = now - self._last_sample_at
      if not is_finite(dt) or dt < 0 then
        dt = 0
      end
    end
    self._last_now = now
    self._last_sample_at = now

    local ok_lp, me = pcall(a.get_local_player, a)
    if not ok_lp or me == nil then
      st.player = nil
      st.valid = false
      st.now = now
      st.game_time_ms = gt_ms
      st.degraded = true
      clear_table(st.buffs)
      clear_table(st.debuffs)
      clear_array(st.buff_list)
      clear_array(st.debuff_list)
      self._last_player = nil
      return st
    end

    if me ~= self._last_player then
      clear_equipped_cache()
      self._last_player = me
    end

    local mana_pt = 0
    if type(a.power_types) == "function" then
      local ok_pt, pts = pcall(a.power_types, a)
      if ok_pt and type(pts) == "table" and is_finite(pts.MANA) then
        mana_pt = pts.MANA
      end
    end

    local degraded = false
    local valid, name, class_id, spec_id, hp, max_hp, shield, mana, max_mana
    local pos, rot, moving, mounted, dead, ghost, in_combat, casting, channeling
    local cast_id, cast_end, cast_int, chan_id, chan_end, target
    local has_buffs_fn, raw_buffs, has_debuffs_fn, raw_debuffs

    local ok_fast
    ok_fast, valid, name, class_id, spec_id, hp, max_hp, shield, mana, max_mana,
      pos, rot, moving, mounted, dead, ghost, in_combat, casting, channeling,
      cast_id, cast_end, cast_int, chan_id, chan_end, target,
      has_buffs_fn, raw_buffs, has_debuffs_fn, raw_debuffs = pcall(read_player_fast, me, mana_pt)

    if not ok_fast then
      degraded = true
      self._fault_count = self._fault_count + 1
      valid = Util.safe_method(me, "is_valid", false)
      name = Util.safe_method(me, "get_name", "")
      class_id = Util.safe_method(me, "get_class", 0)
      spec_id = Util.safe_method(me, "get_specialization_id", 0)
      hp = Util.safe_method(me, "get_health", 0)
      max_hp = Util.safe_method(me, "get_max_health", 0)
      shield = Util.safe_method(me, "get_total_shield", 0)
      mana = Util.safe_method1(me, "get_power", mana_pt, 0)
      max_mana = Util.safe_method1(me, "get_max_power", mana_pt, 0)
      pos = Util.safe_method(me, "get_position", nil)
      rot = Util.safe_method(me, "get_rotation", 0)
      moving = Util.safe_method(me, "is_moving", false)
      mounted = Util.safe_method(me, "is_mounted", false)
      dead = Util.safe_method(me, "is_dead", false)
      ghost = Util.safe_method(me, "is_ghost", false)
      in_combat = Util.safe_method(me, "is_in_combat", false)
      casting = Util.safe_method(me, "is_casting_spell", false)
      channeling = Util.safe_method(me, "is_channelling_spell", false)
      if casting == true then
        cast_id = Util.safe_method(me, "get_active_spell_id", 0)
        cast_end = Util.safe_method(me, "get_active_spell_cast_end_time", 0)
        cast_int = Util.safe_method(me, "is_active_spell_interruptable", false)
      else
        cast_id, cast_end, cast_int = 0, 0, false
      end
      if channeling == true then
        chan_id = Util.safe_method(me, "get_active_channel_spell_id", 0)
        chan_end = Util.safe_method(me, "get_active_channel_cast_end_time", 0)
      else
        chan_id, chan_end = 0, 0
      end
      target = Util.safe_method(me, "get_target", nil)
      raw_buffs = Util.safe_method(me, "get_buffs", CALL_FAILED)
      has_buffs_fn = (raw_buffs ~= CALL_FAILED and type(raw_buffs) == "table")
      raw_debuffs = Util.safe_method(me, "get_debuffs", CALL_FAILED)
      has_debuffs_fn = (raw_debuffs ~= CALL_FAILED and type(raw_debuffs) == "table")
    end

    -- Normalize vitals & percentages safely
    local hp_n = math.max(0, Util.safe_num(hp, 0))
    local max_hp_n = math.max(0, Util.safe_num(max_hp, 0))
    local shield_n = math.max(0, Util.safe_num(shield, 0))
    local is_dead = (dead == true)
    local is_ghost = (ghost == true)
    local hp_pct
    if is_dead or is_ghost then
      hp_pct = 0
    elseif max_hp_n > 0 then
      hp_pct = Util.clamp((hp_n / max_hp_n) * 100, 0, 100)
    else
      hp_pct = 0
    end
    local ehp = (is_dead or is_ghost) and 0 or (hp_n + shield_n)
    local ehp_pct = (max_hp_n > 0) and math.max(0, (ehp / max_hp_n) * 100) or 0

    local mana_n = math.max(0, Util.safe_num(mana, 0))
    local max_mana_n = math.max(0, Util.safe_num(max_mana, 0))
    local mana_pct = (max_mana_n > 0) and Util.clamp((mana_n / max_mana_n) * 100, 0, 100) or 0

    -- Index buffs/debuffs without mixing on empty primary return
    if has_buffs_fn and type(raw_buffs) == "table" then
      M.index_aura_list(raw_buffs, now, "buff", gt_ms, false, st.buffs, st.buff_list)
    else
      M.index_unit_auras(me, now, "buff", gt_ms, st.buffs, st.buff_list)
    end
    if has_debuffs_fn and type(raw_debuffs) == "table" then
      M.index_aura_list(raw_debuffs, now, "debuff", gt_ms, false, st.debuffs, st.debuff_list)
    else
      M.index_unit_auras(me, now, "debuff", gt_ms, st.debuffs, st.debuff_list)
    end

    -- Combat transitions & uptime tracking
    local now_combat = (in_combat == true)
    local prev_combat = self._prev_in_combat
    local combat_changed = (now_combat ~= prev_combat)
    self._prev_in_combat = now_combat

    if combat_changed then
      if now_combat then
        st.combat_entered_at = now
        st.combat_elapsed_sec = 0
        st.melee_time_sec = 0
        st.casting_time_sec = 0
        st.moving_time_sec = 0
        st.melee_uptime = 0
        st.melee_uptime_pct = 0
      else
        st.last_pull_combat_sec = st.combat_elapsed_sec
        st.last_pull_melee_uptime = st.melee_uptime
        st.combat_exited_at = now
        -- Invalidate equipped item cache on OOC transition
        clear_equipped_cache()
      end
    end

    local runtime_cfg = (type(cfg) == "table" and type(cfg.runtime) == "table") and cfg.runtime or nil
    local melee_range = Util.safe_num(runtime_cfg and runtime_cfg.meleeRange, 6.5)
    local t_valid, t_hostile, t_dist, in_melee = check_melee_range(
      a, me, pos, target, now_combat, melee_range, optional_enemies
    )

    local is_casting = (casting == true)
    local is_channeling = (channeling == true)
    local is_moving = (moving == true)

    if now_combat and not combat_changed and dt > 0 then
      st.combat_elapsed_sec = st.combat_elapsed_sec + dt
      if in_melee then
        st.melee_time_sec = st.melee_time_sec + dt
      end
      if is_casting or is_channeling then
        st.casting_time_sec = st.casting_time_sec + dt
      end
      if is_moving then
        st.moving_time_sec = st.moving_time_sec + dt
      end
      if st.combat_elapsed_sec > 0 then
        st.melee_uptime = Util.clamp(st.melee_time_sec / st.combat_elapsed_sec, 0, 1)
        st.melee_uptime_pct = st.melee_uptime * 100
      end
    end

    -- GCD & ping
    local gcd = 1.0
    if type(a.get_global_cooldown) == "function" then
      local ok_g, g = pcall(a.get_global_cooldown, a, me)
      if ok_g then gcd = Util.clamp(Util.safe_num(g, 1.0), 0.5, 5.0) end
    end
    local ping_ms = 0
    if type(a.get_ping_ms) == "function" then
      local ok_p, p = pcall(a.get_ping_ms, a)
      if ok_p then ping_ms = Util.clamp(Util.safe_num(p, 0), 0, 5000) end
    end

    -- Populate state fields
    st.player = me
    st.valid = (valid == true)
    st.name = (type(name) == "string") and name or ""
    st.class_id = Util.safe_num(class_id, 0)
    st.spec_id = Util.safe_num(spec_id, 0)
    st.hp = hp_n
    st.max_hp = max_hp_n
    st.hp_pct = hp_pct
    st.shield = shield_n
    st.effective_hp = ehp
    st.effective_hp_pct = ehp_pct
    st.mana = mana_n
    st.max_mana = max_mana_n
    st.mana_pct = mana_pct
    st.pos = pos
    st.rot = Util.safe_num(rot, 0)
    st.moving = is_moving
    st.mounted = (mounted == true)
    st.dead = is_dead
    st.ghost = is_ghost
    st.in_combat = now_combat
    st.prev_in_combat = prev_combat
    st.combat_changed = combat_changed
    st.casting = is_casting
    st.channeling = is_channeling
    st.active_spell_id = is_casting and Util.safe_num(cast_id, 0) or 0
    st.active_channel_spell_id = is_channeling and Util.safe_num(chan_id, 0) or 0
    st.cast_remaining = is_casting and normalize_timestamp_remaining(cast_end, now, gt_ms) or 0
    st.channel_remaining = is_channeling and normalize_timestamp_remaining(chan_end, now, gt_ms) or 0
    st.cast_interruptable = is_casting and (cast_int == true) or false
    st.target = target
    st.target_valid = t_valid
    st.target_hostile = t_hostile
    st.target_dist = t_dist
    st.in_melee_range = in_melee
    st.gcd = gcd
    st.ping_ms = ping_ms
    st.now = now
    st.game_time_ms = gt_ms
    st.equipped_items = self:get_equipped_item_ids(me, now)
    st.enemies = (type(optional_enemies) == "table") and optional_enemies or nil
    st.total_ticks = st.total_ticks + 1
    st.degraded = degraded
    st.fault_count = self._fault_count

    -- Optional spec hooks
    local hooks = self._spec_hooks
    if hooks then
      if combat_changed and type(hooks.on_combat_change) == "function" then
        local ok_cc, err_cc = pcall(invoke_hook_combat, hooks.on_combat_change, now_combat, now, st)
        if not ok_cc then
          self._fault_count = self._fault_count + 1
          st.fault_count = self._fault_count
          Util.throttle_error("combat_state.on_combat_change", err_cc, make_err_ctx(a, now))
        end
      end
      if type(hooks.on_capture) == "function" then
        local ok_cap, res_cap = pcall(invoke_hook_capture, hooks.on_capture, st, cfg, a)
        if ok_cap then
          st.spec_data = res_cap
        else
          self._fault_count = self._fault_count + 1
          st.fault_count = self._fault_count
          Util.throttle_error("combat_state.on_capture", res_cap, make_err_ctx(a, now))
        end
      end
    end

    return st
  end

  return inst
end

local default_instance = nil

--- Convenience module-level capture(cfg, adapter).
function M.capture(cfg, adapter)
  if default_instance == nil then
    default_instance = M.new(adapter)
  elseif adapter ~= nil then
    default_instance._adapter = adapter
  end
  return default_instance:capture(cfg, adapter)
end

return M
