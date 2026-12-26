--[[ SylvanasHealingSuite — telemetry/replay.lua
     Deterministic pure-data recording serialization/deserialization via
     Util.parse_lua_data (ZERO load/loadstring), canonical trace builder,
     snapshot replay harness (injectable step_fn or default Mistweaver +
     all 8 engine modules), and deep structural equality comparator.
     Strictly informational / manual-control only (zero cast APIs).
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")
local Config = require("core/config")

local M = {}

local DEFAULT_MAX_BYTES = 524288
local DEFAULT_MAX_DEPTH = 24
local DEFAULT_MAX_ENTRIES = 16384
local DEFAULT_TOL = 1e-9

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function copy_string_array(src)
  local out = {}
  if type(src) ~= "table" then
    return out
  end
  for i = 1, #src do
    local v = src[i]
    if v ~= nil then
      out[#out + 1] = tostring(v)
    end
  end
  return out
end

local function copy_rejected(src)
  local out = {}
  if type(src) ~= "table" then
    return out
  end
  for i = 1, #src do
    local item = src[i]
    if type(item) == "table" then
      out[#out + 1] = {
        action_id = tostring(item.action_id or "unknown"),
        spell_id = math.floor(Util.safe_num(item.spell_id, 0)),
        spell_name = tostring(item.spell_name or ""),
        reason = tostring(item.reason or ""),
      }
    elseif type(item) == "string" then
      out[#out + 1] = {
        action_id = item,
        spell_id = 0,
        spell_name = "",
        reason = "",
      }
    end
  end
  return out
end

local function sanitize_pure_data(v, depth, seen)
  depth = depth or 0
  if depth > DEFAULT_MAX_DEPTH then
    return nil
  end
  local tv = type(v)
  if tv == "nil" or tv == "boolean" or tv == "string" then
    return v
  end
  if tv == "number" then
    if not is_finite(v) then
      return 0
    end
    return v
  end
  if tv ~= "table" then
    return nil
  end
  seen = seen or {}
  if seen[v] then
    return nil
  end
  seen[v] = true
  local out = {}
  if Util.is_array(v) then
    for i = 1, #v do
      local sv = sanitize_pure_data(v[i], depth + 1, seen)
      if sv ~= nil then
        out[#out + 1] = sv
      end
    end
  else
    local keys = Util.table_keys_sorted(v)
    for i = 1, #keys do
      local k = keys[i]
      local kt = type(k)
      if kt == "string" or kt == "number" or kt == "boolean" then
        local sv = sanitize_pure_data(v[k], depth + 1, seen)
        if sv ~= nil then
          out[k] = sv
        end
      end
    end
  end
  seen[v] = nil
  return out
end

--- Serialize a recording table deterministically as pure-data Lua text.
function M.serialize_recording(records)
  if type(records) ~= "table" then
    return nil, "records must be a table"
  end
  local clean = sanitize_pure_data(records, 0, {})
  return Util.serialize_lua(clean), nil
end

--- Parse a pure-data Lua recording string without load/loadstring.
--- Rejects binary bytecode, functions, metatables, loops, and excess depth.
function M.deserialize_recording(text, opts)
  if type(text) ~= "string" or text == "" then
    return nil, "recording text must be a non-empty string"
  end
  local o = (type(opts) == "table") and opts or {}
  local parse_opts = {
    max_bytes = Util.safe_num(o.max_bytes, DEFAULT_MAX_BYTES),
    max_depth = Util.safe_num(o.max_depth, DEFAULT_MAX_DEPTH),
    max_entries = Util.safe_num(o.max_entries, DEFAULT_MAX_ENTRIES),
  }
  local data, err = Util.parse_lua_data(text, parse_opts)
  if err ~= nil then
    return nil, err
  end
  if type(data) ~= "table" then
    return nil, "recording payload must be a table"
  end
  return data, nil
end

--- Build a canonical, deterministic pure-data trace entry from a step result.
function M.build_trace_entry(i, t_val, analysis_or_rec)
  local src = (type(analysis_or_rec) == "table") and analysis_or_rec or {}
  local rec = (type(src.rec) == "table") and src.rec
    or ((type(src.recommendation) == "table") and src.recommendation or src)
  local diag = (type(rec.mistweaver_diag) == "table") and rec.mistweaver_diag
    or ((type(src.mistweaver_diag) == "table") and src.mistweaver_diag
    or ((type(src.diag) == "table") and src.diag or {}))
  local health = (type(src.health) == "table") and src.health or {}
  local mana = (type(src.mana) == "table") and src.mana or {}

  local tier_set = rec.tier_set
  if tier_set == nil then tier_set = src.tier_set end
  if tier_set == nil then tier_set = diag.tier_set end
  if type(tier_set) == "table" then
    tier_set = tier_set.active_label or tier_set.label or ""
  end

  local season_mode = rec.season_mode or src.season_mode or diag.season_mode or ""
  local hero_tree = rec.hero_tree or src.hero_tree or diag.hero_tree or ""

  local group_hp_pct = nil
  if is_finite(src.group_hp_pct) then group_hp_pct = src.group_hp_pct
  elseif is_finite(rec.group_hp_pct) then group_hp_pct = rec.group_hp_pct
  elseif is_finite(health.mean_hp_pct) then group_hp_pct = health.mean_hp_pct
  end

  local mana_pct = nil
  if is_finite(src.mana_pct) then mana_pct = src.mana_pct
  elseif is_finite(rec.mana_pct) then mana_pct = rec.mana_pct
  elseif is_finite(mana.mana_pct) then mana_pct = mana.mana_pct
  end

  local hot_cov_pct = nil
  if is_finite(src.hot_coverage_pct) then hot_cov_pct = src.hot_coverage_pct
  elseif is_finite(src.hot_cov_pct) then hot_cov_pct = src.hot_cov_pct
  elseif is_finite(rec.hot_coverage_pct) then hot_cov_pct = rec.hot_coverage_pct
  elseif is_finite(health.hot_coverage_pct) then hot_cov_pct = health.hot_coverage_pct
  end

  local conf = Util.clamp(Util.safe_num(rec.confidence, 0), 0, 1)
  local unc = Util.clamp(Util.safe_num(rec.uncertainty, 1 - conf), 0, 1)
  local manual = true
  if rec.manual_control == false then
    manual = false
  end

  local t_num = is_finite(t_val) and t_val or Util.safe_num(src.t, i or 0)
  local frame_num = is_finite(i) and math.floor(i) or 0

  return {
    frame = frame_num,
    t = Util.round(t_num, 4),
    action_id = tostring(rec.action_id or "none"),
    spell_id = math.floor(Util.safe_num(rec.spell_id, 0)),
    spell_name = tostring(rec.spell_name or ""),
    category = tostring(rec.category or ""),
    target_name = tostring(rec.target_name or ""),
    reason_code = tostring(rec.reason_code or ""),
    reason = tostring(rec.reason or ""),
    confidence = Util.round(conf, 4),
    uncertainty = Util.round(unc, 4),
    confidence_band = tostring(rec.confidence_band or ""),
    unknown_factors = copy_string_array(rec.unknown_factors),
    manual_control = manual,
    season_mode = tostring(season_mode),
    hero_tree = tostring(hero_tree),
    tier_set = tostring(tier_set or ""),
    alternatives_rejected = copy_rejected(rec.alternatives_rejected),
    encounter_overrides = copy_string_array(rec.encounter_overrides),
    group_hp_pct = (group_hp_pct ~= nil) and Util.round(group_hp_pct, 2) or 0,
    mana_pct = (mana_pct ~= nil) and Util.round(mana_pct, 2) or 0,
    hot_coverage_pct = (hot_cov_pct ~= nil) and Util.round(hot_cov_pct, 2) or 0,
  }
end

local function normalize_learned_map(raw)
  local out = {}
  if type(raw) ~= "table" then
    return out
  end
  for i = 1, #raw do
    local id = raw[i]
    if type(id) == "number" and id > 0 then
      out[id] = true
    end
  end
  for k, v in pairs(raw) do
    if type(k) == "number" and k > 0 then
      out[k] = (v == true)
    end
  end
  return out
end

local function make_replay_unit(opts)
  opts = (type(opts) == "table") and opts or {}
  local max_hp = (is_finite(opts.max_hp) and opts.max_hp > 0) and opts.max_hp or 1000000
  local hp = is_finite(opts.hp) and opts.hp or (is_finite(opts.hp_pct) and (max_hp * opts.hp_pct * 0.01) or max_hp)
  local max_mana = (is_finite(opts.max_mana) and opts.max_mana > 0) and opts.max_mana or 100000
  local mana = is_finite(opts.mana) and opts.mana or (is_finite(opts.mana_pct) and (max_mana * opts.mana_pct * 0.01) or max_mana)
  local pos = (type(opts.pos) == "table") and { x = opts.pos.x or 0, y = opts.pos.y or 0, z = opts.pos.z or 0 } or { x = 0, y = 0, z = 0 }
  local role_str = type(opts.role) == "string" and string.lower(opts.role) or "dps"
  local role_id = (role_str == "tank" and 0) or (role_str == "healer" and 1) or 2
  local u = {
    _name = tostring(opts.name or "Unit"),
    _class_id = opts.class_id or 0,
    _spec_id = opts.spec_id or 0,
    _role_str = role_str,
    _role_id = role_id,
    _hp = hp,
    _max_hp = max_hp,
    _shield = is_finite(opts.shield) and opts.shield or 0,
    _powers = { [0] = mana },
    _max_powers = { [0] = max_mana },
    _pos = pos,
    _dead = (opts.dead == true),
    _ghost = (opts.ghost == true),
    _feigning = (opts.feigning == true),
    _in_combat = (opts.in_combat == true),
    _is_player = (opts.is_player ~= false),
    _party_member = (opts.party_member ~= false),
    _hostile = (opts.hostile == true),
    _friendly = (opts.friendly ~= false),
    _visible = (opts.visible ~= false),
    _connected = opts.connected,
    _buffs = (type(opts.buffs) == "table") and Util.deep_copy(opts.buffs) or {},
    _debuffs = (type(opts.debuffs) == "table") and Util.deep_copy(opts.debuffs) or {},
    _subgroup = opts.subgroup,
    _npc_id = opts.npc_id or 0,
    _is_boss = (opts.is_boss == true),
    _casting = (opts.casting == true),
    _cast_spell_id = opts.cast_spell_id or 0,
    _cast_start = opts.cast_start or 0,
    _cast_end = opts.cast_end or 0,
    _channel_id = opts.channel_spell_id or 0,
    _channelling = (opts.channelling == true) or ((opts.channel_spell_id or 0) > 0),
    _channel_start = opts.channel_start or 0,
    _channel_end = opts.channel_end or 0,
    _moving = (opts.moving == true),
    _interruptable = (opts.interruptable == true),
  }
  function u:is_valid() return true end
  function u:is_visible() return self._visible end
  function u:is_dead() return self._dead end
  function u:is_ghost() return self._ghost end
  function u:is_feign_death() return self._feigning end
  function u:is_in_combat() return self._in_combat end
  function u:is_player() return self._is_player end
  function u:is_party_member() return self._party_member end
  function u:is_enemy() return self._hostile end
  function u:is_boss() return self._is_boss end
  function u:can_attack(other)
    return self._hostile ~= (type(other) == "table" and other._hostile == true)
  end
  function u:get_name() return self._name end
  function u:get_npc_id() return self._npc_id end
  function u:get_health() return self._hp end
  function u:get_max_health() return self._max_hp end
  function u:get_total_shield() return self._shield end
  function u:get_power(pt) return self._powers[pt or 0] or 0 end
  function u:get_max_power(pt) return self._max_powers[pt or 0] or 100000 end
  function u:get_position() return self._pos end
  function u:get_class() return self._class_id end
  function u:get_class_id() return self._class_id end
  function u:get_specialization_id() return self._spec_id end
  function u:get_rotation() return 0 end
  function u:is_mounted() return false end
  function u:get_group_role() return self._role_id end
  function u:get_buffs() return self._buffs end
  function u:get_debuffs() return self._debuffs end
  function u:get_active_cast_spell_id() return self._casting and self._cast_spell_id or 0 end
  function u:is_casting_spell() return self._casting end
  function u:get_active_spell_cast_start_time() return self._cast_start end
  function u:get_active_spell_cast_end_time() return self._cast_end end
  function u:is_channelling_spell() return self._channelling end
  function u:get_active_channel_spell_id() return self._channel_id end
  function u:get_active_channel_cast_start_time() return self._channel_start end
  function u:get_active_channel_cast_end_time() return self._channel_end end
  function u:is_active_spell_interruptable() return self._interruptable end
  function u:get_target() return self._target end
  function u:is_moving() return self._moving end
  if u._subgroup ~= nil then
    function u:get_subgroup() return self._subgroup end
  end
  if u._connected ~= nil then
    function u:is_connected() return self._connected end
  end
  return u
end

local function make_replay_adapter()
  local a = {
    is_mock = true,
    manual_control_only = true,
    _now = 0,
    _player = nil,
    _objects = {},
    _learned = {},
    _cooldowns = {},
    _charges = {},
    _equipped = {},
    _incoming = { total = 0, phys = 0, mag = 0 },
    _instance = {},
  }
  function a:now() return self._now end
  function a:now_us() return self._now * 1e6 end
  function a:game_time_ms() return self._now * 1000 end
  function a:set_time(t) self._now = is_finite(t) and t or 0 end
  function a:set_player(p) self._player = p end
  function a:get_local_player() return self._player end
  function a:set_objects(objs) self._objects = objs or {} end
  function a:get_all_objects() return self._objects end
  function a:get_visible_objects() return self._objects end
  function a:get_ally_list_around()
    local out = {}
    for i = 1, #self._objects do
      local o = self._objects[i]
      if o and o._friendly and not o._hostile then out[#out + 1] = o end
    end
    return out
  end
  function a:get_enemy_list_around()
    local out = {}
    for i = 1, #self._objects do
      local o = self._objects[i]
      if o and o._hostile then out[#out + 1] = o end
    end
    return out
  end
  function a:get_class_id(u) return u and u._class_id or 0 end
  function a:get_specialization_id(u) return u and u._spec_id or 0 end
  function a:get_unit_role(u) return u and u._role_str or "dps" end
  function a:set_learned(m) self._learned = m or {} end
  function a:has_spell(id) return self._learned[id] == true end
  function a:is_spell_learned(id) return self._learned[id] == true end
  function a:set_cooldown(id, rem) self._cooldowns[id] = rem end
  function a:get_spell_cooldown(id) return self._cooldowns[id] or 0 end
  function a:set_charges(id, cur, mx) self._charges[id] = { cur or 0, mx or 1 } end
  function a:get_spell_charges(id)
    local c = self._charges[id]
    if c then return c[1], c[2] end
    return nil, nil
  end
  function a:get_spell_name(id) return "Spell#" .. tostring(id) end
  function a:set_equipped_item_ids(list) self._equipped = list or {} end
  function a:get_equipped_item_ids() return self._equipped end
  function a:set_incoming(t, p, m) self._incoming = { total = t or 0, phys = p or 0, mag = m or 0 } end
  function a:get_incoming_damage() return self._incoming.total, self._incoming.phys, self._incoming.mag end
  function a:set_instance_context(inst) self._instance = inst or {} end
  function a:get_instance_id() return self._instance.instance_id or 0 end
  function a:get_instance_name() return self._instance.instance_name or "" end
  function a:get_instance_type() return self._instance.instance_type or "none" end
  function a:get_difficulty_id() return self._instance.difficulty_id or 0 end
  function a:get_keystone_level() return self._instance.keystone_level or 0 end
  function a:is_line_of_sight() return true end
  function a:buff_types() return {} end
  function a:class_ids() return { MONK = 10 } end
  function a:is_available_optional(obj, method)
    return (type(obj) == "table" and type(obj[method]) == "function")
  end
  function a:capabilities()
    return { core = true, object_manager = true, spell_book = true, manual_control_only = true }
  end
  function a:degraded_capabilities() return {} end
  function a:log() end
  function a:log_warning() end
  function a:log_error() end
  return a
end

local function make_default_runner()
  local SpecRegistry = require("core/spec_registry")
  local Specs = require("specs/init")
  local CombatState = require("engine/combat_state")
  local GroupState = require("engine/group_state")
  local EncounterState = require("engine/encounter_state")
  local HealthAnalysis = require("engine/health_analysis")
  local ManaModel = require("engine/mana_model")
  local CooldownAnalysis = require("engine/cooldown_analysis")
  local PredictionEngine = require("engine/prediction_engine")
  local RecommendationEngine = require("engine/recommendation_engine")

  local base_cfg = Config.default_config()
  local adapter = make_replay_adapter()
  local registry = SpecRegistry.new()
  Specs.register_all(registry, adapter)

  local combat_state = CombatState.new(adapter)
  local group_state = GroupState.new(adapter)
  local encounter_state = EncounterState.new(adapter)
  local health_analysis = HealthAnalysis.new()
  local mana_model = ManaModel.new()
  local cooldown_analysis = CooldownAnalysis.new()
  local prediction_engine = PredictionEngine.new()
  local rec_engine = RecommendationEngine.new()

  local S2Encounters = require("data/encounters_midnight_s2")
  local S3Encounters = require("data/encounters_midnight_s3_ptr")
  local prev_in_combat = false
  local prev_s3 = false
  local function sync_encounters(cfg)
    local s3 = Config.is_season3_active(cfg)
    if encounter_state and type(encounter_state.register_encounter) == "function" then
      if s3 ~= prev_s3 or #(encounter_state._encounter_list or {}) == 0 then
        prev_s3 = s3
        if type(encounter_state.clear_encounters) == "function" then
          encounter_state:clear_encounters()
        end
        local r2 = S2Encounters.encounters or S2Encounters
        for i = 1, #r2 do encounter_state:register_encounter(r2[i]) end
        if s3 then
          local r3 = S3Encounters.encounters or S3Encounters
          for i = 1, #r3 do encounter_state:register_encounter(r3[i]) end
        end
      end
    end
  end
  sync_encounters(base_cfg)

  local function build_cfg(snap)
    local cfg = Util.deep_copy(base_cfg)
    if type(snap.cfg) == "table" then
      Config.validate_and_merge(cfg, snap.cfg)
    elseif type(snap.config) == "table" then
      Config.validate_and_merge(cfg, snap.config)
    end
    local sm = snap.season_mode or snap.seasonMode
    if sm == "season2_live" or sm == "season3_ptr" then
      cfg.seasonMode = sm
      cfg.season3Experimental = (sm == "season3_ptr")
    end
    local prof = snap.active_profile or snap.activeProfile
    if prof == "mythic_plus" or prof == "raid" then
      cfg.activeProfile = prof
    end
    return cfg
  end

  local function build_unit_opts(spec, default_role, default_name, in_combat, is_hostile)
    local opts = Util.shallow_copy(spec or {})
    opts.name = opts.name or default_name
    opts.role = opts.role or default_role
    opts.in_combat = (opts.in_combat ~= nil) and (opts.in_combat == true) or (in_combat == true)
    opts.hostile = is_hostile == true
    opts.friendly = not opts.hostile
    opts.party_member = not opts.hostile
    if opts.is_player == nil then
      opts.is_player = not opts.hostile
    end
    return opts
  end

  return function(snap, idx)
    local t_val = is_finite(snap.t) and snap.t or idx
    adapter:set_time(t_val)
    local cfg = build_cfg(snap)
    sync_encounters(cfg)
    local in_combat = (snap.in_combat == true)

    local objs = {}
    local p_spec = (type(snap.player) == "table") and snap.player or {}
    local p_opts = build_unit_opts(p_spec, p_spec.role or "healer", p_spec.name or "SelfMistweaver", in_combat, false)
    p_opts.class_id = p_opts.class_id or 10
    p_opts.spec_id = p_opts.spec_id or 2
    local player_unit = make_replay_unit(p_opts)
    adapter:set_player(player_unit)

    local raw_members = snap.members or snap.roster
    if type(raw_members) == "table" and #raw_members > 0 then
      local found_self = false
      for mi = 1, #raw_members do
        local ms = raw_members[mi]
        if type(ms) == "table" then
          if ms.is_self == true or (not found_self and ms.name == p_opts.name) then
            found_self = true
            local merged = build_unit_opts(ms, p_opts.role, p_opts.name, in_combat, false)
            merged.class_id = merged.class_id or p_opts.class_id
            merged.spec_id = merged.spec_id or p_opts.spec_id
            player_unit = make_replay_unit(merged)
            adapter:set_player(player_unit)
            objs[#objs + 1] = player_unit
          else
            objs[#objs + 1] = make_replay_unit(build_unit_opts(ms, ms.role or "dps", ms.name or ("Ally" .. tostring(mi)), in_combat, false))
          end
        end
      end
      if not found_self then
        objs[#objs + 1] = player_unit
      end
    else
      objs[#objs + 1] = player_unit
    end

    local enemies = {}
    if type(snap.enemies) == "table" then
      for ei = 1, #snap.enemies do
        local es = snap.enemies[ei]
        if type(es) == "table" then
          local eu = make_replay_unit(build_unit_opts(es, "dps", es.name or ("Enemy" .. tostring(ei)), in_combat, true))
          enemies[#enemies + 1] = eu
          objs[#objs + 1] = eu
        end
      end
    end
    adapter:set_objects(objs)

    if type(snap.learned) == "table" then
      adapter:set_learned(normalize_learned_map(snap.learned))
    end
    if type(snap.cooldowns) == "table" then
      adapter._cooldowns = {}
      for sid, rem in pairs(snap.cooldowns) do
        local nsid = tonumber(sid)
        if nsid and is_finite(rem) then
          adapter:set_cooldown(nsid, rem)
        end
      end
    end
    if type(snap.charges) == "table" then
      adapter._charges = {}
      for sid, ch in pairs(snap.charges) do
        local nsid = tonumber(sid)
        if nsid and type(ch) == "table" then
          adapter:set_charges(nsid, Util.safe_num(ch[1], 0), Util.safe_num(ch[2], 1))
        end
      end
    end
    if type(snap.equipped_items) == "table" then
      adapter:set_equipped_item_ids(snap.equipped_items)
    end
    if type(snap.incoming) == "table" then
      adapter:set_incoming(snap.incoming.total or 0, snap.incoming.phys or 0, snap.incoming.mag or 0)
    else
      adapter:set_incoming(0, 0, 0)
    end
    if type(snap.instance) == "table" then
      adapter:set_instance_context(snap.instance)
    end

    if type(snap.timers) == "table" then
      for ti = 1, #snap.timers do
        local tm = snap.timers[ti]
        if type(tm) == "table" then
          encounter_state:on_timer_start(tm.source or "BigWigs", tm.id or ti, tm.spell_id or 0, tm.duration or tm.duration_sec or 0, tm.text or tm.name or "")
        end
      end
    end
    if type(snap.messages) == "table" then
      for mi = 1, #snap.messages do
        local msg = snap.messages[mi]
        if type(msg) == "table" then
          encounter_state:on_message(msg.source or "BigWigs", msg.spell_id or 0, msg.text or "")
        end
      end
    end

    local cs = combat_state:capture(cfg, adapter, enemies)
    if cs.in_combat ~= prev_in_combat then
      local was = prev_in_combat
      prev_in_combat = (cs.in_combat == true)
      mana_model:on_combat_change(prev_in_combat, t_val)
      health_analysis:on_combat_change(prev_in_combat, t_val)
      cooldown_analysis:on_combat_change(prev_in_combat, t_val)
      if was and not prev_in_combat and type(encounter_state.on_encounter_end) == "function" then
        encounter_state:on_encounter_end()
      end
    end

    local active_spec = registry:resolve(cs.class_id, cs.spec_id)
    local roster = group_state:scan(cfg, active_spec, adapter, cs)
    local enc = encounter_state:update(cfg, adapter, cs.pos, enemies)
    local health = health_analysis:analyze(roster, cs, enc, cfg)
    local mana = mana_model:update(cs, cfg, active_spec, adapter, snap.expected_remaining_sec)
    local cds = cooldown_analysis:evaluate(cs, enc, active_spec, cfg, adapter)
    local pred = prediction_engine:predict(roster, health, mana, enc, cfg)

    local spec_ctx = {
      adapter = adapter,
      combat_state = combat_state,
      combat = cs,
      roster = roster,
      group_state = group_state,
      encounter = enc,
      health = health,
      mana = mana,
      cooldowns = cds,
      prediction = pred,
      cfg = cfg,
      now = t_val,
    }
    local spec_diag = nil
    if active_spec and type(active_spec.analyze) == "function" then
      local ok_a, res_a = pcall(active_spec.analyze, spec_ctx)
      if ok_a and type(res_a) == "table" then
        spec_diag = res_a
      end
    end
    spec_ctx.spec_diag = spec_diag

    local rec = rec_engine:synthesize({
      adapter = adapter,
      combat = cs,
      combat_state = combat_state,
      group = roster,
      roster = roster,
      encounter = enc,
      health = health,
      mana = mana,
      cooldowns = cds,
      prediction = pred,
      spec_diag = spec_diag,
      active_spec = active_spec,
      cfg = cfg,
      now = t_val,
    })

    return {
      rec = rec,
      health = health,
      mana = mana,
      spec_diag = spec_diag,
      season_mode = cfg.seasonMode,
    }
  end
end

--- Deterministically replay recorded snapshots through `step_fn(rec_snap, idx)`
--- or the default full Mistweaver + 8-engine pipeline runner.
function M.replay_recorded_snapshots(records, step_fn)
  if type(records) ~= "table" then
    return nil, "records must be a table array"
  end
  local runner = step_fn
  if runner == nil then
    runner = make_default_runner()
  elseif type(runner) ~= "function" then
    return nil, "step_fn must be a function or nil"
  end

  local trace = {}
  for i = 1, #records do
    local snap = Util.deep_copy(records[i])
    local t_val = (type(snap) == "table" and is_finite(snap.t)) and snap.t or i
    local ok, res = pcall(runner, snap, i)
    if not ok then
      return nil, string.format("replay step %d failed: %s", i, tostring(res))
    end
    trace[i] = M.build_trace_entry(i, t_val, res)
  end
  return trace, nil
end

local function diff_values(a, b, path, tol, seen_a, seen_b)
  local ta, tb = type(a), type(b)
  if ta ~= tb then
    return false, string.format("%s: type mismatch (%s vs %s)", path, ta, tb)
  end
  if ta == "number" then
    if a ~= a or b ~= b then
      return false, string.format("%s: NaN mismatch (%s vs %s)", path, tostring(a), tostring(b))
    end
    if a == math.huge or a == -math.huge or b == math.huge or b == -math.huge then
      if a ~= b then
        return false, string.format("%s: infinity mismatch (%s vs %s)", path, tostring(a), tostring(b))
      end
      return true, nil
    end
    if math.abs(a - b) > tol then
      return false, string.format("%s: number mismatch (%s vs %s)", path, Util.fmt_num(a), Util.fmt_num(b))
    end
    return true, nil
  end
  if ta ~= "table" then
    if a ~= b then
      return false, string.format("%s: value mismatch (%s vs %s)", path, tostring(a), tostring(b))
    end
    return true, nil
  end
  if seen_a[a] or seen_b[b] then
    if seen_a[a] == b and seen_b[b] == a then
      return true, nil
    end
    return false, string.format("%s: cyclic table mismatch", path)
  end
  seen_a[a] = b
  seen_b[b] = a

  local keys_a = Util.table_keys_sorted(a)
  local keys_b = Util.table_keys_sorted(b)
  local seen_keys = {}
  for i = 1, #keys_a do
    local k = keys_a[i]
    seen_keys[k] = true
    local child_path
    if type(k) == "number" then
      child_path = path .. "[" .. tostring(k) .. "]"
    else
      child_path = path .. "." .. tostring(k)
    end
    if b[k] == nil then
      seen_a[a] = nil
      seen_b[b] = nil
      return false, string.format("%s: missing in second trace (first=%s)", child_path, tostring(a[k]))
    end
    local ok, err = diff_values(a[k], b[k], child_path, tol, seen_a, seen_b)
    if not ok then
      seen_a[a] = nil
      seen_b[b] = nil
      return false, err
    end
  end
  for i = 1, #keys_b do
    local k = keys_b[i]
    if not seen_keys[k] then
      local child_path
      if type(k) == "number" then
        child_path = path .. "[" .. tostring(k) .. "]"
      else
        child_path = path .. "." .. tostring(k)
      end
      seen_a[a] = nil
      seen_b[b] = nil
      return false, string.format("%s: extra key in second trace (second=%s)", child_path, tostring(b[k]))
    end
  end

  seen_a[a] = nil
  seen_b[b] = nil
  return true, nil
end

--- Deep structural equality comparison returning `ok, diff_path_message`.
function M.traces_equal(a, b, opts)
  local tol = DEFAULT_TOL
  if type(opts) == "table" and is_finite(opts.tol) and opts.tol >= 0 then
    tol = opts.tol
  end
  return diff_values(a, b, "trace", tol, {}, {})
end

--- Replay recorded snapshots through Mistweaver + 8 engines + EncounterIntelligence
--- + ExecutionEngine (default mode = "simulated", enabled = true).
--- Returns `(trace, err)` where each entry includes canonical pure-data
--- `execution` and `encounter_intel` fields compared by `traces_equal()`.
function M.replay_with_execution(records, opts)
  if type(records) ~= "table" then
    return nil, "records must be a table array"
  end
  opts = (type(opts) == "table") and opts or {}

  local SpecRegistry = require("core/spec_registry")
  local Specs = require("specs/init")
  local CombatState = require("engine/combat_state")
  local GroupState = require("engine/group_state")
  local EncounterState = require("engine/encounter_state")
  local EncounterIntel = require("engine/encounter_intelligence")
  local HealthAnalysis = require("engine/health_analysis")
  local ManaModel = require("engine/mana_model")
  local CooldownAnalysis = require("engine/cooldown_analysis")
  local PredictionEngine = require("engine/prediction_engine")
  local RecommendationEngine = require("engine/recommendation_engine")
  local ExecutionEngine = require("execution/execution_engine")
  local S2Encounters = require("data/encounters_midnight_s2")
  local S3Encounters = require("data/encounters_midnight_s3_ptr")

  local base_cfg = Config.default_config()
  base_cfg.execution.enabled = (opts.execution_enabled ~= false)
  base_cfg.execution.mode = (type(opts.mode) == "string") and opts.mode or "simulated"
  base_cfg.execution.backend = (type(opts.backend) == "string") and opts.backend or "simulated"
  if type(opts.cfg) == "table" then
    Config.validate_and_merge(base_cfg, opts.cfg)
  end

  local adapter = make_replay_adapter()
  local registry = SpecRegistry.new()
  Specs.register_all(registry, adapter)

  local combat_state = CombatState.new(adapter)
  local group_state = GroupState.new(adapter)
  local encounter_state = EncounterState.new(adapter)
  local encounter_intel = EncounterIntel.new()
  local health_analysis = HealthAnalysis.new()
  local mana_model = ManaModel.new()
  local cooldown_analysis = CooldownAnalysis.new()
  local prediction_engine = PredictionEngine.new()
  local rec_engine = RecommendationEngine.new()
  local exec_engine = ExecutionEngine.new()

  local prev_in_combat = false
  local prev_s3 = nil
  local function sync_encounters(cfg)
    local s3 = Config.is_season3_active(cfg)
    if s3 ~= prev_s3 then
      prev_s3 = s3
      if type(encounter_state.clear_encounters) == "function" then
        encounter_state:clear_encounters()
      end
      local r2 = S2Encounters.encounters or S2Encounters
      for i = 1, #r2 do encounter_state:register_encounter(r2[i]) end
      if s3 then
        local r3 = S3Encounters.encounters or S3Encounters
        for i = 1, #r3 do encounter_state:register_encounter(r3[i]) end
      end
    end
  end
  sync_encounters(base_cfg)

  local trace = {}
  for i = 1, #records do
    local snap = Util.deep_copy(records[i])
    if type(snap) ~= "table" then
      return nil, string.format("replay_with_execution step %d: snapshot must be a table", i)
    end
    local t_val = is_finite(snap.t) and snap.t or i
    adapter:set_time(t_val)
    local cfg = Util.deep_copy(base_cfg)
    if type(snap.cfg) == "table" then
      Config.validate_and_merge(cfg, snap.cfg)
    end
    local sm = snap.season_mode or snap.seasonMode
    if sm == "season2_live" or sm == "season3_ptr" then
      cfg.seasonMode = sm
      cfg.season3Experimental = (sm == "season3_ptr")
    end
    local prof = snap.active_profile or snap.activeProfile
    if prof == "mythic_plus" or prof == "raid" then
      cfg.activeProfile = prof
    end
    sync_encounters(cfg)

    local in_combat = (snap.in_combat == true)
    local p_spec = (type(snap.player) == "table") and snap.player or {}
    local p_opts = Util.shallow_copy(p_spec)
    p_opts.name = p_opts.name or "SelfMistweaver"
    p_opts.role = p_opts.role or "healer"
    p_opts.class_id = p_opts.class_id or 10
    p_opts.spec_id = p_opts.spec_id or 2
    p_opts.in_combat = in_combat
    p_opts.hostile = false
    p_opts.friendly = true
    p_opts.party_member = true
    local player_unit = make_replay_unit(p_opts)
    adapter:set_player(player_unit)

    local objs = {}
    local raw_members = snap.members or snap.roster
    if type(raw_members) == "table" and #raw_members > 0 then
      local found_self = false
      for mi = 1, #raw_members do
        local ms = raw_members[mi]
        if type(ms) == "table" then
          local uo = Util.shallow_copy(ms)
          uo.in_combat = (uo.in_combat ~= nil) and (uo.in_combat == true) or in_combat
          uo.hostile = false
          uo.friendly = true
          uo.party_member = true
          if uo.is_self == true or (not found_self and uo.name == p_opts.name) then
            found_self = true
            uo.class_id = uo.class_id or p_opts.class_id
            uo.spec_id = uo.spec_id or p_opts.spec_id
            player_unit = make_replay_unit(uo)
            adapter:set_player(player_unit)
            objs[#objs + 1] = player_unit
          else
            uo.name = uo.name or ("Ally" .. tostring(mi))
            uo.role = uo.role or "dps"
            objs[#objs + 1] = make_replay_unit(uo)
          end
        end
      end
      if not found_self then
        objs[#objs + 1] = player_unit
      end
    else
      objs[#objs + 1] = player_unit
    end
    local enemies = {}
    if type(snap.enemies) == "table" then
      for ei = 1, #snap.enemies do
        local es = snap.enemies[ei]
        if type(es) == "table" then
          local eo = Util.shallow_copy(es)
          eo.name = eo.name or ("Enemy" .. tostring(ei))
          eo.hostile = true
          eo.friendly = false
          eo.party_member = false
          eo.in_combat = (eo.in_combat ~= nil) and (eo.in_combat == true) or in_combat
          local eu = make_replay_unit(eo)
          enemies[#enemies + 1] = eu
          objs[#objs + 1] = eu
        end
      end
    end
    adapter:set_objects(objs)

    if type(snap.learned) == "table" then
      adapter:set_learned(normalize_learned_map(snap.learned))
    end
    if type(snap.cooldowns) == "table" then
      adapter._cooldowns = {}
      for sid, rem in pairs(snap.cooldowns) do
        local nsid = tonumber(sid)
        if nsid and is_finite(rem) then adapter:set_cooldown(nsid, rem) end
      end
    end
    if type(snap.charges) == "table" then
      adapter._charges = {}
      for sid, ch in pairs(snap.charges) do
        local nsid = tonumber(sid)
        if nsid and type(ch) == "table" then
          adapter:set_charges(nsid, Util.safe_num(ch[1], 0), Util.safe_num(ch[2], 1))
        end
      end
    end
    if type(snap.equipped_items) == "table" then
      adapter:set_equipped_item_ids(snap.equipped_items)
    end
    if type(snap.incoming) == "table" then
      adapter:set_incoming(snap.incoming.total or 0, snap.incoming.phys or 0, snap.incoming.mag or 0)
    else
      adapter:set_incoming(0, 0, 0)
    end
    if type(snap.instance) == "table" then
      adapter:set_instance_context(snap.instance)
    end
    if type(snap.timers) == "table" then
      for ti = 1, #snap.timers do
        local tm = snap.timers[ti]
        if type(tm) == "table" then
          encounter_state:on_timer_start(tm.source or "BigWigs", tm.id or ti, tm.spell_id or 0, tm.duration or tm.duration_sec or 0, tm.text or tm.name or "")
        end
      end
    end
    if snap.pause == true then
      exec_engine:pause("replay_pause")
    elseif snap.pause == false then
      exec_engine:resume()
    end
    if type(snap.legit_cast_spell_id) == "number" and snap.legit_cast_spell_id > 0 then
      exec_engine:on_legit_spell_cast(snap.legit_cast_spell_id, t_val, cfg)
    end

    local cs = combat_state:capture(cfg, adapter, enemies)
    if cs.in_combat ~= prev_in_combat then
      local was = prev_in_combat
      prev_in_combat = (cs.in_combat == true)
      mana_model:on_combat_change(prev_in_combat, t_val)
      health_analysis:on_combat_change(prev_in_combat, t_val)
      cooldown_analysis:on_combat_change(prev_in_combat, t_val)
      if was and not prev_in_combat and type(encounter_state.on_encounter_end) == "function" then
        encounter_state:on_encounter_end()
      end
    end

    local active_spec = registry:resolve(cs.class_id, cs.spec_id)
    local roster = group_state:scan(cfg, active_spec, adapter, cs)
    local enc = encounter_state:update(cfg, adapter, cs.pos, enemies)
    local health = health_analysis:analyze(roster, cs, enc, cfg)
    local mana = mana_model:update(cs, cfg, active_spec, adapter, snap.expected_remaining_sec)
    local cds = cooldown_analysis:evaluate(cs, enc, active_spec, cfg, adapter)
    local ei = encounter_intel:process(enc, cds, roster, cs, cfg, t_val)
    if type(ei) == "table" and type(enc) == "table" then
      enc.cooldown_plan = ei.cooldown_plan
      enc.cooldown_gaps_count = ei.cooldown_gaps_count
      enc.pre_ramp_active = ei.pre_ramp_active
      enc.deduped_count = ei.deduped_count
      enc.intel = ei
    end
    local pred = prediction_engine:predict(roster, health, mana, enc, cfg)

    local spec_ctx = {
      adapter = adapter, combat_state = combat_state, combat = cs,
      roster = roster, group_state = group_state, encounter = enc,
      health = health, mana = mana, cooldowns = cds, prediction = pred,
      cfg = cfg, now = t_val,
    }
    local spec_diag = nil
    if active_spec and type(active_spec.analyze) == "function" then
      local ok_a, res_a = pcall(active_spec.analyze, spec_ctx)
      if ok_a and type(res_a) == "table" then spec_diag = res_a end
    end
    spec_ctx.spec_diag = spec_diag

    local rec = rec_engine:synthesize({
      adapter = adapter, combat = cs, combat_state = combat_state,
      group = roster, roster = roster, encounter = enc,
      health = health, mana = mana, cooldowns = cds, prediction = pred,
      spec_diag = spec_diag, active_spec = active_spec, cfg = cfg, now = t_val,
    })
    if rec.generated_at == nil then rec.generated_at = t_val end

    local bundle = {
      combat = cs, roster = roster, encounter = enc, encounter_intel = ei,
      health = health, mana = mana, cooldowns = cds, prediction = pred,
      spec_diag = spec_diag, rec = rec, active_spec = active_spec, now = t_val,
    }
    local exec_res = exec_engine:evaluate_and_execute(rec, bundle, cfg, adapter, t_val)
    local entry = M.build_trace_entry(i, t_val, {
      rec = rec, health = health, mana = mana, spec_diag = spec_diag, season_mode = cfg.seasonMode,
    })
    entry.execution = {
      status = tostring(exec_res and exec_res.status or "unknown"),
      reason_code = tostring(exec_res and exec_res.reason_code or ""),
      backend = tostring(exec_res and exec_res.backend or ""),
      spell_id = math.floor(Util.safe_num(exec_res and exec_res.spell_id, 0)),
      target_key = tostring(exec_res and exec_res.target_key or ""),
      dispatched = (exec_res ~= nil and (exec_res.executed == true or exec_res.dispatched == true)),
      paused = (exec_res ~= nil and (exec_res.paused == true or exec_res.reason_code == "REJECT_PAUSED")),
    }
    entry.encounter_intel = {
      event_count = math.floor(Util.safe_num(ei and ei.event_count, 0)),
      deduped_count = math.floor(Util.safe_num(ei and ei.deduped_count, 0)),
      cooldown_gaps_count = math.floor(Util.safe_num(ei and ei.cooldown_gaps_count, 0)),
      pre_ramp_active = (ei ~= nil and ei.pre_ramp_active == true),
    }
    trace[i] = entry
  end
  return trace, nil
end

return M
