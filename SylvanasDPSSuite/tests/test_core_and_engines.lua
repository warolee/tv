--[[ SylvanasDPSSuite — tests/test_core_and_engines.lua
     Unit & API Contract tests for all Brain subsystems. ]]

local T           = require("tests/test_framework")
local MockAdapter = require("tests/mock_adapter")
local Config      = require("core/config")
local Persistence = require("core/persistence")
local ClassReg    = require("core/class_registry")
local CombatState = require("engine/combat_state")
local TargetEval  = require("engine/target_eval")
local ResPred     = require("engine/resource_pred")
local CooldownMgr = require("engine/cooldown_mgr")
local Encounter   = require("engine/encounter_engine")
local Predictive  = require("engine/predictive_engine")
local Defensive   = require("engine/defensive_engine")
local Interrupt   = require("engine/interrupt_engine")
local APLEngine   = require("engine/apl_engine")

T.suite("Core & Brain Subsystems", function()
  T.test("Config profiles & import/export round-trip", function()
    local cfg = Config.new()
    T.eq(cfg.activeProfile, "raid")
    T.ok(Config.apply_profile(cfg, "mythic_plus"))
    T.eq(cfg.activeProfile, "mythic_plus")
    T.eq(cfg.interrupts.useStunBackup, true)

    local exported = Config.export_profile(cfg)
    local cfg2 = Config.new()
    local ok, err = Config.import_profile(cfg2, exported)
    T.ok(ok, err)
    T.eq(cfg2.activeProfile, "custom")
    T.eq(cfg2.interrupts.useStunBackup, true)

    local bad_ok = Config.import_profile(cfg2, "os.exit(1)")
    T.eq(bad_ok, false, "sandboxed loader must reject global access")
  end)

  T.test("Persistence debounced save, load, and corruption guard", function()
    local adapter = MockAdapter.new({ now = 10 })
    local cfg = Config.new()
    local p = Persistence.new(adapter, cfg)
    cfg.rotation.aoeThreshold = 4
    p:mark_dirty()
    T.eq(p:try_flush(), false, "should debounce before 0.85s")
    adapter:advance_time(1.0)
    T.eq(p:try_flush(), true, "should flush after debounce")

    local cfg_reloaded = Config.new()
    local p2 = Persistence.new(adapter, cfg_reloaded)
    T.ok(p2:load())
    T.eq(cfg_reloaded.rotation.aoeThreshold, 4)

    -- Corrupted payload should be safely rejected
    adapter._files["SylvanasDPSSuite/user_settings.lua"] = "return 12345"
    local ok_bad = p2:load()
    T.eq(ok_bad, false)
  end)

  T.test("ClassRegistry multi-spec registration & dormant fallback", function()
    local reg = ClassReg.new()
    reg:register({
      key = "rogue_assassination",
      class_id = 4, spec_id = 1, spec_name = "Assassination",
      role = "dps", recommend = function() return nil end,
    })
    reg:register({
      key = "shaman_restoration",
      class_id = 7, spec_id = 3, spec_name = "Restoration",
      role = "healer", recommend = function() return nil end,
    })
    local s1 = reg:resolve(4, 1)
    T.eq(s1.key, "rogue_assassination")
    local s2 = reg:resolve(7, 3)
    T.eq(s2.role, "healer")
    local missing = reg:resolve(99, 9)
    T.eq(missing, nil)
  end)

  T.test("CombatState pandemic math & Improved Garrote cast snapshot", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true,
      buffs = { { buff_id = 1784, expire_time = 110, duration = 0, count = 1 } },
    })
    local boss = MockAdapter.make_unit({ name = "Boss", hostile = true, pos = { x = 2, y = 0, z = 0 } })
    local adapter = MockAdapter.new({ now = 100, player = player, objects = { player, boss } })
    local cs = CombatState.new(adapter)
    local cfg = Config.new()
    local snap = cs:capture(cfg)
    T.ok(snap.player.stealthed)
    cs:on_spell_cast(703, player, boss)
    T.eq(cs:get_dot_pmultiplier(boss, 703), 1.5)
    T.ok(cs:is_refreshable(5.0, 18, 0.30))
    T.eq(cs:is_refreshable(7.0, 18, 0.30), false)
  end)

  T.test("TargetEval filters immune/CC-weak and selects primary + tank ally", function()
    local player = MockAdapter.make_unit({ is_player = true, in_combat = true })
    local e_boss = MockAdapter.make_unit({ name = "Boss", hostile = true, is_boss = true, pos = { x = 2, y = 0, z = 0 }, ttd = 90 })
    local e_cc   = MockAdapter.make_unit({ name = "Sapped", hostile = true, cc_weak = true, pos = { x = 2, y = 1, z = 0 } })
    local e_imm  = MockAdapter.make_unit({ name = "Immune", hostile = true, immune = true, pos = { x = 2, y = 2, z = 0 } })
    local tank   = MockAdapter.make_unit({ name = "Tank", friendly = true, is_tank = true, pos = { x = 5, y = 0, z = 0 } })
    local adapter = MockAdapter.new({ now = 100, player = player, objects = { player, e_boss, e_cc, e_imm, tank } })
    local cs = CombatState.new(adapter)
    local te = TargetEval.new(adapter)
    local cfg = Config.new()
    local snap = cs:capture(cfg)
    local res = te:evaluate(snap, cfg)
    T.eq(#res.enemies, 1, "immune and CC-weak enemies must be skipped")
    T.eq(res.primary.name, "Boss")
    T.eq(res.allies[1].name, "Tank")
  end)

  T.test("ResourcePred forecasts 1s-30s horizons and overcap risk", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true,
      powers = { [3] = 85, [4] = 3 },
      max_powers = { [3] = 100, [4] = 7 },
    })
    local adapter = MockAdapter.new({ now = 100, player = player })
    local cs = CombatState.new(adapter)
    local rp = ResPred.new()
    local cfg = Config.new()
    local snap = cs:capture(cfg)
    local pred = rp:predict(snap, { enemies = {} }, cfg, { active_bleeds = 2 })
    T.ok(pred.overcap_risk)
    for _, h in ipairs({ 1, 3, 5, 10, 15, 30 }) do
      T.ok(pred.horizons[h] ~= nil, "missing horizon " .. h)
    end
    T.ok(pred.horizons[5].will_overcap)
  end)

  T.test("EncounterEngine ingests timers, expires stale ones, and emits overrides", function()
    local adapter = MockAdapter.new({ now = 100 })
    local ee = Encounter.new(adapter)
    local cfg = Config.new()
    ee:ingest_timer("BigWigs", "beam1", 479150, 3.0, "Death's Dirge")
    ee:ingest_timer("DBM", "aoe1", 471101, 2.0, "Void Eruption")
    local cs = CombatState.new(MockAdapter.new({ now = 100, player = MockAdapter.make_unit({ is_player = true }) }))
    local snap = cs:capture(cfg)
    local enc = ee:evaluate(snap, { enemies = {} }, cfg)
    T.ok(enc.flags.forced_movement_soon)
    T.ok(enc.flags.raid_damage_soon)
    T.gt(#enc.overrides, 0)

    -- Advance past expiration
    adapter:set_time(120)
    snap.now = 120
    local enc2 = ee:evaluate(snap, { enemies = {} }, cfg)
    T.eq(#enc2.upcoming, 0)
    T.eq(#enc2.active, 0)
  end)

  T.test("DefensiveEngine chooses Cloak on magic spike and Evasion on physical spike", function()
    local player = MockAdapter.make_unit({ is_player = true, in_combat = true, hp = 50000, max_hp = 100000 })
    local adapter = MockAdapter.new({ now = 100, player = player, learned = MockAdapter.default_assa_learned() })
    local cs = CombatState.new(adapter)
    local de = Defensive.new(adapter)
    local cfg = Config.new()

    adapter:set_incoming(25000, 0, 25000) -- 25% magic
    local rec1 = de:evaluate(cs:capture(cfg), { flags = {} }, cfg, cs)
    T.eq(rec1.action_id, "cloak_of_shadows")

    adapter:set_cooldown(31224, 60)
    adapter:set_incoming(30000, 30000, 0) -- 30% physical
    local rec2 = de:evaluate(cs:capture(cfg), { flags = {} }, cfg, cs)
    T.eq(rec2.action_id, "evasion")
  end)

  T.test("InterruptEngine respects kick delay % and warns on player channel conflict", function()
    local player = MockAdapter.make_unit({ is_player = true, in_combat = true, is_channeling = true, cast_spell_id = 51690 })
    local caster = MockAdapter.make_unit({
      name = "Voidcaster", hostile = true, pos = { x = 3, y = 0, z = 0 },
      is_casting = true, interruptable = true, cast_spell_id = 99999, cast_start = 99, cast_end = 101,
    })
    local adapter = MockAdapter.new({
      now = 99.2, player = player, objects = { player, caster },
      learned = MockAdapter.default_assa_learned(),
    })
    local cs = CombatState.new(adapter)
    local te = TargetEval.new(adapter)
    local ie = Interrupt.new(adapter)
    local cfg = Config.new()

    -- At 10% cast progress (<35% delay), shouldn't kick yet
    local snap1 = cs:capture(cfg)
    local rec1 = ie:evaluate(snap1, te:evaluate(snap1, cfg), cfg, cs)
    T.eq(rec1, nil)

    -- At 50% cast progress, should kick and surface channel conflict
    adapter:set_time(100.0)
    local snap2 = cs:capture(cfg)
    local rec2, conflict = ie:evaluate(snap2, te:evaluate(snap2, cfg), cfg, cs)
    T.eq(rec2.action_id, "kick")
    T.ok(conflict ~= nil)
  end)

  T.test("APLEngine parses variables, operators, call_action_list & reports unsupported tokens", function()
    local apl = APLEngine.parse_apl({
      "actions=variable,name=st,value=spell_targets.fan_of_knives=1",
      "actions+=/call_action_list,name=sub,if=variable.st&!buff.missing.up",
      "actions+=/mutilate",
      "actions.sub=envenom,if=combo_points>=5&raid_event.adds.in>10",
      "actions.sub+=/envenom,if=combo_points>=5",
    })
    local ev = APLEngine.new_evaluator(function(ident, _ctx)
      if ident == "spell_targets.fan_of_knives" then return 1, true end
      if ident == "buff.missing.up" then return 0, true end
      if ident == "combo_points" then return 5, true end
      if ident == "raid_event.adds.in" then return 999, false, "simc_theoretical" end
      return 0, false, "unmapped"
    end)
    local hit = ev:run(apl, {})
    T.eq(hit.action, "envenom")
    T.eq(hit.raw, "actions.sub+=/envenom,if=combo_points>=5", "Tainted first line must be skipped; supported fallback must match")
    T.eq(#ev:unsupported_list(), 1)
    T.eq(ev:unsupported_list()[1].expr, "raid_event.adds.in")
  end)

  T.test("Architecture contract: engine/ and specs/ never reference global core/DBM/izi directly", function()
    local files = {
      "engine/combat_state.lua", "engine/target_eval.lua", "engine/resource_pred.lua",
      "engine/cooldown_mgr.lua", "engine/movement.lua", "engine/encounter_engine.lua",
      "engine/defensive_engine.lua", "engine/interrupt_engine.lua", "engine/apl_engine.lua",
      "engine/predictive_engine.lua", "engine/rotation_engine.lua",
      "specs/rogue/spells_rogue.lua", "specs/rogue/talents_rogue.lua", "specs/rogue/assassination.lua",
    }
    for _, path in ipairs(files) do
      local fh = assert(io.open(path, "r"))
      local src = fh:read("*a")
      fh:close()
      -- Strip comments before checking
      local code = src:gsub("%-%-%[%[.-%]%]", ""):gsub("%-%-[^\n]*", "")
      T.eq(code:match("%f[%w_]core%.") == nil, true, path .. " must not reference core.* directly")
      T.eq(code:match("_G%.DBM") == nil, true, path .. " must not reference _G.DBM directly")
      T.eq(code:match("common/izi_sdk") == nil, true, path .. " must not require izi_sdk directly")
    end
  end)

  T.test("RuntimeManager OOC poison/stealth -> dormant spec -> on_unload & UI modules load cleanly", function()
    local RuntimeManager = require("core/runtime_manager")
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = false,
      powers = { [3] = 100, [4] = 0 }, max_powers = { [3] = 100, [4] = 7 },
    })
    local adapter = MockAdapter.new({
      now = 50, player = player, objects = { player }, learned = MockAdapter.default_assa_learned(),
    })
    local rt = RuntimeManager.new(adapter)
    rt:install()
    local rec_ooc = rt:tick()
    T.eq(rec_ooc.action_id, "apply_lethal_poison")

    -- Give lethal + nonlethal poisons -> next OOC rec is amplifying poison, then stealth
    player._buffs = {
      { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
    }
    local rec_amp = rt:tick()
    T.eq(rec_amp.action_id, "apply_amplifying_poison")

    table.insert(player._buffs, { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 })
    local rec_stealth = rt:tick()
    T.eq(rec_stealth.action_id, "stealth")

    -- Unsupported spec ID falls back to explainable UNSUPPORTED_SPEC wait state
    player._spec_id = 3
    rt:tick()
    T.eq(rt.last_rec.reason_code, "UNSUPPORTED_SPEC")
    T.eq(rt.last_rec.action_id, "wait")
    T.eq(rt:preflight()[1] ~= nil, true)

    -- UI modules guard nil core cleanly
    local AstroUI = require("ui/astro_ui")
    local ui_ctrl = AstroUI.install(rt)
    ui_ctrl.sync()
    require("ui/hud").render(rt)
    rt:on_unload()
  end)
end)
