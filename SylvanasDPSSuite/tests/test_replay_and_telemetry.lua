--[[ SylvanasDPSSuite — tests/test_replay_and_telemetry.lua
     Deterministic offline combat replay & JSON/CSV/HTML export tests. ]]

local T              = require("tests/test_framework")
local MockAdapter    = require("tests/mock_adapter")
local RuntimeManager = require("core/runtime_manager")
local Replay         = require("telemetry/replay")

T.suite("Telemetry & Deterministic Replay", function()
  local function build_frames()
    return {
      {
        t = 100.0,
        encounter_events = { { source = "BigWigs", key = "move", spell_id = 479150, in_sec = 3.0, text = "Move" } },
        apply = function(ad)
          local p = ad:get_local_player()
          p._powers[3] = 85; p._powers[4] = 5
          ad:set_cooldown(360194, 0); ad:set_cooldown(385627, 0)
        end,
      },
      {
        t = 108.0,
        apply = function(ad)
          local p = ad:get_local_player()
          p._powers[3] = 85; p._powers[4] = 5
        end,
      },
      {
        t = 109.0,
        apply = function(ad)
          ad:set_cooldown(360194, 118)
          local p = ad:get_local_player()
          p._powers[3] = 60; p._powers[4] = 3
        end,
      },
      {
        t = 110.0,
        apply = function(ad)
          local p = ad:get_local_player()
          p._powers[3] = 20; p._powers[4] = 2
        end,
      },
    }
  end

  local function factory()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true,
      powers = { [3] = 85, [4] = 5 }, max_powers = { [3] = 100, [4] = 7 },
      buffs = {
        { buff_id = 32645, expire_time = 115, duration = 6, count = 1 },
        { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
        { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 },
        { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
      },
    })
    local boss = MockAdapter.make_unit({
      name = "VoidBoss", hostile = true, is_boss = true, pos = { x = 2, y = 0, z = 0 }, ttd = 120,
      debuffs = {
        { buff_id = 703, expire_time = 125, duration = 18, count = 1 },
        { buff_id = 1943, expire_time = 128, duration = 24, count = 1 },
        { buff_id = 457129, expire_time = 160, duration = 60, count = 2 },
      },
    })
    player._target = boss
    local adapter = MockAdapter.new({
      now = 100.0, player = player, objects = { player, boss },
      learned = MockAdapter.default_assa_learned(),
    })
    local runtime = RuntimeManager.new(adapter)
    return { adapter = adapter, runtime = runtime }
  end

  T.test("Replay produces identical deterministic traces across two runs", function()
    local frames = build_frames()
    local r1 = Replay.replay_frames(frames, factory)
    local r2 = Replay.replay_frames(frames, factory)
    local same, why = Replay.traces_equal(r1.trace, r2.trace)
    T.ok(same, why)
    -- Frame 1: held Deathmark due to movement; Frame 2: sent Deathmark once movement cleared
    T.neq(r1.trace[1].action_id, "deathmark")
    T.eq(r1.trace[2].action_id, "deathmark")
    T.eq(r1.trace[3].action_id, "kingsbane")
    T.eq(r1.trace[4].action_id, "thistle_tea")
  end)

  T.test("Telemetry exports valid JSON, CSV, and HTML audit reports", function()
    local r = Replay.replay_frames(build_frames(), factory)
    T.contains(r.json_report, '"suite":"SylvanasDPSSuite"')
    T.contains(r.csv_report, "t,in_combat,energy,cp,hp_pct,action,spell_id,reason_code,eval_us")
    T.contains(r.html_report, "<!DOCTYPE html>")
    T.contains(r.html_report, "SylvanasDPSSuite")
    T.contains(r.html_report, "ASSA_CD_DEATHMARK_SYNC")
  end)
end)
