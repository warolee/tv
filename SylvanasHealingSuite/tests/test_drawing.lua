--[[ SylvanasHealingSuite — tests/test_drawing.lua
     Geometry math, colorblind palettes, all 11 composite/3D primitives +
     fallbacks, EncounterSchema validation (S2 18 + S3 PTR 17), EncounterBridge
     timer-only honesty guarantees, and DrawEngine isolation & budget caps.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local T = require("tests/test_framework")
local MockAdapter = require("tests/mock_adapter")
local Config = require("core/config")
local Geom = require("drawing/geometry")
local Palette = require("drawing/palette")
local Primitives = require("drawing/primitives")
local Schema = require("drawing/encounter_schema")
local Bridge = require("drawing/encounter_bridge")
local DrawEngine = require("drawing/draw_engine")
local EncounterState = require("engine/encounter_state")
local S2Encounters = require("data/encounters_midnight_s2")
local S3Encounters = require("data/encounters_midnight_s3_ptr")

local M = {}

function M.run()
  T.describe("Encounter Drawing Engine (geometry, palette, primitives, schema, bridge, engine)", function()
    -- Geometry (1-6)
    T.it("geometry: dist, dist2, dist_xy compute accurate distances and fail closed on NaN/inf", function()
      T.assert_near(Geom.dist({ x = 0, y = 0, z = 0 }, { x = 3, y = 4, z = 0 }), 5, 1e-9)
      T.assert_near(Geom.dist({ x = 0, y = 0, z = 0 }, { x = 2, y = 3, z = 6 }), 7, 1e-9)
      T.assert_near(Geom.dist_xy({ x = 0, y = 0, z = 0 }, { x = 3, y = 4, z = 100 }), 5, 1e-9)
      T.assert_eq(Geom.dist({ x = 0 / 0, y = 0, z = 0 }, { x = 0, y = 0, z = 0 }), math.huge)
      T.assert_eq(Geom.dist(nil, { x = 0, y = 0 }), math.huge)
      T.assert_eq(Geom.dist2({ x = math.huge, y = 0 }, { x = 0, y = 0 }), math.huge)
    end)

    T.it("geometry: advance moves along XY heading and survives non-finite inputs", function()
      local p = Geom.advance({ x = 1, y = 2, z = 5 }, math.pi * 0.5, 10)
      T.assert_near(p.x, 1, 1e-6)
      T.assert_near(p.y, 12, 1e-6)
      T.assert_near(p.z, 5, 1e-6)
      local safe = Geom.advance({ x = 1, y = 2, z = 3 }, 0 / 0, 10)
      T.assert_eq(safe.x, 1); T.assert_eq(safe.y, 2); T.assert_eq(safe.z, 3)
    end)

    T.it("geometry: circle_points, ring_points, arc_points, cone_points, polygon_points generate closed/valid loops", function()
      local c = Geom.circle_points({ x = 0, y = 0, z = 0 }, 5, 16)
      T.assert_eq(#c, 17, "16 segments + closing point")
      T.assert_near(c[1].x, c[17].x, 1e-9)
      T.assert_eq(#Geom.circle_points({ x = 0, y = 0 }, 0, 16), 0)
      T.assert_eq(#Geom.circle_points({ x = 0, y = 0 }, 0 / 0, 16), 0)

      local ring = Geom.ring_points({ x = 0, y = 0 }, 3, 6, 12)
      T.assert_eq(#ring.inner, 13); T.assert_eq(#ring.outer, 13)
      T.assert_eq(#Geom.ring_points({ x = 0, y = 0 }, 6, 3, 12).outer, 0)

      local arc = Geom.arc_points({ x = 0, y = 0 }, 0, math.pi * 0.5, 5, 8)
      T.assert_eq(#arc, 9)

      local cone = Geom.cone_points({ x = 0, y = 0 }, 0, 10, math.pi * 0.5, 8)
      T.assert_eq(#cone, 10, "tip + 9 arc points")

      local poly = Geom.polygon_points({ { x = 0, y = 0 }, { x = 4, y = 0 }, { x = 4, y = 4 } })
      T.assert_eq(#poly, 4)
      T.assert_eq(#Geom.polygon_points({ { x = 0, y = 0 }, { x = 1, y = 1 } }), 0)
    end)

    T.it("geometry: in_circle and in_ring handle boundary, exterior, and NaN", function()
      T.assert_true(Geom.in_circle({ x = 3, y = 4 }, { x = 0, y = 0 }, 5))
      T.assert_false(Geom.in_circle({ x = 5.1, y = 0 }, { x = 0, y = 0 }, 5))
      T.assert_false(Geom.in_circle({ x = 0 / 0, y = 0 }, { x = 0, y = 0 }, 5))
      T.assert_true(Geom.in_ring({ x = 4, y = 0 }, { x = 0, y = 0 }, 3, 5))
      T.assert_false(Geom.in_ring({ x = 2, y = 0 }, { x = 0, y = 0 }, 3, 5))
      T.assert_false(Geom.in_ring({ x = 6, y = 0 }, { x = 0, y = 0 }, 3, 5))
    end)

    T.it("geometry: in_cone handles wrapped angles around +/-pi and tip", function()
      T.assert_true(Geom.in_cone({ x = 0, y = 0 }, { x = 0, y = 0 }, 0, 10, math.pi * 0.5))
      T.assert_true(Geom.in_cone({ x = -5, y = 0.5 }, { x = 0, y = 0 }, math.pi, 10, math.pi * 0.5))
      T.assert_true(Geom.in_cone({ x = -5, y = -0.5 }, { x = 0, y = 0 }, -math.pi, 10, math.pi * 0.5))
      T.assert_false(Geom.in_cone({ x = 5, y = 0 }, { x = 0, y = 0 }, math.pi, 10, math.pi * 0.5))
      T.assert_false(Geom.in_cone({ x = -15, y = 0 }, { x = 0, y = 0 }, math.pi, 10, math.pi * 0.5))
    end)

    T.it("geometry: in_polygon supports concave shapes and boundary inclusion", function()
      local sq = { { x = 0, y = 0 }, { x = 10, y = 0 }, { x = 10, y = 10 }, { x = 0, y = 10 } }
      T.assert_true(Geom.in_polygon({ x = 5, y = 5 }, sq))
      T.assert_true(Geom.in_polygon({ x = 0, y = 5 }, sq), "on boundary")
      T.assert_false(Geom.in_polygon({ x = 11, y = 5 }, sq))
      local l_shape = {
        { x = 0, y = 0 }, { x = 10, y = 0 }, { x = 10, y = 4 },
        { x = 4, y = 4 }, { x = 4, y = 10 }, { x = 0, y = 10 },
      }
      T.assert_true(Geom.in_polygon({ x = 2, y = 8 }, l_shape))
      T.assert_false(Geom.in_polygon({ x = 8, y = 8 }, l_shape), "inside concave notch")
    end)

    -- Palette (7-8)
    T.it("palette: all 5 presets expose all semantic roles with RGBA in [0,255]", function()
      local presets = Palette.list_presets()
      T.assert_eq(#presets, 5)
      local roles = Palette.list_roles()
      T.assert_true(#roles >= 18)
      for i = 1, #presets do
        local p = Palette.resolve(presets[i], 0.8)
        T.assert_eq(p.name, presets[i])
        for j = 1, #roles do
          local col = p.get(roles[j])
          T.assert_true(col.r >= 0 and col.r <= 255)
          T.assert_true(col.g >= 0 and col.g <= 255)
          T.assert_true(col.b >= 0 and col.b <= 255)
          T.assert_true(col.a >= 0 and col.a <= 255)
        end
      end
    end)

    T.it("palette: opacity scaling is non-mutating and unknown preset falls back to default", function()
      local p1 = Palette.resolve("deuteranopia", 0.5)
      local c1 = p1.get("danger")
      c1.r = 0 -- mutate copy
      local c2 = p1.get("danger")
      T.assert_true(c2.r > 0, "palette entries must not be mutated by caller")
      local p_unk = Palette.resolve("neon_fake", 2.5)
      T.assert_eq(p_unk.name, "default")
      T.assert_eq(p_unk.opacity, 1.0)
    end)

    -- Primitives (9-12)
    T.it("primitives: draws all 11 composite/3D helpers cleanly with MockAdapter graphics", function()
      local adapter = MockAdapter.new()
      local g = adapter:get_graphics()
      local stats = Primitives.new_stats()
      local opts = { stats = stats, filled = true, duration = 10.0 }
      local col = { r = 100, g = 200, b = 255, a = 220 }
      local pos = { x = 1, y = 2, z = 0 }
      local pos2 = { x = 5, y = 6, z = 0 }

      T.assert_true(Primitives.circle(g, pos, 5, col, opts))
      T.assert_true(Primitives.ring(g, pos, 2, 5, col, opts))
      T.assert_true(Primitives.line(g, pos, pos2, col, opts))
      T.assert_true(Primitives.rect_3d(g, pos, 4, 3, col, opts))
      T.assert_true(Primitives.arc(g, pos, 0, math.pi * 0.5, 4, col, opts))
      T.assert_true(Primitives.cone(g, pos, 0, 8, math.pi * 0.4, col, opts))
      T.assert_true(Primitives.polygon(g, { { x = 0, y = 0 }, { x = 4, y = 0 }, { x = 4, y = 4 }, { x = 0, y = 4 } }, col, opts))
      T.assert_true(Primitives.world_marker(g, pos, "WM", col, opts))
      T.assert_true(Primitives.screen_marker(g, { x = 100, y = 100 }, "SM", col, opts))
      T.assert_true(Primitives.range_indicator(g, pos, 40, col, opts))
      T.assert_true(Primitives.text(g, "TXT", pos, col, opts))
      T.assert_true(Primitives.countdown_timer(g, "CD", 4.5, pos, col, opts))
      T.assert_eq(stats.failed, 0)
      T.assert_true(stats.drawn >= 15)
    end)

    T.it("primitives: falls back to w2s + 2D helpers when 3D primitives are absent", function()
      local adapter = MockAdapter.new()
      local full_g = adapter:get_graphics()
      local g2d_only = {
        w2s = full_g.w2s,
        line_2d = full_g.line_2d,
        text_2d = full_g.text_2d,
        rect_2d_filled = full_g.rect_2d_filled,
      }
      local stats = Primitives.new_stats()
      local col = { r = 255, g = 100, b = 100, a = 255 }
      T.assert_true(Primitives.circle(g2d_only, { x = 0, y = 0, z = 0 }, 3, col, { stats = stats, segments = 8 }))
      T.assert_true(Primitives.line(g2d_only, { x = 0, y = 0, z = 0 }, { x = 2, y = 2, z = 0 }, col, { stats = stats }))
      T.assert_true(Primitives.text(g2d_only, "Fallback", { x = 0, y = 0, z = 0 }, col, { stats = stats }))
      T.assert_true(Primitives.countdown_timer(g2d_only, "T", 5, { x = 0, y = 0, z = 0 }, col, { stats = stats, duration = 10 }))
      T.assert_eq(stats.failed, 0)
      T.assert_true(stats.drawn > 0)
    end)

    T.it("primitives: respects budget cap and rejects NaN coordinates without calling graphics", function()
      local adapter = MockAdapter.new()
      local g = adapter:get_graphics()
      local stats = Primitives.new_stats()
      local budget = { remaining = 2, used = 0, dropped = 0, truncated = false }
      local col = { r = 255, g = 255, b = 255, a = 255 }
      T.assert_false(Primitives.circle(g, { x = 0 / 0, y = 0 }, 3, col, { stats = stats, budget = budget }))
      T.assert_eq(budget.used, 0, "invalid coord must not consume budget")
      Primitives.line(g, { x = 0, y = 0 }, { x = 1, y = 0 }, col, { stats = stats, budget = budget })
      Primitives.line(g, { x = 0, y = 0 }, { x = 2, y = 0 }, col, { stats = stats, budget = budget })
      local over = Primitives.line(g, { x = 0, y = 0 }, { x = 3, y = 0 }, col, { stats = stats, budget = budget })
      T.assert_false(over)
      T.assert_true(budget.truncated)
      T.assert_eq(budget.dropped, 1)
    end)

    T.it("primitives: catches throwing graphics call and invokes on_error without throwing", function()
      local adapter = MockAdapter.new()
      adapter:set_graphics_fault("circle_3d")
      local errs = {}
      local stats = Primitives.new_stats()
      local ok = Primitives.circle(adapter:get_graphics(), { x = 0, y = 0, z = 0 }, 5, { r = 255, g = 0, b = 0, a = 255 }, {
        stats = stats,
        on_error = function(fn, msg) errs[#errs + 1] = fn .. ":" .. msg end,
      })
      T.assert_false(ok)
      T.assert_eq(stats.failed, 1)
      T.assert_eq(#errs, 1)
    end)

    -- EncounterSchema (13-16)
    T.it("encounter_schema: compiles all 18 S2 Live encounters with zero errors and no fabricated coords", function()
      T.assert_eq(#S2Encounters, 18)
      local lib, errs = Schema.compile_library(S2Encounters)
      T.assert_eq(#errs, 0)
      T.assert_eq(lib.valid_count, 18)
      T.assert_eq(lib.invalid_count, 0)
      for i = 1, #lib.encounters do
        local enc = lib.encounters[i]
        T.assert_eq(enc.season, "season2")
        for j = 1, #enc.mechanics do
          local m = enc.mechanics[j]
          T.assert_false(m.experimental)
          T.assert_nil(m.spell_id, "unverified spell_id must remain nil")
          for k = 1, #m.visuals do
            T.assert_eq(m.visuals[k].space, "screen")
            T.assert_false(m.visuals[k].position_known)
          end
        end
      end
    end)

    T.it("encounter_schema: compiles all 17 S3 PTR encounters with experimental=true and confidence in [0.50,0.60]", function()
      T.assert_eq(#S3Encounters, 17)
      local lib, errs = Schema.compile_library(S3Encounters)
      T.assert_eq(#errs, 0)
      T.assert_eq(lib.valid_count, 17)
      T.assert_eq(lib.invalid_count, 0)
      for i = 1, #lib.encounters do
        local enc = lib.encounters[i]
        T.assert_eq(enc.season, "season3")
        for j = 1, #enc.mechanics do
          local m = enc.mechanics[j]
          T.assert_true(m.experimental, "every S3 mechanic must be experimental=true")
          T.assert_true(m.confidence >= 0.50 and m.confidence <= 0.60, "PTR confidence bounded in [0.50,0.60]")
          T.assert_eq(m.visuals[1].space, "screen")
        end
      end
    end)

    T.it("encounter_schema: rejects regex pipe '|', uppercase keywords, NaN radii, bad confidence, unverified world pos", function()
      local function base_def()
        return {
          encounter_id = "bad_test",
          instance_type = "raid",
          season = "season2",
          name = "Bad",
          phases = { "P1" },
          mechanics = {
            {
              spell_id = nil,
              name = "Mech",
              keywords = { "valid" },
              description = "desc",
              timing = "timer_only",
              visuals = { { kind = "screen_banner", space = "screen", position_known = false } },
              duration = 5,
              severity = "high",
              confidence = 0.7,
              data_source = "test",
              version_compat = "12.1",
              experimental = false,
            },
          },
        }
      end

      local d1 = base_def(); d1.mechanics[1].keywords = { "a|b" }
      T.assert_false(Schema.validate(d1))
      local d2 = base_def(); d2.mechanics[1].keywords = { "Upper" }
      T.assert_false(Schema.validate(d2))
      local d3 = base_def(); d3.mechanics[1].visuals[1].radius = 0 / 0
      T.assert_false(Schema.validate(d3))
      local d4 = base_def(); d4.mechanics[1].confidence = 1.5
      T.assert_false(Schema.validate(d4))
      local d5 = base_def(); d5.mechanics[1].visuals[1] = { kind = "circle", space = "world", pos = { x = 1, y = 2 }, confirmed = true }
      T.assert_false(Schema.validate(d5))
      local d6 = base_def(); d6.mechanics[1].visuals[1] = { kind = "circle", space = "world", source = "timer_only", anchor = "self" }
      T.assert_false(Schema.validate(d6))
    end)

    T.it("encounter_schema: rejects duplicate encounter_id in compile_library", function()
      local a = S2Encounters[1]
      local lib, errs = Schema.compile_library({ a, a })
      T.assert_eq(lib.valid_count, 1)
      T.assert_eq(lib.invalid_count, 1)
      T.assert_eq(#errs, 1)
    end)

    -- EncounterBridge (17-20)
    T.it("encounter_bridge: downgrades unpositioned world visuals to screen_banner with pos=nil", function()
      local lib = Schema.compile_library({
        {
          encounter_id = "world_test",
          instance_type = "raid",
          season = "season2",
          name = "WorldTest",
          phases = { "P1" },
          mechanics = {
            {
              name = "Nova",
              keywords = { "nova" },
              description = "desc",
              timing = "timer_only",
              visuals = { { kind = "circle", space = "world", anchor = "boss", radius = 8 } },
              duration = 6,
              severity = "high",
              confidence = 0.8,
              data_source = "test",
              version_compat = "12.1",
              experimental = false,
            },
          },
        },
      })
      local evs = Bridge.translate({ { text = "Nova", remaining_sec = 4.0 } }, lib, {}, 100)
      T.assert_eq(#evs, 1)
      T.assert_eq(evs[1].space, "screen")
      T.assert_false(evs[1].position_known)
      T.assert_nil(evs[1].pos)
      T.assert_eq(evs[1].kind, "screen_banner")
    end)

    T.it("encounter_bridge: hides S3 experimental mechanics when showExperimental=false and shows when true", function()
      local lib = Bridge.build_default_library({ include_s3 = true })
      local timers = { { text = "Xal'atath Void Finale", remaining_sec = 10.0 } }
      local hidden = Bridge.translate(timers, lib, { drawing = { showExperimental = false } }, 100)
      T.assert_eq(#hidden, 0, "PTR cue must not leak when showExperimental=false")
      local shown = Bridge.translate(timers, lib, { drawing = { showExperimental = true } }, 100)
      T.assert_eq(#shown, 1)
      T.assert_true(shown[1].experimental)
    end)

    T.it("encounter_bridge: [BUG-10] reads eta_sec from EncounterState timer snapshots instead of falling back to full duration", function()
      local adapter = MockAdapter.new({ now = 100.0 })
      local es = EncounterState.new(adapter)
      es:on_timer_start("BigWigs", "nova_1", 0, 20.0, "Soulcoil Ramp")
      adapter:set_time(115.0) -- 5s remaining out of 20s duration
      local enc = es:update(Config.default_config(), adapter, nil, {})
      T.assert_near(enc.timers[1].eta_sec, 5.0, 0.05)

      local lib = Bridge.build_default_library({ include_s3 = false })
      local evs = Bridge.translate(enc.timers, lib, { drawing = { showExperimental = false } }, 115.0, {
        instance_name = "The Venomous Abyss",
      })
      T.assert_eq(#evs, 1)
      T.assert_near(evs[1].remaining_sec, 5.0, 0.1,
        "encounter_bridge.lua:56 misses timer.eta_sec and falls back to full timer.duration (" .. tostring(evs[1].remaining_sec) .. "s)")
    end)

    T.it("encounter_bridge: orders events deterministically (soonest, highest severity, alphabetical)", function()
      local timers = {
        { text = "Zebra", remaining_sec = 5.0 },
        { text = "Alpha", remaining_sec = 5.0 },
        { text = "Early", remaining_sec = 2.0 },
      }
      local evs = Bridge.translate(timers, {}, {}, 100)
      T.assert_eq(#evs, 3)
      T.assert_eq(evs[1].label, "Early")
      T.assert_eq(evs[2].label, "Alpha")
      T.assert_eq(evs[3].label, "Zebra")
    end)

    -- DrawEngine (21-24)
    T.it("draw_engine: disabled config emits zero primitives and returns ok=true, disabled=true", function()
      local adapter = MockAdapter.new()
      local de = DrawEngine.new(adapter)
      local cfg = Config.default_config()
      cfg.drawing.enabled = false
      local res = de:render({ roster = MockAdapter.make_group(5) }, cfg)
      T.assert_true(res.ok)
      T.assert_true(res.disabled)
      T.assert_eq(#adapter._draw_calls, 0)
    end)

    T.it("draw_engine: enforces maxPrimitivesPerFrame budget cap and marks truncated=true", function()
      local members, me = MockAdapter.make_group(40, { in_combat = true, hp_pct = 75 })
      local adapter = MockAdapter.new({ player = me, objects = members })
      local de = DrawEngine.new(adapter)
      local cfg = Config.default_config()
      cfg.drawing.enabled = true
      cfg.drawing.maxPrimitivesPerFrame = 15
      cfg.drawing.showGroupPositions = true
      cfg.drawing.showHotCoverage = true
      cfg.drawing.showTimeline = true
      local roster = { members = {} }
      for i = 1, #members do
        roster.members[i] = { pos = members[i]._pos, role = "dps", hp_pct = 75, dead = false, ghost = false, in_range = true, in_los = true }
      end
      local res = de:render({ roster = roster, player_pos = me._pos }, cfg)
      T.assert_true(res.ok)
      T.assert_true(res.frame_drawn <= 15, "frame_drawn must never exceed maxPrimitivesPerFrame")
      T.assert_true(res.truncated)
    end)

    T.it("draw_engine: catches every injected graphics fault and caps _recent_errors <= 64", function()
      local adapter = MockAdapter.new()
      local de = DrawEngine.new(adapter)
      local cfg = Config.default_config()
      cfg.drawing.enabled = true
      adapter:set_graphics_fault(true)
      for i = 1, 80 do
        local res = de:render({ player_pos = { x = 0, y = 0, z = 0 }, now = i }, cfg)
        T.assert_true(res.ok, "render() must never throw/crash on graphics primitive faults")
        T.assert_true(res.frame_failures > 0)
      end
      T.assert_eq(#de:get_recent_errors(), 64, "_recent_errors ring buffer capped at 64")
    end)

    T.it("draw_engine: [BUG-11] hot_min_remaining=0 with zero HoTs should render hot_missing, NOT hot_expiring", function()
      local adapter = MockAdapter.new()
      local de = DrawEngine.new(adapter)
      local cfg = Config.default_config()
      cfg.drawing.enabled = true
      cfg.drawing.showTimeline = false
      cfg.drawing.showRangeIndicators = false
      cfg.drawing.showScreenMarkers = false
      cfg.drawing.showGroupPositions = false
      cfg.drawing.showHotCoverage = true
      -- Exact shape produced by GroupState when member has NO HoTs (hot_count=0, hot_min_remaining=0)
      local roster = {
        members = {
          { pos = { x = 2, y = 0, z = 0 }, hp_pct = 70, dead = false, ghost = false, hot_count = 0, hot_min_remaining = 0, hots = {} },
        },
      }
      de:render({ roster = roster, now = 10 }, cfg)
      local pal = Palette.resolve("default", cfg.drawing.opacity)
      local exp_col = pal.get("hot_expiring")
      local miss_col = pal.get("hot_missing")
      local drew_expiring = false
      local drew_missing = false
      for i = 1, #adapter._draw_calls do
        local dc = adapter._draw_calls[i]
        if dc.fn == "circle_3d" then
          local c = dc.args[3]
          if c and c.r == exp_col.r and c.g == exp_col.g and c.b == exp_col.b then
            drew_expiring = true
          end
          if c and c.r == miss_col.r and c.g == miss_col.g and c.b == miss_col.b then
            drew_missing = true
          end
        end
      end
      T.assert_true(drew_missing and not drew_expiring,
        "draw_engine.lua:139 treats hot_min_remaining=0 (no HoTs) as has_hot=true + expiring")
    end)
  end)
end

return M
