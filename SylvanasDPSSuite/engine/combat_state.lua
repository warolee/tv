--[[ SylvanasDPSSuite — engine/combat_state.lua
     Per-tick cached Combat State Engine. Minimizes Sylvanas API calls by
     reading player vitals, resources, auras, cast state, and equipped slots
     once per tick. Also tracks cast-time empowered DoT snapshots (e.g.
     Improved Garrote) via `on_spell_cast`, spec-scoped hooks via
     `set_spec_hooks`, and bounded TTL talent caching. ]]

local Util = require("core/util")

local M = {}

local safe_method  = Util.safe_method
local safe_method1 = Util.safe_method1
local safe_num     = Util.safe_num

local function finite_num(v, fallback)
  if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
    return v
  end
  return fallback
end

local function read_player_fast(me, pt)
  local class_id = me:get_class()
  local in_combat = me:is_in_combat()
  local is_moving = me:is_moving()
  local is_mounted = me:is_mounted()
  local hp = me:get_health()
  local max_hp = me:get_max_health()
  local energy = me:get_power(pt.ENERGY)
  local max_energy = me:get_max_power(pt.ENERGY)
  local cp = me:get_power(pt.COMBOPOINTS)
  local max_cp = me:get_max_power(pt.COMBOPOINTS)
  local mana = me:get_power(pt.MANA)
  local max_mana = me:get_max_power(pt.MANA)
  local casting = me:is_casting_spell()
  local channeling = me:is_channelling_spell()
  local active_spell_id = 0
  if casting then
    active_spell_id = me:get_active_spell_id()
  elseif channeling then
    active_spell_id = me:get_active_channel_spell_id()
  end
  local shield = me:get_total_shield()
  local pos = me:get_position()
  local rot = me:get_rotation()
  local dir = me:get_direction()
  local tgt = me:get_target()
  return class_id, in_combat, is_moving, is_mounted, hp, max_hp,
    energy, max_energy, cp, max_cp, mana, max_mana,
    casting, channeling, active_spell_id, shield, pos, rot, dir, tgt
end

local EMPOWERED_DOT_TTL_SEC   = 45.0
local MAX_EMPOWERED_DOT_UNITS = 128
local EQUIPPED_CACHE_TTL_SEC  = 5.0
local DEFAULT_TALENT_TTL_SEC  = 2.0
local MAX_TALENT_CACHE_SIZE   = 16

-- Default Rogue fallback hooks preserved for unit tests constructing CombatState
-- without invoking `set_spec_hooks`. Calling `set_spec_hooks(nil)` resets cleanly
-- to neutral empty defaults so switching to an unsupported spec leaves zero bleed-through.
local DEFAULT_STEALTH_BUFF_IDS = { 1784, 115191, 11327, 1856, 115192, 185422 }
local DEFAULT_DOT_SNAPSHOTS = {
  [703] = {
    empowered_buff_ids = { 392401, 392403 },
    multiplier = 1.5,
    ttl_sec = EMPOWERED_DOT_TTL_SEC,
  },
}

local function raw_get(tbl, key)
  return tbl[key]
end

local function copy_id_array(src)
  local out = {}
  if type(src) ~= "table" then
    return out
  end
  for i = 1, #src do
    local id = src[i]
    if type(id) == "number" and id > 0 then
      out[#out + 1] = id
    end
  end
  return out
end

local function copy_dot_snapshots(src)
  local out = {}
  if type(src) ~= "table" then
    return out
  end
  for sid, spec in pairs(src) do
    if type(sid) == "number" and sid > 0 and type(spec) == "table" then
      local ttl = safe_num(spec.ttl_sec, EMPOWERED_DOT_TTL_SEC)
      if ttl <= 0 then ttl = EMPOWERED_DOT_TTL_SEC end
      local mult = safe_num(spec.multiplier, 1.5)
      out[sid] = {
        empowered_buff_ids = copy_id_array(spec.empowered_buff_ids),
        multiplier = mult,
        ttl_sec = ttl,
      }
    end
  end
  return out
end

local function read_trinket_slot(me, slot)
  local info = safe_method1(me, "get_item_at_inventory_slot", slot, nil)
  if info == nil then return nil end
  local it = type(info)
  if it ~= "table" and it ~= "userdata" and it ~= "cdata" then
    return nil
  end
  local ok_o, obj = pcall(raw_get, info, "object")
  if ok_o and obj ~= nil then
    local id = safe_num(safe_method(obj, "get_item_id", nil), 0)
    if id > 0 then return id end
  end
  return nil
end

local function normalize_aura_times(exp, dur, now, game_time_ms, has_distinct_ms)
  exp = finite_num(exp, 0)
  dur = finite_num(dur, 0)
  local rem = 0
  local exp_is_ms = false
  if exp > 0 then
    if has_distinct_ms and math.abs(exp - game_time_ms) < math.abs(exp - now) then
      exp_is_ms = true
      rem = (exp - game_time_ms) / 1000
    elseif exp > 1e7 and now < 1e7 then
      exp_is_ms = true
      rem = (exp / 1000) - now
    else
      rem = exp - now
    end
    if rem < 0 then rem = 0 end
  elseif dur == 0 then
    rem = 999
  end
  if exp_is_ms and dur > 100 then
    dur = dur / 1000
  elseif dur > 10000 then
    dur = dur / 1000
  end
  return rem, dur
end

local function fill_aura_map(map, list, now, game_time_ms, has_distinct_ms)
  for i = 1, #list do
    local a = list[i]
    if a then
      local id = a.buff_id or a.spell_id
      if id then
        local rem, dur = normalize_aura_times(a.expire_time or 0, a.duration or 0, now, game_time_ms, has_distinct_ms)
        local prev = map[id]
        if not prev or rem > prev.remains then
          local cnt = a.count
          if type(cnt) ~= "number" or cnt < 1 then cnt = 1 end
          if prev then
            prev.name = a.buff_name or ""
            prev.stacks = cnt
            prev.duration = dur
            prev.remains = rem
            prev.caster = a.caster
          else
            map[id] = {
              id = id,
              name = a.buff_name or "",
              stacks = cnt,
              duration = dur,
              remains = rem,
              caster = a.caster,
            }
          end
        end
      end
    end
  end
end

local function _get_buffs(u) return u:get_buffs() end
local function _get_debuffs(u) return u:get_debuffs() end
local function _get_auras(u) return u:get_auras() end

local function safe_aura_list(unit, primary_fn, primary_name)
  local ok, list = pcall(primary_fn, unit)
  if ok and type(list) == "table" then
    return list
  end
  if not ok then
    list = safe_method(unit, primary_name, nil)
    if type(list) == "table" then
      return list
    end
  end
  local ok2, auras = pcall(_get_auras, unit)
  if ok2 and type(auras) == "table" then
    return auras
  end
  return nil
end

local function index_auras(unit, now, game_time_ms, kind, out_map)
  local map = out_map
  if map then
    for k in pairs(map) do map[k] = nil end
  else
    map = {}
  end
  if unit == nil then return map end
  local has_distinct_ms = type(game_time_ms) == "number" and math.abs(game_time_ms - now * 1000) > 1000

  if kind == "buff" then
    local list = safe_aura_list(unit, _get_buffs, "get_buffs")
    if list then
      fill_aura_map(map, list, now, game_time_ms, has_distinct_ms)
    end
    return map
  elseif kind == "debuff" then
    local list = safe_aura_list(unit, _get_debuffs, "get_debuffs")
    if list then
      fill_aura_map(map, list, now, game_time_ms, has_distinct_ms)
    end
    return map
  end

  -- kind == nil or "all": inspect buffs and debuffs before falling back to get_auras()
  -- (MockAdapter:get_auras returns only buffs).
  local b_list = safe_method(unit, "get_buffs", nil)
  local d_list = safe_method(unit, "get_debuffs", nil)
  local any = false
  if type(b_list) == "table" and #b_list > 0 then
    fill_aura_map(map, b_list, now, game_time_ms, has_distinct_ms)
    any = true
  end
  if type(d_list) == "table" and #d_list > 0 then
    fill_aura_map(map, d_list, now, game_time_ms, has_distinct_ms)
    any = true
  end
  if not any then
    local list = safe_method(unit, "get_auras", nil)
    if type(list) == "table" and #list > 0 then
      fill_aura_map(map, list, now, game_time_ms, has_distinct_ms)
    end
  end
  return map
end

function M.new(adapter)
  local cs = {
    _adapter = adapter,
    _combat_start_at = nil,
    _was_in_combat = false,
    _last_move_at = 0,
    _last_mount_at = 0,
    _last_cast_at = 0,
    _last_cast_spell_id = 0,
    _empowered_dots = {}, -- [guid_or_key] = { [spell_id] = { pmultiplier, applied_at, ttl_sec } }
    _empowered_dot_count = 0,
    _last_dot_prune_at = 0,
    _spell_learned_cache = {},
    _spell_learned_has_entries = false,
    _talent_cache = {}, -- [key] = { val, cached_at, ttl_sec }
    _talent_cache_count = 0,
    _equipped_cache = nil,
    _equipped_cached_at = -1e9,
    _equipped_player = nil,
    _trinkets_cache = nil,
    _trinkets_cached_at = -1e9,
    _stealth_buff_ids = copy_id_array(DEFAULT_STEALTH_BUFF_IDS),
    _dot_snapshots = copy_dot_snapshots(DEFAULT_DOT_SNAPSHOTS),
    _on_spell_cast_hook = nil,
    snapshot = nil,
  }

  function cs:reset()
    self._combat_start_at = nil
    self._was_in_combat = false
    self._last_move_at = 0
    self._last_mount_at = 0
    self._last_cast_at = 0
    self._last_cast_spell_id = 0
    self._empowered_dots = {}
    self._empowered_dot_count = 0
    self._last_dot_prune_at = 0
    self._spell_learned_cache = {}
    self._spell_learned_has_entries = false
    self._talent_cache = {}
    self._talent_cache_count = 0
    self._equipped_cache = nil
    self._equipped_cached_at = -1e9
    self._equipped_player = nil
    self._trinkets_cache = nil
    self._trinkets_cached_at = -1e9
    self.snapshot = nil
  end

  --- Configure active spec hooks matching `specs/_template/spec_template.lua`.
  --- Passing `nil` clears all spec hooks to neutral empty defaults (zero bleed-through).
  function cs:set_spec_hooks(hooks)
    self._talent_cache = {}
    self._talent_cache_count = 0
    self._spell_learned_cache = {}
    self._spell_learned_has_entries = false
    self._empowered_dots = {}
    self._empowered_dot_count = 0
    self._last_dot_prune_at = 0

    if type(hooks) ~= "table" then
      self._stealth_buff_ids = {}
      self._dot_snapshots = {}
      self._on_spell_cast_hook = nil
      return
    end

    self._stealth_buff_ids = copy_id_array(hooks.stealth_buff_ids)
    self._dot_snapshots = copy_dot_snapshots(hooks.dot_snapshots)
    if type(hooks.on_spell_cast) == "function" then
      self._on_spell_cast_hook = hooks.on_spell_cast
    else
      self._on_spell_cast_hook = nil
    end
  end

  function cs:_prune_empowered_dots(now)
    local count = 0
    for ukey, by_spell in pairs(self._empowered_dots) do
      local any_left = false
      for sid, entry in pairs(by_spell) do
        local ttl = (entry and entry.ttl_sec) or EMPOWERED_DOT_TTL_SEC
        if not entry or (now - (entry.applied_at or 0)) > ttl or now < (entry.applied_at or 0) then
          by_spell[sid] = nil
        else
          any_left = true
        end
      end
      if not any_left then
        self._empowered_dots[ukey] = nil
      else
        count = count + 1
      end
    end
    self._empowered_dot_count = count
    self._last_dot_prune_at = now
  end

  function cs:_evict_oldest_empowered_dot()
    local oldest_key = nil
    local oldest_t = math.huge
    for ukey, by_spell in pairs(self._empowered_dots) do
      local unit_latest = -math.huge
      for _, entry in pairs(by_spell) do
        local t = (entry and entry.applied_at) or 0
        if t > unit_latest then unit_latest = t end
      end
      if unit_latest < oldest_t then
        oldest_t = unit_latest
        oldest_key = ukey
      end
    end
    if oldest_key ~= nil then
      self._empowered_dots[oldest_key] = nil
      if self._empowered_dot_count > 0 then
        self._empowered_dot_count = self._empowered_dot_count - 1
      end
    end
  end

  function cs:invalidate_talent_cache()
    self._spell_learned_cache = {}
    self._spell_learned_has_entries = false
    self._talent_cache = {}
    self._talent_cache_count = 0
  end

  --- Retrieve a cached talent/detection value if present and unexpired (guards clock jumps).
  --- Preserves `false` return values safely.
  function cs:get_talent_cache(key)
    local entry = self._talent_cache[key]
    if entry == nil then
      return nil
    end
    local now = self._adapter:now()
    if now < entry.cached_at or (now - entry.cached_at) >= entry.ttl_sec then
      self._talent_cache[key] = nil
      if self._talent_cache_count > 0 then
        self._talent_cache_count = self._talent_cache_count - 1
      end
      return nil
    end
    return entry.val
  end

  --- Cache a talent/detection value under `key` with TTL (default 2.0s), bounded to <= 16 entries.
  function cs:set_talent_cache(key, val, ttl_sec)
    if key == nil then return end
    local now = self._adapter:now()
    local ttl = safe_num(ttl_sec, DEFAULT_TALENT_TTL_SEC)
    if ttl <= 0 then ttl = DEFAULT_TALENT_TTL_SEC end

    local existing = self._talent_cache[key]
    if existing ~= nil then
      existing.val = val
      existing.cached_at = now
      existing.ttl_sec = ttl
      return
    end

    if self._talent_cache_count >= MAX_TALENT_CACHE_SIZE then
      local count = 0
      for k, e in pairs(self._talent_cache) do
        if now < e.cached_at or (now - e.cached_at) >= e.ttl_sec then
          self._talent_cache[k] = nil
        else
          count = count + 1
        end
      end
      self._talent_cache_count = count
      if self._talent_cache_count >= MAX_TALENT_CACHE_SIZE then
        local oldest_key = nil
        local oldest_t = math.huge
        for k, e in pairs(self._talent_cache) do
          if e.cached_at < oldest_t then
            oldest_t = e.cached_at
            oldest_key = k
          end
        end
        if oldest_key ~= nil then
          self._talent_cache[oldest_key] = nil
          if self._talent_cache_count > 0 then
            self._talent_cache_count = self._talent_cache_count - 1
          end
        end
      end
    end

    self._talent_cache[key] = {
      val = val,
      cached_at = now,
      ttl_sec = ttl,
    }
    self._talent_cache_count = self._talent_cache_count + 1
  end

  function cs:get_equipped_item_ids()
    return self._equipped_cache or {}
  end

  function cs:_refresh_equipped_cache(me, now)
    local eq = nil
    if type(self._adapter.get_equipped_item_ids) == "function" then
      local ok, res = pcall(self._adapter.get_equipped_item_ids, self._adapter, me)
      if ok and type(res) == "table" then
        eq = res
      end
    end
    local t1, t2 = nil, nil
    if eq then
      t1 = eq[13]
      t2 = eq[14]
    else
      eq = {}
      t1 = read_trinket_slot(me, 13)
      t2 = read_trinket_slot(me, 14)
      if t1 then eq[13] = t1 end
      if t2 then eq[14] = t2 end
    end
    self._equipped_cache = eq
    self._equipped_cached_at = now
    self._equipped_player = me
    self._trinkets_cache = { slot13 = t1, slot14 = t2 }
    self._trinkets_cached_at = now
  end

  function cs:is_learned(id_or_list)
    if type(id_or_list) == "number" then
      local cached = self._spell_learned_cache[id_or_list]
      if cached ~= nil then return cached end
      local v = (self._adapter:is_spell_learned(id_or_list) or self._adapter:has_spell(id_or_list)) == true
      self._spell_learned_cache[id_or_list] = v
      self._spell_learned_has_entries = true
      return v
    elseif type(id_or_list) == "table" then
      for i = 1, #id_or_list do
        if self:is_learned(id_or_list[i]) then
          return true
        end
      end
    end
    return false
  end

  function cs:resolve_spell_id(id_or_list)
    if type(id_or_list) == "number" then
      return id_or_list
    end
    if type(id_or_list) == "table" then
      for i = 1, #id_or_list do
        if self:is_learned(id_or_list[i]) then
          return id_or_list[i]
        end
      end
      return id_or_list[1]
    end
    return nil
  end

  --- Hook called from `core.register_on_spell_cast_callback` to track
  --- player casts and spec-configured empowered DoT snapshots.
  function cs:on_spell_cast(spell_id, caster, target)
    local me = self._adapter:get_local_player()
    if not me or caster ~= me then
      return
    end
    local now = self._adapter:now()
    self._last_cast_at = now
    self._last_cast_spell_id = spell_id or 0

    local spec_dot = self._dot_snapshots[spell_id]
    if spec_dot and target then
      local snap = self.snapshot
      local empowered = false
      if snap and snap.player then
        empowered = snap.player.stealthed == true
        if not empowered and #spec_dot.empowered_buff_ids > 0 then
          empowered = self:has_buff(snap, spec_dot.empowered_buff_ids)
        end
      end
      local key = tostring(target)
      local rec = self._empowered_dots[key]
      if not rec then
        if self._empowered_dot_count >= MAX_EMPOWERED_DOT_UNITS then
          self:_prune_empowered_dots(now)
          if self._empowered_dot_count >= MAX_EMPOWERED_DOT_UNITS then
            self:_evict_oldest_empowered_dot()
          end
        end
        rec = {}
        self._empowered_dots[key] = rec
        self._empowered_dot_count = self._empowered_dot_count + 1
      end
      rec[spell_id] = {
        pmultiplier = empowered and spec_dot.multiplier or 1.0,
        applied_at = now,
        ttl_sec = spec_dot.ttl_sec or EMPOWERED_DOT_TTL_SEC,
      }
    end

    if self._on_spell_cast_hook then
      local ok_hook, err_hook = pcall(self._on_spell_cast_hook, spell_id, caster, target, self)
      if not ok_hook and self._adapter and self._adapter.log_warning then
        self._adapter:log_warning("[CombatState] spec on_spell_cast hook failed: " .. tostring(err_hook))
      end
    end
  end

  function cs:get_dot_pmultiplier(target, spell_id, current_remains)
    if not target then return 1.0 end
    local key = tostring(target)
    local rec = self._empowered_dots[key]
    local entry = rec and rec[spell_id]
    if not entry then return 1.0 end
    local now = self._adapter:now()
    local ttl = entry.ttl_sec or EMPOWERED_DOT_TTL_SEC
    if (current_remains ~= nil and current_remains <= 0)
        or (now - (entry.applied_at or 0)) > ttl
        or now < (entry.applied_at or 0) then
      rec[spell_id] = nil
      if next(rec) == nil then
        self._empowered_dots[key] = nil
        if self._empowered_dot_count > 0 then
          self._empowered_dot_count = self._empowered_dot_count - 1
        end
      end
      return 1.0
    end
    return entry.pmultiplier or 1.0
  end

  --- Index a unit's auras into a lightweight map keyed by buff/spell ID with
  --- duration/expiry ms normalization. Optional `out_map` enables table reuse.
  function cs:index_unit_auras(unit, now, kind, game_time_ms, out_map)
    if now == nil then
      now = self._adapter:now()
    end
    if game_time_ms == nil then
      local snap = self.snapshot
      if snap and snap.now == now and snap.game_time_ms ~= nil then
        game_time_ms = snap.game_time_ms
      else
        game_time_ms = self._adapter:game_time_ms()
      end
    end
    return index_auras(unit, now, game_time_ms, kind, out_map)
  end

  function cs:aura_info(aura_map, id_or_list)
    if not aura_map then return nil end
    if type(id_or_list) == "number" then
      return aura_map[id_or_list]
    end
    if type(id_or_list) == "table" then
      local best = nil
      for i = 1, #id_or_list do
        local e = aura_map[id_or_list[i]]
        if e and (not best or e.remains > best.remains) then
          best = e
        end
      end
      return best
    end
    return nil
  end

  function cs:has_buff(snap, id_or_list)
    return self:aura_info(snap.player.buffs, id_or_list) ~= nil
  end

  function cs:buff_remains(snap, id_or_list)
    local a = self:aura_info(snap.player.buffs, id_or_list)
    return a and a.remains or 0
  end

  function cs:buff_stacks(snap, id_or_list)
    local a = self:aura_info(snap.player.buffs, id_or_list)
    return a and a.stacks or 0
  end

  function cs:has_debuff(unit_auras, id_or_list)
    return self:aura_info(unit_auras, id_or_list) ~= nil
  end

  function cs:debuff_remains(unit_auras, id_or_list)
    local a = self:aura_info(unit_auras, id_or_list)
    return a and a.remains or 0
  end

  function cs:debuff_stacks(unit_auras, id_or_list)
    local a = self:aura_info(unit_auras, id_or_list)
    return a and a.stacks or 0
  end

  --- Pandemic check: refreshable if remaining <= base_duration * ratio (default 0.30).
  function cs:is_refreshable(remains, base_duration, ratio)
    if remains <= 0 then return true end
    return remains <= (base_duration * (ratio or 0.30))
  end

  function cs:capture(cfg)
    local now = self._adapter:now()
    local game_time_ms = self._adapter:game_time_ms()
    if (now - (self._last_dot_prune_at or 0)) >= 10.0 or now < (self._last_dot_prune_at or 0) then
      self:_prune_empowered_dots(now)
    end
    local me = self._adapter:get_local_player()
    if not me then
      self.snapshot = nil
      return nil
    end

    local pt = self._adapter:power_types()
    local spec_id = self._adapter:get_specialization_id(me)
    local ok_fast, class_id, in_combat, is_moving, is_mounted, hp, max_hp,
      energy, max_energy, cp, max_cp, mana, max_mana,
      casting, channeling, active_spell_id, shield, position, rotation, direction, target
      = pcall(read_player_fast, me, pt)

    if ok_fast then
      class_id   = finite_num(class_id, 0)
      in_combat  = (in_combat == true)
      is_moving  = (is_moving == true)
      is_mounted = (is_mounted == true)
      hp         = finite_num(hp, 1)
      max_hp     = finite_num(max_hp, 1)
      energy     = finite_num(energy, 0)
      max_energy = finite_num(max_energy, 100)
      cp         = finite_num(cp, 0)
      max_cp     = finite_num(max_cp, 5)
      mana       = finite_num(mana, 0)
      max_mana   = finite_num(max_mana, 0)
      casting    = (casting == true)
      channeling = (channeling == true)
      active_spell_id = finite_num(active_spell_id, 0)
      shield     = finite_num(shield, 0)
      rotation   = finite_num(rotation, 0)
    else
      -- Fault-isolated slow path: one throwing method never clobbers other fields.
      class_id   = safe_num(safe_method(me, "get_class", 0), 0)
      in_combat  = safe_method(me, "is_in_combat", false) == true
      is_moving  = safe_method(me, "is_moving", false) == true
      is_mounted = safe_method(me, "is_mounted", false) == true
      hp         = safe_num(safe_method(me, "get_health", 1), 1)
      max_hp     = safe_num(safe_method(me, "get_max_health", 1), 1)
      energy     = safe_num(safe_method1(me, "get_power", pt.ENERGY, 0), 0)
      max_energy = safe_num(safe_method1(me, "get_max_power", pt.ENERGY, 100), 100)
      cp         = safe_num(safe_method1(me, "get_power", pt.COMBOPOINTS, 0), 0)
      max_cp     = safe_num(safe_method1(me, "get_max_power", pt.COMBOPOINTS, 5), 5)
      mana       = safe_num(safe_method1(me, "get_power", pt.MANA, 0), 0)
      max_mana   = safe_num(safe_method1(me, "get_max_power", pt.MANA, 0), 0)
      casting    = safe_method(me, "is_casting_spell", false) == true
      channeling = safe_method(me, "is_channelling_spell", false) == true
      active_spell_id = 0
      if casting then
        active_spell_id = safe_num(safe_method(me, "get_active_spell_id", 0), 0)
      elseif channeling then
        active_spell_id = safe_num(safe_method(me, "get_active_channel_spell_id", 0), 0)
      end
      shield     = safe_num(safe_method(me, "get_total_shield", 0), 0)
      position   = safe_method(me, "get_position", nil)
      rotation   = safe_num(safe_method(me, "get_rotation", 0), 0)
      direction  = safe_method(me, "get_direction", nil)
      target     = safe_method(me, "get_target", nil)
    end

    if max_hp <= 0 then max_hp = 1 end
    if max_energy <= 0 then max_energy = 100 end
    if max_cp <= 0 then max_cp = 5 end

    if in_combat then
      if not self._combat_start_at then self._combat_start_at = now end
    else
      if self._was_in_combat then
        self._equipped_cached_at = -1e9
        self._trinkets_cached_at = -1e9
      end
      self._combat_start_at = nil
      if self._spell_learned_has_entries then
        self._spell_learned_cache = {}
        self._spell_learned_has_entries = false
      end
    end
    self._was_in_combat = in_combat
    if is_moving then self._last_move_at = now end
    if is_mounted then self._last_mount_at = now end

    local ping_ms = self._adapter:get_ping_ms()
    local gcd = self._adapter:get_global_cooldown(me)
    local buffs = index_auras(me, now, game_time_ms, "buff")
    local debuffs = index_auras(me, now, game_time_ms, "debuff")

    local stealthed = false
    local stealth_ids = self._stealth_buff_ids
    for i = 1, #stealth_ids do
      if buffs[stealth_ids[i]] ~= nil then
        stealthed = true
        break
      end
    end

    -- Refresh equipped item IDs / trinkets every 5s, on OOC transition, player change, or clock jump
    if not self._equipped_cache or self._equipped_player ~= me
        or (now - self._equipped_cached_at) > EQUIPPED_CACHE_TTL_SEC
        or now < self._equipped_cached_at then
      self:_refresh_equipped_cache(me, now)
    end

    local dismount_grace = (cfg and cfg.runtime and cfg.runtime.dismountGraceSec) or 0.8
    local dismount_elapsed = now - (self._last_mount_at or 0)
    if dismount_elapsed < 0 then dismount_elapsed = 0 end

    local combat_time_sec = 0
    if self._combat_start_at then
      combat_time_sec = now - self._combat_start_at
      if combat_time_sec < 0 then combat_time_sec = 0 end
    end

    local standing_sec = 0
    if not is_moving then
      standing_sec = now - (self._last_move_at or now)
      if standing_sec < 0 then standing_sec = 0 end
    end

    local snap = {
      now = now,
      game_time_ms = game_time_ms,
      ping_ms = ping_ms,
      ping_sec = ping_ms / 1000,
      gcd = gcd,
      in_combat = in_combat,
      combat_time_sec = combat_time_sec,
      instance = self._adapter:get_instance_context(),
      _combat_state = self,
      player = {
        unit = me,
        class_id = class_id,
        spec_id = spec_id,
        hp = hp,
        max_hp = max_hp,
        hp_pct = (hp / max_hp) * 100,
        shield = shield,
        energy = energy,
        max_energy = max_energy,
        energy_pct = (energy / max_energy) * 100,
        energy_deficit = max_energy - energy,
        cp = cp,
        max_cp = max_cp,
        cp_deficit = max_cp - cp,
        mana = mana,
        max_mana = max_mana,
        is_moving = is_moving,
        standing_sec = standing_sec,
        is_mounted = is_mounted,
        dismount_ready = (not is_mounted) and (dismount_elapsed >= dismount_grace),
        stealthed = stealthed,
        casting = casting,
        channeling = channeling,
        active_spell_id = active_spell_id,
        buffs = buffs,
        debuffs = debuffs,
        equipped_items = self._equipped_cache,
        trinkets = self._trinkets_cache,
        position = position,
        rotation = rotation,
        direction = direction,
        target = target,
      },
      aura_cache_fn = function(unit, kind)
        return index_auras(unit, now, game_time_ms, kind)
      end,
    }

    self.snapshot = snap
    return snap
  end

  return cs
end

return M
