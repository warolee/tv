# Adaptive Visualization Engine (`v0.3.0`)

## 1. Immediate-Mode Rendering & Anti-Flicker Architecture

Project Sylvanas invokes `core.register_on_render_callback` in **immediate mode** every frame. Passing `force = false` in `main.lua` previously caused sub-`33 ms` frames at 60–240 FPS to skip drawing, appearing as rapid flickering (`78b5e99`).

In `v0.3.0`, `main.lua` continues calling `runtime.tick_draw(runtime, true)` **every frame**, while `drawing/draw_engine.lua` eliminates redundant geometry, palette, and translation work via a **bounded display-list command buffer (`MAX_DISPLAY_LIST = 512`)**:
- **Rebuild Frame:** Draws live through a recording proxy proxy onto real `core.graphics.*` inside `pcall`, capturing successful draw commands into pooled `_cmd_pool` slots.
- **Replay Frame:** When `dt` is within `[0, 1 / updateFrequencyHz)` and the cache key matches (`state_rev`, `real_g`, `pal`, `sw`, `sh`, `members_count`, `roster`, `timers`, `tm_in_n`, `visual_events`, `ev_in_n`, `player_pos`, `(px, py, pz)`, and every field of `dcfg` + `colorOverrides`), replays `_cmd_pool[1.._cmd_count]` directly onto `real_g` with zero geometry/translation allocations and zero flicker.
- **Invalidation:** Any change to the cache key, `engine:clear()` (death/zoning/spec swap/unload), clock regression, or draw failure forces a clean rebuild.

## 2. All 17 Overlay Elements

| # | Overlay Element | Layer / Config Flag | Space / Honesty Rule |
|---:|---|---|---|
| 1 | Player-centered healing range ring (`40yd`) | Layer 5 (`showRangeIndicators`) | World ring centered on verified self pos |
| 2 | Melee range indicator (`6.5yd`, nested inside Layer 5) | Layer 5 (`showMeleeRange`) | World ring centered on verified self pos |
| 3 | Healing coverage rings (`covered` / `missing`) | Layer 4 (`showHotCoverage`) | World circles on positioned living allies |
| 4 | Party & raid member role/LoS/range indicators | Layer 3 (`showGroupPositions`) | World circles + `T`/`H`/`D` / `!LOS` / `!RNG` |
| 5 | Spec-agnostic HoT coverage indicators | Layer 4 (`showHotCoverage`) | World rings from `member.hot_count` / `hots` |
| 6 | Expiring HoT indicators (`<= 4.0s`) | Layer 4 (`showHotCoverage`) | `hot_expiring` ring + `EXP` world label |
| 7 | Protection / Life Cocoon indicators | Layer 4 (`showProtectionIndicators`) | `protection` double ring + `PROT` label from `external_absorbs`, `has_protection`, or `spec_diag.protection_targets` |
| 8 | Dispel markers | Layer 4 (`showDispelMarkers`) | `DISP` world marker, or screen-space `DISPEL (N)` fallback when unpositioned |
| 9 | Boss mechanic circles / rings / polygons | Layer 1 (`showWorldMarkers` / `showScreenMarkers`) | World only if `position_known == true`; else screen banner |
| 10 | Directional lines with arrowheads | Layer 1 (`Primitives.directional_line`) | World shaft + 2 arrow wings (`Geom.arrow_head_points`) |
| 11 | Cones and arcs | Layer 1 (`Primitives.cone` / `arc`) | Cached arc trig tables via angle-addition rotation |
| 12 | Stack and spread indicators | Layer 1 (`showStackSpread`) | Verified 3D ring/circle OR `[STACK]`/`[SPREAD]` screen downgrade |
| 13 | Countdown rings / progress bars | Layer 1 (`Primitives.countdown_timer`) | 3D `circle_3d_percentage` when positioned; 2D bar on screen |
| 14 | 30s Encounter damage timeline | Layer 2 (`showTimeline`) | 2D screen-space bar with severity/confirmation markers |
| 15 | 30s Cooldown availability & plan timeline | Layer 6 (`showCooldownTimeline`) | 2D bar showing `RAMP:`, assigned CDs, and `GAP:` alerts from `encounter_intel.cooldown_plan` |
| 16 | Mana forecast bar | Layer 6 (`showManaForecast`) | 2D `progress_bar_2d` reading `mana.mana_pct` & `prediction.by_horizon[30].projected_mana_pct` |
| 17 | Group health forecast bar | Layer 6 (`showHealthForecast`) | 2D `progress_bar_2d` reading `health.mean_hp_pct` & `prediction.by_horizon[3].projected_group_hp_pct` |

Plus the **Developer Diagnostic Overlay** (`showDeveloperOverlay`), showing active `visualPreset`, display-list size/rebuild/replay counts, `last_render_us`, trig-cache `entries`/`hits`/`misses`, `EncounterIntelligence` dedup/gap/reschedule/cancel counts, and `ExecutionEngine` status.

## 3. Anti-Fabrication Guarantee

`drawing/encounter_bridge.lua` **never** invents world coordinates from timer-only alerts. Unless both `position_known == true` and finite verified coordinates are supplied, `circle`, `ring`, `line`, `arc`, `cone`, `polygon`, `world_marker`, `range_indicator`, `stack`, and `spread` events downgrade strictly to `space = "screen"`, `position_known = false`, `pos = nil`.

## 4. Geometry & Allocation Optimizations

- **Bounded Trig Cache (`drawing/geometry.lua`):** FIFO-evicted `_TRIG_CACHE` (`MAX_TRIG_CACHE = 16` segment counts) reused across `circle_points` and `arc_points` (exact unit tables rotated by `cos(yaw)`/`sin(yaw)`). Exposes `Geom.trig_cache_stats() -> { entries, max_entries, hits, misses }`.
- **Safe Arrowheads (`Geom.arrow_head_points`):** Returns `{ left_wing, tip, right_wing }` on XY plane; returns `{}` on invalid, NaN, or zero-length segments.
- **Pooled Scratch Buffers (`drawing/draw_engine.lua`):** Reuses `_dcfg`, `_dl_dcfg`, `_frame_stats`, `_budget`, `_p_opts` (single `on_error` closure), `_events_buf`, `_member_order`, `_member_scores`, and `_prot_keys`.
- **Raid-Scalable Member Prioritization:** When `raidScalable == true` and `#members > 10`, scores living positioned members (dispel `+100`, protection `+90`, HP `<45%` `+80`, `!LOS`/`!RNG` `+70`, expiring HoT `+60`, tank `+50`, missing HoT `+30`, healer `+20`) and renders the top `12` urgent targets strictly under `maxPrimitivesPerFrame`.
