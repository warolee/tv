--[[ SylvanasHealingSuite — tests/test_ui_telemetry_replay.lua
     UI (astro_ui, panels 1..13, hud, control_panel), Telemetry (bounded
     buffers, death lookback, JSON/CSV/HTML escaping via jq check when run,
     sampling skip), Replay determinism & DoS rejection, and Comparison tests.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local T = require("tests/test_framework")
local MockAdapter = require("tests/mock_adapter")
local Config = require("core/config")
local RuntimeManager = require("core/runtime_manager")
local AstroUI = require("ui/astro_ui")
local Panels = require("ui/panels")
local HUD = require("ui/hud")
local ControlPanel = require("ui/control_panel")
local Telemetry = require("telemetry/telemetry")
local Replay = require("telemetry/replay")
local Comparison = require("telemetry/comparison")

local M = {}

local function make_fake_el(init_val)
  local v = init_val
  return {
    get = function() return v end,
    get_state = function() return v end,
    set = function(_self, nv) v = nv end,
    set_state = function(_self, nv) v = nv end,
    render = function() end,
  }
end

local function make_fake_core(captured_texts, render_cbs)
  local els = {}
  return {
    menu = {
      tree_node = function() return { render = function(_s, _t, fn) if fn then fn() end end } end,
      checkbox = function(val, id) local e = make_fake_el(val); els[id] = e; return e end,
      slider_int = function(_lo, _hi, val, id) local e = make_fake_el(val); els[id] = e; return e end,
      combobox = function(idx, id) local e = make_fake_el(idx); els[id] = e; return e end,
      window = nil,
    },
    graphics = {
      rect_2d_filled = function() end,
      rect_2d = function() end,
      text_2d = function(txt)
        if captured_texts then captured_texts[#captured_texts + 1] = tostring(txt) end
      end,
    },
    register_on_render_menu_callback = function() end,
    register_on_render_callback = function(cb)
      if render_cbs then render_cbs[#render_cbs + 1] = cb end
    end,
    register_on_render_control_panel_callback = function() end,
    _els = els,
  }
end

local function make_fake_rot(texts)
  return {
    colors = {},
    accessibility_scale = 1.0,
    window = {
      get_size = function() return { x = 720, y = 720 } end,
      render_rect_filled = function() end,
      render_rect = function() end,
      render_text = function(_self, _f, _p, _c, txt)
        if texts then texts[#texts + 1] = tostring(txt) end
      end,
      is_mouse_hovering_rect_block_movement = function() end,
      is_rect_clicked = function() return false end,
    },
  }
end

local function with_globals(tbl, fn)
  local prev = {}
  for k, v in pairs(tbl) do
    prev[k] = rawget(_G, k)
    rawset(_G, k, v)
  end
  local ok, res = pcall(fn)
  for k in pairs(tbl) do
    rawset(_G, k, prev[k])
  end
  if not ok then error(res, 2) end
  return res
end

local function with_fake_ui_shims(fn)
  local saved_vec = package.loaded["common/geometry/vector_2"]
  local saved_col = package.loaded["common/color"]
  package.loaded["common/geometry/vector_2"] = { new = function(x, y) return { x = x, y = y } end }
  package.loaded["common/color"] = { new = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end }
  local ok, res = pcall(fn)
  package.loaded["common/geometry/vector_2"] = saved_vec
  package.loaded["common/color"] = saved_col
  if not ok then error(res, 2) end
  return res
end

function M.run()
  T.describe("UI, Telemetry, Replay & Historical Comparison", function()
    -- UI tests (1-9)
    T.it("ui: astro_ui handles headless nil core safely without errors", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      local adapter = MockAdapter.new({ player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      with_globals({ core = nil }, function()
        local h = AstroUI.install(rm)
        T.assert_not_nil(h)
        T.assert_false(h.sync())
        h.push_to_menu()
        T.assert_false(HUD.render(rm))
      end)
    end)

    T.it("ui: astro_ui bidirectional sync handles false checkboxes, 0-based combobox, and S3 toggle without oscillation", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      local adapter = MockAdapter.new({ player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      local fake_core = make_fake_core()
      with_globals({ core = fake_core }, function()
        local h = AstroUI.install(rm)
        local els = h.elements
        -- 0-based combobox -> first item ("compact", "auto", "season2_live")
        els.combo_season_mode:set(0)
        els.cb_draw_enabled:set(false) -- must NOT hit ternary trap!
        els.cb_mw_detox:set(false)
        els.cb_draw_exp:set(false)
        T.assert_true(h.sync())
        T.assert_eq(rm.config.seasonMode, "season2_live")
        T.assert_false(rm.config.drawing.enabled)
        T.assert_false(rm.config.specs.monk_mistweaver.detoxPriority)

        -- Toggle S3 checkbox ON -> combobox follows to 2
        els.cb_s3_experimental:set(true)
        T.assert_true(h.sync())
        T.assert_eq(rm.config.seasonMode, "season3_ptr")
        T.assert_true(rm.config.season3Experimental)
        T.assert_eq(els.combo_season_mode:get(), 2)

        -- Re-sync with no changes -> returns false (zero oscillation)
        T.assert_false(h.sync())

        -- Toggle combobox back to S2 -> checkbox follows to false
        els.combo_season_mode:set(1)
        T.assert_true(h.sync())
        T.assert_eq(rm.config.seasonMode, "season2_live")
        T.assert_false(rm.config.season3Experimental)
        T.assert_false(els.cb_s3_experimental:get())

        -- push_to_menu updates elements from config
        rm.config.activeProfile = "raid"
        rm.config.ui.mode = "expanded"
        h.push_to_menu()
        T.assert_true(els.cb_cp_profile_raid:get())
        T.assert_true(els.cb_ui_expanded:get())
        T.assert_eq(els.combo_ui_mode:get(), 2)
      end)
    end)

    T.it("ui: astro_ui survives broken/throwing menu getter without crashing sync", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      local adapter = MockAdapter.new({ player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      local fake_core = make_fake_core()
      with_globals({ core = fake_core }, function()
        local h = AstroUI.install(rm)
        h.elements.cb_enabled.get_state = function() error("menu fault") end
        h.elements.sl_draw_opacity.get = function() return 0 / 0 end
        local ok = pcall(h.sync)
        T.assert_true(ok)
      end)
    end)

    T.it("ui: all 13 panels render cleanly in compact & expanded modes and suppress stale rec on error/disabled", function()
      local members, me = MockAdapter.make_group(20, { in_combat = true, hp_pct = 75 })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm:tick_analysis(true)
      local texts = {}
      local rot = make_fake_rot(texts)
      local fns = {
        Panels.render_healing_overview,
        Panels.render_group_health,
        Panels.render_hot_coverage,
        Panels.render_mana_forecast,
        Panels.render_cooldown_timeline,
        Panels.render_encounter_info,
        Panels.render_healing_efficiency,
        Panels.render_fistweaving_stats,
        Panels.render_api_diagnostics,
        Panels.render_performance_monitor,
        Panels.render_telemetry_replay,
        Panels.render_profiles,
        Panels.render_drawing_summary,
      }
      for _, mode in ipairs({ "compact", "expanded" }) do
        rm.config.ui.mode = mode
        for i = 1, #fns do
          local y = fns[i](rot, 0, rm)
          T.assert_true(type(y) == "number" and y > 0, "panel " .. i .. " should advance cursor")
        end
      end

      -- Stale rec suppression on SUITE_DISABLED
      texts = {}
      rot = make_fake_rot(texts)
      rm.config.runtime.enabled = false
      rm:tick_analysis(true)
      Panels.render_healing_overview(rot, 0, rm)
      local joined = table.concat(texts, "\n")
      T.assert_true(string.find(joined, "SUITE_DISABLED", 1, true) ~= nil)
      T.assert_false(string.find(joined, "Primary Recommendation:", 1, true) ~= nil)

      -- Strict export honesty on I/O failure
      adapter:set_io_fail(true)
      local ok_ex, err_ex = Panels.export_profile(rm)
      T.assert_false(ok_ex); T.assert_not_nil(err_ex)
      T.assert_eq(Panels.get_profile_status(rm).level, "err")
      local ok_tel = Panels.export_telemetry_report(rm, "audit.json", "export_json")
      T.assert_false(ok_tel)
      T.assert_eq(Panels.get_telemetry_status(rm).level, "err")
    end)

    T.it("ui: [BUG-12] HUD and Group Health panel display subgroup index integer, NOT 'table: 0x...'", function()
      local members, me = MockAdapter.make_group(20, { in_combat = true, hp_pct = 75 })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm.config.ui.mode = "expanded"
      rm:tick_analysis(true)

      local hud_texts = {}
      with_fake_ui_shims(function()
        with_globals({ core = make_fake_core(hud_texts) }, function()
          T.assert_true(HUD.render(rm))
        end)
      end)
      local panel_texts = {}
      Panels.render_group_health(make_fake_rot(panel_texts), 0, rm)

      local h_all = table.concat(hud_texts, "\n")
      local p_all = table.concat(panel_texts, "\n")
      T.assert_false(string.find(h_all, "table:", 1, true) ~= nil,
        "ui/hud.lua:114 formats health.worst_subgroup table as string: " .. h_all)
      T.assert_false(string.find(p_all, "table:", 1, true) ~= nil,
        "ui/panels.lua:800 formats health.worst_subgroup table as string")
    end)

    T.it("ui: [BUG-13] Panel 11 (Telemetry & Replay) displays real sampled_ticks/total_ticks_seen and failure counts", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 80 })
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm:tick_analysis(true)
      adapter:set_time(11.0)
      rm:tick_analysis(true)
      rm.telemetry:record_api_failure("test", "err", 11.0)
      local texts = {}
      Panels.render_telemetry_replay(make_fake_rot(texts), 0, rm)
      local joined = table.concat(texts, "\n")
      T.assert_false(string.find(joined, "Ticks: 0", 1, true) ~= nil,
        "ui/panels.lua:1532 reads ds.ticks/sum.ticks (nil) instead of ds.sampled_ticks/total_ticks_seen -> displays 'Ticks: 0'")
      T.assert_false(string.find(joined, "Errors: 0/0", 1, true) ~= nil,
        "ui/panels.lua:1520 reads ds.buffers.errors (nil) instead of api_failures/draw_failures -> displays 'Errors: 0/0'")
    end)

    T.it("ui: [BUG-14] Panel 8 (Fistweaving Stats) reads real aura uptime keys and melee uptime from telemetry/combat", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 90 })
      local enemy = MockAdapter.make_unit({ name = "Boss", hostile = true, in_combat = true, pos = { x = 3, y = 0, z = 0 } })
      me._buffs = { { spell_id = 388026, name = "Jadefire Teachings", remaining = 12 } }
      me._target = enemy
      local objs = { enemy }
      for i = 1, #members do objs[#objs + 1] = members[i] end
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = objs })
      local rm = RuntimeManager.new(adapter)
      rm:tick_analysis(true)
      adapter:set_time(12.0)
      rm:tick_analysis(true)
      local texts = {}
      Panels.render_fistweaving_stats(make_fake_rot(texts), 0, rm)
      local joined = table.concat(texts, "\n")
      T.assert_false(string.find(joined, "Jadefire Teachings: ACTIVE (rem 12.0s | up n/a)", 1, true) ~= nil,
        "ui/panels.lua:1284 looks up auras.jadefire_teachings (snake_case) instead of 'Jadefire Teachings'")
    end)

    T.it("ui: control_panel displays [ERR] / [CRIT] / [DEG] health badges accurately", function()
      T.assert_eq(ControlPanel.status_badge({ last_rec = { reason_code = "RUNTIME_ERROR" } }), " [ERR]")
      T.assert_eq(ControlPanel.status_badge({
        degraded_capabilities = function() return { { capability = "core", severity = "critical" } } end,
      }), " [CRIT]")
      T.assert_eq(ControlPanel.status_badge({
        degraded_capabilities = function() return { { capability = "file_io", severity = "degraded" } } end,
      }), " [DEG]")
      T.assert_eq(ControlPanel.status_badge({
        degraded_capabilities = function() return { { capability = "dbm", severity = "optional" } } end,
      }), "")

      local items = ControlPanel.build_items(
        { config = Config.default_config() },
        { cb_enabled = make_fake_el(true), cb_draw_enabled = make_fake_el(true), cb_ui_expanded = make_fake_el(false), combo_profile_mode = make_fake_el(1) },
        {
          insert_toggle_ = function(_s, list, label) list[#list + 1] = label end,
          insert_combobox_ = function(_s, list, label) list[#list + 1] = label end,
        }
      )
      T.assert_eq(#items, 4)
    end)

    T.it("ui: [BUG-15] main.lua and astro_ui.lua must not double-register HUD.render on render callback", function()
      local main_f = io.open("main.lua", "r")
      local astro_f = io.open("ui/astro_ui.lua", "r")
      local main_src = main_f:read("*a"); main_f:close()
      local astro_src = astro_f:read("*a"); astro_f:close()
      local main_has_hud = string.find(main_src, "HUD.render", 1, true) ~= nil
      local astro_has_hud = string.find(astro_src, "HUD.render", 1, true) ~= nil
      T.assert_false(main_has_hud and astro_has_hud,
        "Both main.lua:45 and ui/astro_ui.lua:862 register HUD.render via register_on_render_callback, double-drawing HUD every frame")
    end)

    T.it("ui: main.lua passes force=true to tick_draw in register_on_render_callback so immediate-mode frames never flicker", function()
      local main_f = io.open("main.lua", "r")
      local main_src = main_f:read("*a"); main_f:close()
      T.assert_true(string.find(main_src, "tick_draw, runtime, true", 1, true) ~= nil,
        "main.lua must render every immediate-mode GPU frame without interval skipping")
      T.assert_true(string.find(main_src, "tick_draw, runtime, false", 1, true) == nil,
        "main.lua must not pass force=false in register_on_render_callback (causes 30Hz strobe flicker)")
    end)

    -- Telemetry (10-15)
    T.it("telemetry: zero-alloc skip when disabled and obeys sampleEveryTicks", function()
      local cfg = Config.default_config()
      cfg.telemetry.enabled = false
      local tel = Telemetry.new(cfg)
      T.assert_false(tel:record({ t = 1, combat = { in_combat = true } }))
      T.assert_eq(tel:diagnostic_summary().total_ticks_seen, 0)

      cfg.telemetry.enabled = true
      cfg.telemetry.sampleEveryTicks = 3
      local tel2 = Telemetry.new(cfg)
      for i = 1, 9 do
        tel2:record({ t = i, combat = { in_combat = true, mana_pct = 100 - i } })
      end
      local ds = tel2:diagnostic_summary()
      T.assert_eq(ds.total_ticks_seen, 9)
      T.assert_eq(ds.sampled_ticks, 3)
      T.assert_eq(ds.skipped_ticks, 6)
    end)

    T.it("telemetry: captures unit death transition with preceding deathLookbackSec event window", function()
      local cfg = Config.default_config()
      cfg.telemetry.deathLookbackSec = 10.0
      local tel = Telemetry.new(cfg)
      tel:record({
        t = 100.0,
        combat = { in_combat = true, mana_pct = 80 },
        roster = { members = { { key = "Tank1", name = "Tank1", role = "tank", hp = 1000000, max_hp = 1000000, hp_pct = 100, shield = 0, dead = false } } },
      })
      tel:record({
        t = 104.0,
        combat = { in_combat = true, mana_pct = 78 },
        roster = { members = { { key = "Tank1", name = "Tank1", role = "tank", hp = 400000, max_hp = 1000000, hp_pct = 40, shield = 0, dead = false } } },
      })
      tel:record({
        t = 106.0,
        combat = { in_combat = true, mana_pct = 76 },
        roster = { members = { { key = "Tank1", name = "Tank1", role = "tank", hp = 0, max_hp = 1000000, hp_pct = 0, shield = 0, dead = true } } },
      })
      local deaths = tel.deaths:to_array()
      T.assert_eq(#deaths, 1)
      T.assert_eq(deaths[1].name, "Tank1")
      T.assert_near(deaths[1].hp_pct_before, 40, 0.1)
      T.assert_true(#deaths[1].events >= 2, "lookback window captures damage & death events")
    end)

    T.it("telemetry: bounds all ring buffers and internal maps under heavy volume", function()
      local cfg = Config.default_config()
      cfg.telemetry.maxSnapshots = 10
      cfg.telemetry.maxRecommendations = 8
      cfg.telemetry.maxEvents = 12
      cfg.telemetry.maxDeaths = 3
      cfg.telemetry.maxApiFailures = 5
      cfg.telemetry.maxDrawFailures = 4
      local tel = Telemetry.new(cfg)
      for i = 1, 100 do
        tel:record({
          t = i * 0.1,
          combat = { in_combat = true, mana_pct = 90 - (i % 50) },
          roster = { members = { { key = "U" .. tostring(i % 15), name = "U" .. tostring(i % 15), hp = 50 + (i % 50), max_hp = 100, hp_pct = 50 + (i % 50), dead = (i % 10 == 0) } } },
          recommendation = { action_id = "vivify", spell_id = 116670, reason_code = "TEST", confidence = 0.7 },
          analysis_us = 100 + i,
          draw_us = 50 + i,
        })
        tel:record_api_failure("api", "e", i)
        tel:record_draw_failure("draw", "e", i)
      end
      local ds = tel:diagnostic_summary()
      T.assert_eq(ds.buffers.snapshots.count, 10)
      T.assert_eq(ds.buffers.recommendations.count, 8)
      T.assert_eq(ds.buffers.events.count, 12)
      T.assert_eq(ds.buffers.deaths.count, 3)
      T.assert_eq(ds.buffers.api_failures.count, 5)
      T.assert_eq(ds.buffers.draw_failures.count, 4)
      T.assert_true(ds.tracked_members_count <= Telemetry.MAX_PREV_MEMBERS)
      T.assert_true(ds.tracked_auras_count <= Telemetry.MAX_TRACKED_AURAS)
    end)

    T.it("telemetry: export_json produces valid JSON (empty arrays & escaped control chars)", function()
      local tel = Telemetry.new(Config.default_config(), { label = "ctrl\0\n\"test" })
      local empty_json = tel:export_json()
      T.assert_true(string.find(empty_json, '"snapshots":[]', 1, true) ~= nil)
      T.assert_true(string.find(empty_json, '"deaths":[]', 1, true) ~= nil)
      T.assert_true(string.find(empty_json, "\\u0000", 1, true) ~= nil)
    end)

    T.it("telemetry: export_csv quotes RFC 4180 fields and export_html escapes XSS payloads", function()
      local tel = Telemetry.new(Config.default_config(), { label = "xss_test" })
      tel:record({
        t = 1.0,
        combat = { in_combat = true, mana_pct = 80 },
        recommendation = { action_id = 'a,"b"', spell_id = 1, target_name = "<script>alert(1)</script>", reason_code = "R\nX", reason = "<img src=x onerror=alert(2)>", confidence = 0.8 },
      })
      tel:record_api_failure("<b>src</b>", "<svg onload=alert(3)>", 1.0)
      local csv = tel:export_csv()
      T.assert_true(string.find(csv, '"a,""b"""', 1, true) ~= nil, "CSV quotes embedded comma and quotes")
      T.assert_true(string.find(csv, '"R\nX"', 1, true) ~= nil, "CSV quotes embedded newline")
      local html = tel:export_html()
      T.assert_false(string.find(html, "<script>", 1, true) ~= nil, "raw <script> must be escaped")
      T.assert_false(string.find(html, "<img src=x", 1, true) ~= nil, "raw <img> must be escaped")
      T.assert_false(string.find(html, "<svg onload", 1, true) ~= nil, "raw <svg> must be escaped")
      T.assert_true(string.find(html, "&lt;script&gt;", 1, true) ~= nil)
    end)

    T.it("telemetry: tracks dynamic sorted aura uptimes honestly", function()
      local tel = Telemetry.new(Config.default_config())
      tel:record({ t = 10.0, combat = { in_combat = true, buffs = { [1] = { spell_id = 1, name = "Beta" }, [2] = { spell_id = 2, name = "Alpha" } } } })
      tel:record({ t = 12.0, combat = { in_combat = true, buffs = { [1] = { spell_id = 1, name = "Beta" }, [2] = { spell_id = 2, name = "Alpha" } } } })
      tel:record({ t = 14.0, combat = { in_combat = true, buffs = { [2] = { spell_id = 2, name = "Alpha" } } } })
      local sum = tel:summary()
      T.assert_eq(sum.aura_uptimes_sorted[1].name, "Alpha")
      T.assert_eq(sum.aura_uptimes_sorted[2].name, "Beta")
      T.assert_near(sum.aura_uptimes_pct["Alpha"], 100.0, 0.1)
      T.assert_near(sum.aura_uptimes_pct["Beta"], 50.0, 0.1)
    end)

    -- Replay (16-19)
    T.it("replay: serialize/deserialize pure-data round-trip blocks code/bytecode/DoS", function()
      local rec = { { t = 1.0, in_combat = true, note = "hello\nworld", nested = { 1, 2, 3 } } }
      local txt, serr = Replay.serialize_recording(rec)
      T.assert_nil(serr)
      local back, derr = Replay.deserialize_recording(txt)
      T.assert_nil(derr)
      local ok, diff = Replay.traces_equal(rec, back)
      T.assert_true(ok, diff)

      local b1, e1 = Replay.deserialize_recording("return (function() return {} end)()")
      T.assert_nil(b1); T.assert_not_nil(e1)
      local b2, e2 = Replay.deserialize_recording("\27LuaR\0")
      T.assert_nil(b2); T.assert_not_nil(e2)
      local b3, e3 = Replay.deserialize_recording(string.rep("{", 30) .. string.rep("}", 30), { max_depth = 10 })
      T.assert_nil(b3); T.assert_not_nil(e3)
    end)

    T.it("replay: two runs of the default Mistweaver 8-engine pipeline produce identical traces", function()
      local snaps = {
        { t = 100.0, in_combat = true, season_mode = "season2_live", active_profile = "mythic_plus",
          player = { name = "MW", hp_pct = 90, mana = 80000, max_mana = 100000 },
          members = {
            { name = "MW", role = "healer", is_self = true, hp_pct = 90 },
            { name = "Tank1", role = "tank", hp_pct = 45 },
            { name = "DPS1", role = "dps", hp_pct = 85 },
          },
          learned = { 115151, 116670, 124682, 116680, 116849, 115310 },
          charges = { [115151] = { 2, 2 } },
          timers = { { source = "BigWigs", id = "nova", text = "Void Nova", duration = 12 } },
        },
        { t = 101.0, in_combat = true, season_mode = "season2_live", active_profile = "mythic_plus",
          player = { name = "MW", hp_pct = 85, mana = 76000, max_mana = 100000 },
          members = {
            { name = "MW", role = "healer", is_self = true, hp_pct = 85 },
            { name = "Tank1", role = "tank", hp_pct = 25 },
            { name = "DPS1", role = "dps", hp_pct = 70 },
          },
          learned = { 115151, 116670, 124682, 116680, 116849, 115310 },
        },
      }
      local serialized = Replay.serialize_recording(snaps)
      local decoded = Replay.deserialize_recording(serialized)
      local t1, err1 = Replay.replay_recorded_snapshots(snaps)
      local t2, err2 = Replay.replay_recorded_snapshots(decoded)
      T.assert_nil(err1); T.assert_nil(err2)
      local eq, diff = Replay.traces_equal(t1, t2)
      T.assert_true(eq, "replay determinism failed: " .. tostring(diff))
      T.assert_eq(t1[2].reason_code, "MW_EMERGENCY_LIFE_COCOON")
      T.assert_true(t1[1].manual_control and t1[2].manual_control)
    end)

    T.it("replay: traces_equal detects diffs in reason_code, category, target, overrides, and rejected", function()
      local a = { Replay.build_trace_entry(1, 1.0, { rec = { action_id = "vivify", spell_id = 116670, category = "heal", target_name = "Tank1", reason_code = "R1", encounter_overrides = { "o1" }, alternatives_rejected = { { action_id = "x", reason = "r" } } } }) }
      local b = { Replay.build_trace_entry(1, 1.0, { rec = { action_id = "vivify", spell_id = 116670, category = "heal", target_name = "Tank1", reason_code = "R2", encounter_overrides = { "o1" }, alternatives_rejected = { { action_id = "x", reason = "r" } } } }) }
      local eq1 = Replay.traces_equal(a, b)
      T.assert_false(eq1)
      local c = { Replay.build_trace_entry(1, 1.0, { rec = { action_id = "vivify", spell_id = 116670, category = "heal", target_name = "DPS1", reason_code = "R1", encounter_overrides = { "o1" }, alternatives_rejected = { { action_id = "x", reason = "r" } } } }) }
      T.assert_false(Replay.traces_equal(a, c))
      local d = { Replay.build_trace_entry(1, 1.0, { rec = { action_id = "vivify", spell_id = 116670, category = "heal", target_name = "Tank1", reason_code = "R1", encounter_overrides = { "o2" }, alternatives_rejected = { { action_id = "x", reason = "r" } } } }) }
      T.assert_false(Replay.traces_equal(a, d))
      local e = { Replay.build_trace_entry(1, 1.0, { rec = { action_id = "vivify", spell_id = 116670, category = "heal", target_name = "Tank1", reason_code = "R1", encounter_overrides = { "o1" }, alternatives_rejected = { { action_id = "y", reason = "r" } } } }) }
      T.assert_false(Replay.traces_equal(a, e))
    end)

    T.it("replay: [BUG-16] production telemetry/replay.lua should not depend on tests/mock_adapter", function()
      local f = io.open("telemetry/replay.lua", "r")
      local src = f:read("*a"); f:close()
      T.assert_false(string.find(src, 'require%("tests/', 1, false) ~= nil,
        "telemetry/replay.lua:238 imports tests/mock_adapter inside production code")
    end)

    -- Comparison (20-22)
    T.it("comparison: detects regressions and improvements accurately without fabricating missing metrics", function()
      local a = {
        label = "RunA", duration_sec = 180, sample_count = 100, profile = "raid", encounter_name = "Ula'tek",
        mean_group_hp_pct = 85, min_hp_pct = 40, hot_coverage_pct = 60, deaths = 0, api_failures = 0,
        analysis_p95_us = 200,
      }
      local b = {
        label = "RunB", duration_sec = 185, sample_count = 105, profile = "raid", encounter_name = "Ula'tek",
        mean_group_hp_pct = 75, min_hp_pct = 20, hot_coverage_pct = 80, deaths = 2, api_failures = 1,
        analysis_p95_us = 400,
      }
      local cmp = Comparison.compare_encounters(a, b)
      T.assert_true(cmp.comparable)
      T.assert_true(cmp.summary.regression_count >= 4)
      T.assert_true(cmp.summary.improvement_count >= 1)
      T.assert_false(cmp.deltas.overheal_est_pct.available, "missing metric must stay available=false")
      T.assert_nil(cmp.deltas.overheal_est_pct.delta)
    end)

    T.it("comparison: flags non-comparable durations, profiles, encounters, and empty samples", function()
      local a = { duration_sec = 60, sample_count = 50, profile = "mythic_plus", encounter_name = "BossA" }
      local b = { duration_sec = 300, sample_count = 0, profile = "raid", encounter_name = "BossB" }
      local cmp = Comparison.compare_encounters(a, b)
      T.assert_false(cmp.comparable)
      T.assert_true(#cmp.notes >= 3)
    end)

    T.it("comparison: handles nil reports safely", function()
      local cmp = Comparison.compare_encounters(nil, { duration_sec = 10 })
      T.assert_false(cmp.comparable)
      T.assert_eq(cmp.summary.compared_metrics, 0)
    end)
  end)
end

return M
