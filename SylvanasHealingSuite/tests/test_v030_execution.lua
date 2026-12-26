--[[ SylvanasHealingSuite — tests/test_v030_execution.lua
     Comprehensive v0.3.0 test suite for Healing Execution Engine:
       - 22-entry ExecutionAPI catalog, 7 statuses, verified_live == 0, secret detection
       - manual, simulated, and live backends (spell_queue -> izi_sdk -> core.input)
       - All 12 safety gates (pause, override, staleness, secret, learned, dead,
         disconnected, range/LoS, CD/mana, GCD/casting, channel rules, movement, dedup)
       - Replay.replay_with_execution determinism & diff detection
       - Telemetry bounded execution ring buffer + JSON/HTML exports
       - Full-suite static scans INCLUDING execution/ (zero Blizzard protected casts,
         zero jit.off/jit.opt, zero MW spell IDs outside specs/monk/ & data/)
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local T = require("tests/test_framework")
local MockAdapter = require("tests/mock_adapter")
local Config = require("core/config")
local RuntimeManager = require("core/runtime_manager")
local ExecutionAPI = require("execution/execution_api")
local ExecutionBackend = require("execution/execution_backend")
local ExecutionEngine = require("execution/execution_engine")
local Telemetry = require("telemetry/telemetry")
local Replay = require("telemetry/replay")
local Util = require("core/util")

local M = {}

local MW_TEST_SPELL = 116670   -- Vivify (test fixture only)
local MW_SOOTHING   = 115175   -- Soothing Mist channel (test fixture)
local MW_CONDUIT    = 443028   -- Celestial Conduit channel (test fixture)
local MW_EMERG      = 116849   -- Life Cocoon (test fixture)

local function base_cfg(mode, enabled)
  local cfg = Config.default_config()
  cfg.execution.enabled = (enabled ~= false)
  cfg.execution.mode = mode or "simulated"
  cfg.execution.backend = "auto"
  cfg.execution.maxRecommendationAgeSec = 0.25
  cfg.execution.dedupeWindowSec = 0.20
  cfg.execution.queueWindowSec = 0.15
  cfg.execution.manualOverrideSec = 0.75
  cfg.execution.minConfidence = 0.35
  return cfg
end

local function make_fixture(now, opts)
  opts = opts or {}
  local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 60, mana_pct = 80 })
  local tank = members[2]
  local a = MockAdapter.new({ now = now or 100.0, player = me, objects = members })
  a:set_learned({ [MW_TEST_SPELL] = true, [MW_EMERG] = true, [MW_SOOTHING] = true, [MW_CONDUIT] = true })
  local roster_member = {
    key = "tank1",
    name = tank:get_name(),
    unit = tank,
    role = "tank",
    hp_pct = opts.hp_pct or 50,
    dist = opts.dist or 15,
    in_los = (opts.in_los ~= false),
    dead = (opts.dead == true),
    ghost = (opts.ghost == true),
    connected = (opts.connected ~= false),
  }
  local rec = {
    action_id = opts.action_id or "vivify",
    spell_id = opts.spell_id ~= nil and opts.spell_id or MW_TEST_SPELL,
    spell_name = opts.spell_name or "Vivify",
    category = opts.category or "spot_heal",
    reason_code = opts.reason_code or "LOW_HP_SINGLE",
    target = opts.target ~= nil and opts.target or tank,
    target_key = opts.target_key or "tank1",
    target_name = opts.target_name or tank:get_name(),
    pos = opts.pos,
    confidence = opts.confidence ~= nil and opts.confidence or 0.85,
    generated_at = opts.generated_at ~= nil and opts.generated_at or (now or 100.0),
    execution_meta = opts.execution_meta or {
      cast_type = "target",
      range_yd = 40,
      mana_cost_pct = 3.4,
      cast_sec = 1.5,
      cast_while_moving = true,
      allows_instant_during_channel = false,
      emergency = false,
    },
  }
  local bundle = {
    combat = {
      in_combat = (opts.in_combat ~= false),
      player = me,
      player_name = me:get_name(),
      gcd = opts.gcd or 0,
      casting = (opts.casting == true),
      cast_remaining = opts.cast_remaining or 0,
      channeling = (opts.channeling == true),
      channel_spell_id = opts.channel_spell_id or 0,
      moving = (opts.moving == true),
      mana_pct = opts.mana_pct or 80,
    },
    roster = {
      members = { roster_member },
      by_key = { tank1 = roster_member },
    },
    mana = { mana_pct = opts.mana_pct or 80 },
    cooldowns = opts.cooldowns or { entries = {}, by_id = {} },
  }
  return a, rec, bundle, tank
end

local function list_all_prod_files_incl_exec()
  local files = {}
  local p = io.popen('find core engine specs profiles drawing data ui telemetry execution main.lua header.lua -name "*.lua" 2>/dev/null | sort')
  if p then
    for line in p:lines() do
      if line ~= "" then files[#files + 1] = line end
    end
    p:close()
  end
  return files
end

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function strip_comments_and_strings(src)
  local out = {}
  local i, n = 1, #src
  while i <= n do
    local c = string.sub(src, i, i)
    local c2 = string.sub(src, i, i + 1)
    if c2 == "--" then
      local eq = string.match(src, "^%-%-%[(=*)%[", i)
      if eq then
        local _, e = string.find(src, "]" .. eq .. "]", i + 4 + #eq, true)
        i = e and (e + 1) or (n + 1)
      else
        local nl = string.find(src, "\n", i, true)
        i = nl and (nl + 1) or (n + 1)
      end
    elseif c == '"' or c == "'" then
      local q = c
      i = i + 1
      while i <= n do
        local ch = string.sub(src, i, i)
        if ch == "\\" then i = i + 2
        elseif ch == q then i = i + 1; break
        else i = i + 1 end
      end
      out[#out + 1] = ' "" '
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
  return table.concat(out)
end

function M.run()
  T.describe("v0.3.0 Execution API, Backends, 12 Gates, Replay & Static Scans", function()
    -- 1..6: ExecutionAPI catalog
    T.it("exec 01: ExecutionAPI catalog has exactly 22 entries and verified_live == 0", function()
      local c = ExecutionAPI.summary_counts()
      T.assert_eq(c.total, 22, "22 cataloged execution APIs")
      T.assert_eq(c.verified_live, 0, "verified_live must stay 0 offline")
      T.assert_true((c.documented or 0) + (c.verified_offline or 0) + (c.optional or 0)
        + (c.inferred or 0) + (c.unavailable or 0) + (c.pending_live_validation or 0) == 22)
    end)

    T.it("exec 02: all ExecutionAPI entries use canonical 7-status taxonomy", function()
      local valid = {}
      for i = 1, #ExecutionAPI.STATUSES do valid[ExecutionAPI.STATUSES[i]] = true end
      local all = ExecutionAPI.all()
      for k, v in pairs(all) do
        T.assert_true(valid[v.status] == true, "invalid status for " .. tostring(k))
      end
    end)

    T.it("exec 03: core.input.cast_self_spell is marked unavailable", function()
      local e = ExecutionAPI.get("core.input.cast_self_spell")
      T.assert_true(e ~= nil)
      T.assert_eq(e.status, "unavailable")
    end)

    T.it("exec 04: Blizzard protected WoW cast functions are explicitly unavailable", function()
      local e1 = ExecutionAPI.get("WoW.Protected.CastSpellByID")
      T.assert_true(e1 ~= nil and e1.status == "unavailable")
      T.assert_eq(e1.category, "restricted_protected_wow_api")
      local unavail = ExecutionAPI.by_status("unavailable")
      T.assert_eq(#unavail, 2)
    end)

    T.it("exec 05: ExecutionAPI.is_secret detects core.issecretvalue without throwing", function()
      local core_mock = { issecretvalue = function(v) return v == "SECRET_X" end }
      T.assert_true(ExecutionAPI.is_secret("SECRET_X", core_mock))
      T.assert_false(ExecutionAPI.is_secret("NORMAL", core_mock))
      T.assert_false(ExecutionAPI.is_secret(123, nil))
    end)

    T.it("exec 06: ExecutionAPI.probe succeeds with nil/empty env", function()
      local caps = ExecutionAPI.probe({})
      T.assert_true(type(caps) == "table")
      T.assert_false(caps.live_available == true)
    end)

    -- 7..12: Backends (manual, simulated, live preference & fallback)
    T.it("exec 07: manual backend is always available and never executes casts", function()
      local b = ExecutionBackend.create_manual_backend()
      T.assert_true(b:available())
      local r = b:execute({ spell_id = MW_TEST_SPELL, target_key = "tank1" }, 10.0)
      T.assert_false(r.executed == true)
      T.assert_eq(r.status, "manual_advisory")
    end)

    T.it("exec 08: simulated backend records cast log and tracks GCD/CD/channel deterministically", function()
      local b = ExecutionBackend.create_simulated_backend()
      local r = b:execute({ spell_id = MW_TEST_SPELL, target_key = "tank1", cast_sec = 0, cooldown_sec = 10, channel_sec = 0 }, 50.0)
      T.assert_true(r.executed == true)
      T.assert_eq(#b:get_log(), 1)
      local st = b:get_state()
      T.assert_true(st.spell_cds[MW_TEST_SPELL] ~= nil)
      b:reset()
      T.assert_eq(#b:get_log(), 0)
    end)

    T.it("exec 09: live backend prefers spell_queue over izi_sdk and core.input", function()
      local calls = {}
      local sq = { queue_spell_target = function(_, sid) calls[#calls + 1] = "sq:" .. tostring(sid); return true end }
      local core_t = { input = { cast_target_spell = function(sid) calls[#calls + 1] = "ci:" .. tostring(sid); return true end } }
      local b = ExecutionBackend.create_live_backend({ core = core_t, spell_queue = sq })
      T.assert_true(b:available())
      local r = b:execute({ spell_id = MW_TEST_SPELL, cast_type = "target", target = {} }, 10.0, "auto")
      T.assert_true(r.executed == true)
      T.assert_eq(r.transport, "spell_queue")
      T.assert_eq(calls[1], "sq:" .. tostring(MW_TEST_SPELL))
    end)

    T.it("exec 10: live backend falls back to izi_sdk when spell_queue absent", function()
      local called = false
      local izi = { spell = function() return { cast_safe = function() called = true; return true end } end }
      local b = ExecutionBackend.create_live_backend({ izi = izi, no_require_probe = true })
      T.assert_true(b:available())
      local r = b:execute({ spell_id = MW_TEST_SPELL, cast_type = "target", target = {} }, 10.0, "auto")
      T.assert_true(r.executed == true)
      T.assert_true(called)
      T.assert_eq(r.transport, "izi_sdk")
    end)

    T.it("exec 11: live backend falls back to core.input.cast_target_spell and cast_position_spell", function()
      local ci_target, ci_pos = false, false
      local core_t = { input = {
        cast_target_spell = function() ci_target = true; return true end,
        cast_position_spell = function() ci_pos = true; return true end,
      } }
      local b = ExecutionBackend.create_live_backend({ core = core_t })
      local r1 = b:execute({ spell_id = MW_TEST_SPELL, cast_type = "target", target = {} }, 10.0, "core_input")
      local r2 = b:execute({ spell_id = MW_TEST_SPELL, cast_type = "position", pos = { x = 1, y = 2, z = 0 } }, 10.0, "core_input")
      T.assert_true(r1.executed and ci_target)
      T.assert_true(r2.executed and ci_pos)
    end)

    T.it("exec 12: live backend reports unavailable gracefully and engine falls back to manual", function()
      local eng = ExecutionEngine.new({ live_backend = ExecutionBackend.create_live_backend({}) })
      local a, rec, bundle = make_fixture(100.0)
      local cfg = base_cfg("live", true)
      local res = eng:evaluate_and_execute(rec, bundle, cfg, a, 100.0)
      T.assert_false(res.executed == true)
      T.assert_eq(res.status, "advisory")
      T.assert_eq(res.reason_code, "FALLBACK_MANUAL_ADVISORY")
      T.assert_eq(eng:get_diagnostics().fallbacks, 1)
    end)

    -- 13..31: All 12 safety gates
    T.it("exec 13: default config (enabled=false, mode=manual) returns advisory only", function()
      local eng = ExecutionEngine.new()
      local a, rec, bundle = make_fixture(100.0)
      local cfg = Config.default_config()
      local res = eng:evaluate_and_execute(rec, bundle, cfg, a, 100.0)
      T.assert_eq(res.status, "advisory")
      T.assert_eq(res.reason_code, "MANUAL_ADVISORY")
    end)

    T.it("exec 14: Gate 1 rejects unloaded suite", function()
      local eng = ExecutionEngine.new()
      eng:on_unload()
      local a, rec, bundle = make_fixture(100.0)
      local res = eng:evaluate_and_execute(rec, bundle, base_cfg("simulated", true), a, 100.0)
      T.assert_eq(res.reason_code, "REJECT_UNLOADED")
    end)

    T.it("exec 15: Gate 1 rejects disabled runtime", function()
      local eng = ExecutionEngine.new()
      local a, rec, bundle = make_fixture(100.0)
      local cfg = base_cfg("simulated", true)
      cfg.runtime.enabled = false
      local res = eng:evaluate_and_execute(rec, bundle, cfg, a, 100.0)
      T.assert_eq(res.reason_code, "REJECT_SUITE_DISABLED")
    end)

    T.it("exec 16: Gate 1 immediate pause() and resume() control execution", function()
      local eng = ExecutionEngine.new()
      local a, rec, bundle = make_fixture(100.0)
      eng:pause("user_button")
      T.assert_true(eng:is_paused())
      local r1 = eng:evaluate_and_execute(rec, bundle, base_cfg("simulated", true), a, 100.0)
      T.assert_eq(r1.reason_code, "REJECT_PAUSED")
      eng:resume()
      rec.generated_at = 100.5
      local r2 = eng:evaluate_and_execute(rec, bundle, base_cfg("simulated", true), a, 100.5)
      T.assert_true(r2.executed == true)
    end)

    T.it("exec 17: Gate 1 pauseKeyVk blocks execution while held", function()
      local eng = ExecutionEngine.new()
      local a, rec, bundle = make_fixture(100.0)
      local cfg = base_cfg("simulated", true)
      cfg.execution.pauseKeyVk = 0x10
      a:set_key_pressed(0x10, true)
      local r1 = eng:evaluate_and_execute(rec, bundle, cfg, a, 100.0)
      T.assert_eq(r1.reason_code, "REJECT_PAUSE_KEYBIND")
      a:set_key_pressed(0x10, false)
      local r2 = eng:evaluate_and_execute(rec, bundle, cfg, a, 100.1)
      T.assert_true(r2.executed == true)
    end)

    T.it("exec 18: Gate 1 manual override via on_legit_spell_cast suppresses execution for override window", function()
      local eng = ExecutionEngine.new()
      local a, rec, bundle = make_fixture(100.0)
      local cfg = base_cfg("simulated", true)
      eng:on_legit_spell_cast(MW_TEST_SPELL, 100.0, cfg)
      local r1 = eng:evaluate_and_execute(rec, bundle, cfg, a, 100.3)
      T.assert_eq(r1.reason_code, "REJECT_MANUAL_OVERRIDE")
      rec.generated_at = 101.0
      local r2 = eng:evaluate_and_execute(rec, bundle, cfg, a, 101.0)
      T.assert_true(r2.executed == true)
    end)

    T.it("exec 19: Gate 1 requireInCombat rejects out-of-combat execution", function()
      local eng = ExecutionEngine.new()
      local a, rec, bundle = make_fixture(100.0, { in_combat = false })
      local cfg = base_cfg("simulated", true)
      cfg.execution.requireInCombat = true
      local r = eng:evaluate_and_execute(rec, bundle, cfg, a, 100.0)
      T.assert_eq(r.reason_code, "REJECT_OUT_OF_COMBAT")
    end)

    T.it("exec 20: Gate 2 rejects RUNTIME_ERROR, SUITE_DISABLED, idle, and nil recommendations", function()
      local eng = ExecutionEngine.new()
      local a, _, bundle = make_fixture(100.0)
      local cfg = base_cfg("simulated", true)
      T.assert_eq(eng:evaluate_and_execute(nil, bundle, cfg, a, 100.0).reason_code, "REJECT_INVALID_REC")
      T.assert_eq(eng:evaluate_and_execute({ reason_code = "RUNTIME_ERROR", spell_id = MW_TEST_SPELL }, bundle, cfg, a, 100.0).reason_code, "REJECT_NON_EXECUTABLE_REASON")
      T.assert_eq(eng:evaluate_and_execute({ reason_code = "SUITE_DISABLED", spell_id = MW_TEST_SPELL }, bundle, cfg, a, 100.0).reason_code, "REJECT_NON_EXECUTABLE_REASON")
      T.assert_eq(eng:evaluate_and_execute({ category = "idle", spell_id = 0 }, bundle, cfg, a, 100.0).reason_code, "REJECT_NON_EXECUTABLE_ACTION")
    end)

    T.it("exec 21: Gate 2 rejects low confidence unless emergency", function()
      local eng = ExecutionEngine.new()
      local a, rec, bundle = make_fixture(100.0, { confidence = 0.20 })
      local cfg = base_cfg("simulated", true)
      T.assert_eq(eng:evaluate_and_execute(rec, bundle, cfg, a, 100.0).reason_code, "REJECT_LOW_CONFIDENCE")
      rec.category = "emergency"
      rec.execution_meta.emergency = true
      T.assert_true(eng:evaluate_and_execute(rec, bundle, cfg, a, 100.0).executed == true)
    end)

    T.it("exec 22: Gate 3 rejects stale recommendations, NaN timestamps, and future timestamps", function()
      local eng = ExecutionEngine.new()
      local a, rec, bundle = make_fixture(100.0, { generated_at = 99.0 })
      local cfg = base_cfg("simulated", true)
      T.assert_eq(eng:evaluate_and_execute(rec, bundle, cfg, a, 100.0).reason_code, "REJECT_STALE_RECOMMENDATION")
      T.assert_eq(eng:evaluate_and_execute(rec, bundle, cfg, a, 0 / 0).reason_code, "REJECT_CLOCK_ANOMALY")
      rec.generated_at = 105.0
      T.assert_eq(eng:evaluate_and_execute(rec, bundle, cfg, a, 100.0).reason_code, "REJECT_CLOCK_ANOMALY")
    end)

    T.it("exec 23: Gate 4 blocks secret spell_id, target, or position values", function()
      local eng = ExecutionEngine.new()
      local a, rec, bundle = make_fixture(100.0)
      a._core = { issecretvalue = function(v) return v == MW_TEST_SPELL or v == "SECRET_TGT" end }
      local r1 = eng:evaluate_and_execute(rec, bundle, base_cfg("simulated", true), a, 100.0)
      T.assert_eq(r1.reason_code, "REJECT_SECRET_VALUE")
      a._core = { issecretvalue = function(v) return v == "SECRET_TGT" end }
      rec.target_name = "SECRET_TGT"
      local r2 = eng:evaluate_and_execute(rec, bundle, base_cfg("simulated", true), a, 100.0)
      T.assert_eq(r2.reason_code, "REJECT_SECRET_VALUE")
    end)

    T.it("exec 24: Gate 5 rejects unlearned or unavailable spells", function()
      local eng = ExecutionEngine.new()
      local a, rec, bundle = make_fixture(100.0)
      a:set_learned({})
      T.assert_eq(eng:evaluate_and_execute(rec, bundle, base_cfg("simulated", true), a, 100.0).reason_code, "REJECT_SPELL_NOT_LEARNED")
      a:set_learned({ [MW_TEST_SPELL] = true })
      rec.execution_meta.unavailable = true
      T.assert_eq(eng:evaluate_and_execute(rec, bundle, base_cfg("simulated", true), a, 100.0).reason_code, "REJECT_UNAVAILABLE_SPELL")
    end)

    T.it("exec 25: Gate 6 rejects dead, ghost, disconnected, and invalid targets", function()
      local eng = ExecutionEngine.new()
      local cfg = base_cfg("simulated", true)
      local a1, r1, b1 = make_fixture(100.0, { dead = true })
      T.assert_eq(eng:evaluate_and_execute(r1, b1, cfg, a1, 100.0).reason_code, "REJECT_TARGET_DEAD")
      local a2, r2, b2 = make_fixture(100.0, { connected = false })
      T.assert_eq(eng:evaluate_and_execute(r2, b2, cfg, a2, 100.0).reason_code, "REJECT_TARGET_DISCONNECTED")
      local a3, r3, b3 = make_fixture(100.0, { execution_meta = { cast_type = "position" } })
      r3.pos = { x = 0 / 0, y = 1 }
      T.assert_eq(eng:evaluate_and_execute(r3, b3, cfg, a3, 100.0).reason_code, "REJECT_INVALID_POSITION")
    end)

    T.it("exec 26: Gate 7 rejects out-of-range and out-of-LoS targets", function()
      local eng = ExecutionEngine.new()
      local cfg = base_cfg("simulated", true)
      local a1, r1, b1 = make_fixture(100.0, { dist = 55 })
      T.assert_eq(eng:evaluate_and_execute(r1, b1, cfg, a1, 100.0).reason_code, "REJECT_OUT_OF_RANGE")
      local a2, r2, b2 = make_fixture(100.0, { in_los = false })
      T.assert_eq(eng:evaluate_and_execute(r2, b2, cfg, a2, 100.0).reason_code, "REJECT_OUT_OF_LOS")
    end)

    T.it("exec 27: Gate 8 rejects cooldown (no charges) and insufficient mana", function()
      local eng = ExecutionEngine.new()
      local cfg = base_cfg("simulated", true)
      local a1, r1, b1 = make_fixture(100.0, {
        cooldowns = { by_id = { [MW_TEST_SPELL] = { spell_id = MW_TEST_SPELL, charges = 0, remaining = 5.0 } } },
      })
      T.assert_eq(eng:evaluate_and_execute(r1, b1, cfg, a1, 100.0).reason_code, "REJECT_ON_COOLDOWN")
      local a2, r2, b2 = make_fixture(100.0, { mana_pct = 1.0 })
      T.assert_eq(eng:evaluate_and_execute(r2, b2, cfg, a2, 100.0).reason_code, "REJECT_INSUFFICIENT_MANA")
    end)

    T.it("exec 28: Gate 9 blocks active cast and GCD outside queueWindowSec", function()
      local eng = ExecutionEngine.new()
      local cfg = base_cfg("simulated", true)
      local a1, r1, b1 = make_fixture(100.0, { casting = true, cast_remaining = 0.8 })
      T.assert_eq(eng:evaluate_and_execute(r1, b1, cfg, a1, 100.0).reason_code, "REJECT_CASTING")
      local a2, r2, b2 = make_fixture(100.0, { gcd = 0.8 })
      T.assert_eq(eng:evaluate_and_execute(r2, b2, cfg, a2, 100.0).reason_code, "REJECT_ON_GCD")
      b2.combat.gcd = 0.10
      T.assert_true(eng:evaluate_and_execute(r2, b2, cfg, a2, 100.0).executed == true)
    end)

    T.it("exec 29: Gate 9 allows instant during Soothing Mist, protects Celestial Conduit, and cancels on emergency", function()
      local eng = ExecutionEngine.new()
      local cfg = base_cfg("simulated", true)
      local a1, r1, b1 = make_fixture(100.0, {
        channeling = true,
        channel_spell_id = MW_SOOTHING,
        execution_meta = { cast_type = "target", range_yd = 40, allows_instant_during_channel = true },
      })
      T.assert_true(eng:evaluate_and_execute(r1, b1, cfg, a1, 100.0).executed == true)

      local a2, r2, b2 = make_fixture(101.0, {
        channeling = true,
        channel_spell_id = MW_CONDUIT,
        execution_meta = {
          cast_type = "target", range_yd = 40,
          protected_channel_ids = { [MW_CONDUIT] = true },
          emergency_cancellable = true,
        },
      })
      T.assert_eq(eng:evaluate_and_execute(r2, b2, cfg, a2, 101.0).reason_code, "REJECT_CHANNEL_PROTECTED")

      local sim = eng:get_backend("simulated")
      sim:reset()
      local seed_res = sim:execute({ spell_id = MW_SOOTHING, target_key = "tank1", cast_sec = 0, channel_sec = 8.0 }, 100.0)
      T.assert_true(seed_res.executed == true)
      local a3, r3, b3 = make_fixture(102.0, {
        spell_id = MW_EMERG,
        category = "emergency",
        channeling = true,
        channel_spell_id = MW_SOOTHING,
        execution_meta = { cast_type = "target", range_yd = 40, emergency = true, emergency_cancellable = true },
      })
      local res3 = eng:evaluate_and_execute(r3, b3, cfg, a3, 102.0)
      T.assert_true(res3.executed == true)
      T.assert_true(res3.channel_cancelled == true)
    end)

    T.it("exec 30: Gate 10 rejects casted spells while moving but allows cast_while_moving", function()
      local eng = ExecutionEngine.new()
      local cfg = base_cfg("simulated", true)
      local a, rec, bundle = make_fixture(100.0, {
        moving = true,
        execution_meta = { cast_type = "target", range_yd = 40, cast_while_moving = false },
      })
      T.assert_eq(eng:evaluate_and_execute(rec, bundle, cfg, a, 100.0).reason_code, "REJECT_MOVING")
      rec.execution_meta.cast_while_moving = true
      T.assert_true(eng:evaluate_and_execute(rec, bundle, cfg, a, 100.0).executed == true)
    end)

    T.it("exec 31: Gate 11 blocks duplicate requests inside dedupeWindowSec unless emergency preempt", function()
      local eng = ExecutionEngine.new()
      local cfg = base_cfg("simulated", true)
      local a, rec, bundle = make_fixture(100.0)
      rec.execution_meta.cast_sec = 0
      rec.execution_meta.off_gcd = true
      T.assert_true(eng:evaluate_and_execute(rec, bundle, cfg, a, 100.0).executed == true)
      rec.generated_at = 100.05
      T.assert_eq(eng:evaluate_and_execute(rec, bundle, cfg, a, 100.05).reason_code, "REJECT_DUPLICATE_REQUEST")
      rec.category = "emergency"
      rec.execution_meta.emergency = true
      T.assert_true(eng:evaluate_and_execute(rec, bundle, cfg, a, 100.05).executed == true)
    end)

    -- 32..35: Bounds, Replay & Telemetry
    T.it("exec 32: history/failure/dedupe buffers remain strictly bounded", function()
      local eng = ExecutionEngine.new()
      local cfg = base_cfg("simulated", true)
      cfg.execution.dedupeWindowSec = 0
      local a, rec, bundle = make_fixture(1.0)
      for i = 1, 320 do
        rec.generated_at = i
        eng:evaluate_and_execute(rec, bundle, cfg, a, i)
      end
      T.assert_true(#eng:get_history() <= 256)
      T.assert_true(#eng:get_failures() <= 64)
      T.assert_true(eng:get_diagnostics().dedupe_count <= 64)
    end)

    T.it("exec 33: RuntimeManager routes on_legit_spell_cast and on_unload into ExecutionEngine", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 50 })
      local a = MockAdapter.new({ now = 200.0, player = me, objects = members })
      local rm = RuntimeManager.new(a)
      rm.config.execution.enabled = true
      rm.config.execution.mode = "simulated"
      rm:on_legit_spell_cast(MW_TEST_SPELL, 200.0)
      T.assert_true(rm.execution_engine:get_diagnostics().override_active == true)
      rm:on_unload()
      T.assert_true(rm.execution_engine:get_diagnostics().unloaded == true)
    end)

    T.it("exec 34: Replay.replay_with_execution is deterministic and traces_equal catches execution diffs", function()
      local snaps = {
        { t = 10.0, in_combat = true, learned = { MW_TEST_SPELL, 115151, MW_EMERG },
          player = { name = "Me", hp_pct = 95, mana_pct = 85 },
          members = {
            { name = "Me", is_self = true, role = "healer", hp_pct = 95 },
            { name = "Tank", role = "tank", hp_pct = 40 },
          } },
        { t = 10.5, in_combat = true, learned = { MW_TEST_SPELL, 115151, MW_EMERG },
          player = { name = "Me", hp_pct = 95, mana_pct = 82 },
          members = {
            { name = "Me", is_self = true, role = "healer", hp_pct = 95 },
            { name = "Tank", role = "tank", hp_pct = 35 },
          } },
      }
      local t1, e1 = Replay.replay_with_execution(snaps)
      local t2, e2 = Replay.replay_with_execution(snaps)
      T.assert_nil(e1); T.assert_nil(e2)
      local eq, diff = Replay.traces_equal(t1, t2)
      T.assert_true(eq, tostring(diff))
      T.assert_true(type(t1[1].execution) == "table")
      T.assert_true(type(t1[1].encounter_intel) == "table")
      local t3 = Util.deep_copy(t2)
      t3[1].execution.status = "tampered"
      local eq2 = Replay.traces_equal(t1, t3)
      T.assert_false(eq2)
    end)

    T.it("exec 35: Telemetry.record_execution bounds buffer and surfaces in JSON & HTML exports", function()
      local cfg = Config.default_config()
      cfg.telemetry.maxExecutions = 5
      local tel = Telemetry.new(cfg)
      for i = 1, 12 do
        tel:record_execution({
          at = i, status = (i % 2 == 0) and "executed" or "rejected",
          executed = (i % 2 == 0), mode = "simulated", backend = "simulated",
          reason_code = (i % 2 == 0) and "SIMULATED_EXECUTED" or "REJECT_PAUSED",
          spell_id = MW_TEST_SPELL, target_key = "tank1",
        })
      end
      local d = tel:diagnostic_summary()
      T.assert_eq(d.counts.executions, 5)
      T.assert_eq(d.counts.total_executions, 12)
      T.assert_eq(d.counts.total_executions_dispatched, 6)
      T.assert_eq(d.counts.total_executions_blocked, 6)
      local j = tel:export_json()
      T.assert_true(string.find(j, '"executions":', 1, true) ~= nil)
      local h = tel:export_html()
      T.assert_true(string.find(h, "Execution Decisions", 1, true) ~= nil)
    end)

    -- 36..40: Full-suite static scans INCLUDING execution/
    T.it("exec 36: static scan (incl. execution/) has zero Blizzard protected cast calls", function()
      local files = list_all_prod_files_incl_exec()
      T.assert_true(#files >= 45)
      local banned = { "CastSpellByID", "CastSpellByName", "RunMacroText", "UseAction", "TargetUnit" }
      for i = 1, #files do
        local src = strip_comments_and_strings(read_file(files[i]) or "")
        for b = 1, #banned do
          T.assert_false(string.find(src, banned[b], 1, true) ~= nil,
            "banned protected API " .. banned[b] .. " in " .. files[i])
        end
      end
    end)

    T.it("exec 37: static scan (incl. execution/) has zero jit.off or jit.opt calls", function()
      local files = list_all_prod_files_incl_exec()
      for i = 1, #files do
        local src = strip_comments_and_strings(read_file(files[i]) or "")
        T.assert_false(string.find(src, "jit.off", 1, true) ~= nil, "jit.off in " .. files[i])
        T.assert_false(string.find(src, "jit.opt", 1, true) ~= nil, "jit.opt in " .. files[i])
      end
    end)

    T.it("exec 38: static scan (incl. execution/) keeps Mistweaver spell IDs out of generic layers", function()
      local files = list_all_prod_files_incl_exec()
      local mw_ids = { "115151", "116670", "124682", "115175", "443028", "115294", "116849", "115310", "388615", "399491" }
      for i = 1, #files do
        local f = files[i]
        if not string.find(f, "^specs/monk/") and not string.find(f, "^data/") then
          local src = strip_comments_and_strings(read_file(f) or "")
          for m = 1, #mw_ids do
            T.assert_false(string.find(src, "%f[%d]" .. mw_ids[m] .. "%f[%D]") ~= nil,
              "hardcoded MW spell ID " .. mw_ids[m] .. " in generic file " .. f)
          end
        end
      end
    end)

    T.it("exec 39: static scan keeps cast_target_spell/queue_spell_target/cast_safe strictly inside execution/", function()
      local files = list_all_prod_files_incl_exec()
      local transports = { "cast_target_spell", "cast_position_spell", "queue_spell_target", "queue_spell_position", "cast_safe" }
      for i = 1, #files do
        local f = files[i]
        if not string.find(f, "^execution/") then
          local src = strip_comments_and_strings(read_file(f) or "")
          for k = 1, #transports do
            T.assert_false(string.find(src, transports[k], 1, true) ~= nil,
              "transport call " .. transports[k] .. " leaked into " .. f)
          end
        end
      end
    end)

    T.it("exec 40: execution modules survive nil os global without crashing", function()
      local orig_os = _G.os
      _G.os = nil
      local ok, err = pcall(function()
        local eng = ExecutionEngine.new()
        local a, rec, bundle = make_fixture(100.0)
        local r = eng:evaluate_and_execute(rec, bundle, base_cfg("simulated", true), a, 100.0)
        assert(r.executed == true)
      end)
      _G.os = orig_os
      T.assert_true(ok, tostring(err))
    end)
  end)
end

return M
