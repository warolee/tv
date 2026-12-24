--[[ SylvanasDPSSuite — core/api_adapter.lua
     Strict boundary between the suite's Brain and Project Sylvanas / WoW.
     All `core.*`, `common/*`, and `_G` addon bridge calls live ONLY here.
     Every optional capability is feature-detected with `pcall` and reported
     in `adapter:capabilities()` so Diagnostics & Preflight never guess. ]]

local M = {}

local function safe_require(path)
  local ok, mod = pcall(require, path)
  if ok and mod ~= nil then
    return mod
  end
  return nil
end

local function has_path(root_tbl, path)
  local cur = root_tbl
  if type(cur) ~= "table" then
    return false
  end
  for seg in string.gmatch(path, "[^%.]+") do
    if type(cur) ~= "table" then
      return false
    end
    cur = cur[seg]
    if cur == nil then
      return false
    end
  end
  return true
end

local function global_env(c)
  local env = _G
  pcall(function()
    if c and c.game_ui and c.game_ui.get_global_env then
      local g = c.game_ui.get_global_env()
      if type(g) == "table" then
        env = g
      end
    end
  end)
  return env or {}
end

local function g_get(c, name)
  local g = global_env(c)
  local ok, v = pcall(function() return g[name] end)
  if ok then return v end
  return nil
end

--- Default power type enums matching Sylvanas `common/enums.lua` power_type.
local DEFAULT_POWER_TYPES = {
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
}

local DEFAULT_CLASS_IDS = {
  ROGUE = 4,
}

--- Build a live Project Sylvanas adapter.
function M.create_live()
  local c = rawget(_G, "core")
  local enums = safe_require("common/enums")
  local izi = safe_require("common/izi_sdk")
  local health_prediction = safe_require("common/modules/health_prediction")
  local target_selector = safe_require("common/modules/target_selector")
  local buff_manager = safe_require("common/modules/buff_manager")
  local unit_helper = safe_require("common/utility/unit_helper")
  local spell_helper = safe_require("common/utility/spell_helper")
  local plugin_helper = safe_require("common/utility/plugin_helper")
  local control_panel_helper = safe_require("common/utility/control_panel_helper")
  local key_helper = safe_require("common/utility/key_helper")
  local dungeons_helper = safe_require("common/utility/dungeons_helper")
  local vec2 = safe_require("common/geometry/vector_2")
  local vec3 = safe_require("common/geometry/vector_3")
  local color = safe_require("common/color")

  local adapter = {
    is_mock = false,
    _core = c,
    _enums = enums,
    _izi = izi,
    _health_prediction = health_prediction,
    _target_selector = target_selector,
    _buff_manager = buff_manager,
    _unit_helper = unit_helper,
    _spell_helper = spell_helper,
    _plugin_helper = plugin_helper,
    _control_panel_helper = control_panel_helper,
    _key_helper = key_helper,
    _dungeons_helper = dungeons_helper,
    _vec2 = vec2,
    _vec3 = vec3,
    _color = color,
    _spell_cache = {},
  }

  function adapter:power_types()
    if self._enums and self._enums.power_type then
      return self._enums.power_type
    end
    return DEFAULT_POWER_TYPES
  end

  function adapter:class_ids()
    if self._enums and self._enums.class_id then
      return self._enums.class_id
    end
    return DEFAULT_CLASS_IDS
  end

  function adapter:spec_enum()
    return self._enums and self._enums.class_spec_id or nil
  end

  local function resolve_ace_event(core_tbl)
    local libstub = g_get(core_tbl, "LibStub")
    if type(libstub) == "function" then
      local ok, ace = pcall(libstub, "AceEvent-3.0", true)
      if ok and type(ace) == "table" then return ace end
    elseif type(libstub) == "table" then
      local ok, ace = pcall(function()
        if type(libstub.GetLibrary) == "function" then
          return libstub:GetLibrary("AceEvent-3.0", true)
        end
        return libstub("AceEvent-3.0", true)
      end)
      if ok and type(ace) == "table" then return ace end
    end
    return nil
  end

  function adapter:capabilities()
    local core_tbl = self._core
    local dbm = g_get(core_tbl, "DBM")
    local bw = resolve_ace_event(core_tbl) ~= nil
    bw = bw or type(g_get(core_tbl, "BigWigsLoader")) == "table" or type(g_get(core_tbl, "BigWigs")) == "table"
    return {
      core = type(core_tbl) == "table",
      object_manager = has_path(core_tbl, "object_manager.get_local_player") and has_path(core_tbl, "object_manager.get_all_objects"),
      spell_book = has_path(core_tbl, "spell_book.has_spell") and has_path(core_tbl, "spell_book.get_spell_cooldown"),
      input = has_path(core_tbl, "input.cast_target_spell"),
      graphics_2d = has_path(core_tbl, "graphics.text_2d") and has_path(core_tbl, "graphics.rect_2d_filled"),
      graphics_los = has_path(core_tbl, "graphics.is_line_of_sight"),
      file_io = has_path(core_tbl, "read_data_file") and has_path(core_tbl, "write_data_file"),
      sound = has_path(core_tbl, "play_sound_by_id") or has_path(core_tbl, "play_sound"),
      cpu_ticks = has_path(core_tbl, "cpu_ticks") and has_path(core_tbl, "cpu_ticks_per_second"),
      izi_sdk = type(self._izi) == "table",
      health_prediction = type(self._health_prediction) == "table",
      target_selector = type(self._target_selector) == "table",
      buff_manager = type(self._buff_manager) == "table",
      unit_helper = type(self._unit_helper) == "table",
      spell_helper = type(self._spell_helper) == "table",
      plugin_helper = type(self._plugin_helper) == "table",
      dungeons_helper = type(self._dungeons_helper) == "table",
      dbm = type(dbm) == "table" and type(dbm.RegisterCallback) == "function",
      bigwigs = bw,
      cast_callback = has_path(core_tbl, "register_on_spell_cast_callback"),
    }
  end

  function adapter:now()
    local ok, t = pcall(function()
      if self._core and self._core.time then return self._core.time() end
      return nil
    end)
    if ok and type(t) == "number" then return t end
    return os.clock()
  end

  function adapter:game_time_ms()
    local ok, gt = pcall(function()
      if self._izi and self._izi.now_game_time_ms then return self._izi.now_game_time_ms() end
      -- Per Sylvanas legacy/_api/core.lua, core.game_time() already returns milliseconds.
      if self._core and self._core.game_time then return self._core.game_time() end
      return nil
    end)
    if ok and type(gt) == "number" then return gt end
    return self:now() * 1000
  end

  function adapter:now_us()
    local ok, us = pcall(function()
      if self._core and self._core.cpu_ticks and self._core.cpu_ticks_per_second then
        local cps = self._core.cpu_ticks_per_second()
        if cps and cps > 0 then
          return (self._core.cpu_ticks() / cps) * 1e6
        end
      end
      return nil
    end)
    if ok and type(us) == "number" then return us end
    return os.clock() * 1e6
  end

  function adapter:get_ping_ms()
    local ok, p = pcall(function()
      if self._core and self._core.get_ping then return self._core.get_ping() end
      return 0
    end)
    if ok and type(p) == "number" then return p end
    return 0
  end

  function adapter:log(msg)
    pcall(function()
      if self._core and self._core.log then self._core.log(tostring(msg)) end
    end)
  end

  function adapter:log_warning(msg)
    pcall(function()
      if self._core and self._core.log_warning then
        self._core.log_warning(tostring(msg))
      elseif self._core and self._core.log then
        self._core.log("[WARN] " .. tostring(msg))
      end
    end)
  end

  function adapter:log_error(msg)
    pcall(function()
      if self._core and self._core.log_error then
        self._core.log_error(tostring(msg))
      elseif self._core and self._core.log_warning then
        self._core.log_warning("[ERR] " .. tostring(msg))
      end
    end)
  end

  function adapter:play_sound(fdid)
    if not fdid then return end
    pcall(function()
      if self._core and self._core.play_sound_by_id then
        self._core.play_sound_by_id(fdid)
      elseif self._core and self._core.play_sound then
        self._core.play_sound(fdid)
      end
    end)
  end

  function adapter:get_local_player()
    local ok, lp = pcall(function()
      if self._izi and self._izi.me then
        local m = self._izi.me()
        if m then return m end
      end
      if self._core and self._core.object_manager and self._core.object_manager.get_local_player then
        return self._core.object_manager.get_local_player()
      end
      return nil
    end)
    if ok and lp then
      local vok, valid = pcall(function() return (not lp.is_valid) or lp:is_valid() end)
      if vok and valid then return lp end
    end
    return nil
  end

  function adapter:get_all_objects()
    local ok, objs = pcall(function()
      if self._core and self._core.object_manager and self._core.object_manager.get_all_objects then
        return self._core.object_manager.get_all_objects()
      end
      return {}
    end)
    return (ok and type(objs) == "table") and objs or {}
  end

  function adapter:get_ts_targets()
    local ok, list = pcall(function()
      if self._izi and self._izi.get_ts_targets then
        return self._izi.get_ts_targets()
      end
      if self._target_selector and self._target_selector.get_targets then
        return self._target_selector:get_targets(10)
      end
      return nil
    end)
    if ok and type(list) == "table" and #list > 0 then
      return list
    end
    return nil
  end

  function adapter:get_specialization_id(me)
    local ok, sid = pcall(function()
      if me and me.get_specialization_id then
        local s = me:get_specialization_id()
        if s and s > 0 then return s end
      end
      if self._core and self._core.spell_book and self._core.spell_book.get_specialization_id then
        return self._core.spell_book.get_specialization_id()
      end
      return 0
    end)
    return (ok and type(sid) == "number") and sid or 0
  end

  function adapter:get_global_cooldown(me)
    local ok, g = pcall(function()
      if me and me.gcd then
        local v = me:gcd()
        if type(v) == "number" and v > 0 then return v end
      end
      if self._core and self._core.spell_book and self._core.spell_book.get_global_cooldown then
        return self._core.spell_book.get_global_cooldown()
      end
      return 1.0
    end)
    return (ok and type(g) == "number" and g > 0) and g or 1.0
  end

  function adapter:has_spell(spell_id)
    local ok, res = pcall(function()
      if self._core and self._core.spell_book then
        if self._core.spell_book.has_spell and self._core.spell_book.has_spell(spell_id) then
          return true
        end
        if self._core.spell_book.is_spell_learned and self._core.spell_book.is_spell_learned(spell_id) then
          return true
        end
      end
      if self._spell_helper and self._spell_helper.has_spell_equipped then
        return self._spell_helper:has_spell_equipped(spell_id) == true
      end
      return false
    end)
    return ok and res == true
  end

  function adapter:is_spell_learned(spell_id)
    local ok, res = pcall(function()
      if self._core and self._core.spell_book and self._core.spell_book.is_spell_learned then
        return self._core.spell_book.is_spell_learned(spell_id) == true
      end
      return self:has_spell(spell_id)
    end)
    return ok and res == true
  end

  function adapter:get_spell_cooldown(spell_id)
    local ok, cd = pcall(function()
      if self._core and self._core.spell_book and self._core.spell_book.get_spell_cooldown then
        return self._core.spell_book.get_spell_cooldown(spell_id)
      end
      return 0
    end)
    return (ok and type(cd) == "number" and cd > 0) and cd or 0
  end

  function adapter:get_spell_charges(spell_id)
    local ok, cur, maxc = pcall(function()
      if self._core and self._core.spell_book and self._core.spell_book.get_spell_charge then
        local c1 = self._core.spell_book.get_spell_charge(spell_id) or 0
        local c2 = (self._core.spell_book.get_spell_charge_max and self._core.spell_book.get_spell_charge_max(spell_id)) or 1
        return c1, c2
      end
      local ready = self:get_spell_cooldown(spell_id) <= 0.1
      return ready and 1 or 0, 1
    end)
    if ok then return cur or 0, maxc or 1 end
    return 0, 1
  end

  function adapter:get_spell_name(spell_id)
    local ok, n = pcall(function()
      if self._core and self._core.spell_book and self._core.spell_book.get_spell_name then
        return self._core.spell_book.get_spell_name(spell_id)
      end
      return nil
    end)
    if ok and type(n) == "string" and n ~= "" then return n end
    return nil
  end

  function adapter:get_spell_cost(spell_id)
    local ok, costs = pcall(function()
      if self._core and self._core.spell_book and self._core.spell_book.get_spell_costs then
        return self._core.spell_book.get_spell_costs(spell_id)
      end
      return nil
    end)
    return (ok and type(costs) == "table") and costs or nil
  end

  function adapter:get_izi_spell(id_or_list)
    if not (self._izi and self._izi.spell) then
      return nil
    end
    local key
    if type(id_or_list) == "table" then
      key = table.concat(id_or_list, ",")
    else
      key = tostring(id_or_list)
    end
    if self._spell_cache[key] ~= nil then
      return self._spell_cache[key] or nil
    end
    local ok, sp = pcall(function()
      if type(id_or_list) == "table" then
        local unpack_fn = table.unpack or unpack
        return self._izi.spell(unpack_fn(id_or_list))
      end
      return self._izi.spell(id_or_list)
    end)
    self._spell_cache[key] = (ok and sp) or false
    return (ok and sp) or nil
  end

  function adapter:is_line_of_sight(a, b)
    if not (a and b) then return true end
    local ok, res = pcall(function()
      if self._core and self._core.graphics and self._core.graphics.is_line_of_sight then
        return self._core.graphics.is_line_of_sight(a, b)
      end
      return true
    end)
    return not ok or res ~= false
  end

  function adapter:get_incoming_damage(unit, window_sec)
    if not unit then return 0, 0, 0 end
    local ok, inc, phys, mag = pcall(function()
      if self._health_prediction and self._health_prediction.get_incoming_damage then
        local total = self._health_prediction:get_incoming_damage(unit, window_sec or 3.0) or 0
        local p, m = 0, 0
        if self._health_prediction.get_damage_types then
          local dt = self._health_prediction:get_damage_types(unit, window_sec or 3.0)
          if type(dt) == "table" then
            if type(dt.physical_damage) == "table" then
              for _, v in ipairs(dt.physical_damage) do p = p + (tonumber(v) or 0) end
            end
            if type(dt.magical_damage) == "table" then
              for _, v in ipairs(dt.magical_damage) do m = m + (tonumber(v) or 0) end
            end
          end
        end
        return total, p, m
      end
      return 0, 0, 0
    end)
    if ok then return inc or 0, phys or 0, mag or 0 end
    return 0, 0, 0
  end

  function adapter:is_defensive_allowed()
    local ok, allowed = pcall(function()
      if self._plugin_helper and self._plugin_helper.is_defensive_allowed then
        return self._plugin_helper:is_defensive_allowed()
      end
      return true
    end)
    return (not ok) or (allowed ~= false)
  end

  function adapter:set_defensive_block_time(sec)
    pcall(function()
      if self._plugin_helper and self._plugin_helper.set_defensive_block_time then
        self._plugin_helper:set_defensive_block_time(sec)
      end
    end)
  end

  function adapter:is_tank(unit)
    if not unit then return false end
    local ok, res = pcall(function()
      if self._unit_helper and self._unit_helper.is_tank then
        return self._unit_helper:is_tank(unit) == true
      end
      if unit.get_group_role and self._enums and self._enums.group_role then
        return unit:get_group_role() == self._enums.group_role.TANK
      end
      return false
    end)
    return ok and res == true
  end

  function adapter:is_dummy(unit)
    if not unit then return false end
    local ok, res = pcall(function()
      if self._unit_helper and self._unit_helper.is_dummy then
        return self._unit_helper:is_dummy(unit) == true
      end
      return false
    end)
    return ok and res == true
  end

  function adapter:get_instance_context()
    local ctx = {
      instance_id = 0,
      instance_name = "",
      difficulty_id = 0,
      keystone_level = 0,
      map_id = 0,
      kind = "open_world",
    }
    pcall(function()
      local c0 = self._core
      if not c0 then return end
      if c0.get_instance_id then ctx.instance_id = c0.get_instance_id() or 0 end
      if c0.get_instance_name then ctx.instance_name = c0.get_instance_name() or "" end
      if c0.get_difficulty_id then ctx.difficulty_id = c0.get_difficulty_id() or 0 end
      if c0.get_keystone_level then ctx.keystone_level = c0.get_keystone_level() or 0 end
      if c0.get_map_id then ctx.map_id = c0.get_map_id() or 0 end
      if ctx.keystone_level > 0 then
        ctx.kind = "mythic_plus"
      elseif ctx.instance_id > 0 then
        -- Difficulty IDs: 14=Normal Raid, 15=Heroic Raid, 16=Mythic Raid, 17=LFR
        if ctx.difficulty_id == 14 or ctx.difficulty_id == 15 or ctx.difficulty_id == 16 or ctx.difficulty_id == 17 then
          ctx.kind = "raid"
        else
          ctx.kind = "dungeon"
        end
      end
    end)
    return ctx
  end

  function adapter:get_time_to_die_unit(unit)
    if not unit then return 999 end
    local ok, ttd = pcall(function()
      if unit.time_to_die then return unit:time_to_die() end
      if unit.get_time_to_death then return unit:get_time_to_death() end
      return nil
    end)
    if ok and type(ttd) == "number" and ttd > 0 and ttd < 9999 then
      return ttd
    end
    return nil
  end

  function adapter:get_time_to_die_global()
    local ok, ttd = pcall(function()
      if self._izi and self._izi.get_time_to_die_global then
        return self._izi.get_time_to_die_global()
      end
      return nil
    end)
    if ok and type(ttd) == "number" and ttd > 0 and ttd < 9999 then
      return ttd
    end
    return nil
  end

  function adapter:cast_spell(spell_id_or_list, target, reason, opts)
    local sp = self:get_izi_spell(spell_id_or_list)
    if sp and sp.cast_safe then
      local ok, res = pcall(function()
        return sp:cast_safe(target, reason or "", opts)
      end)
      if ok and res then
        return true
      end
    end
    local sid = type(spell_id_or_list) == "table" and spell_id_or_list[1] or spell_id_or_list
    if not sid then return false end
    local ok, res = pcall(function()
      if self._core and self._core.input and self._core.input.cast_target_spell then
        local me = self:get_local_player()
        return self._core.input.cast_target_spell(sid, target or me) == true
      end
      return false
    end)
    return ok and res == true
  end

  function adapter:use_item(item_id)
    if not item_id then return false end
    local ok, res = pcall(function()
      if self._core and self._core.input and self._core.input.use_item then
        return self._core.input.use_item(item_id) == true
      end
      return false
    end)
    return ok and res == true
  end

  function adapter:read_data_file(rel_path)
    local ok, data = pcall(function()
      if self._core and self._core.read_data_file then
        return self._core.read_data_file(rel_path)
      end
      return nil
    end)
    if ok and type(data) == "string" and #data > 0 then
      return data
    end
    return nil
  end

  function adapter:write_data_file(rel_path, content, folder_rel)
    if not (self._core and self._core.write_data_file) then
      return false
    end
    local ok, wrote = pcall(function()
      if folder_rel and self._core.create_data_folder then
        self._core.create_data_folder(folder_rel)
      end
      if self._core.create_data_file then
        self._core.create_data_file(rel_path)
      end
      local res = self._core.write_data_file(rel_path, content)
      return res ~= false
    end)
    return ok and wrote == true
  end

  function adapter:register_addon_bridges(on_timer_start, on_timer_stop, on_message)
    local dbm_ok, bw_ok = false, false
    local dbm = g_get(self._core, "DBM")
    if type(dbm) == "table" and type(dbm.RegisterCallback) == "function" then
      dbm_ok = pcall(function()
        dbm:RegisterCallback("DBM_TimerStart", function(_ev, id, msg, sec, _icon, _type, spell_id)
          if on_timer_start then on_timer_start("DBM", id, tonumber(spell_id), tonumber(sec), tostring(msg or "")) end
        end)
        dbm:RegisterCallback("DBM_TimerStop", function(_ev, id)
          if on_timer_stop then on_timer_stop("DBM", id) end
        end)
        dbm:RegisterCallback("DBM_Announce", function(_ev, msg, _icon, _type, spell_id)
          if on_message then on_message("DBM", tonumber(spell_id), tostring(msg or "")) end
        end)
      end)
    end
    local ace = resolve_ace_event(self._core)
    if ace and type(ace.RegisterMessage) == "function" then
      self._bw_listener = self._bw_listener or {}
      local listener = self._bw_listener
      bw_ok = pcall(function()
        ace.RegisterMessage(listener, "BigWigs_StartBar", function(_ev, _mod, key, text, time_sec)
          if on_timer_start then on_timer_start("BigWigs", tostring(key), tonumber(key), tonumber(time_sec), tostring(text or "")) end
        end)
        ace.RegisterMessage(listener, "BigWigs_StopBar", function(_ev, _mod, text)
          if on_timer_stop then on_timer_stop("BigWigs", tostring(text)) end
        end)
        ace.RegisterMessage(listener, "BigWigs_Message", function(_ev, _mod, key, text)
          if on_message then on_message("BigWigs", tonumber(key), tostring(text or "")) end
        end)
      end)
    end
    return { dbm = dbm_ok, bigwigs = bw_ok }
  end

  function adapter:is_key_pressed(vk)
    local ok, down = pcall(function()
      if self._core and self._core.input and self._core.input.is_key_pressed then
        return self._core.input.is_key_pressed(vk) == true
      end
      return false
    end)
    return ok and down == true
  end

  return adapter
end

return M
