--[[ SylvanasHealingSuite — specs/monk/talents_mistweaver.lua
     Cached Mistweaver Monk talent, Hero Tree, Apex (Spiritfont vs Apexless),
     and dual-season tier-set detector for Midnight 12.1.7 Live & 12.2.0 PTR.
     Cache uses combat_state:get_talent_cache / set_talent_cache (TTL 2.0s),
     gracefully bypassed when no cache host is provided.
     Strictly informational / manual-control only.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Spells = require("specs/monk/spells_mistweaver")
local Season3 = require("specs/monk/season3_compat")

local M = {}

M.CACHE_TTL_SEC = 2.0

local function get_spec_cfg(cfg)
  if type(cfg) ~= "table" then
    return {}
  end
  if type(cfg.specs) == "table" and type(cfg.specs.monk_mistweaver) == "table" then
    return cfg.specs.monk_mistweaver
  end
  return {}
end

local NO_METHOD = {}

local function _invoke0(obj, method)
  local fn = obj[method]
  if type(fn) ~= "function" then
    return NO_METHOD
  end
  return fn(obj)
end

local function _invoke1(obj, method, a1)
  local fn = obj[method]
  if type(fn) ~= "function" then
    return NO_METHOD
  end
  return fn(obj, a1)
end

local function _invoke3(obj, method, a1, a2, a3)
  local fn = obj[method]
  if type(fn) ~= "function" then
    return NO_METHOD
  end
  return fn(obj, a1, a2, a3)
end

local function is_method(obj, name)
  local ot = type(obj)
  if ot ~= "table" and ot ~= "userdata" then
    return false
  end
  return type(obj[name]) == "function"
end

local function call_has_spell(adapter, id)
  if adapter == nil or type(id) ~= "number" or id <= 0 then
    return false
  end
  local ot = type(adapter)
  if ot ~= "table" and ot ~= "userdata" then
    return false
  end
  local ok1, res1 = pcall(_invoke1, adapter, "has_spell", id)
  if ok1 and res1 == true then
    return true
  end
  local ok2, res2 = pcall(_invoke1, adapter, "is_spell_learned", id)
  if ok2 and res2 == true then
    return true
  end
  return false
end

local CombatState = require("engine/combat_state")

local function ingest_buffs(map, list)
  if type(list) ~= "table" then
    return
  end
  if CombatState.is_indexed_aura_map(list) then
    for k, v in pairs(list) do
      if type(k) == "number" and v ~= nil and v ~= false then
        map[k] = true
      end
    end
    return
  end
  local n = #list
  if n > 0 then
    for i = 1, n do
      local v = list[i]
      if type(v) == "table" then
        local sid = v.spell_id or v.buff_id or v.id
        if type(sid) == "number" and sid > 0 then
          map[sid] = true
        end
      end
    end
    return
  end
  for k, v in pairs(list) do
    if type(v) == "table" then
      local sid = v.spell_id or v.buff_id or v.id
      if type(sid) == "number" and sid > 0 then
        map[sid] = true
      end
    elseif type(k) == "number" and v then
      map[k] = true
    end
  end
end

local function read_buffs_map(player, combat_state)
  local map = {}
  if type(combat_state) == "table" then
    ingest_buffs(map, combat_state.player_buffs)
    ingest_buffs(map, combat_state.buffs)
    if type(combat_state.player) == "table" then
      ingest_buffs(map, combat_state.player.buffs)
    end
  end
  local pt = type(player)
  if pt == "table" or pt == "userdata" then
    local ok, buffs = pcall(_invoke0, player, "get_buffs")
    if ok and buffs ~= NO_METHOD then
      ingest_buffs(map, buffs)
    end
  end
  return map
end

local function has_any_spell(adapter, buffs_map, id_or_list)
  if type(id_or_list) == "number" then
    if call_has_spell(adapter, id_or_list) or buffs_map[id_or_list] == true then
      return true
    end
    return false
  end
  if type(id_or_list) == "table" then
    for i = 1, #id_or_list do
      local sid = id_or_list[i]
      if type(sid) == "number" then
        if call_has_spell(adapter, sid) or buffs_map[sid] == true then
          return true
        end
      end
    end
  end
  return false
end

local function has_passive_or_buff(adapter, buffs_map, spell_id)
  if type(spell_id) ~= "number" or spell_id <= 0 then
    return false
  end
  if call_has_spell(adapter, spell_id) then
    return true
  end
  if buffs_map[spell_id] == true then
    return true
  end
  return false
end

local function empty_tier_set(season_mode)
  return {
    mid1_2pc = false,
    mid1_4pc = false,
    mid2_2pc = false,
    mid2_4pc = false,
    mid3_2pc_ptr = false,
    mid3_4pc_ptr = false,
    active_label = "none",
    source = "none",
    season_mode = season_mode,
    ptr_override_used = false,
    ignored_override = nil,
    warning = nil,
  }
end

local function detect_tier_set(adapter, buffs_map, cfg, s3_active)
  local season_mode = "season2_live"
  if s3_active then
    season_mode = "season3_ptr"
  end

  local spec_cfg = get_spec_cfg(cfg)
  local override = spec_cfg.tierSetOverride
  if type(override) ~= "string" or override == "" then
    override = "auto"
  end

  local ts = empty_tier_set(season_mode)

  -- Priority 1: Explicit tierSetOverride
  if override ~= "auto" then
    if override == "none" then
      ts.source = "override"
      ts.active_label = "none"
      return ts
    elseif override == "mid1_2pc" then
      ts.mid1_2pc = true
      ts.source = "override"
      ts.active_label = "mid1_2pc"
      return ts
    elseif override == "mid1_4pc" then
      ts.mid1_2pc = true
      ts.mid1_4pc = true
      ts.source = "override"
      ts.active_label = "mid1_4pc"
      return ts
    elseif override == "mid2_2pc" then
      ts.mid2_2pc = true
      ts.source = "override"
      ts.active_label = "mid2_2pc"
      return ts
    elseif override == "mid2_4pc" then
      ts.mid2_2pc = true
      ts.mid2_4pc = true
      ts.source = "override"
      ts.active_label = "mid2_4pc"
      return ts
    elseif override == "mid3_2pc_ptr" or override == "mid3_4pc_ptr" then
      ts.ptr_override_used = true
      if s3_active then
        ts.mid3_2pc_ptr = true
        if override == "mid3_4pc_ptr" then
          ts.mid3_4pc_ptr = true
        end
        ts.source = "override"
        ts.active_label = override
        ts.warning = "PTR tier-set override active (experimental 12.2.0 PTR)"
        return ts
      else
        -- Strictly reject/ignore PTR tier sets while Season 2 Live is active
        ts.source = "override_rejected_s2_live"
        ts.active_label = "none"
        ts.ignored_override = override
        ts.warning = "Ignored PTR tier-set override '" .. override .. "' because Season 2 Live is active (enable seasonMode='season3_ptr' or season3Experimental=true)"
        return ts
      end
    end
  end

  -- Priority 2: Passive spell / aura detection (MID3 strictly gated to Season 3!)
  if s3_active then
    local ptr_4 = has_passive_or_buff(adapter, buffs_map, Spells.TIER_SETS.MID3_4PC_PTR)
    local ptr_2 = has_passive_or_buff(adapter, buffs_map, Spells.TIER_SETS.MID3_2PC_PTR)
    if ptr_4 then
      ts.mid3_2pc_ptr = true
      ts.mid3_4pc_ptr = true
      ts.source = "passive_ptr"
      ts.active_label = "mid3_4pc_ptr"
      return ts
    elseif ptr_2 then
      ts.mid3_2pc_ptr = true
      ts.source = "passive_ptr"
      ts.active_label = "mid3_2pc_ptr"
      return ts
    end
  end

  local m2_4 = has_passive_or_buff(adapter, buffs_map, Spells.TIER_SETS.MID2_4PC)
  local m2_2 = has_passive_or_buff(adapter, buffs_map, Spells.TIER_SETS.MID2_2PC)
  if m2_4 then
    ts.mid2_2pc = true
    ts.mid2_4pc = true
    ts.source = "passive"
    ts.active_label = "mid2_4pc"
    return ts
  elseif m2_2 then
    ts.mid2_2pc = true
    ts.source = "passive"
    ts.active_label = "mid2_2pc"
    return ts
  end

  local m1_4 = has_passive_or_buff(adapter, buffs_map, Spells.TIER_SETS.MID1_4PC)
  local m1_2 = has_passive_or_buff(adapter, buffs_map, Spells.TIER_SETS.MID1_2PC)
  if m1_4 then
    ts.mid1_2pc = true
    ts.mid1_4pc = true
    ts.source = "passive"
    ts.active_label = "mid1_4pc"
    return ts
  elseif m1_2 then
    ts.mid1_2pc = true
    ts.source = "passive"
    ts.active_label = "mid1_2pc"
    return ts
  end

  -- Priority 3: Active proc inference
  if buffs_map[Spells.TIER_SETS.MID2_4PC_PROC] == true then
    ts.mid2_2pc = true
    ts.mid2_4pc = true
    ts.source = "proc_inferred"
    ts.active_label = "mid2_4pc"
    return ts
  end

  if s3_active and buffs_map[Spells.TIER_SETS.MID3_VOID_COCOON_PTR] == true then
    ts.mid3_2pc_ptr = true
    ts.source = "proc_inferred_ptr"
    ts.active_label = "mid3_2pc_ptr"
    return ts
  end

  -- Priority 4: None detected
  ts.source = "none"
  ts.active_label = "none"
  return ts
end

local function check_id_direct(has_fn, adapter, buffs_map, id_or_list)
  if type(id_or_list) == "number" then
    if id_or_list > 0 and (buffs_map[id_or_list] == true or has_fn(adapter, id_or_list) == true) then
      return true
    end
    return false
  end
  if type(id_or_list) == "table" then
    for i = 1, #id_or_list do
      local sid = id_or_list[i]
      if type(sid) == "number" and sid > 0 then
        if buffs_map[sid] == true or has_fn(adapter, sid) == true then
          return true
        end
      end
    end
  end
  return false
end

local function probe_all_talents_fast(adapter, has_fn, buffs_map, t)
  local T = Spells.TALENTS
  t.improved_detox = check_id_direct(has_fn, adapter, buffs_map, T.IMPROVED_DETOX)
  t.sheiluns_gift = check_id_direct(has_fn, adapter, buffs_map, T.SHEILUNS_GIFT)
  t.restoral = check_id_direct(has_fn, adapter, buffs_map, T.RESTORAL)
  t.invoke_yulon = check_id_direct(has_fn, adapter, buffs_map, T.INVOKE_YULON)
  t.invoke_chiji = check_id_direct(has_fn, adapter, buffs_map, T.INVOKE_CHIJI)
  t.diffuse_magic = check_id_direct(has_fn, adapter, buffs_map, T.DIFFUSE_MAGIC)
  t.mist_wrap = check_id_direct(has_fn, adapter, buffs_map, T.MIST_WRAP)
  t.rushing_wind_kick = check_id_direct(has_fn, adapter, buffs_map, T.RUSHING_WIND_KICK)
  t.jadefire_stomp = check_id_direct(has_fn, adapter, buffs_map, T.JADEFIRE_STOMP)
  t.jadefire_teachings = check_id_direct(has_fn, adapter, buffs_map, T.JADEFIRE_TEACHINGS)
  t.ancient_teachings = check_id_direct(has_fn, adapter, buffs_map, T.ANCIENT_TEACHINGS)
  t.teachings_of_the_monastery = check_id_direct(has_fn, adapter, buffs_map, T.TEACHINGS_OF_THE_MONASTERY)
  t.mastery_gust_of_mists = check_id_direct(has_fn, adapter, buffs_map, T.MASTERY_GUST_OF_MISTS)
  t.spiritfont = check_id_direct(has_fn, adapter, buffs_map, T.SPIRITFONT)
  t.vital_expenditure = check_id_direct(has_fn, adapter, buffs_map, T.VITAL_EXPENDITURE)
  t.zen_pulse = check_id_direct(has_fn, adapter, buffs_map, T.ZEN_PULSE)
  t.vivacious_vivification = check_id_direct(has_fn, adapter, buffs_map, T.VIVACIOUS_VIVIFICATION)
  t.rising_mist = check_id_direct(has_fn, adapter, buffs_map, T.RISING_MIST)
  t.rapid_diffusion = check_id_direct(has_fn, adapter, buffs_map, T.RAPID_DIFFUSION)
  t.pool_of_mists = check_id_direct(has_fn, adapter, buffs_map, T.POOL_OF_MISTS)
  t.focused_thunder = check_id_direct(has_fn, adapter, buffs_map, T.FOCUSED_THUNDER)
  t.jade_bond = check_id_direct(has_fn, adapter, buffs_map, T.JADE_BOND)
  t.tear_of_morning = check_id_direct(has_fn, adapter, buffs_map, T.TEAR_OF_MORNING)
  t.chi_harmony = check_id_direct(has_fn, adapter, buffs_map, T.CHI_HARMONY)
  t.enveloping_breath = check_id_direct(has_fn, adapter, buffs_map, T.ENVELOPING_BREATH)
  t.yulons_grace = check_id_direct(has_fn, adapter, buffs_map, T.YULONS_GRACE)
  t.resplendent_mist = check_id_direct(has_fn, adapter, buffs_map, T.RESPLENDENT_MIST)
  t.way_of_the_crane = check_id_direct(has_fn, adapter, buffs_map, T.WAY_OF_THE_CRANE)
  t.way_of_the_serpent = check_id_direct(has_fn, adapter, buffs_map, T.WAY_OF_THE_SERPENT)
  t.emperors_elixir = check_id_direct(has_fn, adapter, buffs_map, T.EMPERORS_ELIXIR)
  t.tranquil_tea = check_id_direct(has_fn, adapter, buffs_map, T.TRANQUIL_TEA)
  t.energizing_brew = check_id_direct(has_fn, adapter, buffs_map, T.ENERGIZING_BREW)
  t.refreshment = check_id_direct(has_fn, adapter, buffs_map, T.REFRESHMENT)
  t.secret_infusion = check_id_direct(has_fn, adapter, buffs_map, T.SECRET_INFUSION)
  t.dancing_mists = check_id_direct(has_fn, adapter, buffs_map, T.DANCING_MISTS)
  t.burst_of_life = check_id_direct(has_fn, adapter, buffs_map, T.BURST_OF_LIFE)
  t.chrysalis = check_id_direct(has_fn, adapter, buffs_map, T.CHRYSALIS)
  t.mists_of_life = check_id_direct(has_fn, adapter, buffs_map, T.MISTS_OF_LIFE)
  t.celestial_conduit = check_id_direct(has_fn, adapter, buffs_map, T.CELESTIAL_CONDUIT)
  t.unity_within = check_id_direct(has_fn, adapter, buffs_map, T.UNITY_WITHIN)
  t.heart_of_the_jade_serpent = check_id_direct(has_fn, adapter, buffs_map, T.HEART_OF_THE_JADE_SERPENT)
  t.flight_of_the_red_crane = check_id_direct(has_fn, adapter, buffs_map, T.FLIGHT_OF_THE_RED_CRANE)
  t.strength_of_the_black_ox = check_id_direct(has_fn, adapter, buffs_map, T.STRENGTH_OF_THE_BLACK_OX)
  t.courage_of_the_white_tiger = check_id_direct(has_fn, adapter, buffs_map, T.COURAGE_OF_THE_WHITE_TIGER)
  t.jade_sanctuary = check_id_direct(has_fn, adapter, buffs_map, T.JADE_SANCTUARY)
  t.aspect_of_harmony = check_id_direct(has_fn, adapter, buffs_map, T.ASPECT_OF_HARMONY)
  t.purified_spirit = check_id_direct(has_fn, adapter, buffs_map, T.PURIFIED_SPIRIT)
  t.coalescence = check_id_direct(has_fn, adapter, buffs_map, T.COALESCENCE)
  t.harmonic_surge = check_id_direct(has_fn, adapter, buffs_map, T.HARMONIC_SURGE)
  t.overwhelming_force = check_id_direct(has_fn, adapter, buffs_map, T.OVERWHELMING_FORCE)
  t.endless_draught = check_id_direct(has_fn, adapter, buffs_map, T.ENDLESS_DRAUGHT)
  t.mantra_of_purity = check_id_direct(has_fn, adapter, buffs_map, T.MANTRA_OF_PURITY)
  t.clarity_of_purpose = check_id_direct(has_fn, adapter, buffs_map, T.CLARITY_OF_PURPOSE)
end

--- Detect Mistweaver talents, Hero Tree, Apex mode, and dual-season tier set.
--- Cache key incorporates season mode & tierSetOverride to prevent cross-season staleness.
function M.detect(adapter, combat_state, cfg, opts)
  local s3_active = Season3.is_active(cfg)
  local spec_cfg = get_spec_cfg(cfg)
  local override_key = "auto"
  if type(spec_cfg.tierSetOverride) == "string" then
    override_key = spec_cfg.tierSetOverride
  end
  local season_key = "s2"
  if s3_active then
    season_key = "s3"
  end
  local cache_key = "mistweaver_talents:" .. season_key .. ":" .. override_key
  local force_refresh = type(opts) == "table" and opts.force_refresh == true

  -- Check cache when combat_state exposes get_talent_cache
  if not force_refresh and (type(combat_state) == "table" or type(combat_state) == "userdata") then
    local ok, cached = pcall(_invoke1, combat_state, "get_talent_cache", cache_key)
    if ok and cached ~= NO_METHOD and type(cached) == "table" then
      return cached
    end
  end

  local player = nil
  if type(combat_state) == "table" then
    if combat_state.player_unit ~= nil then
      player = combat_state.player_unit
    elseif type(combat_state.player) == "table" then
      player = combat_state.player.unit
    end
  end
  if player == nil and (type(adapter) == "table" or type(adapter) == "userdata") then
    local ok, p = pcall(_invoke0, adapter, "get_local_player")
    if ok and p ~= NO_METHOD then
      player = p
    end
  end

  local buffs_map = read_buffs_map(player, combat_state)

  local t = {}
  local has_fn = nil
  local at = type(adapter)
  if at == "table" or at == "userdata" then
    if type(adapter.has_spell) == "function" then
      has_fn = adapter.has_spell
    elseif type(adapter.is_spell_learned) == "function" then
      has_fn = adapter.is_spell_learned
    end
  end
  local batched_ok = false
  if has_fn ~= nil then
    batched_ok = pcall(probe_all_talents_fast, adapter, has_fn, buffs_map, t)
  end
  if not batched_ok then
    t.improved_detox = has_any_spell(adapter, buffs_map, Spells.TALENTS.IMPROVED_DETOX)
    t.sheiluns_gift = has_any_spell(adapter, buffs_map, Spells.TALENTS.SHEILUNS_GIFT)
    t.restoral = has_any_spell(adapter, buffs_map, Spells.TALENTS.RESTORAL)
    t.invoke_yulon = has_any_spell(adapter, buffs_map, Spells.TALENTS.INVOKE_YULON)
    t.invoke_chiji = has_any_spell(adapter, buffs_map, Spells.TALENTS.INVOKE_CHIJI)
    t.diffuse_magic = has_any_spell(adapter, buffs_map, Spells.TALENTS.DIFFUSE_MAGIC)
    t.mist_wrap = has_any_spell(adapter, buffs_map, Spells.TALENTS.MIST_WRAP)
    t.rushing_wind_kick = has_any_spell(adapter, buffs_map, Spells.TALENTS.RUSHING_WIND_KICK)
    t.jadefire_stomp = has_any_spell(adapter, buffs_map, Spells.TALENTS.JADEFIRE_STOMP)
    t.jadefire_teachings = has_any_spell(adapter, buffs_map, Spells.TALENTS.JADEFIRE_TEACHINGS)
    t.ancient_teachings = has_any_spell(adapter, buffs_map, Spells.TALENTS.ANCIENT_TEACHINGS)
    t.teachings_of_the_monastery = has_any_spell(adapter, buffs_map, Spells.TALENTS.TEACHINGS_OF_THE_MONASTERY)
    t.mastery_gust_of_mists = has_any_spell(adapter, buffs_map, Spells.TALENTS.MASTERY_GUST_OF_MISTS)
    t.spiritfont = has_any_spell(adapter, buffs_map, Spells.TALENTS.SPIRITFONT)
    t.vital_expenditure = has_any_spell(adapter, buffs_map, Spells.TALENTS.VITAL_EXPENDITURE)
    t.zen_pulse = has_any_spell(adapter, buffs_map, Spells.TALENTS.ZEN_PULSE)
    t.vivacious_vivification = has_any_spell(adapter, buffs_map, Spells.TALENTS.VIVACIOUS_VIVIFICATION)
    t.rising_mist = has_any_spell(adapter, buffs_map, Spells.TALENTS.RISING_MIST)
    t.rapid_diffusion = has_any_spell(adapter, buffs_map, Spells.TALENTS.RAPID_DIFFUSION)
    t.pool_of_mists = has_any_spell(adapter, buffs_map, Spells.TALENTS.POOL_OF_MISTS)
    t.focused_thunder = has_any_spell(adapter, buffs_map, Spells.TALENTS.FOCUSED_THUNDER)
    t.jade_bond = has_any_spell(adapter, buffs_map, Spells.TALENTS.JADE_BOND)
    t.tear_of_morning = has_any_spell(adapter, buffs_map, Spells.TALENTS.TEAR_OF_MORNING)
    t.chi_harmony = has_any_spell(adapter, buffs_map, Spells.TALENTS.CHI_HARMONY)
    t.enveloping_breath = has_any_spell(adapter, buffs_map, Spells.TALENTS.ENVELOPING_BREATH)
    t.yulons_grace = has_any_spell(adapter, buffs_map, Spells.TALENTS.YULONS_GRACE)
    t.resplendent_mist = has_any_spell(adapter, buffs_map, Spells.TALENTS.RESPLENDENT_MIST)
    t.way_of_the_crane = has_any_spell(adapter, buffs_map, Spells.TALENTS.WAY_OF_THE_CRANE)
    t.way_of_the_serpent = has_any_spell(adapter, buffs_map, Spells.TALENTS.WAY_OF_THE_SERPENT)
    t.emperors_elixir = has_any_spell(adapter, buffs_map, Spells.TALENTS.EMPERORS_ELIXIR)
    t.tranquil_tea = has_any_spell(adapter, buffs_map, Spells.TALENTS.TRANQUIL_TEA)
    t.energizing_brew = has_any_spell(adapter, buffs_map, Spells.TALENTS.ENERGIZING_BREW)
    t.refreshment = has_any_spell(adapter, buffs_map, Spells.TALENTS.REFRESHMENT)
    t.secret_infusion = has_any_spell(adapter, buffs_map, Spells.TALENTS.SECRET_INFUSION)
    t.dancing_mists = has_any_spell(adapter, buffs_map, Spells.TALENTS.DANCING_MISTS)
    t.burst_of_life = has_any_spell(adapter, buffs_map, Spells.TALENTS.BURST_OF_LIFE)
    t.chrysalis = has_any_spell(adapter, buffs_map, Spells.TALENTS.CHRYSALIS)
    t.mists_of_life = has_any_spell(adapter, buffs_map, Spells.TALENTS.MISTS_OF_LIFE)
    t.celestial_conduit = has_any_spell(adapter, buffs_map, Spells.TALENTS.CELESTIAL_CONDUIT)
    t.unity_within = has_any_spell(adapter, buffs_map, Spells.TALENTS.UNITY_WITHIN)
    t.heart_of_the_jade_serpent = has_any_spell(adapter, buffs_map, Spells.TALENTS.HEART_OF_THE_JADE_SERPENT)
    t.flight_of_the_red_crane = has_any_spell(adapter, buffs_map, Spells.TALENTS.FLIGHT_OF_THE_RED_CRANE)
    t.strength_of_the_black_ox = has_any_spell(adapter, buffs_map, Spells.TALENTS.STRENGTH_OF_THE_BLACK_OX)
    t.courage_of_the_white_tiger = has_any_spell(adapter, buffs_map, Spells.TALENTS.COURAGE_OF_THE_WHITE_TIGER)
    t.jade_sanctuary = has_any_spell(adapter, buffs_map, Spells.TALENTS.JADE_SANCTUARY)
    t.aspect_of_harmony = has_any_spell(adapter, buffs_map, Spells.TALENTS.ASPECT_OF_HARMONY)
    t.purified_spirit = has_any_spell(adapter, buffs_map, Spells.TALENTS.PURIFIED_SPIRIT)
    t.coalescence = has_any_spell(adapter, buffs_map, Spells.TALENTS.COALESCENCE)
    t.harmonic_surge = has_any_spell(adapter, buffs_map, Spells.TALENTS.HARMONIC_SURGE)
    t.overwhelming_force = has_any_spell(adapter, buffs_map, Spells.TALENTS.OVERWHELMING_FORCE)
    t.endless_draught = has_any_spell(adapter, buffs_map, Spells.TALENTS.ENDLESS_DRAUGHT)
    t.mantra_of_purity = has_any_spell(adapter, buffs_map, Spells.TALENTS.MANTRA_OF_PURITY)
    t.clarity_of_purpose = has_any_spell(adapter, buffs_map, Spells.TALENTS.CLARITY_OF_PURPOSE)
  end

  -- Hero Tree scoring (allows clean detection even if only subset of nodes visible)
  local conduit_hits = 0
  if t.celestial_conduit then conduit_hits = conduit_hits + 2 end
  if t.unity_within then conduit_hits = conduit_hits + 1 end
  if t.heart_of_the_jade_serpent then conduit_hits = conduit_hits + 1 end
  if t.flight_of_the_red_crane then conduit_hits = conduit_hits + 1 end
  if t.strength_of_the_black_ox then conduit_hits = conduit_hits + 1 end
  if t.courage_of_the_white_tiger then conduit_hits = conduit_hits + 1 end
  if t.jade_sanctuary then conduit_hits = conduit_hits + 1 end

  local moh_hits = 0
  if t.aspect_of_harmony then moh_hits = moh_hits + 2 end
  if t.purified_spirit then moh_hits = moh_hits + 1 end
  if t.coalescence then moh_hits = moh_hits + 1 end
  if t.harmonic_surge then moh_hits = moh_hits + 1 end
  if t.overwhelming_force then moh_hits = moh_hits + 1 end
  if t.endless_draught then moh_hits = moh_hits + 1 end
  if t.mantra_of_purity then moh_hits = moh_hits + 1 end
  if t.clarity_of_purpose then moh_hits = moh_hits + 1 end

  local hero_tree = "none"
  if conduit_hits > 0 and conduit_hits >= moh_hits then
    hero_tree = "conduit_of_the_celestials"
  elseif moh_hits > 0 and moh_hits > conduit_hits then
    hero_tree = "master_of_harmony"
  end

  -- Apex classification: Spiritfont (typical Raid) vs Apexless (common M+)
  local apex_mode = "apexless"
  if t.spiritfont then
    apex_mode = "spiritfont"
  end

  local tier_set = detect_tier_set(adapter, buffs_map, cfg, s3_active)

  local result = {
    talents = t,
    hero_tree = hero_tree,
    hero_tree_scores = {
      conduit_of_the_celestials = conduit_hits,
      master_of_harmony = moh_hits,
    },
    has_spiritfont = t.spiritfont == true,
    apex_mode = apex_mode,
    tier_set = tier_set,
    dispel_capabilities = Spells.get_dispel_capabilities(t.improved_detox),
    season3_active = s3_active,
    cache_ttl_sec = M.CACHE_TTL_SEC,
  }

  -- Populate cache when combat_state exposes set_talent_cache
  if type(combat_state) == "table" or type(combat_state) == "userdata" then
    pcall(_invoke3, combat_state, "set_talent_cache", cache_key, result, M.CACHE_TTL_SEC)
  end

  return result
end

return M
