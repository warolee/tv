--[[ SylvanasDPSSuite — tests/mock_adapter.lua
     Deterministic mock implementation of the APIAdapter contract for
     offline unit tests, 12-scenario regression tests, replay, and benchmarks. ]]

local M = {}

local POWER_TYPES = {
  HEALTH = -2, NONE = -1, MANA = 0, RAGE = 1, FOCUS = 2,
  ENERGY = 3, COMBOPOINTS = 4, RUNES = 5, RUNICPOWER = 6,
}

local CLASS_IDS = { ROGUE = 4 }

function M.make_unit(spec)
  spec = spec or {}
  local u = {
    DMG = { ANY = 1, PHYSICAL = 2, MAGICAL = 4 },
    _valid = spec.valid ~= false,
    _dead = spec.dead == true,
    _unit = spec.is_unit ~= false,
    _player = spec.is_player == true,
    _boss = spec.is_boss == true,
    _dummy = spec.is_dummy == true,
    _in_combat = spec.in_combat == true,
    _mounted = spec.is_mounted == true,
    _moving = spec.is_moving == true,
    _casting = spec.is_casting == true,
    _channeling = spec.is_channeling == true,
    _interruptable = spec.interruptable == true,
    _cast_id = spec.cast_spell_id or 0,
    _cast_start = spec.cast_start or 0,
    _cast_end = spec.cast_end or 0,
    _name = spec.name or "Unit",
    _npc_id = spec.npc_id or 1000,
    _class_id = spec.class_id or 4,
    _spec_id = spec.spec_id or 1,
    _hp = spec.hp or 100000,
    _max_hp = spec.max_hp or 100000,
    _shield = spec.shield or 0,
    _powers = spec.powers or { [POWER_TYPES.ENERGY] = 100, [POWER_TYPES.COMBOPOINTS] = 0, [POWER_TYPES.MANA] = 0 },
    _max_powers = spec.max_powers or { [POWER_TYPES.ENERGY] = 100, [POWER_TYPES.COMBOPOINTS] = 7, [POWER_TYPES.MANA] = 0 },
    _pos = spec.pos or { x = 0, y = 0, z = 0 },
    _rot = spec.rot or 0,
    _br = spec.bounding_radius or 0.5,
    _buffs = spec.buffs or {},
    _debuffs = spec.debuffs or {},
    _hostile = spec.hostile == true,
    _friendly = spec.friendly == true,
    _tank = spec.is_tank == true,
    _immune = spec.immune == true,
    _cc_weak = spec.cc_weak == true,
    _ttd = spec.ttd,
    _target = spec.target,
    _trinket1 = spec.trinket1,
    _trinket2 = spec.trinket2,
    _item_cds = spec.item_cds or {},
  }

  function u:is_valid() return self._valid end
  function u:is_dead() return self._dead end
  function u:is_unit() return self._unit end
  function u:is_player() return self._player end
  function u:is_boss() return self._boss end
  function u:is_in_combat() return self._in_combat end
  function u:is_mounted() return self._mounted end
  function u:is_moving() return self._moving end
  function u:is_casting_spell() return self._casting end
  function u:is_channelling_spell() return self._channeling end
  function u:is_active_spell_interruptable() return self._interruptable end
  function u:get_active_spell_id() return self._cast_id end
  function u:get_active_channel_spell_id() return self._cast_id end
  function u:get_active_spell_cast_start_time() return self._cast_start end
  function u:get_active_spell_cast_end_time() return self._cast_end end
  function u:get_active_channel_cast_start_time() return self._cast_start end
  function u:get_active_channel_cast_end_time() return self._cast_end end
  function u:get_name() return self._name end
  function u:get_npc_id() return self._npc_id end
  function u:get_class() return self._class_id end
  function u:get_specialization_id() return self._spec_id end
  function u:get_health() return self._hp end
  function u:get_max_health() return self._max_hp end
  function u:get_total_shield() return self._shield end
  function u:get_power(pt) return self._powers[pt] or 0 end
  function u:get_max_power(pt) return self._max_powers[pt] or 0 end
  function u:get_position() return self._pos end
  function u:get_rotation() return self._rot end
  function u:get_direction() return { x = 1, y = 0, z = 0 } end
  function u:get_bounding_radius() return self._br end
  function u:get_buffs() return self._buffs end
  function u:get_debuffs() return self._debuffs end
  function u:get_auras() return self._buffs end
  function u:can_attack(_other) return self._hostile end
  function u:is_friend_with(_other) return self._friendly end
  function u:is_damage_immune(_flag) return self._immune end
  function u:is_cc_weak() return self._cc_weak end
  function u:get_target() return self._target end
  function u:time_to_die() return self._ttd end
  function u:get_item_cooldown(id) return self._item_cds[id] or 0 end
  function u:get_item_at_inventory_slot(slot)
    local id = (slot == 13 and self._trinket1) or (slot == 14 and self._trinket2) or nil
    if not id then return nil end
    return { slot_id = slot, object = { get_item_id = function() return id end } }
  end

  return u
end

function M.new(opts)
  opts = opts or {}
  local a = {
    is_mock = true,
    _now = opts.now or 100.0,
    _ping_ms = opts.ping_ms or 35,
    _gcd = opts.gcd or 1.0,
    _player = opts.player,
    _objects = opts.objects or {},
    _learned = opts.learned or {},
    _cooldowns = opts.cooldowns or {},
    _charges = opts.charges or {},
    _spell_costs = opts.spell_costs or {},
    _equipped_item_ids = opts.equipped_item_ids,
    _izi_spells = opts.izi_spells or {},
    _degraded_override = opts.degraded_capabilities,
    _incoming = { total = 0, phys = 0, mag = 0 },
    _files = {},
    _logs = {},
    _casts = {},
    _items_used = {},
    _los = opts.los ~= false,
    _defensive_allowed = true,
    _caps = opts.caps or {
      core = true, object_manager = true, spell_book = true, spell_costs = true,
      equipped_items = true, input = true,
      graphics_2d = true, graphics_los = true, file_io = true, sound = true,
      cpu_ticks = true, izi_sdk = true, health_prediction = true, target_selector = true,
      buff_manager = true, unit_helper = true, spell_helper = true, plugin_helper = true,
      dungeons_helper = true, dbm = false, bigwigs = false, cast_callback = true,
    },
    _caps_cache = nil,
    _caps_cached_at = -1e9,
    _instance = opts.instance or { instance_id = 0, instance_name = "Test Arena", difficulty_id = 0, keystone_level = 0, map_id = 0, kind = "raid" },
  }

  function a:set_time(t) self._now = t end
  function a:advance_time(dt) self._now = self._now + dt end
  function a:set_player(p) self._player = p end
  function a:set_objects(objs) self._objects = objs end
  function a:set_incoming(total, phys, mag) self._incoming = { total = total or 0, phys = phys or 0, mag = mag or 0 } end
  function a:set_learned(tbl) self._learned = tbl end
  function a:set_cooldown(id, rem) self._cooldowns[id] = rem end
  function a:set_spell_cost(spell_id, cost, power_type)
    if power_type == nil then
      self._spell_costs[spell_id] = cost
      return
    end
    local entry = self._spell_costs[spell_id]
    if type(entry) ~= "table" then
      entry = {}
      self._spell_costs[spell_id] = entry
    end
    if type(entry[1]) == "table" then
      for i = 1, #entry do
        if entry[i].cost_type == power_type then
          entry[i].cost = cost
          return
        end
      end
      entry[#entry + 1] = { cost = cost, min_cost = cost, cost_type = power_type }
    else
      entry[power_type] = cost
    end
  end
  function a:set_equipped_item_ids(tbl) self._equipped_item_ids = tbl end
  function a:degrade(cap_name)
    self._caps[cap_name] = false
    self._caps_cache = nil
    self._degraded_cache = nil
  end

  function a:power_types() return POWER_TYPES end
  function a:class_ids() return CLASS_IDS end
  function a:spec_enum() return nil end
  function a:capabilities(force_refresh)
    local now = self._now
    if not force_refresh and self._caps_cache ~= nil then
      local age = now - self._caps_cached_at
      if age >= 0 and age < 5.0 then
        return self._caps_cache
      end
    end
    self._caps_cache = self._caps
    self._caps_cached_at = now
    self._degraded_cache = nil
    return self._caps_cache
  end
  function a:degraded_capabilities(force_refresh)
    if self._degraded_override ~= nil then
      return self._degraded_override
    end
    local caps = self:capabilities(force_refresh)
    if self._degraded_cache ~= nil then
      return self._degraded_cache
    end
    local names = {}
    for k, v in pairs(caps) do
      if v == false then
        names[#names + 1] = k
      end
    end
    table.sort(names)
    local out = {}
    for i = 1, #names do
      local k = names[i]
      out[i] = {
        capability = k,
        severity = "degraded",
        reason = "capability disabled in MockAdapter",
        impact = "mock degraded fallback active",
      }
    end
    self._degraded_cache = out
    return out
  end
  function a:now() return self._now end
  function a:game_time_ms() return self._now * 1000 end
  function a:now_us() return os.clock() * 1e6 end
  function a:get_ping_ms() return self._ping_ms end
  function a:log(msg) self._logs[#self._logs + 1] = { level = "info", msg = msg } end
  function a:log_warning(msg) self._logs[#self._logs + 1] = { level = "warn", msg = msg } end
  function a:log_error(msg) self._logs[#self._logs + 1] = { level = "err", msg = msg } end
  function a:play_sound(_fdid) end
  function a:get_local_player() return self._player end
  function a:get_all_objects() return self._objects end
  function a:get_ts_targets() return nil end
  function a:get_specialization_id(me) return me and me:get_specialization_id() or 1 end
  function a:get_global_cooldown(_me) return self._gcd end
  function a:has_spell(id) return self._learned[id] == true end
  function a:is_spell_learned(id) return self._learned[id] == true end
  function a:get_spell_cooldown(id) return self._cooldowns[id] or 0 end
  function a:get_spell_charges(id)
    local c = self._charges[id]
    if c then return c[1], c[2] end
    return ((self._cooldowns[id] or 0) <= 0.1) and 1 or 0, 1
  end
  function a:get_spell_name(id) return "Spell_" .. tostring(id) end
  function a:get_spell_cost(id)
    local entry = self._spell_costs[id]
    if type(entry) == "table" then return entry end
    return nil
  end
  function a:get_spell_resource_cost(spell_id, power_type, fallback)
    if not spell_id then return fallback end
    local entry = self._spell_costs[spell_id]
    if type(entry) == "number" then
      if entry == entry and entry ~= math.huge and entry ~= -math.huge and entry >= 0 then
        return entry
      end
      return fallback
    end
    if type(entry) == "table" then
      if power_type ~= nil and type(entry[power_type]) == "number" then
        local c = entry[power_type]
        if c == c and c ~= math.huge and c ~= -math.huge and c >= 0 then
          return c
        end
      end
      for i = 1, #entry do
        local s = entry[i]
        if type(s) == "table" and (power_type == nil or s.cost_type == power_type) then
          local c = s.cost
          if type(c) == "number" and c == c and c ~= math.huge and c ~= -math.huge and c >= 0 then
            return c
          end
          local mc = s.min_cost
          if type(mc) == "number" and mc == mc and mc ~= math.huge and mc ~= -math.huge and mc >= 0 then
            return mc
          end
        end
      end
      if power_type == nil and type(entry[POWER_TYPES.ENERGY]) == "number" then
        return entry[POWER_TYPES.ENERGY]
      end
    end
    return fallback
  end
  function a:get_equipped_item_ids(me)
    local out = {}
    if type(self._equipped_item_ids) == "table" then
      for slot, item_id in pairs(self._equipped_item_ids) do
        out[slot] = item_id
      end
      return out
    end
    if me == nil then
      return out
    end
    if type(me.get_equipped_items) == "function" then
      local items = me:get_equipped_items()
      if type(items) == "table" then
        for _, info in pairs(items) do
          if type(info) == "table" and info.slot_id and info.object and type(info.object.get_item_id) == "function" then
            local id = info.object:get_item_id()
            if type(id) == "number" and id > 0 then
              out[info.slot_id] = id
            end
          end
        end
      end
    end
    local has_any = false
    for _ in pairs(out) do has_any = true; break end
    if not has_any and type(me.get_item_at_inventory_slot) == "function" then
      for slot = 1, 19 do
        local info = me:get_item_at_inventory_slot(slot)
        if type(info) == "table" and info.object and type(info.object.get_item_id) == "function" then
          local id = info.object:get_item_id()
          if type(id) == "number" and id > 0 then
            out[slot] = id
          end
        end
      end
    end
    return out
  end
  function a:get_izi_spell(id_or_list)
    local key
    if type(id_or_list) == "table" then
      key = table.concat(id_or_list, ",")
    else
      key = tostring(id_or_list)
    end
    return self._izi_spells[key]
  end
  function a:is_line_of_sight(_a, _b) return self._los end
  function a:get_incoming_damage(_u, _w)
    if not self._caps.health_prediction then return 0, 0, 0 end
    return self._incoming.total, self._incoming.phys, self._incoming.mag
  end
  function a:is_defensive_allowed() return self._defensive_allowed end
  function a:set_defensive_block_time(_s) end
  function a:is_tank(u) return u and u._tank == true end
  function a:is_dummy(u) return u and u._dummy == true end
  function a:get_instance_context() return self._instance end
  function a:get_time_to_die_unit(u) return u and u._ttd or nil end
  function a:get_time_to_die_global() return nil end
  function a:cast_spell(sid, target, reason, _opts)
    self._casts[#self._casts + 1] = { spell_id = sid, target = target, reason = reason, t = self._now }
    return true
  end
  function a:use_item(item_id)
    self._items_used[#self._items_used + 1] = { item_id = item_id, t = self._now }
    return true
  end
  function a:read_data_file(rel)
    if not self._caps.file_io then return nil end
    return self._files[rel]
  end
  function a:write_data_file(rel, content, _folder)
    if not self._caps.file_io then return false end
    self._files[rel] = content
    return true
  end
  function a:register_addon_bridges(on_start, on_stop, on_msg)
    self._bridge_hooks = { start = on_start, stop = on_stop, msg = on_msg }
    return { dbm = self._caps.dbm == true, bigwigs = self._caps.bigwigs == true }
  end
  function a:is_key_pressed(_vk) return false end

  return a
end

--- Helper to build a standard Midnight Assassination Rogue talent map.
function M.default_assa_learned(extra)
  local base = {
    [1784] = true, [1856] = true, [8676] = true, [703] = true,
    [1329] = true, [51723] = true, [1247227] = true, [1943] = true,
    [5938] = true, [32645] = true, [315496] = true, [360194] = true,
    [385627] = true, [381623] = true, [1293340] = true,
    [2823] = true, [381664] = true, [381637] = true, [3408] = true, [5761] = true,
    [1766] = true, [408] = true, [1833] = true, [1966] = true, [31224] = true, [5277] = true, [185311] = true,
    [57934] = true,
    -- Talents
    [108208] = true, [381632] = true, [111240] = true, [381799] = true,
    [421975] = true, [1267182] = true, [193531] = true,
    [457052] = true, [457058] = true, -- Deathstalker
    [1265385] = true, [1265387] = true, -- Implacable Apex
  }
  if extra then
    for k, v in pairs(extra) do base[k] = v end
  end
  return base
end

return M
