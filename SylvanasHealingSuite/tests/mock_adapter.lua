--[[ SylvanasHealingSuite — tests/mock_adapter.lua
     Deterministic mock implementation of the Healing Suite APIAdapter contract
     supporting 1..40 player rosters, dispels, shields, optional subgroup/
     connection probes, graphics capture & fault injection, BW/DBM bridges,
     file I/O faults, and strict manual-control-only safety (zero cast APIs).
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")
local APICapabilities = require("core/api_capabilities")

local M = {}

local POWER_TYPES = {
  HEALTH = -2,
  NONE = -1,
  MANA = 0,
  RAGE = 1,
  FOCUS = 2,
  ENERGY = 3,
  COMBOPOINTS = 4,
  RUNES = 5,
  RUNICPOWER = 6,
  SOULSHARDS = 7,
  LUNARPOWER = 8,
  HOLYPOWER = 9,
  MAELSTROM = 11,
  CHI = 12,
  INSANITY = 13,
  ARCANECHARGES = 16,
  FURY = 17,
  PAIN = 18,
  ESSENCE = 19,
}

local CLASS_IDS = {
  WARRIOR = 1,
  PALADIN = 2,
  HUNTER = 3,
  ROGUE = 4,
  PRIEST = 5,
  DEATHKNIGHT = 6,
  SHAMAN = 7,
  MAGE = 8,
  WARLOCK = 9,
  MONK = 10,
  DRUID = 11,
  DEMONHUNTER = 12,
  EVOKER = 13,
}

local BUFF_TYPES = {
  MAGIC = 1,
  CURSE = 2,
  DISEASE = 3,
  POISON = 4,
  STEALTH = 5,
  ENRAGE = 9,
}

local GROUP_ROLES = {
  NONE = -1,
  TANK = 0,
  HEALER = 1,
  DAMAGER = 2,
}

local function role_to_int(role)
  if role == "tank" or role == GROUP_ROLES.TANK then return GROUP_ROLES.TANK end
  if role == "healer" or role == GROUP_ROLES.HEALER then return GROUP_ROLES.HEALER end
  if role == "dps" or role == "damager" or role == GROUP_ROLES.DAMAGER then return GROUP_ROLES.DAMAGER end
  return GROUP_ROLES.NONE
end

local function int_to_role(rid)
  if rid == GROUP_ROLES.TANK then return "tank" end
  if rid == GROUP_ROLES.HEALER then return "healer" end
  if rid == GROUP_ROLES.DAMAGER then return "dps" end
  return "unknown"
end

local function dist_3d(a, b)
  if not (type(a) == "table" and type(b) == "table") then
    return 0
  end
  local dx = (a.x or 0) - (b.x or 0)
  local dy = (a.y or 0) - (b.y or 0)
  local dz = (a.z or 0) - (b.z or 0)
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function maybe_throw(u, method_name)
  local t = u._throw_on
  if type(t) == "table" then
    local val = t[method_name]
    if val then
      if type(val) == "string" then
        error(val, 2)
      end
      error("injected unit fault on " .. method_name, 2)
    end
  end
end

local function copy_aura_list(list)
  local out = {}
  if type(list) == "table" then
    for i = 1, #list do
      local a = list[i]
      if type(a) == "table" then
        local c = Util.shallow_copy(a)
        if type(c.type) == "string" then
          local upper = string.upper(c.type)
          if BUFF_TYPES[upper] ~= nil then
            c.type_name = upper
            c.type = BUFF_TYPES[upper]
          end
        end
        out[i] = c
      else
        out[i] = a
      end
    end
  end
  return out
end

--- Create a deterministic mock game_object unit.
function M.make_unit(opts)
  opts = opts or {}
  local max_hp = opts.max_hp
  if max_hp == nil then max_hp = 1000000 end
  local hp = opts.hp
  if hp == nil then
    if opts.hp_pct ~= nil then
      hp = max_hp * (opts.hp_pct / 100)
    else
      hp = max_hp
    end
  end

  local role_id
  if opts.group_role ~= nil then
    role_id = role_to_int(opts.group_role)
  elseif opts.role ~= nil then
    role_id = role_to_int(opts.role)
  elseif opts.is_tank then
    role_id = GROUP_ROLES.TANK
  elseif opts.is_healer then
    role_id = GROUP_ROLES.HEALER
  else
    role_id = GROUP_ROLES.DAMAGER
  end

  local powers = {}
  if type(opts.powers) == "table" then
    for k, v in pairs(opts.powers) do powers[k] = v end
  else
    powers[POWER_TYPES.MANA] = opts.mana or 100000
    powers[POWER_TYPES.CHI] = opts.chi or 0
  end
  local max_powers = {}
  if type(opts.max_powers) == "table" then
    for k, v in pairs(opts.max_powers) do max_powers[k] = v end
  else
    max_powers[POWER_TYPES.MANA] = opts.max_mana or 100000
    max_powers[POWER_TYPES.CHI] = opts.max_chi or 5
  end

  local is_hostile = opts.hostile == true
  local is_friendly
  if opts.friendly ~= nil then
    is_friendly = opts.friendly == true
  else
    is_friendly = not is_hostile
  end

  local is_player
  if opts.is_player ~= nil then
    is_player = opts.is_player == true
  else
    is_player = not is_hostile
  end

  local party_member = opts.party_member
  if party_member == nil then
    party_member = opts.is_party_member
  end
  if party_member == nil then
    party_member = is_friendly and is_player
  end

  local u = {
    _guid = opts.guid or opts.name or "Unit",
    _valid = opts.valid ~= false,
    _visible = opts.visible ~= false,
    _dead = opts.dead == true,
    _ghost = opts.ghost == true,
    _feigning = opts.feigning == true or opts.feign_death == true,
    _unit = opts.is_unit ~= false,
    _player = is_player,
    _boss = opts.is_boss == true,
    _dummy = opts.is_dummy == true,
    _party_member = party_member == true,
    _in_combat = opts.in_combat == true,
    _mounted = opts.is_mounted == true,
    _moving = opts.is_moving == true,
    _hostile = is_hostile,
    _friendly = is_friendly,
    _name = opts.name or "Unit",
    _npc_id = opts.npc_id or 0,
    _class_id = opts.class_id or CLASS_IDS.MONK,
    _spec_id = opts.spec_id or 2,
    _role_id = role_id,
    _hp = hp,
    _max_hp = max_hp,
    _shield = opts.shield or 0,
    _powers = powers,
    _max_powers = max_powers,
    _pos = opts.pos or { x = 0, y = 0, z = 0 },
    _rot = opts.rot or 0,
    _dir = opts.dir or { x = 1, y = 0, z = 0 },
    _br = opts.bounding_radius or 0.5,
    _buffs = copy_aura_list(opts.buffs),
    _debuffs = copy_aura_list(opts.debuffs),
    _auras = opts.auras and copy_aura_list(opts.auras) or nil,
    _target = opts.target,
    _casting = opts.is_casting == true or opts.casting == true,
    _channeling = opts.is_channeling == true or opts.channeling == true,
    _interruptable = opts.interruptable == true,
    _cast_id = opts.active_spell_id or opts.cast_spell_id or 0,
    _channel_id = opts.active_channel_spell_id or opts.channel_spell_id or 0,
    _cast_start = opts.cast_start or 0,
    _cast_end = opts.cast_end or 0,
    _channel_start = opts.channel_start or 0,
    _channel_end = opts.channel_end or 0,
    _equipped_items = opts.equipped_items,
    _trinket1 = opts.trinket1,
    _trinket2 = opts.trinket2,
    _loc = opts.loss_of_control_info,
    _threat = opts.threat_situation,
    _throw_on = opts._throw_on or {},
  }

  function u:is_valid() maybe_throw(self, "is_valid"); return self._valid end
  function u:is_visible() maybe_throw(self, "is_visible"); return self._visible end
  function u:is_dead() maybe_throw(self, "is_dead"); return self._dead end
  function u:is_ghost() maybe_throw(self, "is_ghost"); return self._ghost end
  function u:is_feign_death() maybe_throw(self, "is_feign_death"); return self._feigning end
  function u:is_unit() maybe_throw(self, "is_unit"); return self._unit end
  function u:is_player() maybe_throw(self, "is_player"); return self._player end
  function u:is_boss() maybe_throw(self, "is_boss"); return self._boss end
  function u:is_party_member() maybe_throw(self, "is_party_member"); return self._party_member end
  function u:is_in_combat() maybe_throw(self, "is_in_combat"); return self._in_combat end
  function u:is_mounted() maybe_throw(self, "is_mounted"); return self._mounted end
  function u:is_moving() maybe_throw(self, "is_moving"); return self._moving end
  function u:get_name() maybe_throw(self, "get_name"); return self._name end
  function u:get_npc_id() maybe_throw(self, "get_npc_id"); return self._npc_id end
  function u:get_class() maybe_throw(self, "get_class"); return self._class_id end
  function u:get_specialization_id() maybe_throw(self, "get_specialization_id"); return self._spec_id end
  function u:get_group_role() maybe_throw(self, "get_group_role"); return self._role_id end
  function u:get_health() maybe_throw(self, "get_health"); return self._hp end
  function u:get_max_health() maybe_throw(self, "get_max_health"); return self._max_hp end
  function u:get_total_shield() maybe_throw(self, "get_total_shield"); return self._shield end
  function u:get_power(pt) maybe_throw(self, "get_power"); return self._powers[pt] or 0 end
  function u:get_max_power(pt) maybe_throw(self, "get_max_power"); return self._max_powers[pt] or 0 end
  function u:get_position() maybe_throw(self, "get_position"); return self._pos end
  function u:get_rotation() maybe_throw(self, "get_rotation"); return self._rot end
  function u:get_direction() maybe_throw(self, "get_direction"); return self._dir end
  function u:get_bounding_radius() maybe_throw(self, "get_bounding_radius"); return self._br end
  function u:get_buffs() maybe_throw(self, "get_buffs"); return self._buffs end
  function u:get_debuffs() maybe_throw(self, "get_debuffs"); return self._debuffs end
  function u:get_auras()
    maybe_throw(self, "get_auras")
    if self._auras ~= nil then
      return self._auras
    end
    local all = {}
    for i = 1, #self._buffs do all[#all + 1] = self._buffs[i] end
    for i = 1, #self._debuffs do all[#all + 1] = self._debuffs[i] end
    return all
  end
  function u:can_attack(_other) maybe_throw(self, "can_attack"); return self._hostile end
  function u:is_enemy_with(_other) maybe_throw(self, "is_enemy_with"); return self._hostile end
  function u:is_friend_with(_other) maybe_throw(self, "is_friend_with"); return self._friendly end
  function u:get_target() maybe_throw(self, "get_target"); return self._target end
  function u:is_casting_spell() maybe_throw(self, "is_casting_spell"); return self._casting end
  function u:is_channelling_spell() maybe_throw(self, "is_channelling_spell"); return self._channeling end
  function u:is_active_spell_interruptable() maybe_throw(self, "is_active_spell_interruptable"); return self._interruptable end
  function u:get_active_spell_id() maybe_throw(self, "get_active_spell_id"); return self._cast_id end
  function u:get_active_channel_spell_id() maybe_throw(self, "get_active_channel_spell_id"); return self._channel_id end
  function u:get_active_spell_cast_start_time() maybe_throw(self, "get_active_spell_cast_start_time"); return self._cast_start end
  function u:get_active_spell_cast_end_time() maybe_throw(self, "get_active_spell_cast_end_time"); return self._cast_end end
  function u:get_active_channel_cast_start_time() maybe_throw(self, "get_active_channel_cast_start_time"); return self._channel_start end
  function u:get_active_channel_cast_end_time() maybe_throw(self, "get_active_channel_cast_end_time"); return self._channel_end end
  function u:get_loss_of_control_info()
    maybe_throw(self, "get_loss_of_control_info")
    return self._loc or { valid = false, spell_id = 0, start_time = 0, end_time = 0, duration = 0, type = 0 }
  end
  function u:get_threat_situation(_other)
    maybe_throw(self, "get_threat_situation")
    return self._threat or { is_tanking = (self._role_id == GROUP_ROLES.TANK), status = 0, threat_percent = 0 }
  end
  function u:get_equipped_items()
    maybe_throw(self, "get_equipped_items")
    if type(self._equipped_items) == "table" then
      return self._equipped_items
    end
    local out = {}
    if self._trinket1 then
      out[#out + 1] = { slot_id = 13, object = { get_item_id = function() return self._trinket1 end } }
    end
    if self._trinket2 then
      out[#out + 1] = { slot_id = 14, object = { get_item_id = function() return self._trinket2 end } }
    end
    return out
  end
  function u:get_item_at_inventory_slot(slot)
    maybe_throw(self, "get_item_at_inventory_slot")
    local id = nil
    if slot == 13 then id = self._trinket1
    elseif slot == 14 then id = self._trinket2 end
    if type(self._equipped_items) == "table" then
      for _, info in pairs(self._equipped_items) do
        if type(info) == "table" and info.slot_id == slot then
          return info
        end
      end
    end
    if not id then
      return nil
    end
    return { slot_id = slot, object = { get_item_id = function() return id end } }
  end

  -- Optional native methods: ONLY attached when explicitly specified in opts
  if opts.subgroup ~= nil then
    u._subgroup = opts.subgroup
    function u:get_subgroup()
      maybe_throw(self, "get_subgroup")
      return self._subgroup
    end
  end
  if opts.connected ~= nil then
    u._connected = opts.connected
    function u:is_connected()
      maybe_throw(self, "is_connected")
      return self._connected
    end
  end

  return u
end

--- Build balanced 5-player (1T/1H/3D), 20-player (2T/4H/14D), 40-player (2T/8H/30D),
--- or general N-player rosters. Returns `(members, self_healer_unit)`.
function M.make_group(n, opts)
  opts = opts or {}
  local count = math.max(1, math.floor(n or 5))
  local tanks, healers
  if count == 5 then
    tanks, healers = 1, 1
  elseif count == 20 then
    tanks, healers = 2, 4
  elseif count == 40 then
    tanks, healers = 2, 8
  elseif count < 5 then
    tanks = count >= 2 and 1 or 0
    healers = 1
  else
    tanks = math.min(2, math.max(1, math.floor(count / 10)))
    healers = math.max(1, math.floor(count / 5))
  end
  if tanks + healers > count then
    tanks = math.max(0, count - healers)
  end

  local base = opts.base_pos or { x = 0, y = 0, z = 0 }
  local spacing = opts.spacing or 4.0
  local members = {}
  local self_unit = nil

  local dps_classes = { CLASS_IDS.ROGUE, CLASS_IDS.MAGE, CLASS_IDS.WARLOCK, CLASS_IDS.HUNTER, CLASS_IDS.WARRIOR }
  local healer_classes = { CLASS_IDS.MONK, CLASS_IDS.SHAMAN, CLASS_IDS.PALADIN, CLASS_IDS.PRIEST, CLASS_IDS.DRUID, CLASS_IDS.EVOKER }

  local assigned_healers = 0
  local assigned_tanks = 0

  for i = 1, count do
    local role = "dps"
    local class_id = dps_classes[((i - 1) % #dps_classes) + 1]
    local spec_id = 1
    local name
    if i == 1 then
      role = "healer"
      class_id = CLASS_IDS.MONK
      spec_id = 2
      name = "SelfMistweaver"
      assigned_healers = assigned_healers + 1
    elseif assigned_tanks < tanks then
      role = "tank"
      class_id = assigned_tanks == 0 and CLASS_IDS.DEATHKNIGHT or CLASS_IDS.WARRIOR
      spec_id = 1
      assigned_tanks = assigned_tanks + 1
      name = "Tank" .. tostring(assigned_tanks)
    elseif assigned_healers < healers then
      role = "healer"
      class_id = healer_classes[(assigned_healers % #healer_classes) + 1]
      spec_id = 2
      assigned_healers = assigned_healers + 1
      name = "Healer" .. tostring(assigned_healers)
    else
      name = "DPS" .. tostring(i - assigned_tanks - assigned_healers)
    end

    local col = (i - 1) % 5
    local row = math.floor((i - 1) / 5)
    local u_opts = {
      name = name,
      role = role,
      class_id = class_id,
      spec_id = spec_id,
      max_hp = opts.max_hp or 1000000,
      hp_pct = opts.hp_pct or 100,
      pos = { x = base.x + col * spacing, y = base.y + row * spacing, z = base.z },
      party_member = true,
      friendly = true,
      hostile = false,
      in_combat = opts.in_combat == true,
      visible = true,
      subgroup = opts.native_subgroups and (row + 1) or nil,
      connected = opts.native_connected and true or nil,
    }
    local u = M.make_unit(u_opts)
    members[i] = u
    if i == 1 then
      self_unit = u
    end
  end

  return members, self_unit
end

--- Create a deterministic MockAdapter implementing the APIAdapter contract.
function M.new(opts)
  opts = opts or {}
  local a = {
    is_mock = true,
    manual_control_only = true,
    _now = opts.now or 100.0,
    _ping_ms = opts.ping_ms or 35,
    _gcd = opts.gcd or 1.0,
    _player = opts.player,
    _objects = opts.objects or {},
    _visible_objects = opts.visible_objects,
    _learned = opts.learned or {},
    _cooldowns = opts.cooldowns or {},
    _charges = opts.charges or {},
    _spell_costs = opts.spell_costs or {},
    _spell_ranges = opts.spell_ranges or {},
    _spell_names = opts.spell_names or {},
    _equipped_item_ids = opts.equipped_item_ids,
    _izi_spells = opts.izi_spells or {},
    _degraded_override = opts.degraded_capabilities,
    _incoming_global = { total = 0, phys = 0, mag = 0 },
    _incoming_by_unit = {},
    _files = {},
    _folders = {},
    _io_fail = opts.io_fail == true,
    _logs = {},
    _draw_calls = {},
    _graphics_fault = nil,
    _los = opts.los ~= false,
    _screen_size = opts.screen_size or { x = 1920, y = 1080 },
    _spell_cast_cbs = {},
    _legit_cast_cbs = {},
    _unload_cbs = {},
    _bridge_hooks = nil,
    _caps = opts.caps or {
      core = true,
      object_manager = true,
      visible_objects = true,
      spell_book = true,
      spell_costs = true,
      spell_max_range = true,
      equipped_items = true,
      graphics_2d = true,
      graphics_3d = true,
      graphics_los = true,
      graphics_w2s = true,
      file_io = true,
      sound = true,
      cpu_ticks = true,
      enums = true,
      izi_sdk = true,
      health_prediction = true,
      buff_manager = true,
      combat_forecast = true,
      unit_helper = true,
      dungeons_helper = true,
      cooldown_tracker = true,
      dbm = false,
      bigwigs = false,
      exboss = false,
      exwindtools = false,
      cast_callback = true,
      legit_cast_callback = true,
      unload_callback = true,
      manual_control_only = true,
    },
    _caps_cache = nil,
    _caps_cached_at = -1e9,
    _degraded_cache = nil,
    _instance = opts.instance_context or opts.instance or {
      map_id = 0,
      map_name = "Test Zone",
      instance_id = 0,
      instance_name = "Test Arena",
      instance_type = "none",
      difficulty_id = 0,
      difficulty_name = "",
      keystone_level = 0,
      is_mythic_plus = false,
      mythic_scaling = 1.0,
      is_heroic = false,
      is_mythic = false,
      kind = "open_world",
    },
    _dungeons_helper = opts.dungeons_helper,
    _buff_manager = opts.buff_manager,
    _combat_forecast = opts.combat_forecast,
    _cooldown_tracker = opts.cooldown_tracker,
    _exboss_timers = opts.exboss_timers,
  }

  local function record_draw(fn_name, ...)
    if a._graphics_fault == true or a._graphics_fault == fn_name then
      error("injected graphics fault in " .. fn_name, 2)
    end
    local args = { ... }
    a._draw_calls[#a._draw_calls + 1] = {
      fn = fn_name,
      args = args,
      t = a._now,
    }
  end

  local mock_gfx = {
    text_2d = function(...) record_draw("text_2d", ...) end,
    text_3d = function(...) record_draw("text_3d", ...) end,
    line_2d = function(...) record_draw("line_2d", ...) end,
    line_3d = function(...) record_draw("line_3d", ...) end,
    rect_2d = function(...) record_draw("rect_2d", ...) end,
    rect_2d_filled = function(...) record_draw("rect_2d_filled", ...) end,
    rect_3d = function(...) record_draw("rect_3d", ...) end,
    rect_3d_filled = function(...) record_draw("rect_3d_filled", ...) end,
    circle_2d = function(...) record_draw("circle_2d", ...) end,
    circle_2d_filled = function(...) record_draw("circle_2d_filled", ...) end,
    circle_3d = function(...) record_draw("circle_3d", ...) end,
    circle_3d_filled = function(...) record_draw("circle_3d_filled", ...) end,
    circle_3d_percentage = function(...) record_draw("circle_3d_percentage", ...) end,
    triangle_2d_filled = function(...) record_draw("triangle_2d_filled", ...) end,
    triangle_3d_filled = function(...) record_draw("triangle_3d_filled", ...) end,
    w2s = function(pos)
      if a._graphics_fault == true or a._graphics_fault == "w2s" then
        error("injected graphics fault in w2s", 2)
      end
      if type(pos) ~= "table" or (pos.z ~= nil and pos.z < -900) then
        return nil
      end
      return {
        x = (a._screen_size.x * 0.5) + (pos.x or 0) * 10,
        y = (a._screen_size.y * 0.5) - (pos.y or 0) * 10,
      }
    end,
    get_screen_size = function()
      if a._graphics_fault == true or a._graphics_fault == "get_screen_size" then
        error("injected graphics fault in get_screen_size", 2)
      end
      return { x = a._screen_size.x, y = a._screen_size.y }
    end,
    is_line_of_sight = function(_u1, _u2)
      if a._graphics_fault == true or a._graphics_fault == "is_line_of_sight" then
        error("injected graphics fault in is_line_of_sight", 2)
      end
      return a._los
    end,
    trace_line = function(_p1, _p2, _flags)
      if a._graphics_fault == true or a._graphics_fault == "trace_line" then
        error("injected graphics fault in trace_line", 2)
      end
      return a._los
    end,
  }
  a._graphics = mock_gfx

  -- Mutation & test control helpers
  function a:set_time(t) self._now = t end
  function a:advance_time(dt) self._now = self._now + dt end
  function a:set_player(p) self._player = p end
  function a:set_objects(objs) self._objects = objs end
  function a:set_visible_objects(objs) self._visible_objects = objs end
  function a:set_learned(tbl) self._learned = tbl end
  function a:set_cooldown(id, rem) self._cooldowns[id] = rem end
  function a:set_charges(id, cur, maxc) self._charges[id] = { cur, maxc } end
  function a:set_spell_max_range(id, r) self._spell_ranges[id] = r end
  function a:set_spell_name(id, name) self._spell_names[id] = name end
  function a:set_equipped_item_ids(tbl) self._equipped_item_ids = tbl end
  function a:set_instance_context(ctx) self._instance = ctx end
  function a:set_graphics_fault(fn_name_or_true) self._graphics_fault = fn_name_or_true end
  function a:clear_draw_calls() self._draw_calls = {} end
  function a:set_io_fail(flag) self._io_fail = flag == true end
  function a:set_incoming(total, phys, mag)
    self._incoming_global = { total = total or 0, phys = phys or 0, mag = mag or 0 }
  end
  function a:set_incoming_damage(unit, total, phys, mag)
    self._incoming_by_unit[unit] = { total = total or 0, phys = phys or 0, mag = mag or 0 }
  end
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
  function a:degrade(cap_name)
    self._caps[cap_name] = false
    self._caps_cache = nil
    self._degraded_cache = nil
  end
  function a:enable_cap(cap_name)
    self._caps[cap_name] = true
    self._caps_cache = nil
    self._degraded_cache = nil
  end

  -- Contract methods
  function a:power_types() return POWER_TYPES end
  function a:class_ids() return CLASS_IDS end
  function a:buff_types() return BUFF_TYPES end
  function a:group_roles() return GROUP_ROLES end
  function a:get_buff_manager() return self._buff_manager end
  function a:get_combat_forecast() return self._combat_forecast end
  function a:get_dungeons_helper() return self._dungeons_helper end
  function a:get_cooldown_tracker() return self._cooldown_tracker end

  function a:is_available_optional(obj, method_name)
    if obj == nil or type(method_name) ~= "string" then
      return false
    end
    local ot = type(obj)
    if ot ~= "table" and ot ~= "userdata" and ot ~= "cdata" then
      return false
    end
    local ok, fn = pcall(function() return obj[method_name] end)
    return ok and type(fn) == "function"
  end

  function a:capabilities(force_refresh)
    local now = self._now
    if not force_refresh and self._caps_cache ~= nil then
      local age = now - self._caps_cached_at
      if age >= 0 and age < 5.0 then
        return self._caps_cache
      end
    end
    self._caps_cache = Util.shallow_copy(self._caps)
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
      local meta = APICapabilities.get(k)
      out[i] = {
        capability = k,
        catalog_status = meta and meta.status or "optional",
        severity = "degraded",
        reason = "capability disabled in MockAdapter",
        impact = "mock degraded fallback active",
      }
    end
    local arr = Util.json_array(out)
    self._degraded_cache = arr
    return arr
  end

  function a:now() return self._now end
  function a:game_time_ms() return self._now * 1000 end
  function a:now_us()
    if type(os) == "table" and type(os.clock) == "function" then
      return os.clock() * 1e6
    end
    return self._now * 1e6
  end
  function a:get_ping_ms() return self._ping_ms end
  function a:log(msg) self._logs[#self._logs + 1] = { level = "info", msg = tostring(msg) } end
  function a:log_warning(msg) self._logs[#self._logs + 1] = { level = "warn", msg = tostring(msg) } end
  function a:log_error(msg) self._logs[#self._logs + 1] = { level = "err", msg = tostring(msg) } end
  function a:play_sound(_fdid) end

  function a:get_local_player() return self._player end
  function a:get_all_objects() return self._objects end
  function a:get_visible_objects()
    if self._visible_objects ~= nil then
      return self._visible_objects
    end
    local out = {}
    for i = 1, #self._objects do
      local u = self._objects[i]
      if u and Util.safe_method(u, "is_visible", true) ~= false then
        out[#out + 1] = u
      end
    end
    return out
  end

  function a:get_ally_list_around(point, range, players_only, party_only, include_dead)
    local r = range or 60
    local out = {}
    for i = 1, #self._objects do
      local u = self._objects[i]
      if u and u._valid ~= false and u._friendly ~= false and not u._hostile then
        local ok_type = (not players_only) or (u._player == true)
        local ok_party = (not party_only) or (u._party_member == true or u == self._player)
        local ok_alive = include_dead == true or (not u._dead and not u._ghost)
        if ok_type and ok_party and ok_alive then
          local d = point and dist_3d(point, u._pos) or 0
          if r <= 0 or d <= r then
            out[#out + 1] = u
          end
        end
      end
    end
    return out
  end

  function a:get_enemy_list_around(point, range, include_ooc, include_dead)
    local r = range or 60
    local out = {}
    for i = 1, #self._objects do
      local u = self._objects[i]
      if u and u._valid ~= false and u._hostile == true then
        local ok_alive = include_dead == true or (not u._dead)
        local ok_combat = include_ooc == true or (u._in_combat == true)
        if ok_alive and ok_combat then
          local d = point and dist_3d(point, u._pos) or 0
          if r <= 0 or d <= r then
            out[#out + 1] = u
          end
        end
      end
    end
    return out
  end

  function a:get_specialization_id(me) return me and me:get_specialization_id() or 2 end
  function a:get_class_id(me) return me and me:get_class() or CLASS_IDS.MONK end
  function a:get_global_cooldown(_me) return self._gcd end
  function a:has_spell(id) return self._learned[id] == true end
  function a:is_spell_learned(id) return self._learned[id] == true end
  function a:get_spell_cooldown(id) return self._cooldowns[id] or 0 end
  function a:get_spell_charges(id)
    local c = self._charges[id]
    if c then
      return c[1], c[2]
    end
    if (self._cooldowns[id] or 0) <= 0.1 then
      return 1, 1
    end
    return 0, 1
  end
  function a:get_spell_name(id)
    return self._spell_names[id] or ("Spell_" .. tostring(id))
  end
  function a:get_spell_max_range(id)
    return self._spell_ranges[id] or 0
  end
  function a:get_spell_cost(id)
    local entry = self._spell_costs[id]
    if type(entry) == "table" then
      return entry
    end
    return nil
  end
  function a:get_spell_resource_cost(spell_id, power_type, fallback)
    if not spell_id then
      return fallback
    end
    local entry = self._spell_costs[spell_id]
    if type(entry) == "number" then
      return Util.safe_num(entry, fallback)
    end
    if type(entry) == "table" then
      if power_type ~= nil and type(entry[power_type]) == "number" then
        local v = entry[power_type]
        if v == v and v ~= math.huge and v ~= -math.huge and v >= 0 then
          return v
        end
      end
      for i = 1, #entry do
        local s = entry[i]
        if type(s) == "table" and (power_type == nil or s.cost_type == power_type) then
          local c = Util.safe_num(s.cost, -1)
          if c >= 0 then
            return c
          end
          local mc = Util.safe_num(s.min_cost, -1)
          if mc >= 0 then
            return mc
          end
        end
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
    return out
  end

  function a:get_incoming_damage(unit, _window_sec)
    if not self._caps.health_prediction then
      return 0, 0, 0
    end
    local rec = (unit and self._incoming_by_unit[unit]) or self._incoming_global
    return rec.total or 0, rec.phys or 0, rec.mag or 0
  end

  function a:get_damage_types(unit, _window_sec)
    if not self._caps.health_prediction then
      return { physical = 0, magical = 0, physical_damage = {}, magical_damage = {} }
    end
    local rec = (unit and self._incoming_by_unit[unit]) or self._incoming_global
    local p = rec.phys or 0
    local m = rec.mag or 0
    return {
      physical = p,
      magical = m,
      physical_damage = p > 0 and { p } or {},
      magical_damage = m > 0 and { m } or {},
    }
  end

  function a:get_unit_role_id(unit)
    return unit and unit._role_id or GROUP_ROLES.NONE
  end
  function a:get_unit_role(unit)
    return int_to_role(self:get_unit_role_id(unit))
  end
  function a:is_tank(unit) return self:get_unit_role(unit) == "tank" end
  function a:is_healer(unit) return self:get_unit_role(unit) == "healer" end
  function a:get_instance_context() return self._instance end
  function a:get_graphics() return self._graphics end
  function a:is_line_of_sight(u1, u2)
    if not self._caps.graphics_los then return true end
    return self._graphics.is_line_of_sight(u1, u2)
  end
  function a:w2s(pos)
    if not self._caps.graphics_w2s then return nil end
    local ok, pt = pcall(self._graphics.w2s, pos)
    if ok then return pt end
    return nil
  end
  function a:get_screen_size()
    if not self._caps.graphics_w2s then return nil end
    local ok, sz = pcall(self._graphics.get_screen_size)
    if ok then return sz end
    return nil
  end

  function a:read_data_file(rel)
    if not self._caps.file_io or self._io_fail then
      return nil
    end
    return self._files[rel]
  end
  function a:create_data_folder(folder)
    if not self._caps.file_io or self._io_fail then
      return false
    end
    self._folders[folder] = true
    return true
  end
  function a:write_data_file(rel, content, folder)
    if not self._caps.file_io or self._io_fail then
      return false
    end
    if folder then
      self._folders[folder] = true
    end
    self._files[rel] = content
    return true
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

  function a:get_exboss_timers()
    return self._exboss_timers
  end

  function a:set_exboss_timers(timers)
    self._exboss_timers = timers
    if type(timers) == "table" then
      self._caps.exboss = true
    end
  end

  function a:register_addon_bridges(handlers, maybe_stop, maybe_msg)
    local on_start, on_stop, on_msg, on_phase
    if type(handlers) == "table" then
      on_start = handlers.on_timer_start or handlers.start
      on_stop = handlers.on_timer_stop or handlers.stop
      on_msg = handlers.on_message or handlers.msg
      on_phase = handlers.on_phase
    else
      on_start = handlers
      on_stop = maybe_stop
      on_msg = maybe_msg
    end
    self._bridge_hooks = {
      start = on_start,
      stop = on_stop,
      msg = on_msg,
      phase = on_phase,
    }
    return {
      dbm = self._caps.dbm == true,
      bigwigs = self._caps.bigwigs == true,
      exboss = self._caps.exboss == true or self._exboss_timers ~= nil,
      exwindtools = self._caps.exwindtools == true,
    }
  end

  function a:unregister_addon_bridges()
    self._bridge_hooks = nil
    return {
      dbm = self._caps.dbm == true,
      bigwigs = self._caps.bigwigs == true,
      exboss = self._caps.exwindtools == true,
    }
  end

  function a:emit_bw_bar(key, text, time_sec)
    if self._bridge_hooks and type(self._bridge_hooks.start) == "function" then
      self._bridge_hooks.start("BigWigs", tostring(key), tonumber(key), tonumber(time_sec) or 0, tostring(text or ""))
    end
  end
  function a:emit_bw_stop(text)
    if self._bridge_hooks and type(self._bridge_hooks.stop) == "function" then
      self._bridge_hooks.stop("BigWigs", tostring(text))
    end
  end
  function a:emit_bw_message(key, text)
    if self._bridge_hooks and type(self._bridge_hooks.msg) == "function" then
      self._bridge_hooks.msg("BigWigs", tonumber(key), tostring(text or ""))
    end
  end
  function a:emit_dbm_start(id, msg, sec, spell_id)
    if self._bridge_hooks and type(self._bridge_hooks.start) == "function" then
      self._bridge_hooks.start("DBM", id, tonumber(spell_id), tonumber(sec) or 0, tostring(msg or ""))
    end
  end
  function a:emit_dbm_cancel(id)
    if self._bridge_hooks and type(self._bridge_hooks.stop) == "function" then
      self._bridge_hooks.stop("DBM", id)
    end
  end
  function a:emit_dbm_announce(msg, spell_id)
    if self._bridge_hooks and type(self._bridge_hooks.msg) == "function" then
      self._bridge_hooks.msg("DBM", tonumber(spell_id), tostring(msg or ""))
    end
  end
  function a:emit_exboss_transition(phase_val, encounter_id)
    if self._bridge_hooks then
      if type(self._bridge_hooks.phase) == "function" then
        self._bridge_hooks.phase(phase_val, "exboss_transition")
      end
      if type(self._bridge_hooks.msg) == "function" then
        self._bridge_hooks.msg("ExBoss", tonumber(encounter_id), "Phase " .. tostring(phase_val))
      end
    end
  end
  function a:emit_exboss_message(msg, spell_id)
    if self._bridge_hooks and type(self._bridge_hooks.msg) == "function" then
      self._bridge_hooks.msg("ExBoss", tonumber(spell_id), tostring(msg or ""))
    end
  end
  function a:emit_exboss_stop(id)
    if self._bridge_hooks and type(self._bridge_hooks.stop) == "function" then
      self._bridge_hooks.stop("ExBoss", id)
    end
  end

  function a:register_on_spell_cast_callback(cb)
    if type(cb) ~= "function" then return false end
    self._spell_cast_cbs[#self._spell_cast_cbs + 1] = cb
    return true
  end
  function a:register_on_legit_spell_cast_callback(cb)
    if type(cb) ~= "function" then return false end
    self._legit_cast_cbs[#self._legit_cast_cbs + 1] = cb
    return true
  end
  function a:register_on_unload_callback(cb)
    if type(cb) ~= "function" then return false end
    self._unload_cbs[#self._unload_cbs + 1] = cb
    return true
  end
  function a:emit_spell_cast(data)
    for i = 1, #self._spell_cast_cbs do
      pcall(self._spell_cast_cbs[i], data)
    end
  end
  function a:is_key_pressed(vk)
    if type(self._pressed_keys) == "table" and vk ~= nil then
      return self._pressed_keys[vk] == true
    end
    return false
  end

  function a:set_key_pressed(vk, pressed)
    self._pressed_keys = self._pressed_keys or {}
    self._pressed_keys[vk] = (pressed == true)
  end

  function a:set_execution_transport(tbl)
    self._exec_transport = (type(tbl) == "table") and tbl or nil
  end

  function a:get_execution_transport()
    return self._exec_transport
  end

  function a:set_secret_spell(spell_id, is_sec)
    self._secret_spells = self._secret_spells or {}
    self._secret_spells[spell_id] = (is_sec == true)
  end

  function a:set_secret_target(unit, is_sec)
    self._secret_targets = self._secret_targets or {}
    if unit ~= nil then
      self._secret_targets[unit] = (is_sec == true)
    end
  end

  function a:is_secret_value(v)
    if v == nil then
      return false
    end
    if type(self._secret_spells) == "table" and self._secret_spells[v] == true then
      return true
    end
    if type(self._secret_targets) == "table" and self._secret_targets[v] == true then
      return true
    end
    if type(v) == "table" and v.__secret == true then
      return true
    end
    return false
  end

  function a:get_cast_log()
    return self._cast_log or {}
  end

  function a:record_mock_cast(entry)
    self._cast_log = self._cast_log or {}
    self._cast_log[#self._cast_log + 1] = entry
  end

  return a
end

return M
