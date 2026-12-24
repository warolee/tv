--[[ SylvanasDPSSuite — tests/test_assassination.lua
     Comprehensive 12-scenario Assassination Rogue regression suite. ]]

local T              = require("tests/test_framework")
local MockAdapter    = require("tests/mock_adapter")
local RuntimeManager = require("core/runtime_manager")

local function make_env(opts)
  opts = opts or {}
  local player
  if opts.player and type(opts.player.is_player) == "function" then
    player = opts.player
  else
    player = MockAdapter.make_unit(opts.player or {
      is_player = true,
      in_combat = true,
      powers = { [3] = 80, [4] = 5 },
      max_powers = { [3] = 100, [4] = 7 },
      buffs = {
        { buff_id = 32645, expire_time = 104, duration = 6, count = 1 },
        { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
        { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 },
        { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
      },
    })
  end
  local objs = opts.objects or {
    player,
    MockAdapter.make_unit({
      name = "Boss", hostile = true, is_boss = true, pos = { x = 2, y = 0, z = 0 }, ttd = 90,
      debuffs = {
        { buff_id = 703, expire_time = 114, duration = 18, count = 1 },
        { buff_id = 1943, expire_time = 120, duration = 24, count = 1 },
        { buff_id = 457129, expire_time = 150, duration = 60, count = 2 },
      },
    }),
  }
  if opts.target ~= false then
    player._target = objs[2]
  end
  local adapter = MockAdapter.new({
    now = opts.now or 100,
    player = player,
    objects = objs,
    learned = opts.learned or MockAdapter.default_assa_learned(),
    cooldowns = opts.cooldowns or {},
    caps = opts.caps,
  })
  local runtime = RuntimeManager.new(adapter, opts.config)
  return adapter, runtime, player
end

T.suite("Assassination Rogue 12-Scenario Regression Suite", function()
  T.test("1. Single-target Deathstalker: synced Deathmark -> Kingsbane -> 7-CP Darkest Night Envenom", function()
    local adapter, rt, player = make_env()
    local rec1 = rt:tick()
    T.eq(rec1.action_id, "deathmark")
    T.eq(rec1.reason_code, "ASSA_CD_DEATHMARK_SYNC")

    -- Next tick: Deathmark on CD (>52s) & active debuff -> Kingsbane
    adapter:set_cooldown(360194, 118)
    table.insert(adapter._objects[2]._debuffs, { buff_id = 360194, expire_time = 115, duration = 16, count = 1 })
    local rec2 = rt:tick()
    T.eq(rec2.action_id, "kingsbane")
    T.eq(rec2.reason_code, "ASSA_CD_KINGSBANE")

    -- During Deathmark with Vanish ready -> Vanish for Improved Garrote snapshot
    adapter:set_cooldown(385627, 55)
    adapter:set_cooldown(5938, 10)
    table.insert(player._buffs, { buff_id = 457280, expire_time = 125, duration = 30, count = 1 })
    player._powers[4] = 6
    local rec3 = rt:tick()
    T.eq(rec3.action_id, "vanish_improved_garrote")

    -- With Vanish on CD and Darkest Night active at 6/7 CP -> Fan of Knives precision 1-CP cap, then 7-CP Envenom
    adapter:set_cooldown(1856, 90)
    local rec4 = rt:tick()
    T.eq(rec4.action_id, "fok_darkest_night_1cp")
    player._powers[4] = 7
    local rec5 = rt:tick()
    T.eq(rec5.action_id, "envenom_darkest_night")
  end)

  T.test("2. Single-target Fatebound: 5+ CP Envenom & Mutilate filler", function()
    local learned = MockAdapter.default_assa_learned({ [457052] = false, [457058] = false, [1293340] = false, [452536] = true })
    local _, rt, player = make_env({
      learned = learned,
      cooldowns = { [360194] = 60, [385627] = 30, [1856] = 60 },
    })
    player._powers[4] = 5
    player._buffs[1].expire_time = 100.5 -- Envenom < 1.2s -> chain
    local rec = rt:tick()
    T.eq(rec.action_id, "envenom_chain")
    T.eq(rec.hero_tree, "fatebound")

    player._powers[4] = 2
    local rec2 = rt:tick()
    T.eq(rec2.action_id, "mutilate")
  end)

  T.test("3. Sustained AoE: Crimson Tempest bleed spread -> Fan of Knives -> Scent of Blood gate", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true,
      powers = { [3] = 80, [4] = 2 }, max_powers = { [3] = 100, [4] = 7 },
      buffs = { { buff_id = 32645, expire_time = 105, duration = 6, count = 1 } },
    })
    local m1 = MockAdapter.make_unit({
      name = "Mob1", hostile = true, pos = { x = 2, y = 0, z = 0 }, ttd = 40,
      debuffs = {
        { buff_id = 703, expire_time = 114, duration = 18, count = 1 },
        { buff_id = 1943, expire_time = 120, duration = 24, count = 1 },
        { buff_id = 457129, expire_time = 150, duration = 60, count = 2 },
      },
    })
    local m2 = MockAdapter.make_unit({ name = "Mob2", hostile = true, pos = { x = 3, y = 1, z = 0 }, ttd = 40 })
    local m3 = MockAdapter.make_unit({ name = "Mob3", hostile = true, pos = { x = 3, y = -1, z = 0 }, ttd = 40 })
    local _, rt = make_env({ player = player, objects = { player, m1, m2, m3 } })
    local rec = rt:tick()
    T.eq(rec.action_id, "crimson_tempest")
    T.eq(rec.reason_code, "ASSA_GEN_CRIMSON_TEMPEST_SPREAD")
    -- Confirm Scent of Blood gate rejected Deathmark
    local saw_scent_reject = false
    for _, r in ipairs(rec.alternatives_rejected) do
      if r.reason_code == "SCENT_OF_BLOOD_RAMP" then saw_scent_reject = true end
    end
    T.ok(saw_scent_reject, "Scent of Blood should gate Deathmark in AoE until stacks ramp")
  end)

  T.test("4. Short-lived enemies: TTD gating holds Deathmark/Kingsbane and skips Rupture", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true, powers = { [3] = 85, [4] = 5 }, max_powers = { [3] = 100, [4] = 7 },
      buffs = { { buff_id = 32645, expire_time = 105, duration = 6, count = 1 } },
    })
    local dying_add = MockAdapter.make_unit({
      name = "DyingAdd", hostile = true, pos = { x = 2, y = 0, z = 0 }, ttd = 5,
      debuffs = { { buff_id = 703, expire_time = 110, duration = 18, count = 1 } },
    })
    local _, rt = make_env({ player = player, objects = { player, dying_add }, cooldowns = { [381623] = 45 } })
    local rec = rt:tick()
    T.neq(rec.action_id, "deathmark")
    T.neq(rec.action_id, "rupture")
    T.eq(rec.action_id, "envenom_overcap")
  end)

  T.test("5. Priority-target encounter: Deathstalker Mark for Death swap", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true, powers = { [3] = 70, [4] = 2 }, max_powers = { [3] = 100, [4] = 7 },
    })
    local prio = MockAdapter.make_unit({
      name = "PriorityAdd", hostile = true, pos = { x = 2, y = 0, z = 0 }, ttd = 25,
      debuffs = { { buff_id = 703, expire_time = 112, duration = 18, count = 1 } }, -- No Deathstalker's Mark
    })
    local _, rt = make_env({ player = player, objects = { player, prio } })
    local rec = rt:tick()
    T.eq(rec.action_id, "mark_for_death")
    T.eq(rec.reason_code, "ASSA_DEATHSTALKER_MARK_SWAP")
  end)

  T.test("6. Resource starvation: Thistle Tea recovery then graceful energy wait", function()
    local adapter, rt, player = make_env({ cooldowns = { [360194] = 60, [385627] = 30, [5938] = 10 } })
    player._powers[3] = 20
    player._powers[4] = 2
    local rec1 = rt:tick()
    T.eq(rec1.action_id, "thistle_tea")

    -- Thistle Tea on CD -> graceful pool/wait
    adapter:set_cooldown(381623, 45)
    local rec2 = rt:tick()
    T.eq(rec2.action_id, "wait_energy")
    T.eq(rec2.category, "pool")
  end)

  T.test("7. Resource overcapping: high-energy Envenom dump & telemetry tracking", function()
    local adapter, rt, player = make_env({ cooldowns = { [360194] = 60, [385627] = 30, [5938] = 10 } })
    player._powers[3] = 100
    player._powers[4] = 5
    local rec = rt:tick()
    T.eq(rec.action_id, "envenom_overcap")
    -- Two consecutive ticks at max energy record overcap telemetry
    adapter:advance_time(0.2)
    rt:tick()
    T.ge(rt.telemetry:summary().energy_overcap_events, 1)
  end)

  T.test("8. Cooldown desynchronization: Deathmark holds when Kingsbane is 3s away", function()
    local _, rt = make_env({ cooldowns = { [385627] = 3.0 } })
    local rec = rt:tick()
    T.neq(rec.action_id, "deathmark", "PredictiveEngine should delay Deathmark 3s to sync Kingsbane")
    local saw_sync = false
    for _, r in ipairs(rec.alternatives_rejected) do
      if r.reason_code == "PRED_SYNC_DEATHMARK_KINGSBANE" then saw_sync = true end
    end
    T.ok(saw_sync)
  end)

  T.test("9. Movement-heavy encounter: forced movement delays Deathmark", function()
    local _, rt = make_env()
    rt.encounter:ingest_timer("BigWigs", "move1", 479150, 3.0, "Death's Dirge")
    local rec = rt:tick()
    T.neq(rec.action_id, "deathmark")
    T.gt(#rec.encounter_overrides, 0)
    T.eq(rec.encounter_overrides[1].reason_code, "ENC_FORCED_MOVEMENT_SOON")
  end)

  T.test("10. Unexpected target loss: mid-combat target death/despawn recovers cleanly", function()
    local adapter, rt = make_env()
    local rec1 = rt:tick()
    T.eq(rec1.action_id, "deathmark")

    -- Target dies / disappears
    adapter:set_objects({ adapter:get_local_player() })
    adapter:get_local_player()._target = nil
    local rec2 = rt:tick()
    T.eq(rec2.action_id, "wait")
    T.eq(rec2.reason_code, "NO_VALID_ACTION")
  end)

  T.test("11. Missing API data: degraded capabilities fall back gracefully", function()
    local adapter, rt = make_env()
    adapter:degrade("health_prediction")
    adapter:degrade("izi_sdk")
    adapter:degrade("dbm")
    adapter:degrade("bigwigs")
    local notes, caps = rt:preflight()
    T.eq(caps.health_prediction, false)
    T.ge(#notes, 2)
    local rec = rt:tick()
    T.ok(rec ~= nil and rec.action_id ~= nil)
  end)

  T.test("12. Unsupported talents/APL expressions & Patch spell-ID variants", function()
    -- Use Midnight spec-variant Envenom (196819), Mutilate (1752), & Crimson Tempest (121411)
    local learned = MockAdapter.default_assa_learned({
      [32645] = false, [196819] = true,
      [1329] = false, [1752] = true,
      [1247227] = false, [121411] = true,
    })
    local _, rt, player = make_env({
      learned = learned,
      cooldowns = { [360194] = 110, [385627] = 30, [5938] = 10, [1856] = 90 },
    })
    player._powers[4] = 5
    local rec = rt:tick()
    T.eq(rec.action_id, "envenom_overcap")
    T.eq(rec.spell_id, 196819, "must resolve Midnight variant Envenom ID 196819")
    T.ok(rec.apl_parity ~= nil)
    -- Verify raid_event.adds.in (from actions.vanish) surfaces explicitly in unsupported_expressions
    T.gt(#rec.unsupported_expressions, 0, "Theoretical SimC tokens evaluated in APL must surface in unsupported_expressions")
    T.eq(rec.unsupported_expressions[1].expr, "raid_event.adds.in")

    -- Verify variant Mutilate (1752)
    player._powers[4] = 2
    local rec_mut = rt:tick()
    T.eq(rec_mut.action_id, "mutilate")
    T.eq(rec_mut.spell_id, 1752, "must resolve variant Mutilate ID 1752")

    -- Verify variant Crimson Tempest (121411) in AoE
    local m1 = MockAdapter.make_unit({
      name = "Mob1", hostile = true, pos = { x = 2, y = 0, z = 0 }, ttd = 40,
      debuffs = {
        { buff_id = 703, expire_time = 114, duration = 18, count = 1 },
        { buff_id = 1943, expire_time = 120, duration = 24, count = 1 },
        { buff_id = 457129, expire_time = 150, duration = 60, count = 2 },
      },
    })
    local m2 = MockAdapter.make_unit({ name = "Mob2", hostile = true, pos = { x = 3, y = 1, z = 0 }, ttd = 40 })
    local _, rt_aoe = make_env({
      player = MockAdapter.make_unit({
        is_player = true, in_combat = true,
        powers = { [3] = 80, [4] = 2 }, max_powers = { [3] = 100, [4] = 7 },
        buffs = { { buff_id = 32645, expire_time = 105, duration = 6, count = 1 } },
      }),
      objects = { player, m1, m2 },
      learned = learned,
      cooldowns = { [360194] = 60, [385627] = 30, [5938] = 10 },
    })
    local rec_ct = rt_aoe:tick()
    T.eq(rec_ct.action_id, "crimson_tempest")
    T.eq(rec_ct.spell_id, 121411, "must resolve variant Crimson Tempest ID 121411")
  end)
end)
