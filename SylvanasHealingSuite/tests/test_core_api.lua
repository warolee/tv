--[[ SylvanasHealingSuite — tests/test_core_api.lua
     Core infrastructure, API capability catalog, APIAdapter contract,
     dual-season Config, sandboxed Persistence, SpecRegistry v3, Profiler,
     GroupModel, and RuntimeManager orchestration tests.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local T = require("tests/test_framework")
local MockAdapter = require("tests/mock_adapter")
local Util = require("core/util")
local APICapabilities = require("core/api_capabilities")
local APIAdapter = require("core/api_adapter")
local Config = require("core/config")
local Persistence = require("core/persistence")
local SpecRegistry = require("core/spec_registry")
local Profiler = require("core/profiler")
local GroupModel = require("core/group_model")
local RuntimeManager = require("core/runtime_manager")

local M = {}

local function make_valid_spec(overrides)
  local s = {
    id = "test_healer",
    key = "test_healer",
    class_id = 99,
    spec_id = 1,
    spec_name = "Test Healer",
    role = "healer",
    contract_version = 3,
    recommend = function(_ctx)
      return {
        action_id = "test_heal",
        spell_id = 1001,
        spell_name = "Test Heal",
        category = "healing",
        reason_code = "TEST_OK",
        reason = "unit test",
        confidence = 0.8,
        manual_control = true,
      }
    end,
  }
  if type(overrides) == "table" then
    for k, v in pairs(overrides) do
      s[k] = v
    end
  end
  return s
end

local function with_global_core(fake_core, fn)
  local prev = rawget(_G, "core")
  rawset(_G, "core", fake_core)
  local ok, res = pcall(fn)
  rawset(_G, "core", prev)
  if not ok then
    error(res, 2)
  end
  return res
end

function M.run()
  T.describe("Core API, Config, Persistence, Registry & RuntimeManager", function()
    -- 1-5: Util
    T.it("util: safe_num, clamp, round handle NaN, +/-inf, and non-numbers", function()
      local nan = 0 / 0
      T.assert_eq(Util.safe_num(nan, 7), 7, "NaN fallback")
      T.assert_eq(Util.safe_num(math.huge, -1), -1, "+inf fallback")
      T.assert_eq(Util.safe_num(-math.huge, 3), 3, "-inf fallback")
      T.assert_eq(Util.safe_num("bad", 9), 9, "string fallback")
      T.assert_eq(Util.safe_num(42.5, 0), 42.5, "finite preserved")
      T.assert_eq(Util.clamp(nan, 1, 5), 1, "clamp NaN")
      T.assert_eq(Util.clamp(99, 1, 5), 5, "clamp hi")
      T.assert_eq(Util.clamp(-4, 1, 5), 1, "clamp lo")
      T.assert_near(Util.round(3.14159, 2), 3.14, 1e-9, "round positive")
      T.assert_near(Util.round(-3.146, 2), -3.15, 1e-9, "round negative")
      T.assert_eq(Util.round(nan, 2), 0, "round NaN")
    end)

    T.it("util: percentiles computes exact stats and ignores non-finite values", function()
      local empty = Util.percentiles({})
      T.assert_eq(empty.count, 0)
      T.assert_eq(empty.p95, 0)
      local src = { 10, 50, 20, 0 / 0, math.huge, 40, 30, "x" }
      local st = Util.percentiles(src)
      T.assert_eq(st.count, 5, "filters invalid samples")
      T.assert_eq(st.min, 10)
      T.assert_eq(st.median, 30)
      T.assert_near(st.mean, 30, 1e-9)
      T.assert_near(st.p95, 48, 1e-9)
      T.assert_near(st.p99, 49.6, 1e-9)
      T.assert_eq(st.max, 50)
      T.assert_eq(src[1], 10, "does not mutate caller array")
    end)

    T.it("util: serialize_lua / parse_lua_data round-trips keywords and rejects executable Lua", function()
      local tbl = {
        ["end"] = true,
        ["function"] = "safe_str",
        ["local"] = 42,
        nested = { arr = { 1, 2, 3 }, flag = false, txt = "line1\n\"quoted\"\t\\" },
      }
      local text = "return " .. Util.serialize_lua(tbl)
      local parsed, err = Util.parse_lua_data(text)
      T.assert_nil(err, "valid round-trip should not error")
      T.assert_true(parsed["end"])
      T.assert_eq(parsed["function"], "safe_str")
      T.assert_eq(parsed["local"], 42)
      T.assert_false(parsed.nested.flag)
      T.assert_eq(parsed.nested.arr[3], 3)
      T.assert_eq(parsed.nested.txt, "line1\n\"quoted\"\t\\")

      -- Reject executable payloads, bytecode, non-finite numbers, excessive depth
      local p1, e1 = Util.parse_lua_data("return (function() os.execute('id') return {} end)()")
      T.assert_nil(p1); T.assert_not_nil(e1)
      local p2, e2 = Util.parse_lua_data("local x = 1; return {x=x}")
      T.assert_nil(p2); T.assert_not_nil(e2)
      local p3, e3 = Util.parse_lua_data("\27LuaQ\0\0\0")
      T.assert_nil(p3); T.assert_not_nil(e3)
      local p4, e4 = Util.parse_lua_data("{a=1e999}")
      T.assert_nil(p4); T.assert_not_nil(e4)
      local deep = string.rep("{", 40) .. string.rep("}", 40)
      local p5, e5 = Util.parse_lua_data(deep, { max_depth = 16 })
      T.assert_nil(p5); T.assert_not_nil(e5)
    end)

    T.it("util: encode_json, csv_escape, html_escape handle special & control chars", function()
      local ctrl = "a" .. string.char(0) .. string.char(7) .. "\n\"\\b"
      local j = Util.encode_json({
        arr = Util.json_array({}),
        s = ctrl,
        n = 0 / 0,
        f = false,
      })
      T.assert_true(string.find(j, '"arr":[]', 1, true) ~= nil, "empty json_array emits []")
      T.assert_true(string.find(j, "\\u0000", 1, true) ~= nil, "NUL escaped")
      T.assert_true(string.find(j, "\\u0007", 1, true) ~= nil, "BEL escaped")
      T.assert_true(string.find(j, '"n":0', 1, true) ~= nil, "NaN encoded as 0")
      T.assert_true(string.find(j, '"f":false', 1, true) ~= nil, "false preserved")
      T.assert_eq(Util.csv_escape('a,"b"\nc'), '"a,""b""\nc"')
      T.assert_eq(Util.csv_escape("plain"), "plain")
      T.assert_eq(Util.html_escape("<script>'&\"</script>"), "&lt;script&gt;&#39;&amp;&quot;&lt;/script&gt;")
    end)

    T.it("util: safe_method preserves false and RingBuffer orders chronologically", function()
      local obj = {
        get_false = function() return false end,
        get_nil = function() return nil end,
        boom = function() error("explode") end,
      }
      T.assert_false(Util.safe_method(obj, "get_false", true), "must preserve false")
      T.assert_nil(Util.safe_method(obj, "get_nil", "fallback"), "must preserve nil")
      T.assert_eq(Util.safe_method(obj, "boom", "safe"), "safe", "catches throw")
      T.assert_eq(Util.safe_method(obj, "missing", 99), 99, "missing fallback")

      local rb = Util.new_ring_buffer(3)
      rb:push("a"); rb:push("b"); rb:push("c"); rb:push("d")
      T.assert_eq(rb:count(), 3)
      T.assert_eq(rb:capacity(), 3)
      T.assert_eq(rb:latest(), "d")
      local arr = rb:to_array()
      T.assert_eq(arr[1], "b")
      T.assert_eq(arr[2], "c")
      T.assert_eq(arr[3], "d")
    end)

    -- 6: Util throttle_error backward clock reset & label cap
    T.it("util: throttle_error resets gate on backward clock jump and caps labels", function()
      Util.reset_error_throttle()
      local t = 100.0
      local logs = {}
      local ctx = {
        now = function() return t end,
        throttle = 5.0,
        warn = function(m) logs[#logs + 1] = m end,
      }
      T.assert_true(Util.throttle_error("lbl", "e1", ctx))
      t = 101.0
      T.assert_false(Util.throttle_error("lbl", "e2", ctx))
      t = 50.0 -- backward jump
      T.assert_true(Util.throttle_error("lbl", "e3", ctx))
      T.assert_eq(#logs, 2)
      -- Cap check (256 labels)
      for i = 1, 300 do
        Util.throttle_error("cap_" .. tostring(i), "err", ctx)
      end
      Util.reset_error_throttle()
    end)

    -- 7-8: APICapabilities
    T.it("api_capabilities: catalog has 113 entries across all 7 valid statuses (verified_live=0)", function()
      local counts = APICapabilities.summary_counts()
      T.assert_eq(counts.total, 113, "expected 113 catalog entries")
      T.assert_eq(#APICapabilities.STATUSES, 7, "expected 7 canonical Phase 2 statuses")
      T.assert_eq(counts.verified_live, 0, "offline tests must never mark APIs as verified_live")
      T.assert_eq(counts.verified_offline, 5, "expected 5 offline-verified module entries")
      T.assert_eq(counts.optional, 9, "expected 9 optional capability entries including ExBoss/ExwindTools")
      local eb_entry = APICapabilities.get("ExBoss")
      local ew_entry = APICapabilities.get("ExwindTools")
      T.assert_not_nil(eb_entry)
      T.assert_not_nil(ew_entry)
      T.assert_eq(eb_entry.status, "optional")
      T.assert_eq(ew_entry.status, "optional")
      local sum = 0
      for i = 1, #APICapabilities.STATUSES do
        local st = APICapabilities.STATUSES[i]
        T.assert_not_nil(counts[st], "status count missing: " .. st)
        sum = sum + counts[st]
      end
      T.assert_eq(sum, counts.total, "status counts sum to total")
      local cast_entry = APICapabilities.get("core.input.cast_target_spell")
      T.assert_not_nil(cast_entry)
      T.assert_eq(cast_entry.status, "unavailable")
      T.assert_eq(cast_entry.category, "policy_disabled")
      T.assert_eq(cast_entry.disabled_reason, "intentionally_disabled_manual_control")
    end)

    T.it("api_capabilities: all() and get() return defensive copies", function()
      local e1 = APICapabilities.get("core.time")
      e1.status = "verified"
      local e2 = APICapabilities.get("core.time")
      T.assert_eq(e2.status, "pending_live_validation", "catalog must remain immutable")
      local pending = APICapabilities.by_status("pending_live_validation")
      T.assert_true(#pending >= 5)
      T.assert_eq(#APICapabilities.by_status("bogus_status"), 0)
    end)

    -- 9-13: APIAdapter
    T.it("api_adapter: live adapter exposes zero cast methods and honors manual_control_only", function()
      local adapter = with_global_core(nil, function() return APIAdapter.create_live() end)
      T.assert_true(adapter.manual_control_only)
      T.assert_false(adapter.is_mock)
      for k, _ in pairs(adapter) do
        local lk = string.lower(tostring(k))
        T.assert_false(string.find(lk, "cast_target", 1, true) ~= nil, "no cast_target method: " .. lk)
        T.assert_false(string.find(lk, "cast_spell", 1, true) ~= nil, "no cast_spell method: " .. lk)
        T.assert_false(string.find(lk, "cast_position", 1, true) ~= nil, "no cast_position method: " .. lk)
      end
      T.assert_nil(adapter:get_local_player())
      T.assert_eq(#adapter:get_all_objects(), 0)
      T.assert_false(adapter:write_data_file("a/b.lua", "x", "a"), "write returns false when core absent")
    end)

    T.it("api_adapter: missing core/APIs degrade gracefully and cache capabilities 5s", function()
      local t = 10.0
      local fake_core = {
        time = function() return t end,
        get_ping = function() return 99999 end,
        log = function() end,
      }
      local adapter = with_global_core(fake_core, function() return APIAdapter.create_live() end)
      local c1 = adapter:capabilities(true)
      T.assert_true(c1.core)
      T.assert_false(c1.object_manager)
      T.assert_false(c1.spell_book)
      T.assert_false(c1.file_io)
      T.assert_true(c1.manual_control_only)
      T.assert_eq(adapter:get_ping_ms(), 5000, "ping clamped to 5000")
      local c2 = adapter:capabilities()
      T.assert_eq(c1, c2, "cached within 5s TTL")
      t = 16.0
      local c3 = adapter:capabilities()
      T.assert_true(c1 ~= c3, "refreshed after 5s TTL")
      -- Backward clock jump forces refresh
      t = 2.0
      local c4 = adapter:capabilities()
      T.assert_true(c3 ~= c4, "refreshed on backward clock")
    end)

    T.it("api_adapter: [BUG-01] CAP_DEGRADATION_SPECS sound catalog_key exists in api_capabilities", function()
      local adapter = with_global_core(nil, function() return APIAdapter.create_live() end)
      local deg = adapter:degraded_capabilities(true)
      local found_sound = nil
      for i = 1, #deg do
        if deg[i].capability == "sound" then
          found_sound = deg[i]
        end
      end
      T.assert_not_nil(found_sound, "sound should be degraded when core absent")
      local cat = APICapabilities.get(found_sound.catalog_key)
      T.assert_not_nil(cat, "sound catalog_key '" .. tostring(found_sound.catalog_key) .. "' must exist in APICapabilities")
    end)

    T.it("api_adapter: handles malformed returns and separates allies vs enemies", function()
      local me = MockAdapter.make_unit({ name = "Me", pos = { x = 0, y = 0, z = 0 }, friendly = true, hostile = false, party_member = true })
      local ally = MockAdapter.make_unit({ name = "Ally", pos = { x = 10, y = 0, z = 0 }, friendly = true, hostile = false, party_member = true })
      local far_ally = MockAdapter.make_unit({ name = "FarAlly", pos = { x = 100, y = 0, z = 0 }, friendly = true, hostile = false, party_member = true })
      local enemy = MockAdapter.make_unit({ name = "Boss", pos = { x = 5, y = 0, z = 0 }, friendly = false, hostile = true, is_player = false, party_member = false, in_combat = true })
      local dead_enemy = MockAdapter.make_unit({ name = "DeadAdd", pos = { x = 5, y = 0, z = 0 }, friendly = false, hostile = true, is_player = false, party_member = false, in_combat = true, dead = true })
      local nan_unit = MockAdapter.make_unit({ name = "NanPos", pos = { x = 0 / 0, y = 0, z = 0 }, friendly = true, hostile = false, party_member = true })
      local objs = { me, ally, far_ally, enemy, dead_enemy, nan_unit }
      local fake_core = {
        time = function() return 50 end,
        object_manager = {
          get_local_player = function() return me end,
          get_all_objects = function() return objs end,
        },
        spell_book = {
          has_spell = function() error("boom") end,
          get_spell_cooldown = function() return 0 / 0 end,
          get_spell_costs = function() return "not_a_table" end,
          get_spell_max_range = function() return -5 end,
        },
        graphics = {
          w2s = function() return { x = 0 / 0, y = 10 } end,
          get_screen_size = function() return { x = -1, y = 1080 } end,
        },
      }
      local adapter = with_global_core(fake_core, function() return APIAdapter.create_live() end)
      local allies = adapter:get_ally_list_around({ x = 0, y = 0, z = 0 }, 40, true, true, false)
      T.assert_eq(#allies, 2, "only Me and Ally within 40y (excludes far, enemy, NaN pos)")
      local enemies = adapter:get_enemy_list_around({ x = 0, y = 0, z = 0 }, 40, false, false)
      T.assert_eq(#enemies, 1, "only live in-combat enemy")
      T.assert_false(adapter:has_spell(123))
      T.assert_eq(adapter:get_spell_cooldown(123), 0)
      T.assert_eq(adapter:get_spell_resource_cost(123, 0, 777), 777)
      T.assert_eq(adapter:get_spell_max_range(123), 0)
      T.assert_nil(adapter:w2s({ x = 0, y = 0, z = 0 }), "NaN w2s rejected")
      T.assert_nil(adapter:get_screen_size(), "negative screen size rejected")
    end)

    T.it("api_adapter: register_addon_bridges wires DBM and callable-table LibStub BigWigs", function()
      local dbm_cbs = {}
      local bw_msgs = {}
      local fake_dbm = {
        RegisterCallback = function(_self, ev, fn) dbm_cbs[ev] = fn end,
      }
      local fake_ace = {
        RegisterMessage = function(_self, ev, fn) bw_msgs[ev] = fn end,
      }
      local fake_libstub = setmetatable({
        GetLibrary = function(_self, name)
          if name == "AceEvent-3.0" then return fake_ace end
          return nil
        end,
      }, {
        __call = function(_, name)
          if name == "AceEvent-3.0" then return fake_ace end
          return nil
        end,
      })
      local prev_dbm, prev_ls = rawget(_G, "DBM"), rawget(_G, "LibStub")
      rawset(_G, "DBM", fake_dbm)
      rawset(_G, "LibStub", fake_libstub)
      local ok, err = pcall(function()
        local adapter = with_global_core({ time = function() return 10 end }, function() return APIAdapter.create_live() end)
        local seen = {}
        local res = adapter:register_addon_bridges({
          on_timer_start = function(src, id, sid, sec, msg)
            seen[#seen + 1] = { "start", src, id, sid, sec, msg }
          end,
          on_timer_stop = function(src, id)
            seen[#seen + 1] = { "stop", src, id }
          end,
          on_message = function(src, sid, msg)
            seen[#seen + 1] = { "msg", src, sid, msg }
          end,
        })
        T.assert_true(res.dbm)
        T.assert_true(res.bigwigs)
        dbm_cbs["DBM_TimerStart"]("DBM_TimerStart", "t1", "Raid Nova", 12, nil, nil, 99911)
        dbm_cbs["DBM_TimerStop"]("DBM_TimerStop", "t1")
        bw_msgs["BigWigs_StartBar"]("BigWigs_StartBar", {}, 88822, "Tank Slam", 8.5)
        bw_msgs["BigWigs_StopBars"]("BigWigs_StopBars", {})
        bw_msgs["BigWigs_Message"]("BigWigs_Message", {}, 88822, "Phase 2")
        T.assert_eq(#seen, 5)
        T.assert_eq(seen[1][2], "DBM")
        T.assert_eq(seen[1][5], 12)
        T.assert_eq(seen[3][2], "BigWigs")
        T.assert_eq(seen[3][4], 88822)
        T.assert_eq(seen[4][3], "*")
        T.assert_eq(seen[5][1], "msg")
      end)
      rawset(_G, "DBM", prev_dbm)
      rawset(_G, "LibStub", prev_ls)
      if not ok then error(err, 0) end
    end)

    T.it("api_adapter: ExBoss Scheduler polling handles fixed/fixed_ai/trash/blizzard, GetTime offset, secrets, and ExwindTools cleanup", function()
      local prev_exboss = rawget(_G, "ExBoss")
      local prev_exwind = rawget(_G, "ExwindTools")
      local prev_gettime = rawget(_G, "GetTime")
      local prev_secret = rawget(_G, "issecretvalue")

      local wow_t = 54321.5
      local secret_tag = { __secret = true }
      local secret_str = setmetatable({}, {
        __concat = function() error("secret value tainted concat") end,
        __tostring = function() return "<secret>" end,
      })
      local active_timers = {
        { id = "fx_1", source = "fixed", spellID = 440100, displayName = "Raid Pulse", timerBarName = "Raid Pulse", castTime = wow_t + 8.0, duration = 20.0, encounterID = 3101 },
        { id = "ai_1", source = "fixed_ai", spellID = 440101, baseDisplayName = "Tank Slam", castTime = wow_t + 4.5, duration = 15.0, fixedAIPaused = false },
        { id = "ai_paused", source = "fixed_ai", spellID = 440102, timerBarName = "Paused Slam", castTime = wow_t + 1.0, pausedRemaining = 11.2, duration = 15.0, fixedAIPaused = true },
        { id = "tr_1", source = "trash", spellID = 440103, timerBarName = "Shockwave", castTime = wow_t + 6.0, duration = 18.0 },
        { id = "tr_ready", source = "trash", spellID = 440104, timerBarName = "Ready CD", castTime = wow_t + 10.0, trashReadyAt = wow_t - 1.0 },
        { id = "blz_sec", source = "blizzard", timelineEventID = "ev99", spellID = 440105, displayName = secret_str, timerBarName = secret_tag, castTime = wow_t + 5.0, duration = 12.0 },
        { id = "off_1", source = "fixed", spellID = 440106, timerBarName = "Disabled", castTime = wow_t + 9.0, disabled = true },
        { id = "fired_1", source = "fixed", spellID = 440107, timerBarName = "Fired", castTime = wow_t + 9.0, castFired = true },
        { id = "exp_1", source = "fixed", spellID = 440108, timerBarName = "Expired", castTime = wow_t - 0.5 },
      }
      local registered_ew = {}
      local unregistered_ew = {}
      local fake_exboss = {
        Timeline = {
          Scheduler = {
            GetActiveTimers = function() return active_timers end,
            GetCurrentEncounterID = function() return 3101 end,
          },
        },
      }
      local fake_exwind = {
        RegisterEvent = function(_self, ev, owner, fn)
          registered_ew[ev] = { owner = owner, fn = fn }
        end,
        UnregisterEvent = function(_self, ev, owner)
          unregistered_ew[ev] = owner
          registered_ew[ev] = nil
        end,
      }
      rawset(_G, "ExBoss", fake_exboss)
      rawset(_G, "ExwindTools", fake_exwind)
      rawset(_G, "GetTime", function() return wow_t end)
      rawset(_G, "issecretvalue", function(v) return v == secret_str or v == secret_tag end)

      local ok, err = pcall(function()
        local adapter = with_global_core({
          time = function() return 100.0 end,
          spell_book = { get_spell_name = function() return nil end },
        }, function() return APIAdapter.create_live() end)

        local caps = adapter:capabilities(true)
        T.assert_true(caps.exboss)
        T.assert_true(caps.exwindtools)

        local list = adapter:get_exboss_timers()
        T.assert_not_nil(list)
        T.assert_eq(#list, 5, "should skip disabled, castFired, trashReadyAt, and expired timers")

        local by_id = {}
        for i = 1, #list do
          by_id[list[i].id] = list[i]
        end
        T.assert_near(by_id["fx_1"].remaining_sec, 8.0, 1e-6)
        T.assert_eq(by_id["fx_1"].exboss_source, "fixed")
        T.assert_near(by_id["ai_paused"].remaining_sec, 11.2, 1e-6)
        T.assert_true(by_id["ai_paused"].is_paused)
        T.assert_eq(by_id["tr_1"].exboss_source, "trash")
        T.assert_true(by_id["blz_sec"].is_secret)
        T.assert_eq(by_id["blz_sec"].name, "ExBoss#440105")

        local seen_msgs = {}
        local seen_stops = {}
        local seen_phases = {}
        local res = adapter:register_addon_bridges({
          on_timer_stop = function(src, id) seen_stops[#seen_stops + 1] = { src, id } end,
          on_message = function(src, sid, msg) seen_msgs[#seen_msgs + 1] = { src, sid, msg } end,
          on_phase = function(ph, reason) seen_phases[#seen_phases + 1] = { ph, reason } end,
        })
        T.assert_true(res.exboss)
        T.assert_true(res.exwindtools)

        registered_ew["EXBOSS_BOSS_TRANSITION"].fn("EXBOSS_BOSS_TRANSITION", 3101, 2, wow_t)
        registered_ew["EXBOSS_TIMER_FIVE_SEC_REMAINING"].fn(440100, "Raid Pulse")
        registered_ew["EXBOSS_FIXED_AI_EVENT_FINISHED"].fn("ai_1")
        T.assert_eq(#seen_phases, 1)
        T.assert_eq(seen_phases[1][1], 2)
        T.assert_eq(seen_phases[1][2], "exboss_transition")
        T.assert_eq(#seen_msgs, 2)
        T.assert_eq(seen_msgs[2][3], "Raid Pulse (5s)")
        T.assert_eq(#seen_stops, 1)
        T.assert_eq(seen_stops[1][2], "ai_1")

        local unreg = adapter:unregister_addon_bridges()
        T.assert_true(unreg.exboss)
        T.assert_not_nil(unregistered_ew["EXBOSS_BOSS_TRANSITION"])
        T.assert_nil(registered_ew["EXBOSS_BOSS_TRANSITION"])
      end)

      rawset(_G, "ExBoss", prev_exboss)
      rawset(_G, "ExwindTools", prev_exwind)
      rawset(_G, "GetTime", prev_gettime)
      rawset(_G, "issecretvalue", prev_secret)
      if not ok then error(err, 0) end
    end)

    -- 14-16: Config
    T.it("config: defaults to Season 2 Live with S3 flag disabled and manualControlOnly=true", function()
      local cfg = Config.default_config()
      T.assert_eq(cfg.seasonMode, "season2_live")
      T.assert_false(cfg.season3Experimental)
      T.assert_false(Config.is_season3_active(cfg))
      T.assert_true(cfg.manualControlOnly)
      T.assert_eq(cfg.activeProfile, "mythic_plus")
      T.assert_eq(cfg.profileMode, "auto")
    end)

    T.it("config: rejects manualControlOnly=false, invalid enums, and non-finite numbers without mutating", function()
      local cfg = Config.default_config()
      local ok1, e1 = Config.validate_and_merge(cfg, { manualControlOnly = false })
      T.assert_false(ok1); T.assert_not_nil(e1)
      T.assert_true(cfg.manualControlOnly)

      local ok2, e2 = Config.validate_and_merge(cfg, { seasonMode = "season99_fake" })
      T.assert_false(ok2); T.assert_not_nil(e2)
      T.assert_eq(cfg.seasonMode, "season2_live")

      local ok3 = Config.validate_and_merge(cfg, { runtime = { scanRange = 0 / 0 } })
      T.assert_false(ok3)
      T.assert_eq(cfg.runtime.scanRange, 60)

      local ok4 = Config.validate_and_merge(cfg, { prediction = { horizons = { 1, -3 } } })
      T.assert_false(ok4)

      local ok5 = Config.validate_and_merge(cfg, {
        specs = { monk_mistweaver = { coeffOverrides = { vivify_sp_coeff = math.huge } } },
      })
      T.assert_false(ok5)
    end)

    T.it("config: S3 flag activation, profile switching, and pure-data export/import round-trip", function()
      local cfg = Config.default_config()
      local ok_s3 = Config.validate_and_merge(cfg, { seasonMode = "season3_ptr", season3Experimental = true })
      T.assert_true(ok_s3)
      T.assert_true(Config.is_season3_active(cfg))
      T.assert_true(Config.apply_profile(cfg, "raid"))
      T.assert_eq(cfg.activeProfile, "raid")
      T.assert_false(Config.apply_profile(cfg, "arena"))

      local exported = Config.export_profile(cfg)
      local imported, err = Config.import_profile(exported)
      T.assert_nil(err)
      T.assert_eq(imported.seasonMode, "season3_ptr")
      T.assert_eq(imported.activeProfile, "raid")
      T.assert_true(imported.manualControlOnly)

      -- Malicious import rejected
      local bad, berr = Config.import_profile("return (function() return {manualControlOnly=false} end)()")
      T.assert_nil(bad); T.assert_not_nil(berr)
      -- Tampered pure-data manualControlOnly=false rejected
      local ok_imp = Config.import_profile(cfg, "{manualControlOnly=false}")
      T.assert_false(ok_imp)
      T.assert_true(cfg.manualControlOnly)
    end)

    -- 17-19: Persistence
    T.it("persistence: round-trip save/load succeeds and enforces manualControlOnly", function()
      local adapter = MockAdapter.new({ now = 10.0 })
      local cfg = Config.default_config()
      cfg.activeProfile = "raid"
      cfg.drawing.preset = "deuteranopia"
      local store = Persistence.new(adapter, cfg)
      local ok_s, err_s = store:save()
      T.assert_true(ok_s); T.assert_nil(err_s)
      T.assert_false(store:is_dirty())

      local cfg2 = Config.default_config()
      local store2 = Persistence.new(adapter, cfg2)
      local ok_l, err_l = store2:load()
      T.assert_true(ok_l); T.assert_nil(err_l)
      T.assert_eq(cfg2.activeProfile, "raid")
      T.assert_eq(cfg2.drawing.preset, "deuteranopia")
      T.assert_true(cfg2.manualControlOnly)
    end)

    T.it("persistence: corrupted payload, future schema version, and io_fail are handled strictly", function()
      local adapter = MockAdapter.new({ now = 20.0 })
      adapter._files[Persistence.DATA_FILE] = "return { broken = function() end }"
      local cfg = Config.default_config()
      local store = Persistence.new(adapter, cfg)
      local ok_c = store:load()
      T.assert_false(ok_c)
      T.assert_not_nil(store:last_error())

      adapter._files[Persistence.DATA_FILE] = "return { version = 99 }"
      T.assert_false(store:load())

      adapter:set_io_fail(true)
      local ok_w, err_w = store:save()
      T.assert_false(ok_w)
      T.assert_not_nil(err_w)
      T.assert_false(store:export_report("../escape.json", "{}"))
      adapter:set_io_fail(false)
      T.assert_true(store:export_report("report.json", "{}"))
    end)

    T.it("persistence: dirty/debounce flush respects 0.85s interval and backward clock jump", function()
      local adapter = MockAdapter.new({ now = 100.0 })
      local cfg = Config.default_config()
      local store = Persistence.new(adapter, cfg)
      store:mark_dirty()
      T.assert_true(store:is_dirty())
      adapter:set_time(100.5)
      T.assert_false(store:maybe_flush(), "debounced within 0.85s")
      adapter:set_time(101.0)
      T.assert_true(store:maybe_flush(), "flushed after 0.85s")
      T.assert_false(store:is_dirty())
      -- Backward clock triggers immediate flush instead of stalling
      store:mark_dirty()
      adapter:set_time(50.0)
      T.assert_true(store:maybe_flush(), "flushed on backward clock jump")
    end)

    -- 20-21: SpecRegistry
    T.it("spec_registry: Contract v3 validates valid healer spec and resolves/unregisters", function()
      local reg = SpecRegistry.new()
      T.assert_eq(reg:contract_version(), 3)
      local spec = make_valid_spec()
      local ok, errs = SpecRegistry.validate_spec(spec)
      T.assert_true(ok); T.assert_eq(#errs, 0)
      reg:register(spec)
      local resolved, key = reg:resolve(99, 1)
      T.assert_eq(key, "test_healer")
      T.assert_eq(resolved, spec)
      T.assert_eq(reg:active(), spec)
      T.assert_eq(#reg:list(), 1)
      T.assert_true(reg:unregister(99, 1))
      T.assert_nil(reg:active())
      T.assert_nil(reg:resolve(99, 1))
    end)

    T.it("spec_registry: rejects invalid specs (missing recommend, bad role, bad hooks, version>3)", function()
      local ok1 = SpecRegistry.validate_spec(make_valid_spec({ recommend = "not_fn" }))
      T.assert_false(ok1)
      local ok2 = SpecRegistry.validate_spec(make_valid_spec({ role = "support_fake" }))
      T.assert_false(ok2)
      local ok3 = SpecRegistry.validate_spec(make_valid_spec({ contract_version = 4 }))
      T.assert_false(ok3)
      local ok4 = SpecRegistry.validate_spec(make_valid_spec({ analyze = 123 }))
      T.assert_false(ok4)
      local ok5 = SpecRegistry.validate_spec(make_valid_spec({ key = "mismatch" }))
      T.assert_false(ok5)
      local reg = SpecRegistry.new()
      T.assert_error(function() reg:register(make_valid_spec({ class_id = 0 / 0 })) end, "Invalid spec")
    end)

    -- 22: Profiler & GroupModel
    T.it("profiler: bounds buckets to 32, rejects non-finite, computes percentiles", function()
      local prof = Profiler.new(4)
      T.assert_true(prof:record("analysis", 100))
      T.assert_true(prof:record("analysis", 200))
      T.assert_false(prof:record("analysis", 0 / 0))
      T.assert_false(prof:record("analysis", math.huge))
      local s = prof:summary("analysis")
      T.assert_eq(s.count, 2)
      T.assert_near(s.mean, 150, 1e-9)
      for i = 1, 40 do
        prof:record("b" .. tostring(i), i)
      end
      T.assert_eq(prof:bucket_count(), Profiler.MAX_BUCKETS)
      local gm = GroupModel.empty_member()
      T.assert_false(gm.incoming_heals_known)
      T.assert_nil(gm.incoming_heals)
      T.assert_false(gm.heal_absorbs_known)
      T.assert_eq(gm.subgroup_source, "virtual_index")
    end)

    -- 23-26: RuntimeManager
    T.it("runtime_manager: preflight validates specs, catalog, and enforces manualControlOnly", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 80 })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter, { config = { manualControlOnly = false } })
      T.assert_true(rm.config.manualControlOnly, "tampered table overridden to true")
      local notes, caps, meta = rm:preflight()
      T.assert_true(#notes >= 3)
      T.assert_true(caps.manual_control_only)
      T.assert_eq(meta.contract_version, 3)
      T.assert_true(meta.valid_specs >= 1)
      T.assert_eq(meta.invalid_specs, 0)
      T.assert_true(meta.manual_control_only)
    end)

    T.it("runtime_manager: decouples analysis/draw intervals and isolates draw faults", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 75 })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm.config.runtime.analysisIntervalMs = 100
      rm.config.runtime.drawIntervalMs = 33
      rm.config.drawing.enabled = true

      local r1, d1 = rm:tick(false)
      T.assert_not_nil(r1)
      T.assert_true(r1.manual_control)
      T.assert_true(d1.ok)

      -- 40ms later: draw runs, analysis skipped (cached)
      adapter:set_time(100.04)
      local frames_before = rm.draw_engine.stats.frames
      local r2, d2 = rm:tick(false)
      T.assert_eq(r2, r1, "analysis throttled within 100ms")
      T.assert_eq(rm.draw_engine.stats.frames, frames_before + 1, "draw ran after 40ms")
      T.assert_true(d2.ok)

      -- Inject draw fault: must NOT clear last_rec or produce RUNTIME_ERROR
      adapter:set_time(100.20)
      adapter:set_graphics_fault(true)
      local r3 = rm:tick_analysis(false)
      local d3 = rm:tick_draw(true)
      T.assert_true(r3.reason_code ~= "RUNTIME_ERROR", "draw fault must not break analysis")
      T.assert_true(rm.last_rec ~= nil and rm.last_rec.reason_code ~= "RUNTIME_ERROR")
      T.assert_true(d3.frame_failures > 0 or d3.ok == false)
    end)

    T.it("runtime_manager: clears stale recommendation on SUITE_DISABLED and RUNTIME_ERROR, flushes on_unload", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 70 })
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      local initial = rm:tick_analysis(true)
      T.assert_true(initial.reason_code ~= "SUITE_DISABLED" and initial.reason_code ~= "RUNTIME_ERROR")

      -- Disable suite -> must clear last_rec & last_analysis
      rm.config.runtime.enabled = false
      local dis = rm:tick_analysis(true)
      T.assert_eq(dis.reason_code, "SUITE_DISABLED")
      T.assert_eq(rm.last_rec.reason_code, "SUITE_DISABLED")
      T.assert_nil(rm.last_analysis)

      -- Re-enable and force internal throw via poisoned combat_state
      rm.config.runtime.enabled = true
      local orig_capture = rm.combat_state.capture
      rm.combat_state.capture = function() error("injected_analysis_crash") end
      local err_rec = rm:tick_analysis(true)
      T.assert_eq(err_rec.reason_code, "RUNTIME_ERROR")
      T.assert_eq(rm.last_rec.reason_code, "RUNTIME_ERROR")
      T.assert_nil(rm.last_analysis)
      T.assert_not_nil(rm.last_err)
      rm.combat_state.capture = orig_capture

      -- on_unload flushes persistence
      rm.persistence:mark_dirty()
      rm:on_unload()
      T.assert_false(rm.persistence:is_dirty())
      T.assert_not_nil(adapter._files[Persistence.DATA_FILE])
    end)

    T.it("runtime_manager: [BUG-02] RUNTIME_ERROR logs error message via adapter.log_error (Util.throttle_error arg order)", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 70 })
      local adapter = MockAdapter.new({ now = 50.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm.combat_state.capture = function() error("sentinel_boom_42") end
      adapter._logs = {}
      rm:tick_analysis(true)
      local logged = false
      for i = 1, #adapter._logs do
        if string.find(adapter._logs[i].msg, "sentinel_boom_42", 1, true) then
          logged = true
        end
      end
      T.assert_true(logged, "runtime_manager.lua:466 passed wrong args to Util.throttle_error so error was silently dropped")
    end)

    T.it("runtime_manager: sandboxed runtime with os == nil executes tick_analysis, tick_draw, and on_unload without nil-index errors", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 75 })
      local adapter = MockAdapter.new({ now = 25.0, player = me, objects = members })
      adapter.now = nil
      adapter.now_us = nil
      local prev_os = rawget(_G, "os")
      rawset(_G, "os", nil)
      local ok, err = pcall(function()
        local rm = RuntimeManager.new(adapter)
        rm:preflight()
        local rec = rm:tick_analysis(true)
        T.assert_not_nil(rec)
        T.assert_true(rec.reason_code ~= "RUNTIME_ERROR", "must not hit RUNTIME_ERROR when os == nil: " .. tostring(rec.reason))
        local dr = rm:tick_draw(true)
        T.assert_true(dr.ok == true)
        rm:on_unload()
      end)
      rawset(_G, "os", prev_os)
      if not ok then error(err, 0) end
    end)
  end)
end

return M
