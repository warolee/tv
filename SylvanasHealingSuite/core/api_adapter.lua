--[[ SylvanasHealingSuite — core/api_adapter.lua
     Strict Live/Mock boundary between the Healing Suite engine and Project
     Sylvanas / WoW. All `core.*`, `common/*`, and `_G` addon bridge access
     lives ONLY here.
     Safety boundary: strictly informational / manual control only. No cast
     APIs are called, exposed, or probed anywhere in this module.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")
local APICapabilities = require("core/api_capabilities")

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

local function safe_require(path)
  local ok, mod = pcall(require, path)
  if ok and mod ~= nil then
    return mod
  end
  return nil
end

local function has_path(root_tbl, path)
  local cur = root_tbl
  if not is_indexable(cur) then
    return false
  end
  for seg in string.gmatch(path, "[^%.]+") do
    if not is_indexable(cur) then
      return false
    end
    local ok, nxt = pcall(raw_get, cur, seg)
    if not ok or nxt == nil then
      return false
    end
    cur = nxt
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
  if ok then
    return v
  end
  return nil
end

local function resolve_ace_event(core_tbl)
  local libstub = g_get(core_tbl, "LibStub")
  if type(libstub) == "function" then
    local ok, ace = pcall(libstub, "AceEvent-3.0", true)
    if ok and type(ace) == "table" then
      return ace
    end
  elseif type(libstub) == "table" then
    local ok_gl, get_lib = pcall(raw_get, libstub, "GetLibrary")
    if ok_gl and type(get_lib) == "function" then
      local ok, ace = pcall(get_lib, libstub, "AceEvent-3.0", true)
      if ok and type(ace) == "table" then
        return ace
      end
    end
    local ok, ace = pcall(libstub, "AceEvent-3.0", true)
    if ok and type(ace) == "table" then
      return ace
    end
  end
  return nil
end

local function dist_3d(a, b)
  if not (is_indexable(a) and is_indexable(b)) then
    return nil
  end
  local ax = Util.safe_num(a.x, INVALID_NUM)
  local ay = Util.safe_num(a.y, INVALID_NUM)
  local az = Util.safe_num(a.z, 0)
  local bx = Util.safe_num(b.x, INVALID_NUM)
  local by = Util.safe_num(b.y, INVALID_NUM)
  local bz = Util.safe_num(b.z, 0)
  if ax == INVALID_NUM or ay == INVALID_NUM or bx == INVALID_NUM or by == INVALID_NUM then
    return nil
  end
  local dx = ax - bx
  local dy = ay - by
  local dz = az - bz
  return math.sqrt(dx * dx + dy * dy + dz * dz)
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

local function tbl_idx_raw(t, k)
  return t[k]
end

local function safe_field(t, k)
  if type(t) ~= "table" then
    return nil
  end
  local ok, v = pcall(tbl_idx_raw, t, k)
  if ok then
    return v
  end
  return nil
end

local function is_secret_val(core_tbl, v)
  if v == nil then
    return false
  end
  local fn = g_get(core_tbl, "issecretvalue")
  if type(fn) == "function" then
    local ok, res = pcall(fn, v)
    if ok and res == true then
      return true
    end
  end
  return false
end

local function safe_plain_str(core_tbl, v)
  if v == nil or is_secret_val(core_tbl, v) then
    return nil
  end
  if type(v) == "string" and v ~= "" then
    return v
  end
  return nil
end

local function safe_plain_pos_num(core_tbl, v)
  if v == nil or is_secret_val(core_tbl, v) then
    return nil
  end
  if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge and v > 0 then
    return v
  end
  return nil
end

local function resolve_exboss_scheduler(core_tbl)
  local exboss = g_get(core_tbl, "ExBoss")
  if type(exboss) ~= "table" then
    return nil, nil
  end
  local tl = safe_field(exboss, "Timeline")
  if type(tl) ~= "table" then
    return nil, exboss
  end
  local sched = safe_field(tl, "Scheduler")
  if type(sched) ~= "table" then
    return nil, exboss
  end
  return sched, exboss
end

local CAP_DEGRADATION_SPECS = {
  { key = "core", catalog_key = "core.time", severity = "critical", reason = "global core table missing", impact = "suite runs inert offline fallback" },
  { key = "object_manager", catalog_key = "core.object_manager.get_all_objects", severity = "critical", reason = "core.object_manager.get_local_player or get_all_objects missing", impact = "idle with no unit or roster tracking" },
  { key = "visible_objects", catalog_key = "core.object_manager.get_visible_objects", severity = "optional", reason = "core.object_manager.get_visible_objects missing", impact = "falls back to get_all_objects()" },
  { key = "spell_book", catalog_key = "core.spell_book.get_spell_cooldown", severity = "critical", reason = "core.spell_book.has_spell or get_spell_cooldown missing", impact = "cannot detect learned spells or cooldowns" },
  { key = "spell_costs", catalog_key = "core.spell_book.get_spell_costs", severity = "degraded", reason = "core.spell_book.get_spell_costs missing", impact = "get_spell_resource_cost returns caller fallback" },
  { key = "spell_max_range", catalog_key = "core.spell_book.get_spell_max_range", severity = "optional", reason = "core.spell_book.get_spell_max_range missing", impact = "range queries return 0 fallback" },
  { key = "equipped_items", catalog_key = "game_object.get_equipped_items", severity = "degraded", reason = "local player absent or lacks get_equipped_items/get_item_at_inventory_slot", impact = "get_equipped_item_ids returns empty table" },
  { key = "cast_callback", catalog_key = "core.register_on_spell_cast_callback", severity = "degraded", reason = "core.register_on_spell_cast_callback missing", impact = "cast telemetry callback unavailable" },
  { key = "legit_cast_callback", catalog_key = "core.register_on_legit_spell_cast_callback", severity = "optional", reason = "core.register_on_legit_spell_cast_callback missing", impact = "manual legit-cast callback unavailable" },
  { key = "graphics_2d", catalog_key = "core.graphics.text_2d", severity = "degraded", reason = "core.graphics.text_2d or rect_2d_filled missing", impact = "2D overlay rendering disabled" },
  { key = "graphics_3d", catalog_key = "core.graphics.circle_3d", severity = "optional", reason = "core.graphics.circle_3d or line_3d missing", impact = "3D world markers degraded or disabled" },
  { key = "graphics_los", catalog_key = "core.graphics.is_line_of_sight", severity = "degraded", reason = "core.graphics.is_line_of_sight missing", impact = "line-of-sight checks optimistically return true" },
  { key = "graphics_w2s", catalog_key = "core.graphics.w2s", severity = "degraded", reason = "core.graphics.w2s or get_screen_size missing", impact = "world-to-screen projection disabled" },
  { key = "file_io", catalog_key = "core.write_data_file", severity = "degraded", reason = "core.read_data_file or write_data_file missing", impact = "settings persistence and file exports disabled" },
  { key = "sound", catalog_key = "core.play_sound_by_id", severity = "optional", reason = "core.play_sound_by_id/play_sound missing", impact = "audio alerts disabled" },
  { key = "cpu_ticks", catalog_key = "core.cpu_ticks", severity = "optional", reason = "core.cpu_ticks or cpu_ticks_per_second missing", impact = "microsecond profiling falls back to os.clock()" },
  { key = "enums", catalog_key = "common/enums", severity = "degraded", reason = "common/enums absent", impact = "buff_type dispel mapping returns empty table (no guesses)" },
  { key = "izi_sdk", catalog_key = "common/izi_sdk", severity = "optional", reason = "common/izi_sdk absent", impact = "Core API fallbacks remain primary" },
  { key = "health_prediction", catalog_key = "common/modules/health_prediction", severity = "optional", reason = "common/modules/health_prediction absent", impact = "incoming damage prediction unavailable" },
  { key = "buff_manager", catalog_key = "common/modules/buff_manager", severity = "optional", reason = "common/modules/buff_manager absent", impact = "aura reads use direct unit aura getters" },
  { key = "combat_forecast", catalog_key = "common/modules/combat_forecast", severity = "optional", reason = "common/modules/combat_forecast absent", impact = "fight length forecasting unavailable" },
  { key = "unit_helper", catalog_key = "common/utility/unit_helper", severity = "optional", reason = "common/utility/unit_helper absent", impact = "falls back to get_all_objects() scan and get_group_role()" },
  { key = "dungeons_helper", catalog_key = "common/utility/dungeons_helper", severity = "optional", reason = "common/utility/dungeons_helper absent", impact = "instance flags derived from core.get_* only" },
  { key = "cooldown_tracker", catalog_key = "common/utility/cooldown_tracker", severity = "optional", reason = "common/utility/cooldown_tracker absent", impact = "optional defensive/kick readiness tracker unavailable" },
  { key = "dbm", catalog_key = "DBM", severity = "optional", reason = "DBM.RegisterCallback unavailable", impact = "DBM boss timer bridge disabled" },
  { key = "bigwigs", catalog_key = "BigWigs", severity = "optional", reason = "BigWigs/AceEvent-3.0 unavailable", impact = "BigWigs/LittleWigs boss timer bridge disabled" },
  { key = "exboss", catalog_key = "ExBoss", severity = "optional", reason = "ExBoss.Timeline.Scheduler unavailable", impact = "ExBoss raid and Mythic+ timer bridge disabled" },
  { key = "exwindtools", catalog_key = "ExwindTools", severity = "optional", reason = "ExwindTools event bus unavailable", impact = "ExBoss phase transition and timeline hint events disabled" },
}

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
  ARCANECHARGES = 16,
  FURY = 17,
  PAIN = 18,
  ESSENCE = 19,
}

local DEFAULT_CLASS_IDS = {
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

-- Verified against go_api.lua get_group_role docstring.
local DEFAULT_GROUP_ROLES = {
  NONE = -1,
  TANK = 0,
  HEALER = 1,
  DAMAGER = 2,
}

-- Empty fallback: live numeric buff_type values come strictly from common/enums.
local EMPTY_BUFF_TYPES = {}

local function role_id_to_name(role_id, roles)
  if role_id == nil then
    return "unknown"
  end
  if roles.TANK ~= nil and role_id == roles.TANK then return "tank" end
  if roles.HEALER ~= nil and role_id == roles.HEALER then return "healer" end
  if roles.DAMAGER ~= nil and role_id == roles.DAMAGER then return "dps" end
  return "unknown"
end

--- Build a live read-only/informational Project Sylvanas adapter.
function M.create_live()
  local c = rawget(_G, "core")
  local enums = safe_require("common/enums")
  local izi = safe_require("common/izi_sdk")
  local health_prediction = safe_require("common/modules/health_prediction")
  local buff_manager = safe_require("common/modules/buff_manager")
  local combat_forecast = safe_require("common/modules/combat_forecast")
  local unit_helper = safe_require("common/utility/unit_helper")
  local dungeons_helper = safe_require("common/utility/dungeons_helper")
  local cooldown_tracker = safe_require("common/utility/cooldown_tracker")

  local adapter = {
    is_mock = false,
    manual_control_only = true,
    _core = c,
    _enums = enums,
    _izi = izi,
    _health_prediction = health_prediction,
    _buff_manager = buff_manager,
    _combat_forecast = combat_forecast,
    _unit_helper = unit_helper,
    _dungeons_helper = dungeons_helper,
    _cooldown_tracker = cooldown_tracker,
    _spell_cache = {},
    _caps_cache = nil,
    _caps_cached_at = -1e9,
    _degraded_cache = nil,
    _bw_listener = nil,
    _exboss_out = {},
    _exboss_pool = {},
    _exwind_ref = nil,
    _exwind_events = nil,
    _exwind_owner = "SylvanasHealingSuite_ExBossBridge",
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

  function adapter:buff_types()
    if self._enums and self._enums.buff_type then
      return self._enums.buff_type
    end
    return EMPTY_BUFF_TYPES
  end

  function adapter:group_roles()
    if self._enums and self._enums.group_role then
      return self._enums.group_role
    end
    return DEFAULT_GROUP_ROLES
  end

  function adapter:get_health_prediction()
    return self._health_prediction
  end

  function adapter:get_buff_manager()
    return self._buff_manager
  end

  function adapter:get_combat_forecast()
    return self._combat_forecast
  end

  function adapter:get_unit_helper()
    return self._unit_helper
  end

  function adapter:get_dungeons_helper()
    return self._dungeons_helper
  end

  function adapter:get_cooldown_tracker()
    return self._cooldown_tracker
  end

  --- Safely probe whether an optional method exists on `obj` (e.g., subgroup/connection).
  function adapter:is_available_optional(obj, method_name)
    if obj == nil or type(method_name) ~= "string" or method_name == "" then
      return false
    end
    if not is_indexable(obj) then
      return false
    end
    local ok, fn = pcall(raw_get, obj, method_name)
    return ok and type(fn) == "function"
  end

  --- Probe runtime capabilities and cache for 5 seconds (backward-clock guarded).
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
    local sched = resolve_exboss_scheduler(core_tbl)
    local has_exboss = type(sched) == "table" and (
      type(safe_field(sched, "GetActiveTimers")) == "function" or type(safe_field(sched, "_active")) == "table"
    )
    local exwind = g_get(core_tbl, "ExwindTools")
    local has_exwind = type(exwind) == "table" and type(safe_field(exwind, "RegisterEvent")) == "function"
    local lp = self:get_local_player()
    local has_equipped = false
    if lp ~= nil then
      has_equipped = self:is_available_optional(lp, "get_equipped_items")
        or self:is_available_optional(lp, "get_item_at_inventory_slot")
    end
    local caps = {
      core = is_indexable(core_tbl),
      object_manager = has_path(core_tbl, "object_manager.get_local_player") and has_path(core_tbl, "object_manager.get_all_objects"),
      visible_objects = has_path(core_tbl, "object_manager.get_visible_objects"),
      spell_book = has_path(core_tbl, "spell_book.has_spell") and has_path(core_tbl, "spell_book.get_spell_cooldown"),
      spell_costs = has_path(core_tbl, "spell_book.get_spell_costs"),
      spell_max_range = has_path(core_tbl, "spell_book.get_spell_max_range"),
      equipped_items = has_equipped,
      graphics_2d = has_path(core_tbl, "graphics.text_2d") and has_path(core_tbl, "graphics.rect_2d_filled"),
      graphics_3d = has_path(core_tbl, "graphics.circle_3d") and has_path(core_tbl, "graphics.line_3d"),
      graphics_los = has_path(core_tbl, "graphics.is_line_of_sight"),
      graphics_w2s = has_path(core_tbl, "graphics.w2s") and has_path(core_tbl, "graphics.get_screen_size"),
      file_io = has_path(core_tbl, "read_data_file") and has_path(core_tbl, "write_data_file"),
      sound = has_path(core_tbl, "play_sound_by_id") or has_path(core_tbl, "play_sound"),
      cpu_ticks = has_path(core_tbl, "cpu_ticks") and has_path(core_tbl, "cpu_ticks_per_second"),
      enums = type(self._enums) == "table",
      izi_sdk = type(self._izi) == "table",
      health_prediction = type(self._health_prediction) == "table",
      buff_manager = type(self._buff_manager) == "table",
      combat_forecast = type(self._combat_forecast) == "table",
      unit_helper = type(self._unit_helper) == "table",
      dungeons_helper = type(self._dungeons_helper) == "table",
      cooldown_tracker = type(self._cooldown_tracker) == "table",
      dbm = type(dbm) == "table" and type(dbm.RegisterCallback) == "function",
      bigwigs = bw,
      exboss = has_exboss,
      exwindtools = has_exwind,
      cast_callback = has_path(core_tbl, "register_on_spell_cast_callback"),
      legit_cast_callback = has_path(core_tbl, "register_on_legit_spell_cast_callback"),
      unload_callback = has_path(core_tbl, "register_on_unload_callback"),
      manual_control_only = true,
    }
    self._caps_cache = caps
    self._caps_cached_at = now
    self._degraded_cache = nil
    return caps
  end

  --- Return cached array of missing/degraded capabilities aligned with api_capabilities.lua.
  function adapter:degraded_capabilities(force_refresh)
    local caps = self:capabilities(force_refresh)
    if self._degraded_cache ~= nil then
      return self._degraded_cache
    end
    local degraded = {}
    for i = 1, #CAP_DEGRADATION_SPECS do
      local spec = CAP_DEGRADATION_SPECS[i]
      if not caps[spec.key] then
        local meta = APICapabilities.get(spec.catalog_key)
        degraded[#degraded + 1] = {
          capability = spec.key,
          catalog_key = spec.catalog_key,
          catalog_status = meta and meta.status or "optional",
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

  --- Returns core.time() (unit discrepancy ms vs sec tracked as pending_live_validation)
  --- or os.clock() fallback.
  function adapter:now()
    local c0 = self._core
    if c0 and c0.time then
      local ok, t = pcall(c0.time)
      if ok then
        local n = Util.safe_num(t, INVALID_NUM)
        if n ~= INVALID_NUM then
          return n
        end
      end
    end
    if type(os) == "table" and type(os.clock) == "function" then
      return os.clock()
    end
    return 0
  end

  function adapter:game_time_ms()
    local izi0 = self._izi
    if izi0 and izi0.now_game_time_ms then
      local ok, gt = pcall(izi0.now_game_time_ms)
      if ok then
        local n = Util.safe_num(gt, INVALID_NUM)
        if n ~= INVALID_NUM then
          return n
        end
      end
    end
    local c0 = self._core
    if c0 and c0.game_time then
      local ok, gt = pcall(c0.game_time)
      if ok then
        local n = Util.safe_num(gt, INVALID_NUM)
        if n ~= INVALID_NUM then
          return n
        end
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
    if type(os) == "table" and type(os.clock) == "function" then
      return os.clock() * 1e6
    end
    return 0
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
    if not fdid then
      return
    end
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
      if ok and m then
        lp = m
      end
    end
    if not lp then
      local om = self._core and self._core.object_manager
      if om and om.get_local_player then
        local ok, m = pcall(om.get_local_player)
        if ok and m then
          lp = m
        end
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
      if valid then
        return lp
      end
    end
    return nil
  end

  function adapter:get_all_objects()
    local om = self._core and self._core.object_manager
    if om and om.get_all_objects then
      local ok, objs = pcall(om.get_all_objects)
      if ok and type(objs) == "table" then
        return objs
      end
    end
    return {}
  end

  function adapter:get_visible_objects()
    local om = self._core and self._core.object_manager
    if om and om.get_visible_objects then
      local ok, objs = pcall(om.get_visible_objects)
      if ok and type(objs) == "table" then
        return objs
      end
    end
    return self:get_all_objects()
  end

  function adapter:get_ally_list_around(point, range, players_only, party_only, include_dead)
    local r = math.max(0, Util.safe_num(range, 60))
    local p_only = players_only == true
    local pt_only = party_only == true
    local inc_dead = include_dead == true
    local uh = self._unit_helper
    if uh and uh.get_ally_list_around and point ~= nil then
      local ok, list = pcall(uh.get_ally_list_around, uh, point, r, p_only, pt_only, inc_dead)
      if ok and type(list) == "table" then
        return list
      end
    end
    local out = {}
    local me = self:get_local_player()
    local origin = point
    if origin == nil and me ~= nil then
      origin = Util.safe_method(me, "get_position", nil)
    end
    local objs = self:get_all_objects()
    for i = 1, #objs do
      local u = objs[i]
      if u ~= nil and Util.safe_method(u, "is_valid", false) == true then
        local is_p = Util.safe_method(u, "is_player", false) == true
        local is_u = Util.safe_method(u, "is_unit", false) == true
        local is_party = Util.safe_method(u, "is_party_member", false) == true
        local is_friend = (u == me) or is_party
        if not is_friend and me ~= nil then
          is_friend = Util.safe_method1(u, "is_friend_with", me, false) == true
        end
        if is_friend and me ~= nil and u ~= me then
          if Util.safe_method1(me, "can_attack", u, false) == true then
            is_friend = false
          end
        end
        local dead = Util.safe_method(u, "is_dead", false) == true
        local ghost = Util.safe_method(u, "is_ghost", false) == true
        local pass_type = is_u or is_p
        if p_only and not is_p then pass_type = false end
        if pt_only and not (is_party or u == me) then pass_type = false end
        if not inc_dead and (dead or ghost) then pass_type = false end
        if is_friend and pass_type then
          local d = 0
          if origin ~= nil and r > 0 then
            local pos = Util.safe_method(u, "get_position", nil)
            local dd = dist_3d(origin, pos)
            if dd ~= nil then
              d = dd
            else
              d = r + 1
            end
          end
          if r == 0 or d <= r then
            out[#out + 1] = u
          end
        end
      end
    end
    return out
  end

  function adapter:get_enemy_list_around(point, range, include_ooc, include_dead)
    local r = math.max(0, Util.safe_num(range, 60))
    local inc_ooc = include_ooc == true
    local inc_dead = include_dead == true
    local uh = self._unit_helper
    if uh and uh.get_enemy_list_around and point ~= nil then
      local ok, list = pcall(uh.get_enemy_list_around, uh, point, r, inc_ooc, false, false, inc_dead)
      if ok and type(list) == "table" then
        return list
      end
    end
    local out = {}
    local me = self:get_local_player()
    local origin = point
    if origin == nil and me ~= nil then
      origin = Util.safe_method(me, "get_position", nil)
    end
    local objs = self:get_all_objects()
    for i = 1, #objs do
      local u = objs[i]
      if u ~= nil and u ~= me and Util.safe_method(u, "is_valid", false) == true then
        local is_u = Util.safe_method(u, "is_unit", false) == true
        local hostile = false
        if me ~= nil then
          hostile = (Util.safe_method1(me, "can_attack", u, false) == true)
            or (Util.safe_method1(u, "is_enemy_with", me, false) == true)
        end
        local dead = Util.safe_method(u, "is_dead", false) == true
        local in_combat = Util.safe_method(u, "is_in_combat", false) == true
        local ok_state = is_u and hostile and (inc_dead or not dead) and (inc_ooc or in_combat)
        if ok_state then
          local d = 0
          if origin ~= nil and r > 0 then
            local pos = Util.safe_method(u, "get_position", nil)
            local dd = dist_3d(origin, pos)
            if dd ~= nil then
              d = dd
            else
              d = r + 1
            end
          end
          if r == 0 or d <= r then
            out[#out + 1] = u
          end
        end
      end
    end
    return out
  end

  function adapter:get_specialization_id(me)
    local s = Util.safe_method(me, "get_specialization_id", nil)
    local sn = Util.safe_num(s, 0)
    if sn > 0 then
      return sn
    end
    local sb = self._core and self._core.spell_book
    if sb and sb.get_specialization_id then
      local ok, sid = pcall(sb.get_specialization_id)
      if ok then
        return Util.safe_num(sid, 0)
      end
    end
    return 0
  end

  function adapter:get_class_id(me)
    if me == nil then
      return 0
    end
    local cid = Util.safe_method(me, "get_class", 0)
    local n = Util.safe_num(cid, 0)
    if n > 0 then
      return n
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
        if ok and res then
          return true
        end
      end
      if sb.is_spell_learned then
        local ok, res = pcall(sb.is_spell_learned, spell_id)
        if ok and res then
          return true
        end
      end
    end
    return false
  end

  function adapter:is_spell_learned(spell_id)
    local sb = self._core and self._core.spell_book
    if sb and sb.is_spell_learned then
      local ok, res = pcall(sb.is_spell_learned, spell_id)
      if ok then
        return res == true
      end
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
        if cdn > 0 then
          return cdn
        end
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
            if mn > 0 then
              maxc = mn
            end
          end
        end
        return cur, maxc
      end
      return 0, 1
    end
    if self:get_spell_cooldown(spell_id) <= 0.1 then
      return 1, 1
    end
    return 0, 1
  end

  function adapter:get_spell_name(spell_id)
    local sb = self._core and self._core.spell_book
    if sb and sb.get_spell_name then
      local ok, n = pcall(sb.get_spell_name, spell_id)
      if ok and type(n) == "string" and n ~= "" then
        return n
      end
    end
    return nil
  end

  function adapter:get_spell_cost(spell_id)
    local sb = self._core and self._core.spell_book
    if sb and sb.get_spell_costs then
      local ok, costs = pcall(sb.get_spell_costs, spell_id)
      if ok and type(costs) == "table" then
        return costs
      end
    end
    return nil
  end

  --- Query documented core.spell_book.get_spell_costs(spell_id) for power_type.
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

  function adapter:get_spell_max_range(spell_id)
    if not spell_id then
      return 0
    end
    local sb = self._core and self._core.spell_book
    if sb and sb.get_spell_max_range then
      local ok, r = pcall(sb.get_spell_max_range, spell_id)
      if ok then
        local rn = Util.safe_num(r, 0)
        if rn > 0 then
          return rn
        end
      end
    end
    return 0
  end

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
          if ok_s then
            slot_id = Util.safe_num(raw_slot, 0)
          end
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

  function adapter:get_damage_types(unit, window_sec)
    local result = {
      physical = 0,
      magical = 0,
      physical_damage = {},
      magical_damage = {},
    }
    if not unit then
      return result
    end
    local hp = self._health_prediction
    if not (hp and hp.get_damage_types) then
      return result
    end
    local w = window_sec or 3.0
    local ok_dt, dt = pcall(hp.get_damage_types, hp, unit, w)
    if ok_dt and type(dt) == "table" then
      if type(dt.physical_damage) == "table" then
        for i = 1, #dt.physical_damage do
          local v = math.max(0, Util.safe_num(tonumber(dt.physical_damage[i]), 0))
          result.physical_damage[i] = v
          result.physical = result.physical + v
        end
      end
      if type(dt.magical_damage) == "table" then
        for i = 1, #dt.magical_damage do
          local v = math.max(0, Util.safe_num(tonumber(dt.magical_damage[i]), 0))
          result.magical_damage[i] = v
          result.magical = result.magical + v
        end
      end
    end
    return result
  end

  function adapter:get_incoming_damage(unit, window_sec)
    if not unit then
      return 0, 0, 0
    end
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
    local dt = self:get_damage_types(unit, w)
    return inc, dt.physical, dt.magical
  end

  function adapter:get_unit_role_id(unit)
    if not unit then
      return -1
    end
    local uh = self._unit_helper
    if uh and uh.get_role_id then
      local ok, rid = pcall(uh.get_role_id, uh, unit)
      if ok then
        return Util.safe_num(rid, -1)
      end
    end
    local raw_role = Util.safe_method(unit, "get_group_role", nil)
    return Util.safe_num(raw_role, -1)
  end

  function adapter:get_unit_role(unit)
    if not unit then
      return "unknown"
    end
    local uh = self._unit_helper
    if uh then
      if uh.is_tank then
        local ok, res = pcall(uh.is_tank, uh, unit)
        if ok and res == true then
          return "tank"
        end
      end
      if uh.is_healer then
        local ok, res = pcall(uh.is_healer, uh, unit)
        if ok and res == true then
          return "healer"
        end
      end
      if uh.is_damage_dealer then
        local ok, res = pcall(uh.is_damage_dealer, uh, unit)
        if ok and res == true then
          return "dps"
        end
      end
    end
    local rid = self:get_unit_role_id(unit)
    return role_id_to_name(rid, self:group_roles())
  end

  function adapter:is_tank(unit)
    if not unit then
      return false
    end
    local uh = self._unit_helper
    if uh and uh.is_tank then
      local ok, res = pcall(uh.is_tank, uh, unit)
      if ok then
        return res == true
      end
      return false
    end
    return self:get_unit_role(unit) == "tank"
  end

  function adapter:is_healer(unit)
    if not unit then
      return false
    end
    local uh = self._unit_helper
    if uh and uh.is_healer then
      local ok, res = pcall(uh.is_healer, uh, unit)
      if ok then
        return res == true
      end
      return false
    end
    return self:get_unit_role(unit) == "healer"
  end

  function adapter:get_instance_context()
    local ctx = {
      map_id = 0,
      map_name = "",
      instance_id = 0,
      instance_name = "",
      instance_type = "",
      difficulty_id = 0,
      difficulty_name = "",
      keystone_level = 0,
      is_mythic_plus = false,
      mythic_scaling = 1.0,
      is_heroic = false,
      is_mythic = false,
      kind = "open_world",
    }
    local c0 = self._core
    if c0 then
      if c0.get_map_id then
        local ok, v = pcall(c0.get_map_id)
        if ok then ctx.map_id = Util.safe_num(v, 0) end
      end
      if c0.get_map_name then
        local ok, v = pcall(c0.get_map_name)
        if ok and type(v) == "string" then ctx.map_name = v end
      end
      if c0.get_instance_id then
        local ok, v = pcall(c0.get_instance_id)
        if ok then ctx.instance_id = Util.safe_num(v, 0) end
      end
      if c0.get_instance_name then
        local ok, v = pcall(c0.get_instance_name)
        if ok and type(v) == "string" then ctx.instance_name = v end
      end
      if c0.get_instance_type then
        local ok, v = pcall(c0.get_instance_type)
        if ok and type(v) == "string" then ctx.instance_type = v end
      end
      if c0.get_difficulty_id then
        local ok, v = pcall(c0.get_difficulty_id)
        if ok then ctx.difficulty_id = Util.safe_num(v, 0) end
      end
      if c0.get_difficulty_name then
        local ok, v = pcall(c0.get_difficulty_name)
        if ok and type(v) == "string" then ctx.difficulty_name = v end
      end
      if c0.get_keystone_level then
        local ok, v = pcall(c0.get_keystone_level)
        if ok then ctx.keystone_level = math.max(0, Util.safe_num(v, 0)) end
      end
    end

    local dh = self._dungeons_helper
    if dh then
      if dh.is_mythic_plus_dungeon then
        local ok, v = pcall(dh.is_mythic_plus_dungeon, dh)
        if ok and v == true then ctx.is_mythic_plus = true end
      end
      if dh.is_heroic_dungeon then
        local ok, v = pcall(dh.is_heroic_dungeon, dh)
        if ok and v == true then ctx.is_heroic = true end
      end
      if dh.is_mythic_dungeon then
        local ok, v = pcall(dh.is_mythic_dungeon, dh)
        if ok and v == true then ctx.is_mythic = true end
      end
      if dh.get_mythic_scaling then
        local ok, v = pcall(dh.get_mythic_scaling, dh)
        if ok then
          local sc = Util.safe_num(v, 0)
          if sc > 0 then ctx.mythic_scaling = sc end
        end
      end
      if ctx.keystone_level <= 0 and dh.get_mythic_key_level then
        local ok, v = pcall(dh.get_mythic_key_level, dh)
        if ok then ctx.keystone_level = math.max(0, Util.safe_num(v, 0)) end
      end
    end

    if ctx.keystone_level > 0 then
      ctx.is_mythic_plus = true
    end
    if ctx.difficulty_id == 15 then
      ctx.is_heroic = true
    elseif ctx.difficulty_id == 16 then
      ctx.is_mythic = true
    elseif ctx.difficulty_id == 23 then
      ctx.is_mythic = true
    elseif ctx.difficulty_id == 8 then
      ctx.is_mythic_plus = true
    elseif ctx.difficulty_id == 2 then
      ctx.is_heroic = true
    end

    if ctx.is_mythic_plus then
      ctx.kind = "mythic_plus"
    elseif ctx.instance_type == "raid"
        or ctx.difficulty_id == 14
        or ctx.difficulty_id == 15
        or ctx.difficulty_id == 16
        or ctx.difficulty_id == 17 then
      ctx.kind = "raid"
    elseif ctx.instance_type == "party" or ctx.instance_id > 0 then
      ctx.kind = "dungeon"
    else
      ctx.kind = "open_world"
    end

    return ctx
  end

  function adapter:get_graphics()
    local c0 = self._core
    if c0 and is_indexable(c0.graphics) then
      return c0.graphics
    end
    return nil
  end

  function adapter:is_line_of_sight(a, b)
    if not (a and b) then
      return true
    end
    local gfx = self:get_graphics()
    if gfx and gfx.is_line_of_sight then
      local ok, res = pcall(gfx.is_line_of_sight, a, b)
      if ok then
        return res ~= false
      end
      return true
    end
    return true
  end

  function adapter:w2s(pos)
    if pos == nil then
      return nil
    end
    local gfx = self:get_graphics()
    if gfx and gfx.w2s then
      local ok, pt = pcall(gfx.w2s, pos)
      if ok and is_indexable(pt) then
        local x = Util.safe_num(pt.x, INVALID_NUM)
        local y = Util.safe_num(pt.y, INVALID_NUM)
        if x ~= INVALID_NUM and y ~= INVALID_NUM then
          return pt
        end
      end
    end
    return nil
  end

  function adapter:get_screen_size()
    local gfx = self:get_graphics()
    if gfx and gfx.get_screen_size then
      local ok, sz = pcall(gfx.get_screen_size)
      if ok and is_indexable(sz) then
        local w = Util.safe_num(sz.x, INVALID_NUM)
        local h = Util.safe_num(sz.y, INVALID_NUM)
        if w ~= INVALID_NUM and h ~= INVALID_NUM and w > 0 and h > 0 then
          return sz
        end
      end
    end
    return nil
  end

  function adapter:read_data_file(rel_path)
    if type(rel_path) ~= "string" or rel_path == "" then
      return nil
    end
    local c0 = self._core
    if c0 and c0.read_data_file then
      local ok, data = pcall(c0.read_data_file, rel_path)
      if ok and type(data) == "string" and #data > 0 then
        return data
      end
    end
    return nil
  end

  function adapter:create_data_folder(folder_rel)
    if type(folder_rel) ~= "string" or folder_rel == "" then
      return false
    end
    local c0 = self._core
    if not (c0 and c0.create_data_folder) then
      return false
    end
    local ok, res = pcall(c0.create_data_folder, folder_rel)
    return ok and res ~= false
  end

  --- Write file under scripts_data; strictly returns false when absent or failing.
  function adapter:write_data_file(rel_path, content, folder_rel)
    if type(rel_path) ~= "string" or rel_path == "" or type(content) ~= "string" then
      return false
    end
    local c0 = self._core
    if not (c0 and c0.write_data_file) then
      return false
    end
    if folder_rel and c0.create_data_folder then
      local ok_d = self:create_data_folder(folder_rel)
      if not ok_d then
        return false
      end
    end
    if c0.create_data_file then
      local ok_f, res_f = pcall(c0.create_data_file, rel_path)
      if not ok_f or res_f == false then
        return false
      end
    end
    local ok, res = pcall(c0.write_data_file, rel_path, content)
    return ok and res ~= false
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
      if self._spell_cache[key] == false then
        return nil
      end
      return self._spell_cache[key]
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

  --- Read active timers from ExBoss.Timeline.Scheduler (fixed, fixed_ai, trash, blizzard).
  --- Returns nil when ExBoss is absent, or a pooled normalized array (possibly empty).
  function adapter:get_exboss_timers()
    local c0 = self._core
    local sched = resolve_exboss_scheduler(c0)
    if sched == nil then
      return nil
    end

    local active_tbl = nil
    local get_active = safe_field(sched, "GetActiveTimers")
    if type(get_active) == "function" then
      local ok_act, res = pcall(get_active, sched)
      if ok_act and type(res) == "table" then
        active_tbl = res
      end
    else
      local raw_act = safe_field(sched, "_active")
      if type(raw_act) == "table" then
        active_tbl = raw_act
      end
    end
    if type(active_tbl) ~= "table" then
      return nil
    end

    local wow_now = nil
    local get_time = g_get(c0, "GetTime")
    if type(get_time) == "function" then
      local ok_gt, gt_val = pcall(get_time)
      if ok_gt and type(gt_val) == "number" and gt_val == gt_val and gt_val ~= math.huge and gt_val ~= -math.huge then
        wow_now = gt_val
      end
    end
    if wow_now == nil then
      wow_now = self:now()
    end

    local enc_id = nil
    local get_enc = safe_field(sched, "GetCurrentEncounterID")
    if type(get_enc) == "function" then
      local ok_enc, raw_eid = pcall(get_enc, sched)
      if ok_enc then
        enc_id = safe_plain_pos_num(c0, raw_eid)
      end
    end

    local out = self._exboss_out
    local pool = self._exboss_pool
    local n = 0

    local function push_timer(t)
      if n >= 128 or type(t) ~= "table" then
        return
      end
      if safe_field(t, "disabled") == true or safe_field(t, "castFired") == true then
        return
      end
      if safe_field(t, "trashReadyAt") ~= nil then
        return
      end

      local paused = (safe_field(t, "fixedAIPaused") == true)
      local cast_t = safe_plain_pos_num(c0, safe_field(t, "castTime"))
      local rem = nil
      if paused then
        rem = safe_plain_pos_num(c0, safe_field(t, "pausedRemaining"))
          or safe_plain_pos_num(c0, safe_field(t, "remaining"))
      end
      if rem == nil and cast_t ~= nil then
        rem = cast_t - wow_now
      elseif rem == nil then
        rem = safe_plain_pos_num(c0, safe_field(t, "remaining"))
      end
      if rem == nil or rem <= 0 then
        return
      end

      local dur = safe_plain_pos_num(c0, safe_field(t, "duration")) or rem
      local sid = safe_plain_pos_num(c0, safe_field(t, "spellID"))
        or safe_plain_pos_num(c0, safe_field(t, "spellIdentifier"))
        or 0
      local raw_id = safe_plain_str(c0, safe_field(t, "id"))
        or safe_plain_pos_num(c0, safe_field(t, "id"))
        or safe_plain_str(c0, safe_field(t, "timelineEventID"))
        or safe_plain_pos_num(c0, safe_field(t, "timelineEventID"))
        or safe_plain_pos_num(c0, safe_field(t, "eventID"))
        or (sid > 0 and sid or nil)
        or tostring(n + 1)

      local src_kind = safe_plain_str(c0, safe_field(t, "source")) or "fixed"
      local label = safe_plain_str(c0, safe_field(t, "timerBarName"))
        or safe_plain_str(c0, safe_field(t, "baseDisplayName"))
        or safe_plain_str(c0, safe_field(t, "displayName"))
        or safe_plain_str(c0, safe_field(t, "timelineSpellName"))
        or safe_plain_str(c0, safe_field(t, "name"))

      local is_sec = false
      if label == nil then
        if is_secret_val(c0, safe_field(t, "displayName"))
          or is_secret_val(c0, safe_field(t, "timerBarName"))
          or is_secret_val(c0, safe_field(t, "timelineSpellName"))
          or is_secret_val(c0, safe_field(t, "spellIdentifier")) then
          is_sec = true
        end
        if sid > 0 then
          local sn = self:get_spell_name(sid)
          if type(sn) == "string" and sn ~= "" and not is_secret_val(c0, sn) then
            label = sn
          end
        end
        if label == nil then
          label = "ExBoss#" .. tostring(sid > 0 and sid or raw_id)
        end
      end

      local timer_eid = safe_plain_pos_num(c0, safe_field(t, "encounterID")) or enc_id

      n = n + 1
      local rec = pool[n]
      if rec == nil then
        rec = {}
        pool[n] = rec
      end
      rec.id = tostring(raw_id)
      rec.spell_id = sid
      rec.name = label
      rec.remaining_sec = rem
      rec.duration = dur
      rec.exboss_source = src_kind
      rec.encounter_id = timer_eid
      rec.is_paused = paused
      rec.is_secret = is_sec
      out[n] = rec
    end

    local arr_n = #active_tbl
    if arr_n > 0 then
      for i = 1, arr_n do
        push_timer(active_tbl[i])
      end
    else
      for _, t in pairs(active_tbl) do
        push_timer(t)
      end
    end

    for i = n + 1, #out do
      out[i] = nil
    end
    return out
  end

  --- Register DBM, BigWigs/LittleWigs, and ExBoss/ExwindTools bridges.
  --- Accepts either `handlers = { on_timer_start/start, on_timer_stop/stop, on_message/msg, on_phase }`
  --- or positional `(on_timer_start, on_timer_stop, on_message)`.
  function adapter:register_addon_bridges(handlers, maybe_stop, maybe_msg)
    local on_timer_start, on_timer_stop, on_message, on_phase
    if type(handlers) == "table" then
      on_timer_start = handlers.on_timer_start or handlers.start
      on_timer_stop = handlers.on_timer_stop or handlers.stop
      on_message = handlers.on_message or handlers.msg
      on_phase = handlers.on_phase
    else
      on_timer_start = handlers
      on_timer_stop = maybe_stop
      on_message = maybe_msg
    end

    local dbm_ok, bw_ok, exwind_ok = false, false, false
    local dbm = g_get(self._core, "DBM")
    if type(dbm) == "table" and type(dbm.RegisterCallback) == "function" then
      self._dbm_ref = dbm
      self._dbm_callbacks = {}
      local cbs = self._dbm_callbacks
      dbm_ok = pcall(function()
        cbs["DBM_TimerStart"] = function(_ev, id, msg, sec, _icon, _type, spell_id)
          if type(on_timer_start) == "function" then
            pcall(on_timer_start, "DBM", id, tonumber(spell_id), Util.safe_num(tonumber(sec), 0), tostring(msg or ""))
          end
        end
        cbs["DBM_TimerStop"] = function(_ev, id)
          if type(on_timer_stop) == "function" then
            pcall(on_timer_stop, "DBM", id)
          end
        end
        cbs["DBM_Announce"] = function(_ev, msg, _icon, _type, spell_id)
          if type(on_message) == "function" then
            pcall(on_message, "DBM", tonumber(spell_id), tostring(msg or ""))
          end
        end
        dbm:RegisterCallback("DBM_TimerStart", cbs["DBM_TimerStart"])
        dbm:RegisterCallback("DBM_TimerStop", cbs["DBM_TimerStop"])
        dbm:RegisterCallback("DBM_Announce", cbs["DBM_Announce"])
      end)
    end

    local ace = resolve_ace_event(self._core)
    if ace and type(ace.RegisterMessage) == "function" then
      self._ace_ref = ace
      self._bw_listener = self._bw_listener or {}
      local listener = self._bw_listener
      bw_ok = pcall(function()
        ace.RegisterMessage(listener, "BigWigs_StartBar", function(_ev, _mod, key, text, time_sec)
          if type(on_timer_start) == "function" then
            pcall(on_timer_start, "BigWigs", tostring(key), tonumber(key), Util.safe_num(tonumber(time_sec), 0), tostring(text or ""))
          end
        end)
        ace.RegisterMessage(listener, "BigWigs_StopBar", function(_ev, _mod, text)
          if type(on_timer_stop) == "function" then
            pcall(on_timer_stop, "BigWigs", tostring(text))
          end
        end)
        ace.RegisterMessage(listener, "BigWigs_StopBars", function(_ev, _mod)
          if type(on_timer_stop) == "function" then
            pcall(on_timer_stop, "BigWigs", "*")
          end
        end)
        ace.RegisterMessage(listener, "BigWigs_Message", function(_ev, _mod, key, text)
          if type(on_message) == "function" then
            pcall(on_message, "BigWigs", tonumber(key), tostring(text or ""))
          end
        end)
      end)
    end

    local c0 = self._core
    local sched = resolve_exboss_scheduler(c0)
    local has_sched = type(sched) == "table" and (
      type(safe_field(sched, "GetActiveTimers")) == "function" or type(safe_field(sched, "_active")) == "table"
    )
    local exwind = g_get(c0, "ExwindTools")
    if type(exwind) == "table" and type(safe_field(exwind, "RegisterEvent")) == "function" then
      self._exwind_ref = exwind
      self._exwind_active = true
      local owner = self._exwind_owner
      local adapter_self = self
      local events = {
        "EXBOSS_BOSS_TRANSITION",
        "EXBOSS_FIXED_AI_EVENT_SCHEDULED",
        "EXBOSS_FIXED_AI_EVENT_FINISHED",
        "EXBOSS_TIMER_FIVE_SEC_REMAINING",
        "EXBOSS_TIMELINE_HINT",
        "ENCOUNTER_END",
      }
      self._exwind_events = events

      local function strip_ev(ev_name, a1, a2, a3, a4)
        if not is_secret_val(c0, a1) and a1 == ev_name then
          return a2, a3, a4, nil
        end
        return a1, a2, a3, a4
      end

      local function extract_payload_msg(ev_name, a1, a2, a3, a4)
        local p1, p2, p3 = strip_ev(ev_name, a1, a2, a3, a4)
        if type(p1) == "table" then
          local sid = safe_plain_pos_num(c0, safe_field(p1, "spellID"))
            or safe_plain_pos_num(c0, safe_field(p1, "spell_id"))
          local lbl = safe_plain_str(c0, safe_field(p1, "timerBarName"))
            or safe_plain_str(c0, safe_field(p1, "displayName"))
            or safe_plain_str(c0, safe_field(p1, "name"))
            or safe_plain_str(c0, safe_field(p1, "text"))
          local pid = safe_plain_str(c0, safe_field(p1, "id"))
            or safe_plain_pos_num(c0, safe_field(p1, "id"))
            or safe_plain_pos_num(c0, safe_field(p1, "eventID"))
          return sid, lbl, pid
        end
        local sid = safe_plain_pos_num(c0, p1) or safe_plain_pos_num(c0, p2)
        local lbl = safe_plain_str(c0, p2) or safe_plain_str(c0, p1) or safe_plain_str(c0, p3)
        local pid = safe_plain_str(c0, p1) or safe_plain_pos_num(c0, p1) or sid
        return sid, lbl, pid
      end

      exwind_ok = pcall(function()
        exwind:RegisterEvent("EXBOSS_BOSS_TRANSITION", owner, function(a1, a2, a3, a4)
          if not adapter_self._exwind_active then return end
          local enc_id, phase_val = strip_ev("EXBOSS_BOSS_TRANSITION", a1, a2, a3, a4)
          if is_secret_val(c0, phase_val) then return end
          if (type(phase_val) == "string" and phase_val ~= "") or type(phase_val) == "number" then
            if type(on_phase) == "function" then
              pcall(on_phase, phase_val, "exboss_transition")
            end
            if type(on_message) == "function" then
              pcall(on_message, "ExBoss", safe_plain_pos_num(c0, enc_id), "Phase " .. tostring(phase_val))
            end
          end
        end)

        exwind:RegisterEvent("EXBOSS_FIXED_AI_EVENT_SCHEDULED", owner, function(a1, a2, a3, a4)
          if not adapter_self._exwind_active then return end
          local sid, lbl = extract_payload_msg("EXBOSS_FIXED_AI_EVENT_SCHEDULED", a1, a2, a3, a4)
          if lbl and type(on_message) == "function" then
            pcall(on_message, "ExBoss", sid, lbl)
          end
        end)

        exwind:RegisterEvent("EXBOSS_FIXED_AI_EVENT_FINISHED", owner, function(a1, a2, a3, a4)
          if not adapter_self._exwind_active then return end
          local _sid, _lbl, pid = extract_payload_msg("EXBOSS_FIXED_AI_EVENT_FINISHED", a1, a2, a3, a4)
          if pid ~= nil and type(on_timer_stop) == "function" then
            pcall(on_timer_stop, "ExBoss", tostring(pid))
          end
        end)

        exwind:RegisterEvent("EXBOSS_TIMER_FIVE_SEC_REMAINING", owner, function(a1, a2, a3, a4)
          if not adapter_self._exwind_active then return end
          local sid, lbl = extract_payload_msg("EXBOSS_TIMER_FIVE_SEC_REMAINING", a1, a2, a3, a4)
          if lbl and type(on_message) == "function" then
            pcall(on_message, "ExBoss", sid, lbl .. " (5s)")
          end
        end)

        exwind:RegisterEvent("EXBOSS_TIMELINE_HINT", owner, function(a1, a2, a3, a4)
          if not adapter_self._exwind_active then return end
          local sid, lbl = extract_payload_msg("EXBOSS_TIMELINE_HINT", a1, a2, a3, a4)
          if lbl and type(on_message) == "function" then
            pcall(on_message, "ExBoss", sid, lbl)
          end
        end)

        exwind:RegisterEvent("ENCOUNTER_END", owner, function()
          if not adapter_self._exwind_active then return end
          if type(on_timer_stop) == "function" then
            pcall(on_timer_stop, "ExBoss", "*")
          end
        end)
      end)
    end

    return {
      dbm = dbm_ok,
      bigwigs = bw_ok,
      exboss = (has_sched or exwind_ok),
      exwindtools = exwind_ok,
    }
  end

  --- Unregister DBM, BigWigs/AceEvent, and ExwindTools callbacks safely on unload.
  function adapter:unregister_addon_bridges()
    local dbm_unreg, bw_unreg, exwind_unreg = false, false, false
    if self._dbm_ref and type(self._dbm_callbacks) == "table" then
      local dbm = self._dbm_ref
      if type(dbm.UnregisterCallback) == "function" then
        dbm_unreg = pcall(function()
          for ev, fn in pairs(self._dbm_callbacks) do
            dbm:UnregisterCallback(ev, fn)
          end
        end)
      end
      self._dbm_callbacks = nil
      self._dbm_ref = nil
    end
    if self._ace_ref and self._bw_listener then
      local ace = self._ace_ref
      local listener = self._bw_listener
      if type(ace.UnregisterAllMessages) == "function" then
        bw_unreg = pcall(ace.UnregisterAllMessages, listener)
      elseif type(ace.UnregisterMessage) == "function" then
        bw_unreg = pcall(function()
          ace.UnregisterMessage(listener, "BigWigs_StartBar")
          ace.UnregisterMessage(listener, "BigWigs_StopBar")
          ace.UnregisterMessage(listener, "BigWigs_StopBars")
          ace.UnregisterMessage(listener, "BigWigs_Message")
        end)
      end
      self._ace_ref = nil
    end
    self._exwind_active = false
    if self._exwind_ref then
      local exwind = self._exwind_ref
      local owner = self._exwind_owner
      local events = self._exwind_events
      if type(safe_field(exwind, "UnregisterEvent")) == "function" and type(events) == "table" then
        exwind_unreg = pcall(function()
          for i = 1, #events do
            exwind:UnregisterEvent(events[i], owner)
          end
        end)
      elseif type(safe_field(exwind, "UnregisterAllEvents")) == "function" then
        exwind_unreg = pcall(exwind.UnregisterAllEvents, exwind, owner)
      else
        exwind_unreg = true
      end
      self._exwind_ref = nil
      self._exwind_events = nil
    end
    return { dbm = dbm_unreg, bigwigs = bw_unreg, exboss = exwind_unreg }
  end

  function adapter:register_on_spell_cast_callback(cb)
    local c0 = self._core
    if c0 and c0.register_on_spell_cast_callback and type(cb) == "function" then
      local ok = pcall(c0.register_on_spell_cast_callback, cb)
      return ok == true
    end
    return false
  end

  function adapter:register_on_legit_spell_cast_callback(cb)
    local c0 = self._core
    if c0 and c0.register_on_legit_spell_cast_callback and type(cb) == "function" then
      local ok = pcall(c0.register_on_legit_spell_cast_callback, cb)
      return ok == true
    end
    return false
  end

  function adapter:register_on_unload_callback(cb)
    local c0 = self._core
    if c0 and c0.register_on_unload_callback and type(cb) == "function" then
      local ok = pcall(c0.register_on_unload_callback, cb)
      return ok == true
    end
    return false
  end

  function adapter:is_key_pressed(vk)
    local inp = self._core and self._core.input
    if inp and inp.is_key_pressed then
      local ok, down = pcall(inp.is_key_pressed, vk)
      if ok then
        return down == true
      end
    end
    return false
  end

  return adapter
end

return M
