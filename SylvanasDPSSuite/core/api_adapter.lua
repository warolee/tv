--[[ SylvanasDPSSuite — core/api_adapter.lua
     Strict boundary between the suite's Brain and Project Sylvanas / WoW.
     All `core.*`, `common/*`, and `_G` addon bridge calls live ONLY here.
     Every optional capability is feature-detected with `pcall` and reported
     in `adapter:capabilities()` so Diagnostics & Preflight never guess. ]]

local Util = require("core/util")

local M = {}

local INVALID_NUM = {}
local CAPS_CACHE_TTL_SEC = 5.0
local unpack_fn = table.unpack or unpack

local function raw_get(tbl, key)
  return tbl[key]
end

local function is_indexable(v)
  local tv = type(v)
  return tv == "table" or tv == "userdata" or tv == "cdata"
end

local CAP_DEGRADATION_SPECS = {
  { key = "core", severity = "critical", reason = "global core table missing", impact = "suite runs inert offline fallback" },
  { key = "object_manager", severity = "critical", reason = "core.object_manager.get_local_player or get_all_objects missing", impact = "idle with no unit or target tracking" },
  { key = "spell_book", severity = "critical", reason = "core.spell_book.has_spell or get_spell_cooldown missing", impact = "cannot detect learned spells or cooldowns" },
  { key = "spell_costs", severity = "degraded", reason = "core.spell_book.get_spell_costs missing", impact = "get_spell_resource_cost returns caller fallback" },
  { key = "equipped_items", severity = "degraded", reason = "local player absent or lacks get_equipped_items/get_item_at_inventory_slot", impact = "get_equipped_item_ids returns empty table" },
  { key = "cast_callback", severity = "degraded", reason = "core.register_on_spell_cast_callback missing", impact = "cast snapshots and manual defensive lockout hook unavailable" },
  { key = "graphics_2d", severity = "degraded", reason = "core.graphics.text_2d or rect_2d_filled missing", impact = "HUD overlay rendering disabled" },
  { key = "graphics_los", severity = "degraded", reason = "core.graphics.is_line_of_sight missing", impact = "line-of-sight checks optimistically return true" },
  { key = "file_io", severity = "degraded", reason = "core.read_data_file or write_data_file missing", impact = "settings persistence and file exports disabled" },
  { key = "input", severity = "optional", reason = "core.input.cast_target_spell missing", impact = "recommend-only unaffected; optional assist casting disabled" },
  { key = "sound", severity = "optional", reason = "core.play_sound_by_id/play_sound missing", impact = "audio alerts disabled" },
  { key = "cpu_ticks", severity = "optional", reason = "core.cpu_ticks or cpu_ticks_per_second missing", impact = "microsecond profiling falls back to os.clock()" },
  { key = "izi_sdk", severity = "optional", reason = "common/izi_sdk absent", impact = "Core API fallbacks active" },
  { key = "health_prediction", severity = "optional", reason = "common/modules/health_prediction absent", impact = "DefensiveEngine degrades to HP% thresholds" },
  { key = "target_selector", severity = "optional", reason = "common/modules/target_selector absent", impact = "falls back to sorted get_all_objects()" },
  { key = "buff_manager", severity = "optional", reason = "common/modules/buff_manager absent", impact = "probed only; aura reads use direct unit aura getters" },
  { key = "unit_helper", severity = "optional", reason = "common/utility/unit_helper absent", impact = "falls back to get_group_role() checks" },
  { key = "spell_helper", severity = "optional", reason = "common/utility/spell_helper absent", impact = "spell checks use core.spell_book directly" },
  { key = "plugin_helper", severity = "optional", reason = "common/utility/plugin_helper absent", impact = "defensive block flag defaults to allowed" },
  { key = "dungeons_helper", severity = "optional", reason = "common/utility/dungeons_helper absent", impact = "probed only" },
  { key = "dbm", severity = "optional", reason = "DBM.RegisterCallback unavailable", impact = "DBM boss timer bridge disabled" },
  { key = "bigwigs", severity = "optional", reason = "BigWigs/AceEvent-3.0 unavailable", impact = "BigWigs boss timer bridge disabled" },
}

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
  if is_indexable(c) then
    local ok_ui, game_ui = pcall(raw_get, c, "game_ui")
    if ok_ui and is_indexable(game_ui) then
      local ok_fn, fn = pcall(raw_get, game_ui, "get_global_env")
      if ok_fn and type(fn) == "function" then
        local ok_g, g = pcall(fn)
        if ok_g and type(g) == "table" then
          return g
        end
      end
    end
  end
  return _G or {}
end

local function g_get(c, name)
  local g = global_env(c)
  local ok, v = pcall(raw_get, g, name)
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
    _caps_cache = nil,
    _caps_cached_at = -1e9,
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
      local ok_gl, get_lib = pcall(raw_get, libstub, "GetLibrary")
      if ok_gl and type(get_lib) == "function" then
        local ok, ace = pcall(get_lib, libstub, "AceEvent-3.0", true)
        if ok and type(ace) == "table" then return ace end
      end
      local ok, ace = pcall(libstub, "AceEvent-3.0", true)
      if ok and type(ace) == "table" then return ace end
    end
    return nil
  end

  --- Probe runtime capabilities and cache the result for 5 seconds unless `force_refresh` is true.
  function adapter:capabilities(force_refresh)
    local now = self:now()
    if not force_refresh and self._caps_cache ~= nil then
      local age = now - self._caps_cached_at
      if age >= 0 and age < CAPS_CACHE_TTL_SEC then
        return self._caps_cache
      end
    end
    local core_tbl = self._core
    local dbm = g_get(core_tbl, "DBM")
    local bw = resolve_ace_event(core_tbl) ~= nil
    if not bw then
      bw = type(g_get(core_tbl, "BigWigsLoader")) == "table" or type(g_get(core_tbl, "BigWigs")) == "table"
    end
    local lp = self:get_local_player()
    local has_equipped = false
    if lp ~= nil then
      local ok1, f1 = pcall(raw_get, lp, "get_equipped_items")
      local ok2, f2 = pcall(raw_get, lp, "get_item_at_inventory_slot")
      has_equipped = (ok1 and type(f1) == "function") or (ok2 and type(f2) == "function")
    end
    local caps = {
      core = type(core_tbl) == "table",
      object_manager = has_path(core_tbl, "object_manager.get_local_player") and has_path(core_tbl, "object_manager.get_all_objects"),
      spell_book = has_path(core_tbl, "spell_book.has_spell") and has_path(core_tbl, "spell_book.get_spell_cooldown"),
      spell_costs = has_path(core_tbl, "spell_book.get_spell_costs"),
      equipped_items = has_equipped,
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
    self._caps_cache = caps
    self._caps_cached_at = now
    self._degraded_cache = nil
    return caps
  end

  --- Return a structured array of missing, unavailable, or degraded API capabilities.
  function adapter:degraded_capabilities(force_refresh)
    local caps = self:capabilities(force_refresh)
    if self._degraded_cache ~= nil then
      return self._degraded_cache
    end
    local degraded = {}
    for i = 1, #CAP_DEGRADATION_SPECS do
      local spec = CAP_DEGRADATION_SPECS[i]
      if not caps[spec.key] then
        degraded[#degraded + 1] = {
          capability = spec.key,
          severity = spec.severity,
          reason = spec.reason,
          impact = spec.impact,
        }
      end
    end
    local arr = Util.json_array(degraded)
    self._degraded_cache = arr
    return arr
  end

  function adapter:now()
    local c0 = self._core
    if c0 and c0.time then
      local ok, t = pcall(c0.time)
      if ok then
        local n = Util.safe_num(t, INVALID_NUM)
        if n ~= INVALID_NUM then return n end
      end
    end
    return os.clock()
  end

  function adapter:game_time_ms()
    local izi0 = self._izi
    if izi0 and izi0.now_game_time_ms then
      local ok, gt = pcall(izi0.now_game_time_ms)
      if ok then
        local n = Util.safe_num(gt, INVALID_NUM)
        if n ~= INVALID_NUM then return n end
      end
    end
    local c0 = self._core
    if c0 and c0.game_time then
      -- Per Sylvanas legacy/_api/core.lua, core.game_time() already returns milliseconds.
      local ok, gt = pcall(c0.game_time)
      if ok then
        local n = Util.safe_num(gt, INVALID_NUM)
        if n ~= INVALID_NUM then return n end
      end
    end
    return self:now() * 1000
  end

  function adapter:now_us()
    local c0 = self._core
    if c0 and c0.cpu_ticks and c0.cpu_ticks_per_second then
      local ok_c, cps = pcall(c0.cpu_ticks_per_second)
      if ok_c then
        local cps_n = Util.safe_num(cps, 0)
        if cps_n > 0 then
          local ok_t, ticks = pcall(c0.cpu_ticks)
          if ok_t then
            local ticks_n = Util.safe_num(ticks, INVALID_NUM)
            if ticks_n ~= INVALID_NUM then
              return (ticks_n / cps_n) * 1e6
            end
          end
        end
      end
    end
    return os.clock() * 1e6
  end

  function adapter:get_ping_ms()
    local c0 = self._core
    if c0 and c0.get_ping then
      local ok, p = pcall(c0.get_ping)
      if ok then
        return Util.clamp(Util.safe_num(p, 0), 0, 5000)
      end
    end
    return 0
  end

  function adapter:log(msg)
    local c0 = self._core
    if c0 and c0.log then
      pcall(c0.log, tostring(msg))
    end
  end

  function adapter:log_warning(msg)
    local c0 = self._core
    if c0 then
      if c0.log_warning then
        pcall(c0.log_warning, tostring(msg))
      elseif c0.log then
        pcall(c0.log, "[WARN] " .. tostring(msg))
      end
    end
  end

  function adapter:log_error(msg)
    local c0 = self._core
    if c0 then
      if c0.log_error then
        pcall(c0.log_error, tostring(msg))
      elseif c0.log_warning then
        pcall(c0.log_warning, "[ERR] " .. tostring(msg))
      end
    end
  end

  function adapter:play_sound(fdid)
    if not fdid then return end
    local c0 = self._core
    if c0 then
      if c0.play_sound_by_id then
        pcall(c0.play_sound_by_id, fdid)
      elseif c0.play_sound then
        pcall(c0.play_sound, fdid)
      end
    end
  end

  function adapter:get_local_player()
    local lp = nil
    local izi0 = self._izi
    if izi0 and izi0.me then
      local ok, m = pcall(izi0.me)
      if ok and m then lp = m end
    end
    if not lp then
      local om = self._core and self._core.object_manager
      if om and om.get_local_player then
        local ok, m = pcall(om.get_local_player)
        if ok and m then lp = m end
      end
    end
    if lp ~= nil then
      local valid = Util.safe_method(lp, "is_valid", INVALID_NUM)
      if valid == INVALID_NUM then
        local ok_has, fn = pcall(raw_get, lp, "is_valid")
        if ok_has and fn == nil then
          return lp
        end
        return nil
      end
      if valid then return lp end
    end
    return nil
  end

  function adapter:get_all_objects()
    local om = self._core and self._core.object_manager
    if om and om.get_all_objects then
      local ok, objs = pcall(om.get_all_objects)
      if ok and type(objs) == "table" then return objs end
    end
    return {}
  end

  function adapter:get_ts_targets()
    local izi0 = self._izi
    if izi0 and izi0.get_ts_targets then
      local ok, list = pcall(izi0.get_ts_targets)
      if ok and type(list) == "table" and #list > 0 then return list end
    end
    local ts = self._target_selector
    if ts and ts.get_targets then
      local ok, list = pcall(ts.get_targets, ts, 10)
      if ok and type(list) == "table" and #list > 0 then return list end
    end
    return nil
  end

  function adapter:get_specialization_id(me)
    local s = Util.safe_method(me, "get_specialization_id", nil)
    local sn = Util.safe_num(s, 0)
    if sn > 0 then return sn end
    local sb = self._core and self._core.spell_book
    if sb and sb.get_specialization_id then
      local ok, sid = pcall(sb.get_specialization_id)
      if ok then return Util.safe_num(sid, 0) end
    end
    return 0
  end

  --- Returns GCD duration in seconds, clamped to [0.5, 5.0] with fallback 1.0.
  function adapter:get_global_cooldown(me)
    local v = Util.safe_num(Util.safe_method(me, "gcd", nil), 0)
    if v > 0 then
      return Util.clamp(v, 0.5, 5.0)
    end
    local sb = self._core and self._core.spell_book
    if sb and sb.get_global_cooldown then
      local ok, g = pcall(sb.get_global_cooldown)
      if ok then
        local gn = Util.safe_num(g, 0)
        if gn > 0 then
          return Util.clamp(gn, 0.5, 5.0)
        end
      end
    end
    return 1.0
  end

  function adapter:has_spell(spell_id)
    local sb = self._core and self._core.spell_book
    if sb then
      if sb.has_spell then
        local ok, res = pcall(sb.has_spell, spell_id)
        if ok and res then return true end
      end
      if sb.is_spell_learned then
        local ok, res = pcall(sb.is_spell_learned, spell_id)
        if ok and res then return true end
      end
    end
    local res = Util.safe_method1(self._spell_helper, "has_spell_equipped", spell_id, false)
    return res == true
  end

  function adapter:is_spell_learned(spell_id)
    local sb = self._core and self._core.spell_book
    if sb and sb.is_spell_learned then
      local ok, res = pcall(sb.is_spell_learned, spell_id)
      if ok then return res == true end
      return false
    end
    return self:has_spell(spell_id)
  end

  function adapter:get_spell_cooldown(spell_id)
    local sb = self._core and self._core.spell_book
    if sb and sb.get_spell_cooldown then
      local ok, cd = pcall(sb.get_spell_cooldown, spell_id)
      if ok then
        local cdn = Util.safe_num(cd, 0)
        if cdn > 0 then return cdn end
      end
    end
    return 0
  end

  function adapter:get_spell_charges(spell_id)
    local sb = self._core and self._core.spell_book
    if sb and sb.get_spell_charge then
      local ok1, c1 = pcall(sb.get_spell_charge, spell_id)
      if ok1 then
        local cur = math.max(0, Util.safe_num(c1, 0))
        local maxc = 1
        if sb.get_spell_charge_max then
          local ok2, c2 = pcall(sb.get_spell_charge_max, spell_id)
          if ok2 then
            local mn = Util.safe_num(c2, 0)
            if mn > 0 then maxc = mn end
          end
        end
        return cur, maxc
      end
      return 0, 1
    end
    local ready = self:get_spell_cooldown(spell_id) <= 0.1
    return ready and 1 or 0, 1
  end

  function adapter:get_spell_name(spell_id)
    local sb = self._core and self._core.spell_book
    if sb and sb.get_spell_name then
      local ok, n = pcall(sb.get_spell_name, spell_id)
      if ok and type(n) == "string" and n ~= "" then return n end
    end
    return nil
  end

  function adapter:get_spell_cost(spell_id)
    local sb = self._core and self._core.spell_book
    if sb and sb.get_spell_costs then
      local ok, costs = pcall(sb.get_spell_costs, spell_id)
      if ok and type(costs) == "table" then return costs end
    end
    return nil
  end

  local function extract_cost_value(entry, power_type)
    if not is_indexable(entry) then
      return nil
    end
    local ok_ct, raw_ct = pcall(raw_get, entry, "cost_type")
    if not ok_ct then
      return nil
    end
    local ct = Util.safe_num(raw_ct, INVALID_NUM)
    if power_type ~= nil and ct ~= power_type then
      return nil
    end
    local ok_c, raw_c = pcall(raw_get, entry, "cost")
    if ok_c then
      local c = Util.safe_num(raw_c, INVALID_NUM)
      if c ~= INVALID_NUM and c >= 0 then
        return c
      end
    end
    local ok_mc, raw_mc = pcall(raw_get, entry, "min_cost")
    if ok_mc then
      local mc = Util.safe_num(raw_mc, INVALID_NUM)
      if mc ~= INVALID_NUM and mc >= 0 then
        return mc
      end
    end
    return nil
  end

  --- Query documented `core.spell_book.get_spell_costs(spell_id)` for `power_type`
  --- (or first matching entry when `power_type` is nil). Returns `fallback` when absent.
  function adapter:get_spell_resource_cost(spell_id, power_type, fallback)
    if not spell_id then
      return fallback
    end
    local costs = self:get_spell_cost(spell_id)
    if type(costs) ~= "table" then
      return fallback
    end
    for i = 1, #costs do
      local val = extract_cost_value(costs[i], power_type)
      if val ~= nil then
        return val
      end
    end
    if #costs == 0 then
      local val = extract_cost_value(costs, power_type)
      if val ~= nil then
        return val
      end
    end
    return fallback
  end

  --- Query documented `game_object:get_equipped_items()` (falling back to
  --- `get_item_at_inventory_slot(1..19)`). Returns `{ [slot_id] = item_id }`.
  function adapter:get_equipped_item_ids(me)
    local out = {}
    if me == nil then
      return out
    end
    local items = Util.safe_method(me, "get_equipped_items", nil)
    local found = false
    if type(items) == "table" then
      for _, info in pairs(items) do
        if is_indexable(info) then
          local ok_s, raw_slot = pcall(raw_get, info, "slot_id")
          local ok_o, obj = pcall(raw_get, info, "object")
          local slot_id = 0
          if ok_s then slot_id = Util.safe_num(raw_slot, 0) end
          local item_id = 0
          if ok_o and obj ~= nil then
            item_id = Util.safe_num(Util.safe_method(obj, "get_item_id", nil), 0)
          end
          if slot_id > 0 and item_id > 0 then
            out[slot_id] = item_id
            found = true
          end
        end
      end
    end
    if not found then
      local ok_fn, slot_fn = pcall(raw_get, me, "get_item_at_inventory_slot")
      if ok_fn and type(slot_fn) == "function" then
        for slot = 1, 19 do
          local ok_info, info = pcall(slot_fn, me, slot)
          if ok_info and is_indexable(info) then
            local ok_o, obj = pcall(raw_get, info, "object")
            if ok_o and obj ~= nil then
              local item_id = Util.safe_num(Util.safe_method(obj, "get_item_id", nil), 0)
              if item_id > 0 then
                out[slot] = item_id
              end
            end
          end
        end
      end
    end
    return out
  end

  function adapter:get_izi_spell(id_or_list)
    local izi_spell_fn = self._izi and self._izi.spell
    if not izi_spell_fn then
      return nil
    end
    local is_list = type(id_or_list) == "table"
    local key
    if is_list then
      key = table.concat(id_or_list, ",")
    else
      key = tostring(id_or_list)
    end
    if self._spell_cache[key] ~= nil then
      return self._spell_cache[key] or nil
    end
    local ok, sp
    if is_list then
      ok, sp = pcall(izi_spell_fn, unpack_fn(id_or_list))
    else
      ok, sp = pcall(izi_spell_fn, id_or_list)
    end
    if ok and sp then
      self._spell_cache[key] = sp
      return sp
    end
    self._spell_cache[key] = false
    return nil
  end

  function adapter:is_line_of_sight(a, b)
    if not (a and b) then return true end
    local gfx = self._core and self._core.graphics
    if gfx and gfx.is_line_of_sight then
      local ok, res = pcall(gfx.is_line_of_sight, a, b)
      if ok then return res ~= false end
      return true
    end
    return true
  end

  function adapter:get_incoming_damage(unit, window_sec)
    if not unit then return 0, 0, 0 end
    local hp = self._health_prediction
    if not (hp and hp.get_incoming_damage) then
      return 0, 0, 0
    end
    local w = window_sec or 3.0
    local ok, total = pcall(hp.get_incoming_damage, hp, unit, w)
    if not ok then
      return 0, 0, 0
    end
    local inc = math.max(0, Util.safe_num(total, 0))
    local p, m = 0, 0
    if hp.get_damage_types then
      local ok_dt, dt = pcall(hp.get_damage_types, hp, unit, w)
      if ok_dt and type(dt) == "table" then
        if type(dt.physical_damage) == "table" then
          for i = 1, #dt.physical_damage do
            p = p + math.max(0, Util.safe_num(tonumber(dt.physical_damage[i]), 0))
          end
        end
        if type(dt.magical_damage) == "table" then
          for i = 1, #dt.magical_damage do
            m = m + math.max(0, Util.safe_num(tonumber(dt.magical_damage[i]), 0))
          end
        end
      end
    end
    return inc, p, m
  end

  function adapter:is_defensive_allowed()
    local ph = self._plugin_helper
    if ph and ph.is_defensive_allowed then
      local ok, allowed = pcall(ph.is_defensive_allowed, ph)
      if ok then return allowed ~= false end
      return true
    end
    return true
  end

  function adapter:set_defensive_block_time(sec)
    local ph = self._plugin_helper
    if ph and ph.set_defensive_block_time then
      pcall(ph.set_defensive_block_time, ph, sec)
    end
  end

  function adapter:is_tank(unit)
    if not unit then return false end
    local uh = self._unit_helper
    if uh and uh.is_tank then
      local ok, res = pcall(uh.is_tank, uh, unit)
      if ok then return res == true end
      return false
    end
    local gr_enum = self._enums and self._enums.group_role
    if gr_enum and gr_enum.TANK ~= nil then
      local role = Util.safe_method(unit, "get_group_role", nil)
      return role == gr_enum.TANK
    end
    return false
  end

  function adapter:is_dummy(unit)
    if not unit then return false end
    local res = Util.safe_method1(self._unit_helper, "is_dummy", unit, false)
    return res == true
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
    local c0 = self._core
    if c0 then
      if c0.get_instance_id then
        local ok, v = pcall(c0.get_instance_id)
        if ok then ctx.instance_id = Util.safe_num(v, 0) end
      end
      if c0.get_instance_name then
        local ok, v = pcall(c0.get_instance_name)
        if ok and type(v) == "string" then ctx.instance_name = v end
      end
      if c0.get_difficulty_id then
        local ok, v = pcall(c0.get_difficulty_id)
        if ok then ctx.difficulty_id = Util.safe_num(v, 0) end
      end
      if c0.get_keystone_level then
        local ok, v = pcall(c0.get_keystone_level)
        if ok then ctx.keystone_level = Util.safe_num(v, 0) end
      end
      if c0.get_map_id then
        local ok, v = pcall(c0.get_map_id)
        if ok then ctx.map_id = Util.safe_num(v, 0) end
      end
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
    end
    return ctx
  end

  function adapter:get_time_to_die_unit(unit)
    if not unit then return 999 end
    local ttd = Util.safe_method(unit, "time_to_die", INVALID_NUM)
    if ttd == INVALID_NUM or ttd == nil then
      ttd = Util.safe_method(unit, "get_time_to_death", INVALID_NUM)
    end
    local n = Util.safe_num(ttd, 0)
    if n > 0 and n < 9999 then
      return n
    end
    return nil
  end

  function adapter:get_time_to_die_global()
    local izi0 = self._izi
    if izi0 and izi0.get_time_to_die_global then
      local ok, ttd = pcall(izi0.get_time_to_die_global)
      if ok then
        local n = Util.safe_num(ttd, 0)
        if n > 0 and n < 9999 then
          return n
        end
      end
    end
    return nil
  end

  function adapter:cast_spell(spell_id_or_list, target, reason, opts)
    local sp = self:get_izi_spell(spell_id_or_list)
    if sp and sp.cast_safe then
      local ok, res = pcall(sp.cast_safe, sp, target, reason or "", opts)
      if ok and res then
        return true
      end
    end
    local sid = type(spell_id_or_list) == "table" and spell_id_or_list[1] or spell_id_or_list
    if not sid then return false end
    local inp = self._core and self._core.input
    if inp and inp.cast_target_spell then
      local me = self:get_local_player()
      local ok, res = pcall(inp.cast_target_spell, sid, target or me)
      if ok then return res == true end
    end
    return false
  end

  function adapter:use_item(item_id)
    if not item_id then return false end
    local inp = self._core and self._core.input
    if inp and inp.use_item then
      local ok, res = pcall(inp.use_item, item_id)
      if ok then return res == true end
    end
    return false
  end

  function adapter:read_data_file(rel_path)
    local c0 = self._core
    if c0 and c0.read_data_file then
      local ok, data = pcall(c0.read_data_file, rel_path)
      if ok and type(data) == "string" and #data > 0 then
        return data
      end
    end
    return nil
  end

  function adapter:write_data_file(rel_path, content, folder_rel)
    local c0 = self._core
    if not (c0 and c0.write_data_file) then
      return false
    end
    if folder_rel and c0.create_data_folder then
      local ok_d = pcall(c0.create_data_folder, folder_rel)
      if not ok_d then return false end
    end
    if c0.create_data_file then
      local ok_f = pcall(c0.create_data_file, rel_path)
      if not ok_f then return false end
    end
    local ok, res = pcall(c0.write_data_file, rel_path, content)
    return ok and res ~= false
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
    local inp = self._core and self._core.input
    if inp and inp.is_key_pressed then
      local ok, down = pcall(inp.is_key_pressed, vk)
      if ok then return down == true end
    end
    return false
  end

  return adapter
end

return M
