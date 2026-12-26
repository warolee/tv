--[[ SylvanasHealingSuite — execution/execution_api.lua
     Machine-readable catalog and pcall/secret-safe transport wrappers for
     documented Project Sylvanas spell execution APIs.
     Authoritative offline references: core_api.lua, sh.lua, mage_leg.lua, dk_izi.lua.
     HONESTY RULE: Offline tests NEVER mark entries as verified_live (verified_live = 0).
     Blizzard protected WoW functions are NEVER invoked or bypassed.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")

local M = {}

M.STATUSES = {
  "documented",
  "verified_offline",
  "verified_live",
  "optional",
  "inferred",
  "unavailable",
  "pending_live_validation",
}

local VALID_STATUS = {}
for i = 1, #M.STATUSES do
  VALID_STATUS[M.STATUSES[i]] = true
end

local CATALOG = {
  -- core.input direct execution APIs (documented in core_api.lua; live execution unverified here)
  ["core.input.cast_target_spell"] = {
    status = "pending_live_validation",
    category = "direct_cast",
    source = "core_api.lua:194",
    signature = "core.input.cast_target_spell(spell_id: integer, target: game_object) -> boolean",
    notes = "Documented target cast transport. Used as fallback behind spell_queue and izi_sdk; never called when target or spell_id is a secret value.",
  },
  ["core.input.cast_position_spell"] = {
    status = "pending_live_validation",
    category = "direct_cast",
    source = "core_api.lua:202",
    signature = "core.input.cast_position_spell(spell_id: integer, position: vec3) -> boolean",
    notes = "Documented ground-targeted cast transport. Used as fallback behind spell_queue:queue_spell_position.",
  },
  ["core.input.cancel_spells"] = {
    status = "pending_live_validation",
    category = "cast_control",
    source = "core_api.lua:327",
    signature = "core.input.cancel_spells() -> nil",
    notes = "Documented cast/channel cancellation used only on configured emergency preempt.",
  },
  ["core.input.set_target"] = {
    status = "pending_live_validation",
    category = "targeting",
    source = "core_api.lua:230",
    signature = "core.input.set_target(unit: game_object) -> boolean",
    notes = "Documented targeting helper. Not auto-invoked during normal advisory flow.",
  },
  ["core.input.set_focus"] = {
    status = "documented",
    category = "targeting",
    source = "core_api.lua:237",
    signature = "core.input.set_focus(unit: game_object) -> boolean",
    notes = "Documented focus setter; cataloged for completeness.",
  },
  ["core.input.get_focus"] = {
    status = "documented",
    category = "targeting",
    source = "core_api.lua:243",
    signature = "core.input.get_focus() -> game_object|nil",
    notes = "Documented focus getter.",
  },
  ["core.input.is_key_pressed"] = {
    status = "documented",
    category = "input_control",
    source = "core_api.lua:250",
    signature = "core.input.is_key_pressed(vk: integer) -> boolean",
    notes = "Documented Win32 VK key poll used for optional immediate execution pause keybind.",
  },
  ["core.input.use_item"] = {
    status = "optional",
    category = "item_use",
    source = "core_api.lua:209",
    signature = "core.input.use_item(item_id: integer) -> boolean",
    notes = "Optional self-cast item usage; not dispatched by default healing ladder.",
  },
  ["core.input.use_item_target"] = {
    status = "optional",
    category = "item_use",
    source = "core_api.lua:216",
    signature = "core.input.use_item_target(item_id: integer, target: game_object) -> boolean",
    notes = "Optional targeted item usage; not dispatched by default healing ladder.",
  },
  ["core.input.use_item_position"] = {
    status = "optional",
    category = "item_use",
    source = "core_api.lua:223",
    signature = "core.input.use_item_position(item_id: integer, position: vec3) -> boolean",
    notes = "Optional ground-targeted item usage; not dispatched by default healing ladder.",
  },

  -- Spellbook casting/targeting state
  ["core.spell_book.is_spell_position_cast"] = {
    status = "documented",
    category = "spell_meta",
    source = "core_api.lua:513",
    signature = "core.spell_book.is_spell_position_cast(spell_id: integer) -> boolean",
    notes = "Identifies ground-targeted skillshot spells requiring position transport.",
  },
  ["core.spell_book.cursor_has_spell"] = {
    status = "documented",
    category = "spell_meta",
    source = "core_api.lua:519",
    signature = "core.spell_book.cursor_has_spell() -> boolean",
    notes = "Detects whether cursor currently holds a pending ground-targeted spell.",
  },

  -- Queued & SDK transports
  ["common/modules/spell_queue:queue_spell_target"] = {
    status = "pending_live_validation",
    category = "queued_cast",
    source = "mage_leg.lua:109",
    signature = "spell_queue:queue_spell_target(spell_id, target, priority, message)",
    notes = "Preferred live target cast transport (queued with priority/reason). Not present in scratch stub header; verified via official example.",
  },
  ["common/modules/spell_queue:queue_spell_position"] = {
    status = "pending_live_validation",
    category = "queued_cast",
    source = "mage_leg.lua:212",
    signature = "spell_queue:queue_spell_position(spell_id, pos, priority, message)",
    notes = "Preferred live ground-targeted cast transport.",
  },
  ["common/utility/spell_helper:is_spell_castable"] = {
    status = "documented",
    category = "validation",
    source = "sh.lua:42",
    signature = "spell_helper:is_spell_castable(spell_id, caster, target, skip_facing, skips_range) -> boolean",
    notes = "Optional platform castability pre-check covering cooldown, range, and resources.",
  },
  ["common/utility/spell_helper:is_spell_castable_position"] = {
    status = "documented",
    category = "validation",
    source = "sh.lua:46",
    signature = "spell_helper:is_spell_castable_position(spell_id, caster, target, pos, skip_facing, skips_range, is_queue?) -> boolean",
    notes = "Optional platform castability pre-check for position spells.",
  },
  ["common/utility/spell_helper:is_spell_queueable"] = {
    status = "documented",
    category = "validation",
    source = "sh.lua:50",
    signature = "spell_helper:is_spell_queueable(spell_id, caster, target, skip_facing, skips_range) -> boolean",
    notes = "Optional platform queueability check during active GCD/cast windows.",
  },
  ["common/utility/spell_helper:can_afford_spell"] = {
    status = "documented",
    category = "validation",
    source = "sh.lua:38",
    signature = "spell_helper:can_afford_spell(unit, spell_id, spell_costs) -> boolean",
    notes = "Optional platform mana/resource affordability check.",
  },
  ["common/izi_sdk.spell:cast_safe"] = {
    status = "optional",
    category = "sdk_cast",
    source = "dk_izi.lua:622",
    signature = "izi_spell:cast_safe(target, reason, opts) -> boolean",
    notes = "Optional secondary live transport behind spell_queue when izi_sdk spell wrapper is provided.",
  },

  -- Midnight 12.0 taint/secret guard
  ["WoW.issecretvalue"] = {
    status = "optional",
    category = "security_guard",
    source = "Midnight 12.0 taint API / ExBoss Dispatcher.lua",
    signature = "issecretvalue(val) -> boolean",
    notes = "Optional global taint guard probed via global_env. Secret values always fail closed before comparisons or dispatch.",
  },

  -- Explicitly unavailable / restricted APIs (NEVER invoked)
  ["core.input.cast_self_spell"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent from core_api.lua",
    notes = "No dedicated self-cast function exists; use cast_target_spell(spell_id, local_player) instead.",
  },
  ["WoW.Protected.CastSpellByID"] = {
    status = "unavailable",
    category = "restricted_protected_wow_api",
    source = "Blizzard protected client boundary",
    notes = "restricted_protected_wow_api: Blizzard protected functions are NEVER invoked or bypassed.",
  },
}

local function copy_entry(key, entry)
  local c = Util.shallow_copy(entry)
  c.key = key
  return c
end

function M.all()
  local out = {}
  for k, v in pairs(CATALOG) do
    out[k] = copy_entry(k, v)
  end
  return out
end

function M.get(key)
  local entry = CATALOG[key]
  if not entry then
    return nil
  end
  return copy_entry(key, entry)
end

function M.by_status(status)
  local out = {}
  if not VALID_STATUS[status] then
    return out
  end
  local keys = Util.table_keys_sorted(CATALOG)
  for i = 1, #keys do
    local k = keys[i]
    local entry = CATALOG[k]
    if entry.status == status then
      out[#out + 1] = copy_entry(k, entry)
    end
  end
  return out
end

function M.summary_counts()
  local counts = { total = 0 }
  for i = 1, #M.STATUSES do
    counts[M.STATUSES[i]] = 0
  end
  for _, entry in pairs(CATALOG) do
    counts.total = counts.total + 1
    if counts[entry.status] ~= nil then
      counts[entry.status] = counts[entry.status] + 1
    end
  end
  return counts
end

local function safe_require(mod_name)
  if type(require) ~= "function" then
    return nil
  end
  local loaded = (type(package) == "table" and type(package.loaded) == "table") and package.loaded or nil
  local prev = loaded and loaded[mod_name] or nil
  local ok, mod = pcall(require, mod_name)
  if ok and (type(mod) == "table" or type(mod) == "userdata") then
    return mod
  end
  if loaded and prev == nil and loaded[mod_name] ~= nil then
    loaded[mod_name] = nil
  end
  return nil
end

local function raw_get(tbl, key)
  return tbl[key]
end

local function safe_field(tbl, key)
  local tt = type(tbl)
  if tt ~= "table" and tt ~= "userdata" then
    return nil
  end
  local ok, v = pcall(raw_get, tbl, key)
  if ok then
    return v
  end
  return nil
end

local function resolve_global_env(core_tbl)
  local gui = safe_field(core_tbl, "game_ui")
  local getter = safe_field(gui, "get_global_env")
  if type(getter) == "function" then
    local ok, env = pcall(getter)
    if ok and type(env) == "table" then
      return env
    end
  end
  if type(_G) == "table" then
    return _G
  end
  return nil
end

--- Midnight 12.0 secret-value check. Fails safe (returns true if issecretvalue reports secret).
function M.is_secret(val, core_tbl)
  if val == nil then
    return false
  end
  local env = resolve_global_env(core_tbl)
  local fn = safe_field(env, "issecretvalue")
  if fn == nil and core_tbl ~= nil then
    fn = safe_field(core_tbl, "issecretvalue")
  end
  if type(fn) == "function" then
    local ok, res = pcall(fn, val)
    if ok and res == true then
      return true
    end
  end
  return false
end

local function valid_spell_id(sid, core_tbl)
  if M.is_secret(sid, core_tbl) then
    return false, "secret_value_blocked"
  end
  if type(sid) ~= "number" or sid ~= sid or sid == math.huge or sid == -math.huge or sid <= 0 then
    return false, "invalid_spell_id"
  end
  return true, nil
end

local function valid_pos(pos, core_tbl)
  if M.is_secret(pos, core_tbl) then
    return false, "secret_value_blocked"
  end
  if type(pos) ~= "table" and type(pos) ~= "userdata" then
    return false, "invalid_position"
  end
  local x = safe_field(pos, "x")
  local y = safe_field(pos, "y")
  if M.is_secret(x, core_tbl) or M.is_secret(y, core_tbl) then
    return false, "secret_value_blocked"
  end
  if type(x) ~= "number" or x ~= x or x == math.huge or x == -math.huge then
    return false, "invalid_position"
  end
  if type(y) ~= "number" or y ~= y or y == math.huge or y == -math.huge then
    return false, "invalid_position"
  end
  return true, nil
end

--- Probe execution transports and helper modules. Accepts injectable refs for offline testing.
function M.probe(opts)
  opts = type(opts) == "table" and opts or {}
  local c = opts.core
  if c == nil and opts.no_global_probe ~= true then
    local env = resolve_global_env(nil)
    c = safe_field(env, "core")
  end

  local sq = opts.spell_queue
  if sq == nil and opts.no_require_probe ~= true then
    sq = safe_require("common/modules/spell_queue")
  end

  local sh = opts.spell_helper
  if sh == nil and opts.no_require_probe ~= true then
    sh = safe_require("common/utility/spell_helper")
  end

  local izi = opts.izi
  if izi == nil and opts.no_require_probe ~= true then
    izi = safe_require("common/izi_sdk")
  end

  local inp = safe_field(c, "input")
  local sb = safe_field(c, "spell_book")
  local env = resolve_global_env(c)

  local caps = {
    spell_queue_target = type(safe_field(sq, "queue_spell_target")) == "function",
    spell_queue_position = type(safe_field(sq, "queue_spell_position")) == "function",
    izi_sdk = (type(izi) == "table" or type(izi) == "userdata"),
    core_cast_target = type(safe_field(inp, "cast_target_spell")) == "function",
    core_cast_position = type(safe_field(inp, "cast_position_spell")) == "function",
    core_cancel_spells = type(safe_field(inp, "cancel_spells")) == "function",
    core_set_target = type(safe_field(inp, "set_target")) == "function",
    core_is_key_pressed = type(safe_field(inp, "is_key_pressed")) == "function",
    is_spell_position_cast = type(safe_field(sb, "is_spell_position_cast")) == "function",
    cursor_has_spell = type(safe_field(sb, "cursor_has_spell")) == "function",
    spell_helper_castable = type(safe_field(sh, "is_spell_castable")) == "function",
    spell_helper_castable_pos = type(safe_field(sh, "is_spell_castable_position")) == "function",
    spell_helper_queueable = type(safe_field(sh, "is_spell_queueable")) == "function",
    spell_helper_afford = type(safe_field(sh, "can_afford_spell")) == "function",
    has_secret_guard = type(safe_field(env, "issecretvalue")) == "function" or type(safe_field(c, "issecretvalue")) == "function",
  }

  local preferred = "none"
  if caps.spell_queue_target or caps.spell_queue_position then
    preferred = "spell_queue"
  elseif caps.izi_sdk then
    preferred = "izi_sdk"
  elseif caps.core_cast_target or caps.core_cast_position then
    preferred = "core_input"
  end

  return {
    caps = caps,
    refs = {
      core = c,
      spell_queue = sq,
      spell_helper = sh,
      izi = izi,
    },
    preferred_transport = preferred,
  }
end

local function invoke_queue_target(sq, sid, target, prio, msg)
  return sq:queue_spell_target(sid, target, prio, msg)
end

local function invoke_queue_pos(sq, sid, pos, prio, msg)
  return sq:queue_spell_position(sid, pos, prio, msg)
end

local function invoke_cast_safe(sp, target, msg, opts)
  return sp:cast_safe(target, msg, opts)
end

function M.queue_spell_target(refs, spell_id, target, priority, message)
  local c = refs and refs.core or nil
  local ok_id, err_id = valid_spell_id(spell_id, c)
  if not ok_id then return false, err_id end
  if M.is_secret(target, c) or M.is_secret(message, c) then
    return false, "secret_value_blocked"
  end
  local sq = refs and refs.spell_queue or nil
  if type(safe_field(sq, "queue_spell_target")) ~= "function" then
    return false, "transport_unavailable"
  end
  local msg = (type(message) == "string") and message or ""
  local prio = Util.safe_num(priority, 1)
  local ok, res = pcall(invoke_queue_target, sq, spell_id, target, prio, msg)
  if not ok then
    return false, "transport_error"
  end
  if res == false then
    return false, "transport_rejected"
  end
  return true, nil
end

function M.queue_spell_position(refs, spell_id, pos, priority, message)
  local c = refs and refs.core or nil
  local ok_id, err_id = valid_spell_id(spell_id, c)
  if not ok_id then return false, err_id end
  local ok_p, err_p = valid_pos(pos, c)
  if not ok_p then return false, err_p end
  if M.is_secret(message, c) then
    return false, "secret_value_blocked"
  end
  local sq = refs and refs.spell_queue or nil
  if type(safe_field(sq, "queue_spell_position")) ~= "function" then
    return false, "transport_unavailable"
  end
  local msg = (type(message) == "string") and message or ""
  local prio = Util.safe_num(priority, 1)
  local ok, res = pcall(invoke_queue_pos, sq, spell_id, pos, prio, msg)
  if not ok then
    return false, "transport_error"
  end
  if res == false then
    return false, "transport_rejected"
  end
  return true, nil
end

function M.izi_cast_safe(refs, spell_id, target, message, opts)
  local c = refs and refs.core or nil
  local ok_id, err_id = valid_spell_id(spell_id, c)
  if not ok_id then return false, err_id end
  if M.is_secret(target, c) or M.is_secret(message, c) then
    return false, "secret_value_blocked"
  end
  local izi = refs and refs.izi or nil
  local spell_fn = safe_field(izi, "spell")
  if type(spell_fn) ~= "function" then
    return false, "transport_unavailable"
  end
  local ok_sp, sp = pcall(spell_fn, spell_id)
  if not ok_sp or sp == nil or type(safe_field(sp, "cast_safe")) ~= "function" then
    return false, "transport_unavailable"
  end
  local msg = (type(message) == "string") and message or ""
  local ok, res = pcall(invoke_cast_safe, sp, target, msg, opts)
  if not ok then
    return false, "transport_error"
  end
  if res == true then
    return true, nil
  end
  return false, "transport_rejected"
end

function M.cast_target_spell(refs, spell_id, target)
  local c = refs and refs.core or nil
  local ok_id, err_id = valid_spell_id(spell_id, c)
  if not ok_id then return false, err_id end
  if M.is_secret(target, c) then
    return false, "secret_value_blocked"
  end
  local inp = safe_field(c, "input")
  local fn = safe_field(inp, "cast_target_spell")
  if type(fn) ~= "function" then
    return false, "transport_unavailable"
  end
  local ok, res = pcall(fn, spell_id, target)
  if not ok then
    return false, "transport_error"
  end
  if res == true then
    return true, nil
  end
  return false, "transport_rejected"
end

function M.cast_position_spell(refs, spell_id, pos)
  local c = refs and refs.core or nil
  local ok_id, err_id = valid_spell_id(spell_id, c)
  if not ok_id then return false, err_id end
  local ok_p, err_p = valid_pos(pos, c)
  if not ok_p then return false, err_p end
  local inp = safe_field(c, "input")
  local fn = safe_field(inp, "cast_position_spell")
  if type(fn) ~= "function" then
    return false, "transport_unavailable"
  end
  local ok, res = pcall(fn, spell_id, pos)
  if not ok then
    return false, "transport_error"
  end
  if res == true then
    return true, nil
  end
  return false, "transport_rejected"
end

function M.cancel_spells(refs)
  local c = refs and refs.core or nil
  local inp = safe_field(c, "input")
  local fn = safe_field(inp, "cancel_spells")
  if type(fn) ~= "function" then
    return false, "transport_unavailable"
  end
  local ok = pcall(fn)
  if not ok then
    return false, "transport_error"
  end
  return true, nil
end

local function invoke_sh_castable(sh, sid, caster, target, skip_facing, skip_range)
  return sh:is_spell_castable(sid, caster, target, skip_facing, skip_range)
end

local function invoke_sh_castable_pos(sh, sid, caster, target, pos, skip_facing, skip_range, is_queue)
  return sh:is_spell_castable_position(sid, caster, target, pos, skip_facing, skip_range, is_queue)
end

local function invoke_sh_queueable(sh, sid, caster, target, skip_facing, skip_range)
  return sh:is_spell_queueable(sid, caster, target, skip_facing, skip_range)
end

function M.is_spell_castable(refs, spell_id, caster, target, skip_facing, skip_range)
  local c = refs and refs.core or nil
  local ok_id, err_id = valid_spell_id(spell_id, c)
  if not ok_id then return nil, err_id end
  if M.is_secret(caster, c) or M.is_secret(target, c) then
    return nil, "secret_value_blocked"
  end
  local sh = refs and refs.spell_helper or nil
  if type(safe_field(sh, "is_spell_castable")) ~= "function" then
    return nil, "helper_unavailable"
  end
  local ok, res = pcall(invoke_sh_castable, sh, spell_id, caster, target, skip_facing == true, skip_range == true)
  if not ok then
    return nil, "helper_error"
  end
  return res == true, nil
end

function M.is_spell_castable_position(refs, spell_id, caster, target, pos, skip_facing, skip_range, is_queue)
  local c = refs and refs.core or nil
  local ok_id, err_id = valid_spell_id(spell_id, c)
  if not ok_id then return nil, err_id end
  local ok_p, err_p = valid_pos(pos, c)
  if not ok_p then return nil, err_p end
  if M.is_secret(caster, c) or M.is_secret(target, c) then
    return nil, "secret_value_blocked"
  end
  local sh = refs and refs.spell_helper or nil
  if type(safe_field(sh, "is_spell_castable_position")) ~= "function" then
    return nil, "helper_unavailable"
  end
  local ok, res = pcall(invoke_sh_castable_pos, sh, spell_id, caster, target, pos, skip_facing == true, skip_range == true, is_queue == true)
  if not ok then
    return nil, "helper_error"
  end
  return res == true, nil
end

function M.is_spell_queueable(refs, spell_id, caster, target, skip_facing, skip_range)
  local c = refs and refs.core or nil
  local ok_id, err_id = valid_spell_id(spell_id, c)
  if not ok_id then return nil, err_id end
  if M.is_secret(caster, c) or M.is_secret(target, c) then
    return nil, "secret_value_blocked"
  end
  local sh = refs and refs.spell_helper or nil
  if type(safe_field(sh, "is_spell_queueable")) ~= "function" then
    return nil, "helper_unavailable"
  end
  local ok, res = pcall(invoke_sh_queueable, sh, spell_id, caster, target, skip_facing == true, skip_range == true)
  if not ok then
    return nil, "helper_error"
  end
  return res == true, nil
end

function M.is_key_pressed(refs, vk)
  local c = refs and refs.core or nil
  if type(vk) ~= "number" or vk ~= vk or vk <= 0 then
    return false, "invalid_key"
  end
  local inp = safe_field(c, "input")
  local fn = safe_field(inp, "is_key_pressed")
  if type(fn) ~= "function" then
    return false, "transport_unavailable"
  end
  local ok, down = pcall(fn, vk)
  if not ok then
    return false, "transport_error"
  end
  return down == true, nil
end

return M
