--[[ SylvanasHealingSuite — tests/test_v030_visualization.lua
     Comprehensive v0.3.0 test suite for Adaptive Visualization & UI:
       - 7 visual presets (minimal, mythic_plus, raid, mistweaver, encounter, developer, custom)
       - 5 colorblind palettes + 4 new roles (protection, cooldown, mana, health) + colorOverrides
       - Geometry trig cache bounds (<= 16), hit/miss counters, arrow_head_points safety
       - Primitives thickness_scale, directional_line, stack_spread_indicator, progress_bar_2d
       - DrawEngine 17 elements, anti-fabrication downgrade, display-list cache & invalidation
       - Raid-scalable prioritization on 40p, shared Mistweaver integration, UI sync / HUD / CP
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local T = require("tests/test_framework")
local MockAdapter = require("tests/mock_adapter")
local Config = require("core/config")
local Geom = require("drawing/geometry")
local Palette = require("drawing/palette")
local Presets = require("drawing/presets")
local Primitives = require("drawing/primitives")
local Bridge = require("drawing/encounter_bridge")
local DrawEngine = require("drawing/draw_engine")
local AstroUI = require("ui/astro_ui")
local ControlPanel = require("ui/control_panel")
local HUD = require("ui/hud")

local M = {}

local function make_spy_graphics()
  local calls = {}
  local texts = {}
  local g = { _calls = calls, _texts = texts }
  local function rec(name)
    g[name] = function(...)
      local args = { ... }
      calls[#calls + 1] = { fn = name, args = args }
      if name == "text_2d" or name == "text_3d" then
        texts[#texts + 1] = tostring(args[1] or "")
      end
    end
  end
  local methods = {
    "circle_3d", "circle_3d_filled", "circle_3d_percentage",
    "line_3d", "rect_3d", "triangle_3d_filled", "text_3d",
    "text_2d", "line_2d", "rect_2d", "rect_2d_filled",
    "circle_2d", "circle_2d_filled", "triangle_2d_filled",
  }
  for i = 1, #methods do rec(methods[i]) end
  g.w2s = function(pos)
    return { x = 500 + (pos.x or 0), y = 400 + (pos.y or 0) }
  end
  g.get_screen_size = function() return { x = 1920, y = 1080 } end
  g.is_line_of_sight = function() return true end
  return g
end

local function has_text(g, substr)
  for i = 1, #g._texts do
    if string.find(g._texts[i], substr, 1, true) ~= nil then
      return true
    end
  end
  return false
end

local function count_fn(g, fn_name)
  local n = 0
  for i = 1, #g._calls do
    if g._calls[i].fn == fn_name then n = n + 1 end
  end
  return n
end

local function make_member(i, opts)
  opts = opts or {}
  return {
    key = "m" .. i,
    name = "Member" .. i,
    role = opts.role or "dps",
    hp_pct = opts.hp_pct or 90,
    pos = opts.pos or { x = i * 2, y = 0, z = 0 },
    dead = (opts.dead == true),
    ghost = (opts.ghost == true),
    in_los = (opts.in_los ~= false),
    in_range = (opts.in_range ~= false),
    hot_covered = (opts.hot_covered == true),
    hot_expiring = (opts.hot_expiring == true),
    hot_count = opts.hot_count or 0,
    dispellable_debuffs = opts.dispellable_debuffs,
    external_absorbs = opts.external_absorbs,
    has_protection = (opts.has_protection == true),
  }
end

local function make_env(n_members, opts)
  opts = opts or {}
  local members, me = MockAdapter.make_group(n_members or 5, { in_combat = true })
  local a = MockAdapter.new({ now = opts.now or 100.0, player = me, objects = members })
  local spy = make_spy_graphics()
  a._graphics = spy
  local de = DrawEngine.new(a)
  local cfg = Config.default_config()
  cfg.drawing.enabled = true
  return a, spy, de, cfg
end

function M.run()
  T.describe("v0.3.0 Adaptive Visualization, 7 Presets, Display-List & UI", function()
    -- 1..5: Presets
    T.it("vis 01: Presets exposes all 7 required presets in canonical order", function()
      local list = Presets.list_presets()
      T.assert_eq(#list, 7)
      local expected = { "minimal", "mythic_plus", "raid", "mistweaver", "encounter", "developer", "custom" }
      for i = 1, 7 do T.assert_eq(list[i], expected[i]) end
    end)

    T.it("vis 02: Presets.resolve reuses caller-provided pooled table with zero error", function()
      local pool = {}
      local r1 = Presets.resolve({ visualPreset = "mistweaver", opacity = 0.7 }, pool)
      local r2 = Presets.resolve({ visualPreset = "raid", maxPrimitivesPerFrame = 500 }, pool)
      T.assert_true(r1 == pool and r2 == pool)
      T.assert_eq(r2.visualPreset, "raid")
      T.assert_eq(r2.maxPrimitivesPerFrame, 128, "raid preset caps at 128")
    end)

    T.it("vis 03: Presets.resolve respects lower user maxPrimitivesPerFrame under named preset", function()
      local r = Presets.resolve({ visualPreset = "developer", maxPrimitivesPerFrame = 12 }, {})
      T.assert_eq(r.maxPrimitivesPerFrame, 12)
    end)

    T.it("vis 04: unknown visualPreset falls back cleanly to custom", function()
      local r = Presets.resolve({ visualPreset = "nonexistent_preset", showTimeline = false }, {})
      T.assert_eq(r.visualPreset, "custom")
      T.assert_false(r.showTimeline)
    end)

    T.it("vis 05: minimal preset enables criticalOnly and suppresses non-critical layers", function()
      local r = Presets.resolve({ visualPreset = "minimal" }, {})
      T.assert_true(r.criticalOnly)
      T.assert_false(r.showTimeline)
      T.assert_false(r.showHotCoverage)
      T.assert_false(r.showRangeIndicators)
      T.assert_true(r.showDispelMarkers)
    end)

    -- 6..9: Palette
    T.it("vis 06: all 5 colorblind palettes include protection, cooldown, mana, and health roles", function()
      local names = Palette.list_presets()
      T.assert_eq(#names, 5)
      local new_roles = { "protection", "cooldown", "mana", "health" }
      for i = 1, #names do
        local p = Palette.resolve(names[i], 1.0)
        for r = 1, #new_roles do
          local c = p.get(new_roles[r])
          T.assert_true(type(c.r) == "number" and type(c.g) == "number" and type(c.b) == "number" and type(c.a) == "number")
        end
      end
    end)

    T.it("vis 07: Palette.resolve color_overrides overrides target role without mutating base cache", function()
      local base_before = Palette.resolve("default", 1.0).get("danger")
      local custom = Palette.resolve("default", 1.0, { danger = { r = 10, g = 20, b = 30, a = 200 } })
      local c = custom.get("danger")
      T.assert_eq(c.r, 10); T.assert_eq(c.g, 20); T.assert_eq(c.b, 30); T.assert_eq(c.a, 200)
      local base_after = Palette.resolve("default", 1.0).get("danger")
      T.assert_eq(base_after.r, base_before.r)
      T.assert_eq(base_after.g, base_before.g)
    end)

    T.it("vis 08: Palette.resolve ignores malformed/NaN color overrides gracefully", function()
      local p = Palette.resolve("deuteranopia", 0.8, { danger = "bad", info = { r = 0 / 0, g = 1, b = 2 } })
      T.assert_true(p.get("danger").r == 213)
      T.assert_true(p.get("info").b == 178)
    end)

    T.it("vis 09: high_contrast.soak preserves original cyan RGB(0,255,255)", function()
      local p = Palette.resolve("high_contrast", 1.0)
      local c = p.get("soak")
      T.assert_eq(c.r, 0); T.assert_eq(c.g, 255); T.assert_eq(c.b, 255)
    end)

    -- 10..13: Geometry trig cache & arrowheads
    T.it("vis 10: Geometry trig cache records hits and misses on repeated circle_points calls", function()
      local s0 = Geom.trig_cache_stats()
      Geom.circle_points({ x = 0, y = 0, z = 0 }, 5, 29)
      local s1 = Geom.trig_cache_stats()
      Geom.circle_points({ x = 3, y = 4, z = 1 }, 8, 29)
      local s2 = Geom.trig_cache_stats()
      T.assert_true(s1.misses >= s0.misses)
      T.assert_true(s2.hits > s1.hits)
    end)

    T.it("vis 11: Geometry trig cache evicts FIFO and never exceeds max_entries (16)", function()
      for seg = 10, 45 do
        Geom.circle_points({ x = 0, y = 0, z = 0 }, 5, seg)
      end
      local st = Geom.trig_cache_stats()
      T.assert_true(st.entries <= 16)
      T.assert_eq(st.max_entries, 16)
    end)

    T.it("vis 12: Geometry.arrow_head_points computes 3 finite wing/tip points pointing toward to_pos", function()
      local pts = Geom.arrow_head_points({ x = 0, y = 0, z = 2 }, { x = 10, y = 0, z = 2 }, 2.0, math.pi / 6)
      T.assert_eq(#pts, 3)
      T.assert_eq(pts[2].x, 10)
      T.assert_eq(pts[2].y, 0)
      T.assert_true(pts[1].x < 10 and pts[3].x < 10)
      T.assert_true(pts[1].y * pts[3].y < 0, "wings lie on opposite sides of shaft")
    end)

    T.it("vis 13: Geometry.arrow_head_points rejects zero-length and NaN inputs", function()
      T.assert_eq(#Geom.arrow_head_points({ x = 5, y = 5, z = 0 }, { x = 5, y = 5, z = 0 }, 1.5), 0)
      T.assert_eq(#Geom.arrow_head_points({ x = 0 / 0, y = 0, z = 0 }, { x = 5, y = 0, z = 0 }, 1.5), 0)
    end)

    -- 14..18: Primitives
    T.it("vis 14: Primitives honors opts.thickness_scale on 2D and 3D strokes", function()
      local spy = make_spy_graphics()
      local col = { r = 255, g = 0, b = 0, a = 255 }
      Primitives.line_2d(spy, { x = 0, y = 0 }, { x = 10, y = 10 }, col, { thickness = 2.0, thickness_scale = 2.0 })
      Primitives.circle(spy, { x = 0, y = 0, z = 0 }, 5.0, col, { thickness = 2.0, thickness_scale = 2.0 })
      T.assert_eq(spy._calls[1].args[4], 4.0)
      T.assert_eq(spy._calls[2].args[4], 4.0)
    end)

    T.it("vis 15: Primitives.directional_line emits shaft + two arrowhead lines", function()
      local spy = make_spy_graphics()
      local ok = Primitives.directional_line(spy, { x = 0, y = 0, z = 0 }, { x = 10, y = 0, z = 0 }, { r = 0, g = 255, b = 0, a = 255 }, {})
      T.assert_true(ok)
      T.assert_eq(count_fn(spy, "line_3d"), 3)
    end)

    T.it("vis 16: Primitives.stack_spread_indicator draws world ring when position verified", function()
      local spy = make_spy_graphics()
      local ok, space = Primitives.stack_spread_indicator(spy, { x = 4, y = 5, z = 0 }, "stack", 4.0, "Soak", { r = 0, g = 255, b = 0, a = 255 }, { position_known = true })
      T.assert_true(ok)
      T.assert_eq(space, "world")
      T.assert_eq(count_fn(spy, "circle_3d"), 2)
    end)

    T.it("vis 17: Primitives.stack_spread_indicator downgrades strictly to screen when unpositioned", function()
      local spy = make_spy_graphics()
      local ok, space = Primitives.stack_spread_indicator(spy, nil, "spread", 6.0, "Spread", { r = 255, g = 0, b = 255, a = 255 }, { position_known = false })
      T.assert_true(ok)
      T.assert_eq(space, "screen")
      T.assert_eq(count_fn(spy, "circle_3d"), 0)
      T.assert_true(has_text(spy, "[SPREAD]"))
    end)

    T.it("vis 18: Primitives.progress_bar_2d clamps fraction and rejects invalid dimensions", function()
      local spy = make_spy_graphics()
      local ok = Primitives.progress_bar_2d(spy, { x = 10, y = 20 }, 100, 12, 1.8, { r = 0, g = 200, b = 255, a = 255 }, nil, "Mana 100%", {})
      T.assert_true(ok)
      T.assert_true(has_text(spy, "Mana 100%"))
      T.assert_false(Primitives.progress_bar_2d(spy, { x = 10, y = 20 }, -5, 12, 0.5, { r = 0, g = 0, b = 0, a = 255 }))
    end)

    -- 19..28: DrawEngine 17 elements, anti-fabrication, display-list cache, raid scaling, MW integration
    T.it("vis 19: DrawEngine renders all world & screen encounter shapes incl. directional_line, stack, spread, countdown", function()
      local _, spy, de, cfg = make_env(5)
      cfg.drawing.visualPreset = "custom"
      cfg.drawing.showWorldMarkers = true
      cfg.drawing.showScreenMarkers = true
      cfg.drawing.showStackSpread = true
      local ctx = {
        state_rev = 1, now = 100.0, player_pos = { x = 0, y = 0, z = 0 },
        visual_events = {
          { kind = "circle", space = "world", position_known = true, pos = { x = 2, y = 0, z = 0 }, radius = 4, severity = "high", role = "danger", label = "Swirl" },
          { kind = "directional_line", space = "world", position_known = true, pos = { x = 0, y = 0, z = 0 }, to_pos = { x = 10, y = 0, z = 0 }, severity = "high", role = "warning", label = "Beam" },
          { kind = "cone", space = "world", position_known = true, pos = { x = 0, y = 0, z = 0 }, yaw = 0, length = 8, width_rad = 1.0, severity = "high", role = "danger", label = "Breath" },
          { kind = "stack", space = "world", position_known = true, pos = { x = 3, y = 3, z = 0 }, radius = 4, severity = "high", role = "stack", label = "Stack" },
          { kind = "countdown_timer", space = "world", position_known = true, pos = { x = 6, y = 0, z = 0 }, remaining_sec = 3.0, duration = 6.0, severity = "high", role = "warning", label = "Pop" },
        },
      }
      local res = de:render(ctx, cfg)
      T.assert_true(res.ok)
      T.assert_true(count_fn(spy, "circle_3d") > 0)
      T.assert_true(count_fn(spy, "line_3d") >= 3)
      T.assert_true(count_fn(spy, "circle_3d_percentage") >= 1)
      T.assert_true(has_text(spy, "[STACK]"))
    end)

    T.it("vis 20: DrawEngine anti-fabrication downgrades unpositioned stack/spread & boss timers to screen", function()
      local _, spy, de, cfg = make_env(5)
      cfg.drawing.showRangeIndicators = false
      cfg.drawing.showMeleeRange = false
      cfg.drawing.showHotCoverage = false
      cfg.drawing.showGroupPositions = false
      local ctx = {
        state_rev = 1, now = 100.0,
        visual_events = {
          { kind = "spread", space = "screen", position_known = false, pos = nil, remaining_sec = 4.0, severity = "high", role = "spread", stack_spread_mode = "spread", label = "Bomb" },
          { kind = "circle", space = "screen", position_known = false, pos = nil, remaining_sec = 5.0, severity = "high", role = "danger", label = "NoCoords" },
        },
      }
      de:render(ctx, cfg)
      T.assert_eq(count_fn(spy, "circle_3d"), 0)
      T.assert_true(has_text(spy, "[SPREAD]"))
      T.assert_true(has_text(spy, "NoCoords"))
    end)

    T.it("vis 21: DrawEngine renders cooldown timeline, mana forecast, and group HP forecast from real engine fields", function()
      local _, spy, de, cfg = make_env(5)
      cfg.drawing.showCooldownTimeline = true
      cfg.drawing.showManaForecast = true
      cfg.drawing.showHealthForecast = true
      local ctx = {
        state_rev = 1, now = 100.0,
        encounter_intel = { cooldown_plan = { { eta_sec = 4.0, status = "pre_ramp", assigned_spell_name = "Revival", event_name = "Blast" }, { eta_sec = 12.0, status = "gap_warning", event_name = "MegaHit" } } },
        mana = { mana_pct = 62 },
        health = { mean_hp_pct = 74 },
        prediction = { by_horizon = { [3] = { projected_group_hp_pct = 58 }, [30] = { projected_mana_pct = 41 } } },
      }
      de:render(ctx, cfg)
      T.assert_true(has_text(spy, "CD Plan (30s)"))
      T.assert_true(has_text(spy, "RAMP:Revival"))
      T.assert_true(has_text(spy, "GAP:MegaHit"))
      T.assert_true(has_text(spy, "Mana 62% (30s: 41%)"))
      T.assert_true(has_text(spy, "Group HP 74% (3s: 58%)"))
    end)

    T.it("vis 22: DrawEngine developer overlay displays preset, DL, trig cache, and EI stats", function()
      local _, spy, de, cfg = make_env(5)
      cfg.drawing.visualPreset = "developer"
      local ctx = { state_rev = 1, now = 100.0, encounter_intel = { total_deduped = 3, cooldown_gaps_count = 1, total_rescheduled = 2, total_cancelled = 1 } }
      de:render(ctx, cfg)
      T.assert_true(has_text(spy, "DEV Preset:developer"))
      T.assert_true(has_text(spy, "Trig "))
      T.assert_true(has_text(spy, "EI dedup:3 gap:1"))
    end)

    T.it("vis 23: DrawEngine display-list cache replays unchanged immediate-mode frames within 1/Hz", function()
      local _, spy, de, cfg = make_env(5)
      cfg.drawing.updateFrequencyHz = 30
      local ctx = { state_rev = 7, now = 100.0, player_pos = { x = 0, y = 0, z = 0 } }
      local r1 = de:render(ctx, cfg)
      T.assert_false(r1.replayed)
      T.assert_eq(de.stats.rebuilt_frames, 1)
      ctx.now = 100.016 -- within 1/30s (0.033s)
      local calls_after_1 = #spy._calls
      local r2 = de:render(ctx, cfg)
      T.assert_true(r2.replayed)
      T.assert_eq(de.stats.replayed_frames, 1)
      T.assert_true(#spy._calls > calls_after_1, "replayed frame still emits immediate-mode draw calls")
    end)

    T.it("vis 24: DrawEngine display-list invalidates on clear(), state_rev change, player_pos change, colorOverrides, and Hz expiry", function()
      local _, _, de, cfg = make_env(5)
      cfg.drawing.updateFrequencyHz = 30
      local ppos = { x = 0, y = 0, z = 0 }
      local ctx = { state_rev = 1, now = 100.0, player_pos = ppos }
      de:render(ctx, cfg)
      T.assert_eq(de.stats.rebuilt_frames, 1)
      de:clear()
      ctx.now = 100.01
      de:render(ctx, cfg)
      T.assert_eq(de.stats.rebuilt_frames, 2)
      ctx.state_rev = 2; ctx.now = 100.015
      de:render(ctx, cfg)
      T.assert_eq(de.stats.rebuilt_frames, 3)
      ppos.x = 12; ctx.now = 100.02
      de:render(ctx, cfg)
      T.assert_eq(de.stats.rebuilt_frames, 4)
      cfg.drawing.colorOverrides = { danger = { r = 1, g = 2, b = 3, a = 255 } }; ctx.now = 100.025
      de:render(ctx, cfg)
      T.assert_eq(de.stats.rebuilt_frames, 5)
      ctx.now = 100.10 -- past 1/30s
      de:render(ctx, cfg)
      T.assert_eq(de.stats.rebuilt_frames, 6)
    end)

    T.it("vis 25: Raid preset prioritizes dispels/protection/critical HP/!LOS/expiring HoT within cap on 40p raid", function()
      local _, spy, de, cfg = make_env(40)
      cfg.drawing.visualPreset = "raid"
      cfg.drawing.maxPrimitivesPerFrame = 64
      local members = {}
      for i = 1, 40 do members[i] = make_member(i, { hp_pct = 98, role = "dps" }) end
      members[35] = make_member(35, { hp_pct = 90, dispellable_debuffs = { { name = "Curse" } } })
      members[38] = make_member(38, { hp_pct = 30, has_protection = true, hot_expiring = true })
      local res = de:render({ state_rev = 1, now = 100.0, roster = { members = members }, player_pos = { x = 0, y = 0, z = 0 } }, cfg)
      T.assert_true(res.ok)
      T.assert_true(res.frame_drawn <= 64)
      T.assert_true(has_text(spy, "DISP"))
      T.assert_true(has_text(spy, "PROT"))
    end)

    T.it("vis 26: Mistweaver spec_diag.protection_targets highlights target with PROT ring", function()
      local _, spy, de, cfg = make_env(5)
      cfg.drawing.showProtectionIndicators = true
      local members = { make_member(1, { hp_pct = 40 }) }
      de:render({
        state_rev = 1, now = 100.0, roster = { members = members },
        spec_diag = { protection_targets = { { key = "m1", name = "Member1", count = 1 } } },
      }, cfg)
      T.assert_true(has_text(spy, "PROT"))
    end)

    T.it("vis 27: EncounterBridge propagates confirmation, corroborated_by, scope, exboss_source, damage_pattern, stack_spread_mode", function()
      local lib = Bridge.build_default_library({ include_s3 = false })
      local br = Bridge.new(lib)
      local evs = br:translate({ {
        id = "t1", name = "Soak Orbs", eta_sec = 4.0, duration = 10.0, source = "ExBoss",
        exboss_source = "fixed", confirmation = "confirmed", corroborated_by = { "ExBoss", "DBM" },
        scope = "boss", damage_pattern = "group_burst", stack_spread_mode = "stack",
      } }, Config.default_config(), 100.0)
      T.assert_true(#evs >= 1)
      T.assert_eq(evs[1].confirmation, "confirmed")
      T.assert_eq(evs[1].scope, "boss")
      T.assert_eq(evs[1].exboss_source, "fixed")
      T.assert_eq(evs[1].damage_pattern, "group_burst")
      T.assert_eq(evs[1].stack_spread_mode, "stack")
    end)

    T.it("vis 28: minimal preset suppresses low-severity events while keeping critical/dispel", function()
      local _, spy, de, cfg = make_env(5)
      cfg.drawing.visualPreset = "minimal"
      local ctx = {
        state_rev = 1, now = 100.0,
        visual_events = {
          { kind = "screen_banner", space = "screen", position_known = false, severity = "low", label = "MinorInfo", remaining_sec = 5.0 },
          { kind = "screen_banner", space = "screen", position_known = false, severity = "critical", label = "RaidWipe", remaining_sec = 3.0 },
        },
      }
      de:render(ctx, cfg)
      T.assert_false(has_text(spy, "MinorInfo"))
      T.assert_true(has_text(spy, "RaidWipe"))
    end)

    T.it("vis 29: screen-space dispel fallback emits DISPEL alert when dispels lack positions", function()
      local _, spy, de, cfg = make_env(5)
      cfg.drawing.showDispelMarkers = true
      de:render({ state_rev = 1, now = 100.0, roster = { members = {}, dispellable_count = 2 } }, cfg)
      T.assert_true(has_text(spy, "DISPEL (2)"))
    end)

    T.it("vis 30: UI ControlPanel includes Pause Execution toggle when cb_exec_paused exists", function()
      local cp = {
        insert_toggle_ = function(_, list, label) list[#list + 1] = label end,
      }
      local items = ControlPanel.build_items(
        { config = Config.default_config() },
        { cb_enabled = {}, cb_exec_paused = {} },
        cp
      )
      local found = false
      for i = 1, #items do
        if string.find(items[i], "Pause Execution", 1, true) ~= nil then found = true end
      end
      T.assert_true(found)
    end)

    T.it("vis 31: AstroUI bidirectional sync updates execution mode, pause, visualPreset, thickness, and Hz", function()
      local prev_core = _G.core
      local function make_el(val)
        local v = val
        return { get = function() return v end, get_state = function() return v end, set = function(_, nv) v = nv end, set_state = function(_, nv) v = nv end, render = function() end }
      end
      _G.core = {
        menu = {
          checkbox = function(v) return make_el(v) end,
          slider_int = function(_, _, v) return make_el(v) end,
          combobox = function(v) return make_el(v) end,
          tree_node = function() return { render = function(_, _, fn) if fn then fn() end end } end,
        },
      }
      local paused_called = false
      local rt = {
        config = Config.default_config(),
        execution_engine = {
          pause = function() paused_called = true end,
          resume = function() end,
        },
      }
      local ui = AstroUI.install(rt)
      ui.elements.combo_exec_mode:set(2) -- simulated
      ui.elements.cb_exec_enabled:set(true)
      ui.elements.cb_exec_paused:set(true)
      ui.elements.combo_visual_preset:set(4) -- mistweaver
      ui.elements.sl_draw_thickness:set(250) -- 2.50
      ui.elements.sl_draw_hz:set(60)
      local changed = ui.sync_from_menu()
      _G.core = prev_core
      T.assert_true(changed)
      T.assert_eq(rt.config.execution.mode, "simulated")
      T.assert_true(rt.config.execution.enabled)
      T.assert_true(rt.config.execution.paused and paused_called)
      T.assert_eq(rt.config.drawing.visualPreset, "mistweaver")
      T.assert_eq(rt.config.drawing.thickness, 2.5)
      T.assert_eq(rt.config.drawing.updateFrequencyHz, 60)
    end)

    T.it("vis 32: HUD header reflects MANUAL default, SIM|PAUSED, and LIVE|OVR dynamically", function()
      local prev_core = _G.core
      local prev_v2 = package.loaded["common/geometry/vector_2"]
      local prev_col = package.loaded["common/color"]
      package.loaded["common/geometry/vector_2"] = { new = function(x, y) return { x = x, y = y } end }
      package.loaded["common/color"] = { new = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end }
      local texts = {}
      _G.core = {
        graphics = {
          rect_2d_filled = function() end,
          rect_2d = function() end,
          text_2d = function(s) texts[#texts + 1] = tostring(s) end,
        },
      }
      local rt = { config = Config.default_config(), last_rec = { action_id = "vivify", spell_name = "Vivify", confidence = 0.8, reason_code = "OK" } }
      HUD.render(rt)
      local found_manual = false
      for i = 1, #texts do if string.find(texts[i], "MANUAL", 1, true) then found_manual = true end end
      texts = {}
      rt.config.execution.enabled = true
      rt.config.execution.mode = "simulated"
      rt.config.execution.paused = true
      HUD.render(rt)
      local found_sim_p = false
      for i = 1, #texts do if string.find(texts[i], "SIM|PAUSED", 1, true) then found_sim_p = true end end
      texts = {}
      rt.config.execution.paused = false
      rt.config.execution.mode = "live"
      rt.last_execution = { reason_code = "REJECT_MANUAL_OVERRIDE" }
      HUD.render(rt)
      local found_live_o = false
      for i = 1, #texts do if string.find(texts[i], "LIVE|OVR", 1, true) then found_live_o = true end end
      _G.core = prev_core
      package.loaded["common/geometry/vector_2"] = prev_v2
      package.loaded["common/color"] = prev_col
      T.assert_true(found_manual)
      T.assert_true(found_sim_p)
      T.assert_true(found_live_o)
    end)
  end)
end

return M
