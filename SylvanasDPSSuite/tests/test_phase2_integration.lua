--[[ SylvanasDPSSuite — tests/test_phase2_integration.lua
     Phase 2 (v1.0.1 -> v1.1.0) independent QA & adversarial integration suite:
     P2-QA-01 through P2-QA-12 covering multi-spec isolation, Contract v2,
     Caustic Spatter routing, Midnight tier sets, APLEngine target_if/cycle_targets,
     NaN/inf/hostile API resilience, capability caching & resource costs,
     pure-data Replay, long-session cache bounds, UI v1.1.0 sync & failure honesty,
     Recommend-Only safety invariants, and static codebase/cycle/compat scans. ]]

local T              = require("tests/test_framework")
local MockAdapter    = require("tests/mock_adapter")
local Util           = require("core/util")
local Config         = require("core/config")
local ClassReg       = require("core/class_registry")
local APIAdapter     = require("core/api_adapter")
local RuntimeManager = require("core/runtime_manager")
local CombatState    = require("engine/combat_state")
local TargetEval     = require("engine/target_eval")
local ResPred        = require("engine/resource_pred")
local CooldownMgr    = require("engine/cooldown_mgr")
local Defensive      = require("engine/defensive_engine")
local Interrupt      = require("engine/interrupt_engine")
local RotationEngine = require("engine/rotation_engine")
local APLEngine      = require("engine/apl_engine")
local Telemetry      = require("telemetry/telemetry")
local Replay         = require("telemetry/replay")
local Assassination  = require("specs/rogue/assassination")
local SpecTemplate   = require("specs/_template/spec_template")
local AstroUI        = require("ui/astro_ui")
local Panels         = require("ui/panels")
local HUD            = require("ui/hud")
local ControlPanel   = require("ui/control_panel")

local function count_keys(t)
  local n = 0
  if type(t) == "table" then
    for _ in pairs(t) do n = n + 1 end
  end
  return n
end

local function make_assa_env(opts)
  opts = opts or {}
  local player = opts.player or MockAdapter.make_unit({
    is_player = true, in_combat = (opts.in_combat ~= false),
    powers = opts.powers or { [3] = 80, [4] = 5 },
    max_powers = opts.max_powers or { [3] = 100, [4] = 7 },
    buffs = opts.buffs or {
      { buff_id = 32645, expire_time = 105, duration = 6, count = 1 },
      { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
    },
  })
  local objects = { player }
  if opts.enemies then
    for i = 1, #opts.enemies do
      objects[#objects + 1] = opts.enemies[i]
    end
  end
  if opts.target then
    player._target = opts.target
  elseif opts.enemies and opts.enemies[1] then
    player._target = opts.enemies[1]
  end
  local adapter = MockAdapter.new({
    now = opts.now or 100,
    player = player,
    objects = objects,
    learned = opts.learned or MockAdapter.default_assa_learned(),
    cooldowns = opts.cooldowns or {},
    spell_costs = opts.spell_costs or {},
  })
  local rt = RuntimeManager.new(adapter, opts.cfg)
  return adapter, rt, player
end

local function with_restored(restore_fn, fn)
  local ok, err = pcall(fn)
  restore_fn()
  if not ok then
    error(err, 0)
  end
end

local function strip_lua_code(src, keep_strings)
  local out = {}
  local i = 1
  local n = #src
  while i <= n do
    local c = src:sub(i, i)
    if src:sub(i, i + 1) == "--" then
      local eq = src:match("^%-%-%[(=*)%[", i)
      if eq ~= nil then
        local close = "]" .. eq .. "]"
        local _, e = src:find(close, i + 4 + #eq, true)
        if not e then break end
        local seg = src:sub(i, e)
        out[#out + 1] = seg:gsub("[^\n]", "")
        i = e + 1
      else
        local e = src:find("\n", i, true)
        if not e then break end
        out[#out + 1] = "\n"
        i = e + 1
      end
    elseif c == "[" then
      local eq = src:match("^%[(=*)%[", i)
      if eq ~= nil then
        local close = "]" .. eq .. "]"
        local _, e = src:find(close, i + 2 + #eq, true)
        if not e then break end
        local seg = src:sub(i, e)
        out[#out + 1] = keep_strings and seg or seg:gsub("[^\n]", "")
        i = e + 1
      else
        out[#out + 1] = c
        i = i + 1
      end
    elseif c == '"' or c == "'" then
      local j = i + 1
      while j <= n do
        local ch = src:sub(j, j)
        if ch == "\\" then
          j = j + 2
        elseif ch == c then
          j = j + 1
          break
        else
          j = j + 1
        end
      end
      local seg = src:sub(i, math.min(j - 1, n))
      out[#out + 1] = keep_strings and seg or seg:gsub("[^\n]", "")
      i = j
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
  return table.concat(out)
end

local function list_repo_lua_files()
  local files = {}
  local pipe = assert(io.popen("find . -name '*.lua' -not -path './astro_custom_ui/*' | sort", "r"))
  for line in pipe:lines() do
    local rel = line:gsub("^%./", "")
    if rel ~= "" then
      files[#files + 1] = rel
    end
  end
  pipe:close()
  return files
end

T.suite("Phase 2 Independent QA & Adversarial Integration", function()

  -- P2-QA-01: Multi-spec Healer zero-bleed-through
  T.test("P2-QA-01: Multi-spec Healer zero-bleed-through (hooks, mana pred, HTML XSS, v2 kits)", function()
    local rogue_hooks = Assassination.combat_state_hooks
    local healer_cast_seen = 0
    local healer_hooks = {
      stealth_buff_ids = { 900100 },
      dot_snapshots = {
        [900200] = { empowered_buff_ids = { 900101 }, multiplier = 1.25, ttl_sec = 20.0 },
      },
      on_spell_cast = function() healer_cast_seen = healer_cast_seen + 1 end,
    }
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true, class_id = 4, spec_id = 1,
      powers = { [0] = 15000, [3] = 50, [4] = 0 },
      max_powers = { [0] = 100000, [3] = 100, [4] = 7 },
      buffs = { { buff_id = 1784, expire_time = 200, duration = 0, count = 1 } },
    })
    local boss = MockAdapter.make_unit({ name = "Boss", hostile = true, pos = { x = 2, y = 0, z = 0 }, ttd = 90 })
    local adapter = MockAdapter.new({
      now = 100, player = player, objects = { player, boss },
      learned = { [900500] = true, [900600] = true, [900700] = true, [900800] = true },
    })
    local cs = CombatState.new(adapter)
    local cfg = Config.new()

    -- Rogue -> empowers Garrote (703) from Stealth (1784)
    cs:set_spec_hooks(rogue_hooks)
    local snap_r = cs:capture(cfg)
    T.eq(snap_r.player.stealthed, true, "Rogue Stealth 1784 should set stealthed=true")
    cs:on_spell_cast(703, player, boss)
    T.eq(cs:get_dot_pmultiplier(boss, 703, 15), 1.5)
    cs:set_talent_cache("rogue_key", { tree = "deathstalker" }, 10)

    -- Switch to mock Healer: zero Rogue stealth/dot/talent bleed-through
    cs:set_spec_hooks(healer_hooks)
    T.eq(cs:get_talent_cache("rogue_key"), nil, "Switching specs must clear talent cache")
    T.eq(cs:get_dot_pmultiplier(boss, 703, 15), 1.0, "Rogue empowered Garrote must not bleed into Healer")
    local snap_h = cs:capture(cfg)
    T.eq(snap_h.player.stealthed, false, "Rogue Stealth 1784 must not trigger Healer stealth_buff_ids")
    player._buffs = { { buff_id = 900101, expire_time = 200, duration = 10, count = 1 } }
    snap_h = cs:capture(cfg)
    cs:on_spell_cast(900200, player, boss)
    T.eq(healer_cast_seen, 1, "Healer on_spell_cast hook must execute")
    T.eq(cs:get_dot_pmultiplier(boss, 900200, 10), 1.25, "Healer dot snapshot multiplier must apply")

    -- Switch to nil -> neutral empty hooks (zero bleed-through)
    cs:set_spec_hooks(nil)
    T.eq(cs:get_dot_pmultiplier(boss, 900200, 10), 1.0, "nil hooks must clear Healer snapshots")
    cs:on_spell_cast(900200, player, boss)
    T.eq(healer_cast_seen, 1, "nil hooks must clear Healer on_spell_cast hook")
    player._buffs = { { buff_id = 1784, expire_time = 200, duration = 0, count = 1 } }
    T.eq(cs:capture(cfg).player.stealthed, false, "nil hooks must clear stealth_buff_ids completely")

    -- Switch back to Rogue
    cs:set_spec_hooks(rogue_hooks)
    T.eq(cs:capture(cfg).player.stealthed, true, "Switching back to Rogue must restore Rogue stealth IDs")

    -- ResourcePred mana mode & bonus_energy_regen_per_sec
    local rp = ResPred.new()
    local mana_pred = rp:predict(snap_h, { enemies = {} }, cfg, {
      primary_resource = "mana", mana_regen_per_sec = 2500,
    })
    T.eq(mana_pred.primary_resource, "mana")
    T.eq(mana_pred.starvation, true, "15% mana must flag starvation=true in mana mode")
    T.eq(mana_pred.overcap_risk, false)
    T.eq(mana_pred.horizons[10].projected_mana, 40000)

    player._powers[0] = 96000
    local snap_full_mana = cs:capture(cfg)
    local mana_hi = rp:predict(snap_full_mana, { enemies = {} }, cfg, { primary_resource = "mana" })
    T.eq(mana_hi.overcap_risk, true, "96% mana must flag overcap_risk=true in mana mode")
    T.eq(mana_hi.starvation, false)

    local e_pred = rp:predict(snap_full_mana, { enemies = {} }, cfg, {
      primary_resource = "energy", energy_regen_per_sec = 10, bonus_energy_regen_per_sec = 5, has_venomous_wounds = false,
    })
    T.eq(e_pred.regen_per_sec, 15, "bonus_energy_regen_per_sec must add to regen_per_sec")
    T.eq(e_pred.bonus_energy_regen_per_sec, 5)
    local e_nan = rp:predict(snap_full_mana, { enemies = {} }, cfg, {
      primary_resource = "energy", energy_regen_per_sec = 10, bonus_energy_regen_per_sec = 0/0, has_venomous_wounds = false,
    })
    T.eq(e_nan.regen_per_sec, 10, "NaN bonus_energy_regen_per_sec must be ignored")

    -- Telemetry dynamic sorted HTML aura cards escaping XSS & legacy fallback
    local tm_legacy = Telemetry.new(cfg)
    local html_legacy = tm_legacy:export_html()
    T.contains(html_legacy, "Garrote Uptime")
    T.contains(html_legacy, "Rupture Uptime")
    T.contains(html_legacy, "Envenom Uptime")

    local tm_dyn = Telemetry.new(cfg)
    player._buffs = { { buff_id = 900101, expire_time = 200, duration = 10, count = 1 } }
    local snap_dyn = cs:capture(cfg)
    tm_dyn:record_tick(snap_dyn, { action_id = "wait", spell_id = 0, reason_code = "HEAL" }, {
      combat_state = cs,
      targets = { primary = nil },
      telemetry_auras = {
        player_buffs = {
          ["zeta_aura"] = { 900101 },
          ['<script>alert("x")</script>'] = { 900101 },
          ["alpha_aura"] = { 900101 },
        },
      },
    })
    local html_dyn = tm_dyn:export_html()
    T.eq(html_dyn:lower():find("<script>", 1, true), nil, "HTML aura card must escape raw <script> tag")
    T.contains(html_dyn:lower(), "&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;")
    local pos_alpha = html_dyn:find("Alpha Aura Uptime", 1, true)
    local pos_zeta = html_dyn:find("Zeta Aura Uptime", 1, true)
    T.ok(pos_alpha and pos_zeta and pos_alpha < pos_zeta, "Dynamic aura cards must be sorted alphabetically")

    -- Generalized defensive_kit.entries & interrupt_kit.stops
    local de = Defensive.new(adapter)
    local healer_def_kit = {
      entries = {
        {
          action_id = "barkskin_mana", spell_id = 900500, spell_name = "Barkskin",
          damage_type = "magic", incoming_threshold = 10, resource_type = "mana",
          resource_cost = 10000, reason_code = "HEAL_DEF_MAGIC", off_gcd = true,
        },
        {
          action_id = "nature_swift", spell_id = 900600, spell_name = "Swiftmend",
          damage_type = "heal", hp_threshold = 80, resource_type = "mana",
          resource_cost = 5000, reason_code = "HEAL_DEF_HEAL",
        },
      },
    }
    adapter:set_incoming(20000, 0, 20000)
    T.eq(de:is_defensive_spell(900500, healer_def_kit), true)
    T.eq(de:is_defensive_spell(31224, healer_def_kit), false, "Rogue Cloak must not match Healer defensive kit")
    local drec = de:evaluate(snap_dyn, { flags = {} }, cfg, cs, healer_def_kit)
    T.ok(drec ~= nil and drec.action_id == "barkskin_mana" and drec.reason_code == "HEAL_DEF_MAGIC")

    local ie = Interrupt.new(adapter)
    local caster = MockAdapter.make_unit({
      name = "Caster", hostile = true, pos = { x = 3, y = 0, z = 0 },
      is_casting = true, interruptable = true, cast_spell_id = 12345, cast_start = 99, cast_end = 101,
    })
    local int_kit = {
      stops = {
        { action_id = "low_stun", spell_id = 900700, spell_name = "LowStun", category = "stun", priority = 20, range = 6.5, require_stun_backup = false, requires_not_boss = true },
        { action_id = "high_kick", spell_id = 900800, spell_name = "WindShear", category = "kick", priority = 100, range = 10, off_gcd = true, min_mana = 1000 },
      },
    }
    local te = TargetEval.new(adapter)
    adapter:set_objects({ player, caster })
    local tgts = te:evaluate(snap_dyn, cfg)
    local irec = ie:evaluate(snap_dyn, tgts, cfg, cs, int_kit)
    T.ok(irec ~= nil and irec.action_id == "high_kick" and irec.stop_category == "kick", "interrupt_kit.stops must pick highest priority first")
    adapter:set_cooldown(900800, 12)
    local irec2 = ie:evaluate(snap_dyn, tgts, cfg, cs, int_kit)
    T.ok(irec2 ~= nil and irec2.action_id == "low_stun" and irec2.stop_category == "stun", "Fallback stop should fire when primary kick is on CD")
  end)

  -- P2-QA-02: ClassRegistry Contract v2
  T.test("P2-QA-02: ClassRegistry Contract v2 validation, template, unregister, RotationEngine reset", function()
    T.eq(ClassReg.CONTRACT_VERSION, 2)
    T.eq(ClassReg.contract_version(), 2)
    local reg = ClassReg.new()
    T.eq(reg:contract_version(), 2)

    local ad = MockAdapter.new()
    local assa_desc = Assassination.build_descriptor(ad)
    local ok_a, errs_a = ClassReg.validate_spec(assa_desc)
    T.ok(ok_a, "Assassination descriptor must pass Contract v2: " .. table.concat(errs_a, "; "))

    local tmpl_desc = SpecTemplate.build_descriptor(nil)
    local ok_t, errs_t = ClassReg.validate_spec(tmpl_desc)
    T.ok(ok_t, "spec_template descriptor must pass Contract v2: " .. table.concat(errs_t, "; "))

    -- Reject invalid hooks & metadata
    local bad_cases = {
      { name = "non-table", spec = "bad" },
      { name = "id mismatch", spec = { key = "a", id = "b", class_id = 1, spec_id = 1, recommend = function() end } },
      { name = "NaN class_id", spec = { key = "a", class_id = 0/0, spec_id = 1, recommend = function() end } },
      { name = "bad role", spec = { key = "a", class_id = 1, spec_id = 1, role = "tanker", recommend = function() end } },
      { name = "future contract", spec = { key = "a", class_id = 1, spec_id = 1, contract_version = 3, recommend = function() end } },
      { name = "bad combat_state_hooks", spec = { key = "a", class_id = 1, spec_id = 1, combat_state_hooks = 42, recommend = function() end } },
      { name = "bad count_active_bleeds", spec = { key = "a", class_id = 1, spec_id = 1, count_active_bleeds = {}, recommend = function() end } },
      { name = "bad validate_config", spec = { key = "a", class_id = 1, spec_id = 1, validate_config = true, recommend = function() end } },
      { name = "bad config_defaults", spec = { key = "a", class_id = 1, spec_id = 1, config_defaults = "x", recommend = function() end } },
      { name = "bad watched_cooldowns", spec = { key = "a", class_id = 1, spec_id = 1, watched_cooldowns = 123, recommend = function() end } },
      { name = "bad has_venomous_wounds", spec = { key = "a", class_id = 1, spec_id = 1, has_venomous_wounds = "yes", recommend = function() end } },
    }
    for i = 1, #bad_cases do
      local ok_b, errs_b = reg:validate_spec(bad_cases[i].spec)
      T.eq(ok_b, false, "validate_spec must reject " .. bad_cases[i].name)
      T.gt(#errs_b, 0)
    end

    reg:register(assa_desc)
    local dummy_spec = { key = "priest_holy", class_id = 5, spec_id = 2, role = "healer", recommend = function() return nil end }
    reg:register(dummy_spec)
    T.ok(reg:resolve(5, 2) ~= nil)
    T.eq(reg:unregister("priest_holy"), true)
    T.eq(reg:active(), nil, "unregistering active spec must clear active()")
    T.eq(reg:unregister("priest_holy"), false)
    T.eq(reg:unregister(4, 1), true, "unregister by (class_id, spec_id) must succeed")
    T.eq(reg:resolve(4, 1), nil)

    -- RotationEngine resets combat_state:set_spec_hooks(nil) on UNSUPPORTED_SPEC
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true, class_id = 4, spec_id = 1,
      buffs = { { buff_id = 1784, expire_time = 200, duration = 0, count = 1 } },
    })
    local ad2 = MockAdapter.new({ now = 100, player = player, objects = { player }, learned = MockAdapter.default_assa_learned() })
    local rt = RuntimeManager.new(ad2)
    rt:tick()
    T.eq(rt.last_snap.player.stealthed, true)
    -- Switch to unregistered class/spec
    player._class_id = 99
    player._spec_id = 99
    local rec_unsup = rt:tick()
    T.eq(rec_unsup.reason_code, "UNSUPPORTED_SPEC")
    T.eq(#rt.combat_state._stealth_buff_ids, 0, "UNSUPPORTED_SPEC must reset stealth_buff_ids to empty")
    T.eq(count_keys(rt.combat_state._dot_snapshots), 0, "UNSUPPORTED_SPEC must reset dot_snapshots to empty")
    T.eq(rt.combat_state:capture(rt.config).player.stealthed, false)
  end)

  -- P2-QA-03: Caustic Spatter AoE target routing
  T.test("P2-QA-03: Caustic Spatter apply/anchor/re-anchor, Kingsbane routing, toggle off, CT max Rupture", function()
    local base_cd = { [360194] = 60, [385627] = 30, [1856] = 90, [5938] = 10, [703] = 5, [381623] = 30 }
    local base_buffs = {
      { buff_id = 32645, expire_time = 100.5, duration = 6, count = 1 },
      { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
    }
    -- 1) No carrier -> apply on highest-HP healthy enemy (not low-TTD mob, not lower-HP mob)
    local add_dying = MockAdapter.make_unit({
      name = "DyingBig", hostile = true, hp = 900000, max_hp = 900000, pos = { x = 2, y = 0, z = 0 }, ttd = 3,
      debuffs = { { buff_id = 703, expire_time = 115, duration = 18, count = 1 }, { buff_id = 1943, expire_time = 120, duration = 24, count = 1 }, { buff_id = 457129, expire_time = 150, duration = 60, count = 2 } },
    })
    local add_low = MockAdapter.make_unit({
      name = "HealthyLow", hostile = true, hp = 200000, max_hp = 200000, pos = { x = 2, y = 1, z = 0 }, ttd = 30,
      debuffs = { { buff_id = 703, expire_time = 115, duration = 18, count = 1 }, { buff_id = 1943, expire_time = 120, duration = 24, count = 1 }, { buff_id = 457129, expire_time = 150, duration = 60, count = 2 } },
    })
    local add_high = MockAdapter.make_unit({
      name = "HealthyHigh", hostile = true, hp = 500000, max_hp = 500000, pos = { x = 2, y = -1, z = 0 }, ttd = 30,
      debuffs = { { buff_id = 703, expire_time = 115, duration = 18, count = 1 }, { buff_id = 1943, expire_time = 120, duration = 24, count = 1 }, { buff_id = 457129, expire_time = 150, duration = 60, count = 2 } },
    })
    local _, rt1 = make_assa_env({
      enemies = { add_dying, add_low, add_high }, target = add_low,
      powers = { [3] = 80, [4] = 5 }, buffs = base_buffs, cooldowns = base_cd,
    })
    local rec1 = rt1:tick()
    T.eq(rec1.spell_id, 32645)
    T.eq(rec1.reason_code, "ASSA_SPEND_ENVENOM_CAUSTIC_APPLY")
    T.eq(rec1.target_name, "HealthyHigh", "Must apply Caustic Spatter to highest-HP healthy enemy")

    -- 2) Anchor on existing 421976 carrier when TTD >= 4s
    add_low._debuffs[#add_low._debuffs + 1] = { buff_id = 421976, expire_time = 108, duration = 10, count = 1 }
    local _, rt2 = make_assa_env({
      enemies = { add_low, add_high }, target = add_high,
      powers = { [3] = 80, [4] = 5 }, buffs = base_buffs, cooldowns = base_cd,
    })
    local rec2 = rt2:tick()
    T.eq(rec2.reason_code, "ASSA_SPEND_ENVENOM_CAUSTIC_ANCHOR")
    T.eq(rec2.target_name, "HealthyLow", "Must anchor Envenom on existing Caustic Spatter carrier")

    -- 3) Re-anchor away when carrier TTD < 4s
    add_low._ttd = 2.5
    local _, rt3 = make_assa_env({
      enemies = { add_low, add_high }, target = add_low,
      powers = { [3] = 80, [4] = 5 }, buffs = base_buffs, cooldowns = base_cd,
    })
    local rec3 = rt3:tick()
    T.eq(rec3.reason_code, "ASSA_SPEND_ENVENOM_CAUSTIC_APPLY")
    T.eq(rec3.target_name, "HealthyHigh", "Must re-anchor away from dying carrier (TTD < 4s)")

    -- 4) Kingsbane AoE Caustic Spatter routing
    add_low._ttd = 30
    local _, rt4 = make_assa_env({
      enemies = { add_low, add_high }, target = add_high,
      powers = { [3] = 80, [4] = 2 },
      buffs = {
        { buff_id = 32645, expire_time = 105, duration = 6, count = 1 },
        { buff_id = 394080, expire_time = 110, duration = 20, count = 20 }, -- Scent of Blood gate met
        { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
        { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 },
        { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
      },
      cooldowns = { [360194] = 80, [385627] = 0, [1856] = 90, [5938] = 10, [703] = 5 },
    })
    local rec4 = rt4:tick()
    T.eq(rec4.action_id, "kingsbane")
    T.eq(rec4.reason_code, "ASSA_CD_KINGSBANE_CAUSTIC_ANCHOR")
    T.eq(rec4.target_name, "HealthyLow", "Kingsbane must route onto Caustic Spatter anchor in AoE")

    -- 5) causticSpatterRouting = false disables routing (stays on primary)
    local _, rt5 = make_assa_env({
      enemies = { add_low, add_high }, target = add_high,
      powers = { [3] = 80, [4] = 5 }, buffs = base_buffs, cooldowns = base_cd,
      cfg = { specs = { rogue_assassination = { causticSpatterRouting = false } } },
    })
    local rec5 = rt5:tick()
    T.eq(rec5.spell_id, 32645)
    T.eq(rec5.target_name, "HealthyHigh", "causticSpatterRouting=false must keep Envenom on primary")
    T.eq(rec5.caustic_spatter_target, nil)

    -- 6) crimson_tempest,target_if=max:dot.rupture.remains
    local ct_short = MockAdapter.make_unit({
      name = "ShortRupt", hostile = true, pos = { x = 2, y = 0, z = 0 }, ttd = 40,
      debuffs = { { buff_id = 703, expire_time = 115, duration = 18, count = 1 }, { buff_id = 1943, expire_time = 106, duration = 24, count = 1 }, { buff_id = 457129, expire_time = 150, duration = 60, count = 2 } },
    })
    local ct_long = MockAdapter.make_unit({
      name = "LongRupt", hostile = true, pos = { x = 2, y = 1, z = 0 }, ttd = 40,
      debuffs = { { buff_id = 703, expire_time = 115, duration = 18, count = 1 }, { buff_id = 1943, expire_time = 122, duration = 24, count = 1 }, { buff_id = 457129, expire_time = 150, duration = 60, count = 2 } },
    })
    local ct_missing = MockAdapter.make_unit({
      name = "NoDots", hostile = true, pos = { x = 2, y = -1, z = 0 }, ttd = 40,
      debuffs = { { buff_id = 457129, expire_time = 150, duration = 60, count = 2 } },
    })
    local _, rt6 = make_assa_env({
      enemies = { ct_short, ct_long, ct_missing }, target = ct_short,
      powers = { [3] = 80, [4] = 2 }, buffs = base_buffs, cooldowns = base_cd,
    })
    local rec6 = rt6:tick()
    T.eq(rec6.action_id, "crimson_tempest")
    T.eq(rec6.target_name, "LongRupt", "Crimson Tempest must target enemy with max dot.rupture.remains")
    T.ok(rec6.apl_parity ~= nil and rec6.apl_parity.action == "crimson_tempest")
    T.eq(rec6.apl_parity.target_name, "LongRupt", "APL target_if=max:dot.rupture.remains must agree on LongRupt")
  end)

  -- P2-QA-04: Midnight tier-set detection & behavior
  T.test("P2-QA-04: Midnight tier-set precedence, 0-cost/invalid override, Garrote 35 vs 45, mid2_2pc", function()
    local Talents = require("specs/rogue/talents_rogue")
    local Spells = require("specs/rogue/spells_rogue")
    local boss = MockAdapter.make_unit({
      name = "Boss", hostile = true, is_boss = true, pos = { x = 2, y = 0, z = 0 }, ttd = 90,
      debuffs = { { buff_id = 1943, expire_time = 125, duration = 24, count = 1 }, { buff_id = 457129, expire_time = 150, duration = 60, count = 2 } },
    })
    -- Priority: none (no passive, no cost)
    local ad_none, rt_none = make_assa_env({ enemies = { boss }, target = boss, powers = { [3] = 38, [4] = 2 } })
    local snap_n = rt_none.combat_state:capture(rt_none.config)
    local t_none = Talents.detect(rt_none.combat_state, snap_n, rt_none.config, ad_none)
    T.eq(t_none.tier_set.source, "none")
    T.eq(t_none.garrote_energy_cost, 45)

    -- Bogus 0 Garrote cost must be ignored
    ad_none:set_spell_cost(Spells.SPELLS.GARROTE[1], 0, 3)
    rt_none.combat_state:invalidate_talent_cache()
    local t_zero = Talents.detect(rt_none.combat_state, snap_n, rt_none.config, ad_none)
    T.eq(t_zero.tier_set.source, "none", "Bogus 0 Garrote cost must NOT infer mid1_4pc")
    T.eq(t_zero.garrote_energy_cost, 45)

    -- Garrote cost inference (35 -> mid1_4pc)
    ad_none:set_spell_cost(Spells.SPELLS.GARROTE[1], 35, 3)
    rt_none.combat_state:invalidate_talent_cache()
    local t_inf = Talents.detect(rt_none.combat_state, snap_n, rt_none.config, ad_none)
    T.eq(t_inf.tier_set.source, "garrote_cost_inference")
    T.eq(t_inf.tier_set.mid1_4pc, true)
    T.eq(t_inf.garrote_energy_cost, 35)

    -- Passive aura beats cost inference
    ad_none._learned[Spells.TIER_SETS.MID2_2PC] = true
    rt_none.combat_state:invalidate_talent_cache()
    local t_aura = Talents.detect(rt_none.combat_state, snap_n, rt_none.config, ad_none)
    T.eq(t_aura.tier_set.source, "passive_aura")
    T.eq(t_aura.tier_set.mid2_2pc, true)

    -- Explicit override beats passive aura
    local cfg_ov = Config.new({ specs = { rogue_assassination = { tierSetOverride = "mid1_2pc" } } })
    local t_ov = Talents.detect(rt_none.combat_state, snap_n, cfg_ov, ad_none)
    T.eq(t_ov.tier_set.source, "override")
    T.eq(t_ov.tier_set.mid1_2pc, true)
    T.eq(t_ov.tier_set.mid1_4pc, false)
    T.eq(t_ov.tier_set.mid2_2pc, false)

    -- Invalid runtime override falls back to "auto"
    local cfg_bad = Config.new({ specs = { rogue_assassination = { tierSetOverride = "bogus_tier" } } })
    local t_bad = Talents.detect(rt_none.combat_state, snap_n, cfg_bad, ad_none)
    T.eq(t_bad.tier_set.source, "passive_aura", "Invalid runtime override must fall back to auto")

    -- Garrote Energy gating: 38 Energy fires Garrote with mid1_4pc (35), waits without (45)
    local _, rt_g45 = make_assa_env({
      enemies = { boss }, target = boss, powers = { [3] = 38, [4] = 2 },
      cooldowns = { [360194] = 60, [385627] = 30, [1856] = 90, [381623] = 30 },
      cfg = { specs = { rogue_assassination = { tierSetOverride = "none" } } },
    })
    local rec_45 = rt_g45:tick()
    T.neq(rec_45.action_id, "garrote", "At 38 Energy without mid1_4pc (cost 45), Garrote must not fire")
    T.ok(type(rec_45.tier_set) == "table" and rec_45.tier_set.source == "override", "rec.tier_set must be attached")

    local _, rt_g35 = make_assa_env({
      enemies = { boss }, target = boss, powers = { [3] = 38, [4] = 2 },
      cooldowns = { [360194] = 60, [385627] = 30, [1856] = 90, [381623] = 30 },
      cfg = { specs = { rogue_assassination = { tierSetOverride = "mid1_4pc" } } },
    })
    local rec_35 = rt_g35:tick()
    T.eq(rec_35.action_id, "garrote", "At 38 Energy with mid1_4pc (cost 35), Garrote must fire")
    T.eq(rec_35.tier_set.mid1_4pc, true)

    -- mid2_2pc Envenom chain window awareness (1.4s rem chains under mid2_2pc >=1.5s, pools under none w/ 1.2s window)
    boss._debuffs = {
      { buff_id = 703, expire_time = 115, duration = 18, count = 1 },
      { buff_id = 1943, expire_time = 125, duration = 24, count = 1 },
      { buff_id = 457129, expire_time = 150, duration = 60, count = 2 },
    }
    local env_buffs_14 = {
      { buff_id = 32645, expire_time = 101.4, duration = 6, count = 1 },
      { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
    }
    local _, rt_m2_no = make_assa_env({
      enemies = { boss }, target = boss, powers = { [3] = 50, [4] = 5 }, buffs = env_buffs_14,
      cooldowns = { [360194] = 60, [385627] = 30, [1856] = 90, [5938] = 10 },
      cfg = { specs = { rogue_assassination = { tierSetOverride = "none", envenomChainWindowSec = 1.2 } } },
    })
    T.eq(rt_m2_no:tick().action_id, "pool_energy", "At 1.4s rem without mid2_2pc (1.2s window), should pool")

    local _, rt_m2_yes = make_assa_env({
      enemies = { boss }, target = boss, powers = { [3] = 50, [4] = 5 }, buffs = env_buffs_14,
      cooldowns = { [360194] = 60, [385627] = 30, [1856] = 90, [5938] = 10 },
      cfg = { specs = { rogue_assassination = { tierSetOverride = "mid2_2pc", envenomChainWindowSec = 1.2 } } },
    })
    local rec_m2 = rt_m2_yes:tick()
    T.eq(rec_m2.action_id, "envenom_chain", "At 1.4s rem with mid2_2pc (eff 1.5s window), should chain Envenom")
    T.eq(rec_m2.tier_set.mid2_2pc, true)

    -- mid2_2pc active flag at >= 1.5s Envenom rem
    local env_buffs_25 = {
      { buff_id = 32645, expire_time = 102.5, duration = 6, count = 1 },
      { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
    }
    local _, rt_m2_act = make_assa_env({
      enemies = { boss }, target = boss, powers = { [3] = 50, [4] = 5 }, buffs = env_buffs_25,
      cooldowns = { [360194] = 60, [385627] = 30, [1856] = 90, [5938] = 10 },
      cfg = { specs = { rogue_assassination = { tierSetOverride = "mid2_2pc" } } },
    })
    T.eq(rt_m2_act:tick().mid2_2pc_active, true, "mid2_2pc_active must be true when Envenom >= 1.5s")
  end)

  -- P2-QA-05: APLEngine target_if, cycle_targets, error restore, reset, Assassination tokens
  T.test("P2-QA-05: APLEngine target_if/cycle_targets, error restore, reset, Assassination tokens", function()
    local enemies = {
      { name = "A", score = 10, flag = 0 },
      { name = "B", score = 50, flag = 1 },
      { name = "C", score = 5,  flag = 1 },
    }
    local resolver = function(ident, ctx)
      local t = ctx._eval_target
      if ident == "score" then return t and t.score or 0, true end
      if ident == "flag" then return t and t.flag or 0, true end
      return 0, false
    end
    local ev = APLEngine.new_evaluator(resolver)

    local hit_max = ev:run(APLEngine.parse_apl({ "actions=act,target_if=max:score" }), { enemies = enemies })
    T.eq(hit_max.target.name, "B")
    local hit_min = ev:run(APLEngine.parse_apl({ "actions=act,target_if=min:score" }), { enemies = enemies })
    T.eq(hit_min.target.name, "C")
    local hit_first = ev:run(APLEngine.parse_apl({ "actions=act,target_if=first:flag" }), { enemies = enemies })
    T.eq(hit_first.target.name, "B")
    local hit_cyc = ev:run(APLEngine.parse_apl({ "actions=act,cycle_targets=1,if=score=5" }), { enemies = enemies })
    T.eq(hit_cyc.target.name, "C")

    -- Invalid target_if operator must be reported
    ev:run(APLEngine.parse_apl({ "actions=act,target_if=median:score" }), { enemies = enemies })
    T.gt(#ev:unsupported_list(), 0, "Invalid target_if=median must be recorded as unsupported")

    -- _eval_target and _current_action restored on thrown error
    local ctx = { enemies = enemies, _eval_target = "SENTINEL_T", _current_action = "SENTINEL_A" }
    local ok_err = pcall(function()
      ev:run(APLEngine.parse_apl({ "actions=act,target_if=max:score" }), ctx, function()
        error("boom inside ready fn")
      end)
    end)
    T.eq(ok_err, false)
    T.eq(ctx._eval_target, "SENTINEL_T", "_eval_target must be restored after thrown error")
    T.eq(ctx._current_action, "SENTINEL_A", "_current_action must be restored after thrown error")

    -- ev:reset() clears vars, defaults, taints, unsupported
    ev:run(APLEngine.parse_apl({ "actions=variable,name=x,default=7,value=9" }), {})
    ev:record_unsupported("tok", "why")
    ev:reset()
    T.eq(count_keys(ev._vars), 0)
    T.eq(count_keys(ev._var_defaults), 0)
    T.eq(count_keys(ev._var_tainted), 0)
    T.eq(#ev:unsupported_list(), 0)

    -- Verify Assassination APL_RESOLVERS tokens by reloading with probe APL lines
    local probe_tokens = {
      "dot.caustic_spatter.ticking=1",
      "dot.caustic_spatter.up=1",
      "dot.caustic_spatter.remains=8",
      "active_dot.caustic_spatter=1",
      "dot.kingsbane.ticking=1",
      "dot.kingsbane.up=1",
      "dot.kingsbane.remains=10",
      "debuff.deathmark.up=1",
      "buff.lingering_darkness.up=1",
      "cooldown.deathmark.ready=1",
      "set_bonus.mid1_2pc=0",
      "set_bonus.mid1_4pc=0",
      "set_bonus.mid2_2pc=1",
      "set_bonus.mid2_4pc=0",
      "set_bonus.midnight_season_1_2pc=0",
      "set_bonus.midnight_season_1_4pc=0",
      "set_bonus.midnight_season_2_2pc=1",
      "set_bonus.midnight_season_2_4pc=0",
    }
    local orig_apl = package.loaded["data/apl_rogue_assassination"]
    local orig_assa = package.loaded["specs/rogue/assassination"]
    local probe_hit, probe_unsup
    with_restored(function()
      package.loaded["data/apl_rogue_assassination"] = orig_apl
      package.loaded["specs/rogue/assassination"] = orig_assa
    end, function()
      package.loaded["data/apl_rogue_assassination"] = {
        "actions=probe_ok,if=" .. table.concat(probe_tokens, "&"),
      }
      package.loaded["specs/rogue/assassination"] = nil
      local ProbeAssa = require("specs/rogue/assassination")
      local boss = MockAdapter.make_unit({
        name = "Boss", hostile = true, is_boss = true, pos = { x = 2, y = 0, z = 0 }, ttd = 90,
        debuffs = {
          { buff_id = 421976, expire_time = 108, duration = 10, count = 1 },
          { buff_id = 385627, expire_time = 110, duration = 14, count = 1 },
          { buff_id = 360194, expire_time = 112, duration = 16, count = 1 },
        },
      })
      local player = MockAdapter.make_unit({
        is_player = true, in_combat = true, powers = { [3] = 80, [4] = 5 }, max_powers = { [3] = 100, [4] = 7 },
        buffs = { { buff_id = 457273, expire_time = 108, duration = 10, count = 1 } },
      })
      player._target = boss
      local ad = MockAdapter.new({ now = 100, player = player, objects = { player, boss }, learned = MockAdapter.default_assa_learned() })
      local cs = CombatState.new(ad)
      local te = TargetEval.new(ad)
      local rp = ResPred.new()
      local cm = CooldownMgr.new(ad)
      local cfg = Config.new({ specs = { rogue_assassination = { tierSetOverride = "mid2_2pc" } } })
      local snap = cs:capture(cfg)
      local tgts = te:evaluate(snap, cfg)
      local cds = cm:evaluate(snap, tgts, cfg, ProbeAssa.watched_cooldowns())
      local _, diag = ProbeAssa.recommend({
        adapter = ad, config = cfg, snap = snap, combat_state = cs, targets = tgts,
        res_pred = rp:predict(snap, tgts, cfg, {}), cooldowns = cds,
        movement = { in_melee = true, in_los = true }, encounter = { flags = {} }, prediction = {},
      })
      probe_hit = diag.apl_parity
      probe_unsup = diag.unsupported_expressions
    end)
    T.ok(probe_hit ~= nil and probe_hit.action == "probe_ok", "All Phase 2 Assassination APL tokens must resolve cleanly")
    T.eq(#probe_unsup, 0, "Zero unsupported expressions expected for mapped Phase 2 tokens")

    -- Honest defect check (engine/apl_engine.lua:647-648): NaN first candidate must not poison target_if=max
    local nan_enemies = { { name = "NaN_Mob", score = 0/0 }, { name = "Real_Mob", score = 50 } }
    local nan_hit = ev:run(APLEngine.parse_apl({ "actions=act,target_if=max:score" }), { enemies = nan_enemies })
    T.ok(nan_hit ~= nil and nan_hit.target.name == "Real_Mob",
      "DEFECT engine/apl_engine.lua:647-648: target_if=max selected NaN_Mob instead of Real_Mob")
  end)

  -- P2-QA-06: Malformed NaN / +inf / -inf / throwing API resilience
  T.test("P2-QA-06: NaN/inf/throwing API resilience across Util, APIAdapter, CombatState, TargetEval", function()
    local nan = 0/0
    local inf = math.huge
    local ninf = -math.huge

    T.eq(Util.safe_num(nan, 7), 7)
    T.eq(Util.safe_num(inf, 7), 7)
    T.eq(Util.safe_num(ninf, 7), 7)
    T.eq(Util.safe_num(nil), 0)
    T.eq(Util.safe_num("42", 9), 9)
    T.eq(Util.safe_num(42, 9), 42)

    local hostile = setmetatable({}, {
      __index = function() error("hostile __index") end,
    })
    T.eq(Util.safe_method(hostile, "foo", "fb"), "fb")
    T.eq(Util.safe_method1(hostile, "foo", 1, "fb"), "fb")
    local tricky = {
      ret_false = function() return false end,
      ret_nil = function() return nil end,
      ret_false1 = function(_, _a) return false end,
      boom = function() error("boom") end,
      not_fn = 123,
    }
    T.eq(Util.safe_method(tricky, "ret_false", true), false, "safe_method must preserve false return")
    T.eq(Util.safe_method(tricky, "ret_nil", "fb"), nil, "safe_method must preserve nil return")
    T.eq(Util.safe_method1(tricky, "ret_false1", 1, true), false, "safe_method1 must preserve false return")
    T.eq(Util.safe_method(tricky, "boom", "fb"), "fb")
    T.eq(Util.safe_method(tricky, "not_fn", "fb"), "fb")

    -- APIAdapter GCD [0.5, 5.0], ping [0, 5000], CD >= 0
    local orig_core = _G.core
    with_restored(function() _G.core = orig_core end, function()
      local ping_val = nan
      local cd_val = -5
      _G.core = {
        time = function() return 100 end,
        get_ping = function() return ping_val end,
        spell_book = { get_spell_cooldown = function() return cd_val end, get_global_cooldown = function() return 0.1 end },
      }
      local live = APIAdapter.create_live()
      T.eq(live:get_ping_ms(), 0)
      ping_val = 99999; T.eq(live:get_ping_ms(), 5000)
      ping_val = inf;   T.eq(live:get_ping_ms(), 0)
      ping_val = ninf;  T.eq(live:get_ping_ms(), 0)
      T.eq(live:get_spell_cooldown(703), 0)
      cd_val = nan;  T.eq(live:get_spell_cooldown(703), 0)
      cd_val = inf;  T.eq(live:get_spell_cooldown(703), 0)
      cd_val = ninf; T.eq(live:get_spell_cooldown(703), 0)
      T.eq(live:get_global_cooldown({ gcd = function() return 0.2 end }), 0.5)
      T.eq(live:get_global_cooldown({ gcd = function() return 12.0 end }), 5.0)
      T.eq(live:get_global_cooldown({ gcd = function() return nan end }), 0.5, "NaN me:gcd falls back to spell_book 0.1 clamped to 0.5")
      T.eq(live:get_global_cooldown({ gcd = function() error("boom") end }), 0.5)
    end)

    -- CombatState slow-path fallback on throwing getter & NaN/inf vitals
    local bad_player = MockAdapter.make_unit({ is_player = true, in_combat = true })
    bad_player.get_health = function() return nan end
    bad_player.get_max_health = function() return inf end
    bad_player.get_power = function() error("power boom") end
    local bad_mob = MockAdapter.make_unit({ name = "BadMob", hostile = true, pos = { x = 1e200, y = 0, z = 0 } })
    bad_mob.get_health = function() return nan end
    bad_mob.get_name = function() error("name boom") end
    local nan_mob = MockAdapter.make_unit({ name = "NaNPos", hostile = true, pos = { x = nan, y = 0, z = 0 } })
    local inf_mob = MockAdapter.make_unit({ name = "InfPos", hostile = true, pos = { x = 0, y = inf, z = 0 } })
    local ad = MockAdapter.new({ now = 100, player = bad_player, objects = { bad_player, bad_mob, nan_mob, inf_mob } })
    local cs = CombatState.new(ad)
    local te = TargetEval.new(ad)
    local cfg = Config.new()
    local snap = cs:capture(cfg)
    T.eq(snap.player.hp, 1, "NaN hp must fall back to 1")
    T.eq(snap.player.max_hp, 1, "inf max_hp must fall back to 1")
    T.eq(snap.player.energy, 0, "Throwing get_power must isolate cleanly to 0")
    local tgts = te:evaluate(snap, cfg)
    T.eq(#tgts.enemies, 0, "Overflow/NaN/inf positions must yield dist 999 and be filtered out of max_range")

    -- Honest defect check (core/util.lua:177-186): Util.round must guard +/-inf
    T.eq(Util.round(inf, 1), 0, "DEFECT core/util.lua:177-186: Util.round(+inf) returned inf instead of 0")
    T.eq(Util.round(ninf, 1), 0, "DEFECT core/util.lua:177-186: Util.round(-inf) returned -inf instead of 0")

    -- Honest defect check (engine/combat_state.lua:189-205): empty get_debuffs() must not leak buffs via get_auras()
    local buffed_no_deb = MockAdapter.make_unit({
      name = "BuffedMob", hostile = true,
      buffs = { { buff_id = 99999, buff_name = "EnemyShield", expire_time = 200, duration = 60, count = 1 } },
      debuffs = {},
    })
    local deb_map = cs:index_unit_auras(buffed_no_deb, 100, "debuff", 100000)
    T.eq(deb_map[99999], nil, "DEFECT engine/combat_state.lua:189-205: empty get_debuffs() leaked enemy buff 99999 via get_auras()")
  end)

  -- P2-QA-07: APIAdapter capability cache & new methods
  T.test("P2-QA-07: APIAdapter capability cache, get_spell_resource_cost, equipped items, preflight", function()
    local orig_core = _G.core
    with_restored(function() _G.core = orig_core end, function()
      local t_now = 100.0
      local has_costs = true
      local cost_map = {
        [408] = {
          { cost_type = 3, cost = 25, min_cost = 25 },
          { cost_type = 4, cost = 5, min_cost = 1 },
        },
        [1766] = { { cost_type = 3, cost = 0, min_cost = 0 } },
        [999] = { { cost_type = 3, min_cost = 15 } },
        [888] = { cost_type = 0, cost = 5000 },
      }
      _G.core = {
        time = function() return t_now end,
        spell_book = {
          has_spell = function() return true end,
          get_spell_cooldown = function() return 0 end,
          get_spell_costs = function(sid) return has_costs and cost_map[sid] or nil end,
        },
        object_manager = {
          get_local_player = function()
            return {
              is_valid = function() return true end,
              get_equipped_items = function()
                return {
                  { slot_id = 1, object = { get_item_id = function() return 200001 end } },
                  { slot_id = 13, object = { get_item_id = function() return 200013 end } },
                }
              end,
            }
          end,
          get_all_objects = function() return {} end,
        },
      }
      local live = APIAdapter.create_live()
      local c1 = live:capabilities()
      T.eq(c1.spell_costs, true)
      T.eq(c1.equipped_items, true)
      local d1 = live:degraded_capabilities()
      T.ok(#d1 > 0)

      -- Remove get_spell_costs within 5s TTL -> cached true
      _G.core.spell_book.get_spell_costs = nil
      t_now = 104.0
      T.eq(live:capabilities().spell_costs, true, "capabilities() must stay cached within 5s TTL")
      -- Force refresh invalidates both caps and degraded_capabilities cache
      local c_force = live:capabilities(true)
      T.eq(c_force.spell_costs, false, "capabilities(true) must re-probe immediately")
      local d_force = live:degraded_capabilities()
      local found_sc = false
      for i = 1, #d_force do
        if d_force[i].capability == "spell_costs" then found_sc = true end
      end
      T.eq(found_sc, true, "degraded_capabilities() must invalidate after capabilities(true)")

      -- Backward clock jump invalidates cache
      _G.core.spell_book.get_spell_costs = function(sid) return cost_map[sid] end
      t_now = 50.0
      T.eq(live:capabilities().spell_costs, true, "Backward clock jump must invalidate capability cache")

      -- get_spell_resource_cost multi-resource, 0-cost, min_cost, flat struct, fallback
      T.eq(live:get_spell_resource_cost(408, 3, -1), 25)
      T.eq(live:get_spell_resource_cost(408, 4, -1), 5)
      T.eq(live:get_spell_resource_cost(1766, 3, -1), 0, "0-cost spell must return 0, not fallback")
      T.eq(live:get_spell_resource_cost(999, 3, -1), 15, "min_cost fallback when cost missing")
      T.eq(live:get_spell_resource_cost(888, 0, -1), 5000, "flat single-struct cost table")
      T.eq(live:get_spell_resource_cost(777, 3, 45), 45, "absent spell returns caller fallback")

      -- get_equipped_item_ids primary & slot fallback & nil player
      local eq = live:get_equipped_item_ids(live:get_local_player())
      T.eq(eq[1], 200001)
      T.eq(eq[13], 200013)
      local eq_slot = live:get_equipped_item_ids({
        get_item_at_inventory_slot = function(_, s)
          if s == 14 then return { object = { get_item_id = function() return 300014 end } } end
          return nil
        end,
      })
      T.eq(eq_slot[14], 300014)
      T.eq(count_keys(live:get_equipped_item_ids(nil)), 0)
    end)

    -- RuntimeManager:degraded_capabilities() & enhanced preflight()
    local ad = MockAdapter.new({ now = 100 })
    ad:degrade("spell_costs")
    local rt = RuntimeManager.new(ad)
    local deg = rt:degraded_capabilities()
    T.ok(#deg >= 1)
    local notes, _, report = rt:preflight()
    T.eq(report.contract_version, 2)
    T.eq(report.valid_specs, 1)
    T.eq(report.invalid_specs, 0)
    T.ok(type(report.specs) == "table" and #report.specs == 1 and report.specs[1].valid == true)
    T.ok(type(report.degraded_capabilities) == "table" and #report.degraded_capabilities >= 1)

    -- Honest defect check (core/runtime_manager.lua:181): degraded note must print capability names, not table: 0x...
    local deg_line = nil
    for i = 1, #notes do
      if notes[i]:find("^Degraded capabilities:") then deg_line = notes[i] end
    end
    T.ok(deg_line ~= nil and deg_line:find("spell_costs", 1, true) ~= nil and deg_line:find("table:", 1, true) == nil,
      "DEFECT core/runtime_manager.lua:181: preflight() printed '" .. tostring(deg_line) .. "' instead of capability names")
  end)

  -- P2-QA-08: Pure-data Replay.deserialize_recording
  T.test("P2-QA-08: Replay pure-data round-trip, DoS rejection, replay_recorded_snapshots, traces_equal", function()
    local recs = {
      { t = 100, in_combat = true, energy = 85, cp = 5, max_energy = 100, max_cp = 7, buffs = { { buff_id = 32645, expire_time = 115, duration = 6, count = 1 }, { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 }, { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 }, { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 } }, cooldowns = { [360194] = 0, [385627] = 0 } },
      { t = 101, in_combat = true, energy = 60, cp = 3, cooldowns = { [360194] = 118, [385627] = 0 } },
    }
    local ser = Replay.serialize_recording(recs)
    local parsed, perr = Replay.deserialize_recording(ser)
    T.ok(parsed ~= nil, "round-trip deserialize must succeed: " .. tostring(perr))
    T.eq(#parsed, 2)
    T.eq(parsed[1].energy, 85)

    -- Code / metatable / DoS payloads rejected without executing code
    local bad_payloads = {
      "return ('a'):rep(10000000)",
      "os.exit(1)",
      "while true do end",
      "\27LuaQbytecode",
      "return 123",
      string.rep("{", 40) .. string.rep("}", 40),
    }
    for i = 1, #bad_payloads do
      local v, e = Replay.deserialize_recording(bad_payloads[i])
      T.eq(v, nil, "Bad payload #" .. i .. " must be rejected")
      T.ok(type(e) == "string" and e ~= "")
    end
    local huge = "return {" .. string.rep("1,", 100) .. "}"
    local v_sz = Replay.deserialize_recording(huge, { max_bytes = 20 })
    T.eq(v_sz, nil, "Oversized recording must be rejected")

    local function setup()
      local boss = MockAdapter.make_unit({
        name = "VoidBoss", hostile = true, is_boss = true, pos = { x = 2, y = 0, z = 0 }, ttd = 120,
        debuffs = { { buff_id = 703, expire_time = 125, duration = 18, count = 1 }, { buff_id = 1943, expire_time = 128, duration = 24, count = 1 }, { buff_id = 457129, expire_time = 160, duration = 60, count = 2 } },
      })
      local ad, rt = make_assa_env({ enemies = { boss }, target = boss })
      return { adapter = ad, runtime = rt }
    end

    local r1 = Replay.replay_recorded_snapshots(parsed, setup)
    local r2 = Replay.replay_recorded_snapshots(parsed, setup)
    local same, why = Replay.traces_equal(r1.trace, r2.trace)
    T.ok(same, why)
    T.eq(r1.trace[1].action_id, "deathmark")
    T.eq(r1.trace[2].action_id, "kingsbane")

    -- Deep diff checks
    local diff_extra = Util.deep_copy(r1.trace); diff_extra[1].extra_field = 1
    T.eq(Replay.traces_equal(r1.trace, diff_extra), false)
    local diff_type = Util.deep_copy(r1.trace); diff_type[1].confidence = "high"
    T.eq(Replay.traces_equal(r1.trace, diff_type), false)
    local diff_len = Util.deep_copy(r1.trace); diff_len[2] = nil
    T.eq(Replay.traces_equal(r1.trace, diff_len), false)
  end)

  -- P2-QA-09: Long-session bounded caches & telemetry controls
  T.test("P2-QA-09: Bounded caches (_hp_history<=256, _empowered_dots<=128, talent<=16, racial TTL), telemetry & config", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true,
      buffs = { { buff_id = 1784, expire_time = 500, duration = 0, count = 1 } },
    })
    local ad = MockAdapter.new({ now = 100, player = player, objects = { player }, learned = { [20572] = true } })
    local cs = CombatState.new(ad)
    local te = TargetEval.new(ad)
    local cm = CooldownMgr.new(ad)
    local cfg = Config.new()

    -- Spawn 300 transient mobs within 5s (within 30s TTL) -> hard cap must hold!
    for i = 1, 300 do
      ad:set_time(100 + i * 0.01)
      local m = MockAdapter.make_unit({ name = "Mob" .. i, hostile = true, pos = { x = 2, y = 0, z = 0 }, hp = 50000, max_hp = 100000 })
      ad:set_objects({ player, m })
      local s = cs:capture(cfg)
      te:evaluate(s, cfg)
      cs:on_spell_cast(703, player, m)
    end
    T.ok(count_keys(te._hp_history) <= 256, "_hp_history must stay <= 256 within TTL (got " .. count_keys(te._hp_history) .. ")")
    T.ok(count_keys(cs._empowered_dots) <= 128, "_empowered_dots must stay <= 128 within TTL (got " .. count_keys(cs._empowered_dots) .. ")")

    -- Advance past 30s TTL -> _hp_history prunes to 0
    ad:set_time(200)
    ad:set_objects({ player })
    te:evaluate(cs:capture(cfg), cfg)
    T.eq(count_keys(te._hp_history), 0, "_hp_history must prune to 0 after TTL expiry")

    -- Talent cache cap <= 16, false preservation, backward clock invalidation
    cs:set_talent_cache("flag_false", false, 5.0)
    T.eq(cs:get_talent_cache("flag_false"), false, "Talent cache must preserve boolean false")
    for i = 1, 25 do
      ad:set_time(200 + i * 0.01)
      cs:set_talent_cache("k" .. i, i, 5.0)
    end
    T.ok(count_keys(cs._talent_cache) <= 16, "Talent cache must stay <= 16 (got " .. count_keys(cs._talent_cache) .. ")")
    ad:set_time(10)
    T.eq(cs:get_talent_cache("k25"), nil, "Backward clock jump must invalidate talent cache entry")

    -- Racial cache 10s TTL, OOC transition, reset()
    ad:set_time(100)
    local s_c = cs:capture(cfg)
    local tg_empty = { enemies = {}, is_aoe = false, global_ttd = 0 }
    local c_r1 = cm:evaluate(s_c, tg_empty, cfg, {})
    T.eq(#c_r1.racials, 1)
    ad._learned[26297] = true -- Berserking learned mid-combat
    ad:set_time(105)
    s_c = cs:capture(cfg)
    T.eq(#cm:evaluate(s_c, tg_empty, cfg, {}).racials, 1, "Racial cache must hold within 10s TTL in combat")
    ad:set_time(111)
    s_c = cs:capture(cfg)
    T.eq(#cm:evaluate(s_c, tg_empty, cfg, {}).racials, 2, "Racial cache must refresh after 10s TTL")
    ad._learned[265221] = true
    player._in_combat = false
    ad:set_time(112)
    T.eq(#cm:evaluate(cs:capture(cfg), tg_empty, cfg, {}).racials, 3, "Racial cache must refresh on OOC transition")
    cm:reset()
    T.eq(cm._learned_racials, nil)

    -- Telemetry disabled skips snapshot/cast allocations & diagnostic_summary() buffer fills
    local tm_off = Telemetry.new(Config.new({ telemetry = { enabled = false } }))
    tm_off:record_tick(s_c, { action_id = "wait", spell_id = 0, reason_code = "X", eval_time_us = 10 }, {})
    tm_off:record_player_cast(703, "Garrote", 112, true)
    T.eq(tm_off._snapshots:count(), 0)
    T.eq(tm_off._casts:count(), 0)
    T.eq(tm_off:diagnostic_summary().enabled, false)

    local tm_on = Telemetry.new(Config.new())
    tm_on:record_tick(s_c, { action_id = "garrote", spell_id = 703, reason_code = "R", eval_time_us = 25 }, {})
    tm_on:record_player_cast(703, "Garrote", 112, true)
    local ds = tm_on:diagnostic_summary()
    T.eq(ds.enabled, true)
    T.eq(ds.buffers.snapshots.count, 1)
    T.eq(ds.buffers.casts.count, 1)
    T.eq(ds.buffers.decisions.count, 1)
    T.gt(ds.buffers.snapshots.capacity, 0)

    -- Corrupted config rejection via validate_and_merge
    local bad_cfg = Config.new()
    T.eq(Config.validate_and_merge(bad_cfg, { runtime = "bad" }), false)
    T.eq(Config.validate_and_merge(bad_cfg, { rotation = { aoeThreshold = 0/0 } }), false)
    T.eq(Config.validate_and_merge(bad_cfg, { specs = { rogue_assassination = { tierSetOverride = "bad_enum" } } }), false)
    T.eq(Config.validate_and_merge(bad_cfg, { prediction = { horizons = {} } }), false)
    -- Honest defect check (core/config.lua:305-314): non-finite elements inside numeric arrays must be rejected
    T.eq(Config.validate_and_merge(bad_cfg, { prediction = { horizons = { 0/0 } } }), false,
      "DEFECT core/config.lua:305-314: validate_and_merge accepted NaN inside prediction.horizons")
  end)

  -- P2-QA-10: UI v1.1.0 sync & failure honesty
  T.test("P2-QA-10: UI v1.1.0 sync, 0-based combo, broken cb, profile push, export/import honesty, HUD & CP badges", function()
    local orig_core = _G.core
    local orig_v2 = package.loaded["common/geometry/vector_2"]
    local orig_col = package.loaded["common/color"]
    local orig_cp = package.loaded["common/utility/control_panel_helper"]
    local orig_kh = package.loaded["common/utility/key_helper"]

    with_restored(function()
      _G.core = orig_core
      package.loaded["common/geometry/vector_2"] = orig_v2
      package.loaded["common/color"] = orig_col
      package.loaded["common/utility/control_panel_helper"] = orig_cp
      package.loaded["common/utility/key_helper"] = orig_kh
    end, function()
      local created = {}
      local hud_texts = {}
      local cp_cb = nil
      local cp_labels = {}

      package.loaded["common/geometry/vector_2"] = { new = function(x, y) return { x = x, y = y } end }
      package.loaded["common/color"] = { new = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end }
      package.loaded["common/utility/control_panel_helper"] = {
        on_update = function() end,
        insert_toggle_ = function(_, out, label) cp_labels[#cp_labels + 1] = label; out[#out + 1] = label end,
      }
      package.loaded["common/utility/key_helper"] = { get_key_name = function(_, k) return "K" .. tostring(k) end }

      _G.core = {
        menu = {
          tree_node = function() return { render = function() end } end,
          checkbox = function(def, id)
            local st = def == true
            local e = {
              get_state = function() return st end,
              set = function(_, v) st = v == true end,
              set_state = function(_, v) st = v == true end,
              render = function() end,
            }
            created[id] = e; return e
          end,
          slider_int = function(_, _, def, id)
            local val = def
            local e = { get = function() return val end, set = function(_, v) val = v end, render = function() end }
            created[id] = e; return e
          end,
          keybind = function(k, def, id)
            local tog = def == true
            local e = {
              get_key_code = function() return k end,
              get_toggle_state = function() return tog end,
              set_toggle_state = function(_, v) tog = v == true end,
              render = function() end,
            }
            created[id] = e; return e
          end,
          combobox = function(def, id)
            local idx = def
            local e = { get = function() return idx end, set = function(_, v) idx = v end, render = function() end }
            created[id] = e; return e
          end,
        },
        graphics = {
          rect_2d_filled = function() end,
          rect_2d = function() end,
          text_2d = function(txt) hud_texts[#hud_texts + 1] = tostring(txt) end,
        },
        register_on_render_menu_callback = function() end,
        register_on_render_callback = function() end,
        register_on_render_control_panel_callback = function(fn) cp_cb = fn end,
      }

      local ad, rt = make_assa_env()
      local ui_ctrl = AstroUI.install(rt)

      -- Bidirectional sync: cb_apl_diag, cb_assa_caustic, combo_tier_override
      created["sdps_apl_diag"]:set(false)
      created["sdps_assa_caustic"]:set(false)
      created["sdps_tier_override"]:set(5) -- mid2_2pc
      ui_ctrl.sync()
      T.eq(rt.config.rotation.useAplDiagnostics, false)
      T.eq(rt.config.specs.rogue_assassination.causticSpatterRouting, false)
      T.eq(rt.config.specs.rogue_assassination.tierSetOverride, "mid2_2pc")

      -- Push back to menu
      rt.config.rotation.useAplDiagnostics = true
      rt.config.specs.rogue_assassination.causticSpatterRouting = true
      rt.config.specs.rogue_assassination.tierSetOverride = "mid1_4pc"
      ui_ctrl.push_to_menu()
      T.eq(created["sdps_apl_diag"]:get_state(), true)
      T.eq(created["sdps_assa_caustic"]:get_state(), true)
      T.eq(created["sdps_tier_override"]:get(), 4)

      -- 0-based combo fallback
      created["sdps_tier_override"]:set(0)
      ui_ctrl.sync()
      T.eq(rt.config.specs.rogue_assassination.tierSetOverride, "auto")

      -- Broken checkbox resilience
      created["sdps_apl_diag"].get_state = function() error("widget crash") end
      created["sdps_apl_diag"].set = function() error("widget crash") end
      ui_ctrl.sync()
      ui_ctrl.push_to_menu()
      T.eq(rt.config.rotation.useAplDiagnostics, true)

      -- Panels.render_profiles: profile switch push + export/import success & honest failures
      local panel_texts = {}
      local click_target = nil
      local fake_rot = {
        colors = {},
        window = {
          get_size = function() return { x = 600, y = 400 } end,
          render_rect_filled = function() end,
          render_rect = function() end,
          render_text = function(_, _, _, _, txt) panel_texts[#panel_texts + 1] = tostring(txt) end,
          is_rect_clicked = function(_, a, b)
            return click_target ~= nil and click_target.x >= a.x and click_target.x <= b.x and click_target.y >= a.y and click_target.y <= b.y
          end,
        },
      }
      local function click_profiles(cx, cy)
        panel_texts = {}
        click_target = { x = cx, y = cy }
        Panels.render_profiles(fake_rot, 0, rt, ui_ctrl.push_to_menu)
        return table.concat(panel_texts, "\n")
      end
      -- Switch to Training Dummy button (3rd button: x = 14 + 2*106 + 5 = 231, y = 22 + 5 = 27)
      click_profiles(231, 27)
      T.eq(rt.config.activeProfile, "training_dummy")
      ui_ctrl.sync()
      T.eq(rt.config.encounter.enabled, false, "Profile switch push must survive next ui_ctrl.sync()")

      -- Export Profile success (y = 6 + 16 + 34 + 16 = 72)
      local out_exp_ok = click_profiles(30, 80)
      T.contains(out_exp_ok, "Exported profile")
      T.ok(ad._files["SylvanasDPSSuite/profiles/exported_profile.lua"] ~= nil)

      -- Import Profile success (x = 14 + 142 = 156)
      rt.config.rotation.aoeThreshold = 9
      local out_imp_ok = click_profiles(170, 80)
      T.contains(out_imp_ok, "Imported profile")
      T.eq(rt.config.rotation.aoeThreshold, 2)

      -- Import Profile invalid payload rejection (must NOT claim success)
      ad._files["SylvanasDPSSuite/profiles/exported_profile.lua"] = "os.exit(1)"
      local out_imp_bad = click_profiles(170, 80)
      T.contains(out_imp_bad, "rejected")
      T.eq(out_imp_bad:find("Imported profile", 1, true), nil)

      -- Export Profile failure when file_io absent (must NOT claim success)
      ad:degrade("file_io")
      local out_exp_fail = click_profiles(30, 80)
      T.contains(out_exp_fail, "failed")
      T.eq(out_exp_fail:find("Exported profile", 1, true), nil)

      -- HUD: confidence %, SWAP -> target, RUNTIME_ERROR, SUITE_DISABLED
      rt.last_rec = {
        spec_name = "Assassination", spell_name = "Envenom", action_id = "envenom",
        reason_code = "ASSA_SPEND", reason = "test", confidence = 0.94,
        target_name = "SwapAdd", context_summary = { primary_name = "Boss", energy = 60, max_energy = 100, cp = 5, max_cp = 7, target_count = 3, is_aoe = true },
      }
      hud_texts = {}; HUD.render(rt)
      local hj = table.concat(hud_texts, "\n")
      T.contains(hj, "[94%]")
      T.contains(hj, "SWAP -> SwapAdd")

      rt.last_rec = { reason_code = "RUNTIME_ERROR", reason = "boom" }
      hud_texts = {}; HUD.render(rt)
      T.contains(table.concat(hud_texts, "\n"), "RUNTIME_ERROR")

      rt.last_rec = { reason_code = "SUITE_DISABLED", reason = "off" }
      hud_texts = {}; HUD.render(rt)
      T.contains(table.concat(hud_texts, "\n"), "SUITE_DISABLED")

      -- ControlPanel health badges
      T.ok(type(cp_cb) == "function")
      rt.last_rec = { reason_code = "RUNTIME_ERROR" }
      cp_labels = {}; cp_cb(); T.contains(cp_labels[1], "[ERR]")
      rt.last_rec = { reason_code = "OK" }
      ad._degraded_override = { { capability = "object_manager", severity = "critical" } }
      cp_labels = {}; cp_cb(); T.contains(cp_labels[1], "[CRIT]")
      ad._degraded_override = { { capability = "spell_costs", severity = "degraded" } }
      cp_labels = {}; cp_cb(); T.contains(cp_labels[1], "[DEG]")
      ad._degraded_override = { { capability = "dbm", severity = "optional" } }
      cp_labels = {}; cp_cb(); T.eq(cp_labels[1]:find("[DEG]", 1, true), nil)
      T.eq(cp_labels[1]:find("[CRIT]", 1, true), nil)
      T.eq(cp_labels[1]:find("[ERR]", 1, true), nil)
    end)
  end)

  -- P2-QA-11: Recommend-Only safety boundary invariant
  T.test("P2-QA-11: Recommend-Only invariant, assist gating, and stale last_rec clearing", function()
    local boss = MockAdapter.make_unit({
      name = "Boss", hostile = true, is_boss = true, pos = { x = 2, y = 0, z = 0 }, ttd = 90,
      debuffs = {
        { buff_id = 703, expire_time = 115, duration = 18, count = 1 },
        { buff_id = 1943, expire_time = 120, duration = 24, count = 1 },
        { buff_id = 457129, expire_time = 150, duration = 60, count = 2 },
      },
    })
    local ad, rt = make_assa_env({
      enemies = { boss }, target = boss,
      cfg = { runtime = { executionMode = "recommend" } },
    })

    -- Recommend mode NEVER casts even with assist_active=true
    rt.assist_active = true
    local rec = rt:tick()
    T.eq(rec.action_id, "deathmark")
    T.eq(#ad._casts, 0, "recommend mode must NEVER cast even with assist_active=true")
    T.eq(#ad._items_used, 0)

    -- Assist mode NEVER casts when assist_active=false
    rt.config.runtime.executionMode = "assist"
    rt.assist_active = false
    ad:advance_time(1.0)
    rt:tick()
    T.eq(#ad._casts, 0, "assist mode must NEVER cast when assist_active=false")

    -- Assist mode + assist_active=true casts once (and honors 0.12s throttle)
    rt.assist_active = true
    ad:advance_time(1.0)
    rt:tick()
    T.eq(#ad._casts, 1, "assist mode with assist_active=true must cast once")
    ad:advance_time(0.05)
    rt:tick()
    T.eq(#ad._casts, 1, "assist throttle (<0.12s) must prevent double cast")

    -- RUNTIME_ERROR clears stale last_rec and last_ctx
    local orig_eval = rt.rotation.evaluate
    rt.rotation.evaluate = function() error("fault") end
    local rec_err = rt:tick()
    T.eq(rec_err.reason_code, "RUNTIME_ERROR")
    T.eq(rt.last_rec.reason_code, "RUNTIME_ERROR")
    T.eq(rt.last_ctx, nil)
    rt.rotation.evaluate = orig_eval

    -- SUITE_DISABLED clears stale last_rec and last_ctx
    rt:tick()
    T.eq(rt.last_rec.action_id, "deathmark")
    rt.config.runtime.enabled = false
    local rec_dis = rt:tick()
    T.eq(rec_dis.reason_code, "SUITE_DISABLED")
    T.eq(rt.last_rec.reason_code, "SUITE_DISABLED")
    T.eq(rt.last_ctx, nil)
  end)

  -- P2-QA-12: Static codebase scan (layers, circular require DFS, forbidden APIs, Lua compat)
  T.test("P2-QA-12: Static scan (layer isolation, DFS cycle check, forbidden APIs, Lua 5.1/5.4 hazards)", function()
    local files = list_repo_lua_files()
    T.gt(#files, 30, "Expected repo Lua file scan to cover all suite modules")

    local deps = {}
    local file_exists = {}
    for i = 1, #files do
      file_exists[files[i]] = true
    end

    local forbidden_apis = {
      "get_all_players",
      "get_all_enemies",
      "get_aura_by_id",
      "register_on_combat_log_callback",
      "get_instance_info",
    }

    for i = 1, #files do
      local f = files[i]
      local fh = assert(io.open(f, "r"))
      local raw = fh:read("*a")
      fh:close()

      local code = strip_lua_code(raw, false)
      local code_str = strip_lua_code(raw, true)

      -- Collect require graph across ALL files (including tests)
      local reqs = {}
      for mod in code_str:gmatch('require%s*%(%s*["\']([^"\']+)["\']%s*%)') do
        reqs[#reqs + 1] = mod
      end
      deps[f] = reqs

      local is_test = (f:sub(1, 6) == "tests/")
      if not is_test then
        -- 1. Layer isolation
        if f:sub(1, 5) == "core/" then
          for j = 1, #reqs do
            T.eq(reqs[j]:find("^specs/rogue"), nil, f .. " must never require " .. reqs[j])
          end
        end
        if f:sub(1, 7) == "engine/" or f:sub(1, 6) == "specs/" then
          T.eq(code:find("core%s*[%.:]"), nil, f .. " must never reference global core.*")
          T.eq(code:find("_G%s*%.%s*DBM"), nil, f .. " must never reference _G.DBM")
          T.eq(code:find("_G%s*%.%s*BigWigs"), nil, f .. " must never reference _G.BigWigs")
          T.eq(code_str:find("common/izi_sdk", 1, true), nil, f .. " must never require common/izi_sdk")
        end

        -- 2. Forbidden Sylvanas APIs
        for j = 1, #forbidden_apis do
          local api = forbidden_apis[j]
          T.eq(code:find(api, 1, true), nil, f .. " calls forbidden API " .. api)
        end
        T.eq(code:find("spell_helper%s*[:%.]%s*get_spell_cost"), nil, f .. " calls undocumented spell_helper:get_spell_cost")

        -- 3. Lua 5.1 / LuaJIT / 5.4 hazards
        for line in (code .. "\n"):gmatch("([^\n]*)\n") do
          if line:find("table%.unpack") then
            T.ok(line:find("or%s+unpack"), f .. " has bare table.unpack: " .. line)
          end
        end
        T.eq(code_str:find("\\000", 1, true), nil, f .. " contains \\000 escape in string/pattern")
        T.eq(code:find("//", 1, true), nil, f .. " uses Lua 5.3+ floor division //")
        T.eq(code:find("%f[%w_]goto%f[^%w_]"), nil, f .. " uses Lua 5.2+ goto keyword")
        -- Bare global load() / loadstring() (exclude method definitions/calls like :load() or .load())
        T.eq(code:find("loadstring%s*%("), nil, f .. " calls loadstring()")
        local idx = 1
        while true do
          local s, e = code:find("%f[%w_]load%s*%(", idx)
          if not s then break end
          local prev = (s > 1) and code:sub(s - 1, s - 1) or ""
          if prev ~= ":" and prev ~= "." then
            error(f .. " calls bare global load()")
          end
          idx = e + 1
        end
      end
    end

    -- 4. DFS cycle detection across require graph
    local state = {} -- 0/nil = unvisited, 1 = visiting, 2 = done
    local function resolve_dep(mod)
      if file_exists[mod .. ".lua"] then return mod .. ".lua" end
      if file_exists[mod .. "/init.lua"] then return mod .. "/init.lua" end
      return nil
    end
    local function dfs(u, stack)
      state[u] = 1
      local list = deps[u] or {}
      for i = 1, #list do
        local v = resolve_dep(list[i])
        if v then
          if state[v] == 1 then
            error("Circular require detected: " .. table.concat(stack, " -> ") .. " -> " .. v)
          elseif not state[v] then
            stack[#stack + 1] = v
            dfs(v, stack)
            stack[#stack] = nil
          end
        end
      end
      state[u] = 2
    end
    for i = 1, #files do
      if not state[files[i]] then
        dfs(files[i], { files[i] })
      end
    end
  end)
end)
