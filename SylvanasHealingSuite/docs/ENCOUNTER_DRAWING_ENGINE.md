# Encounter Drawing & Visualization Engine — SylvanasHealingSuite `v0.2.0`

**Modules:** `drawing/geometry.lua`, `drawing/palette.lua`, `drawing/primitives.lua`, `drawing/encounter_schema.lua`, `drawing/encounter_bridge.lua`, `drawing/draw_engine.lua`.

## 1. Documented Rendering API Basis

Verified against Project Sylvanas `core_api.lua`:
- **Supported 3D / 2D primitives:** `text_2d`, `text_3d`, `line_2d`, `line_3d`, `rect_2d`, `rect_2d_filled`, `rect_3d`, `rect_3d_filled`, `circle_2d`, `circle_2d_filled`, `circle_3d`, `circle_3d_filled`, `circle_3d_percentage`, `triangle_2d_filled`, `triangle_3d_filled`, `w2s`, `get_screen_size`.
- **Not natively exposed (`unavailable`):** `polygon_3d`, `arc_3d`, `cone_3d` — synthesized cleanly in `drawing/geometry.lua` + `drawing/primitives.lua` using line segments and filled triangles, with `w2s` + 2D fallbacks when 3D primitives are absent.

## 2. Informational Primitives Implemented (11 + 2D Helpers)

1. Circles (2D & 3D)
2. Rings (hollow / outline / progress)
3. Lines (2D & 3D connectors)
4. Arcs (tessellated)
5. Cones (angle-wrapped around `±pi`)
6. Polygons (convex & concave point lists)
7. Text labels (world & screen)
8. Countdown timers
9. World-space markers (only when `pos` is confirmed valid)
10. Screen-space markers & banners (automatic downgrade for timer-only alerts!)
11. Range indicators, encounter timeline bars, group positioning displays, and HoT coverage rings.

## 3. Colorblind-Friendly Palettes (`drawing/palette.lua`)

5 complete presets covering **21 semantic roles** with non-mutating opacity scaling (`[0, 255]` RGBA):
- `default`
- `deuteranopia`
- `protanopia`
- `tritanopia`
- `high_contrast`

Unknown preset names safely fall back to `default`.

## 4. Safety, Honesty & Fault Isolation

- **Zero Fabricated World Positions:** Timer-only alerts from BigWigs/LittleWigs/DBM emit `space = "screen", position_known = false`, downgrading any world visual to `screen_banner` with `pos = nil`.
- **Accurate Timer Countdowns:** `encounter_bridge.lua` reads `timer.eta_sec` directly from `EncounterState` snapshots before falling back to `duration` (`[BUG-10]` fix).
- **Accurate HoT Ring Status:** `draw_engine.lua:hot_status()` checks positive `hot_min_remaining > 0` and `hot_count > 0`, rendering `hot_missing` rather than false `hot_expiring` on un-HoTed members (`[BUG-11]` fix).
- **Budget & Rate Control:** Enforces `maxPrimitivesPerFrame` (setting `truncated = true`), `drawIntervalMs = 33` (decoupled from `analysisIntervalMs = 50`), and configurable toggles (`enabled`, `showWorldMarkers`, `showScreenMarkers`, `showRangeIndicators`, `showTimeline`, `showGroupPositions`, `showHotCoverage`, `showExperimental`).
- **Fault Isolation:** Every primitive call and `draw_engine:render()` frame runs inside `pcall`. Errors are recorded in a bounded ring (`_recent_errors <= 64`) and telemetry `draw_failures`, and **never** interrupt, stall, or clear healing recommendations.

## 5. Phase 2 Optimizations & Lifecycle Cleanup (`v0.2.0`)

- **Metatable-less Plain Table Fast Paths:** `geometry.lua` (`try_xyz`/`xyz`) and `primitives.lua` (`has_valid_2d`/`has_valid_3d`/`get_fn`/`to_color`) plus hoisted `construct_vec2`/`construct_vec3`/`construct_color` eliminate `pcall`-heavy metatable probing on plain coordinate/color tables, reducing LuaJIT trace blacklists from **`4,005`** (`3,979` at `primitives.lua:21`, `26` at `primitives.lua:34`) to **`0`**.
- **Cached Palette Resolvers:** `drawing/palette.lua` caches resolvers by preset name and opacity in `RESOLVER_CACHE`, removing per-frame closure allocations.
- **Deterministic Cleanup (`[P2-BUG-08]`):** `DrawEngine:clear()` is triggered automatically on encounter end, player death (`player_dead`), zoning, spec swap (`inactive_spec`), and plugin unload (`on_unload()`).
- **35-Definition Audit:** See `docs/ENCOUNTER_AUDIT_REPORT.md`.
