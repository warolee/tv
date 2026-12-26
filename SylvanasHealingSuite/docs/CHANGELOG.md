# Changelog — SylvanasHealingSuite

All notable changes are documented in [Keep a Changelog](https://keepachangelog.com/) format.

## [0.3.0] — 2026-12-26 (Healing Execution & Encounter Intelligence)

Major architectural release adding the opt-in Healing Execution Engine, unified Encounter Intelligence layer, and Adaptive Visualization Engine (`135` total API catalog entries, **`verified_live = 0`**; `362/362 PASS` offline; live-client validation pending).

### Added
- **Healing Execution Engine (`b1ec656`, `header.lua` `0.3.0`):**
  - `execution/execution_api.lua`: `22`-entry execution API catalog (`9` documented, `7` pending_live_validation, `4` optional, `2` unavailable [`core.input.cast_self_spell`, `WoW.Protected.CastSpellByID`], `verified_live = 0`), Midnight `12.0` `is_secret()` taint guard, `probe()`, and `pcall`-isolated transport wrappers. Combined with `113` read-only entries in `core/api_capabilities.lua` (`111` in `v0.1.0`/`v0.2.0` -> `113` in `v0.2.1` -> **`135`** total in `v0.3.0`).
  - `execution/execution_backend.lua`: `manual` (default safe advisory), `simulated` (deterministic offline backend), and `live` (`spell_queue` -> `izi_sdk` -> `core.input` fallback ladder; auto-falls back to `manual` if unavailable).
  - `execution/execution_engine.lua`: 12 ordered safety gates, software pause/resume, `pauseKeyVk`, `on_legit_spell_cast` manual override, channel protection & emergency cancel, bounded diagnostics (`history = 256`, `failures = 64`, `dedupe = 64`). Fresh configs default to `execution.enabled = false`, `execution.mode = "manual"`; legacy `manualControlOnly = true` validation retained.
- **Advanced Encounter Intelligence (`f3a347c`):**
  - `engine/encounter_intelligence.lua` (Layer 4b): unifies ExBoss (`fixed`, `fixed_ai`, `trash`, `blizzard`), ExwindTools, DBM, BigWigs/LittleWigs, and live casts with reliability weighting, `1.5s` cross-source deduplication & corroboration, confirmation status (`confirmed`/`inferred`/`uncertain`), reschedule/cancel ring buffers (`<= 64`), M+ boss/trash split, Raid prioritization, `30s` cooldown planner with overlap/gap warnings, and bounded phase/encounter history (`32`/`24`).
  - Added EN/CN `periodic_damage` keywords in `engine/encounter_state.lua` and Mistweaver `execution_meta` in `specs/monk/mistweaver.lua` (documented in `specs/_template/healer_spec_template.lua`).
- **Adaptive Visualization Engine (`1f8502f`):**
  - `drawing/presets.lua`: 7 presets (`minimal`, `mythic_plus`, `raid`, `mistweaver`, `encounter`, `developer`, `custom`).
  - `drawing/palette.lua`: 4 new semantic roles (`protection`, `cooldown`, `mana`, `health`; 25 total) + non-mutating `colorOverrides` snapshot cache.
  - `drawing/geometry.lua` & `drawing/primitives.lua`: bounded 16-entry FIFO trig cache, `arrow_head_points`, `thickness_scale`, `directional_line`, `stack_spread_indicator` (world if verified, screen downgrade otherwise), `progress_bar_2d`.
  - `drawing/draw_engine.lua` & `drawing/encounter_bridge.lua`: 17 overlay elements + Developer overlay, Raid-scalable member prioritization, anti-fabrication downgrade on unpositioned `stack`/`spread`/world shapes, and bounded **512-slot display-list cache** replayed within `1 / updateFrequencyHz` for flicker-free immediate-mode rendering.
- **UI, Telemetry & Deterministic Replay (`74ce082`, `2960b8d`):**
  - Bidirectional execution & preset sync in `ui/astro_ui.lua`, `Pause Execution` toggle in `ui/control_panel.lua`, `MANUAL`/`SIM`/`LIVE` + `|PAUSED`/`|OVR` badges in `ui/hud.lua`, Panel 1 execution status in `ui/panels.lua`.
  - Bounded `executions` (`300`) and encounter history in `telemetry/telemetry.lua` (JSON/HTML exports) plus deterministic `Replay.replay_with_execution()` in `telemetry/replay.lua`.
- **Tests, Stress & Docs (`29111de` + docs commit):**
  - Added `tests/test_v030_execution.lua` (`40`), `tests/test_v030_encounter_intel.lua` (`28`), `tests/test_v030_visualization.lua` (`32`), and `tests/stress_v030.lua` (`100k` fuzz + `100k` 40p endurance), raising total to **`362/362 PASS`** on Lua 5.4.6 & LuaJIT 2.1 (`60/60` `SylvanasDPSSuite` untouched).
  - Added 5 new docs (`EXECUTION_ENGINE_DESIGN.md`, `EXECUTION_API_CAPABILITIES.md`, `ENCOUNTER_INTELLIGENCE.md`, `ADAPTIVE_VISUALIZATION.md`, `DRAWING_PRESETS.md`) and updated `README.md` + 14 release docs.

### Fixed
- **`V030-VIS-01` (`1f8502f`):** Nested `showMeleeRange` inside `showRangeIndicators` (`drawing 53`); restored `high_contrast.soak` to cyan `RGB(0,255,255)`; fixed `render_forecasts` fields (`mana_pct`/`projected_mana_pct`/`mean_hp_pct`/`projected_group_hp_pct`); removed unused `proxy_mt`; tightened display-list cache invalidation (`pal`, `real_g`, `px/py/pz`, `ev_in_n`, `tm_in_n`).
- **`V030-EXE-01` (`2960b8d`):** Aligned execution result & diagnostic field mapping (`at`/`executed`/`rejected`/`REJECT_PAUSED`/`REJECT_MANUAL_OVERRIDE`) across telemetry, replay, HUD, and Panel 1.
- **`V030-TST-01` (`29111de`):** Reset simulated backend before seeding `MW_SOOTHING` in `exec 29`.

### Measured Verification Summary (Offline Linux `6.18.65 x86_64`)
- **Tests:** `362/362 PASS` (Lua 5.4.6 & LuaJIT 2.1); `60/60 PASS` `SylvanasDPSSuite`.
- **Stress (`stress_v030`):** `100k` fuzz + `100k` 40p updates (`0` exc, steady `+0.0 KB` Lua 5.4 / `+1.7 KB` LuaJIT).
- **Stress (`stress_phase2`):** `fuzz=true endurance=true prediction=true` on both runtimes (`0` exc, `0` manual violations, `bounds_ok=true`).
- **Benchmarks (`500w/1000m`, zero `jit.off()`):** Lua 5.4 `40p` analysis `1.534 ms` p95 (**PASS**), drawing mean `-35.5%` to `-38.3%` vs `v0.2.0`; Lua 5.4 `5p`/`20p` p95 `0.708`/`1.090 ms` (**FAIL**); LuaJIT `-jv` `aborts=0`, `blacklisted=0`, `mcode_fail=80` (`40p` med `0.807 ms`, p95 `4.499 ms` **FAIL** due to Linux ASLR `mcode` flushes).

## [0.2.1-dev] — 2026-12-26 (ExBoss Integration)

### Added
- **ExBoss & ExwindTools Optional Bridge (`core/api_adapter.lua`, `core/api_capabilities.lua`, `engine/encounter_state.lua`):**
  - Cataloged `"ExBoss"` and `"ExwindTools"` as `"optional"` `addon_bridge` entries (`total`: `111 -> 113`, `optional`: `7 -> 9`, `verified_live = 0`).
  - Added `APIAdapter:get_exboss_timers()` polling `ExBoss.Timeline.Scheduler:GetActiveTimers()` (with `_active` fallback) across all 4 ExBoss timer sources (`"fixed"`, `"fixed_ai"`, `"trash"`, `"blizzard"`), normalizing `castTime` against WoW `GetTime()`, skipping `disabled`/`castFired`/`trashReadyAt` timers, respecting `fixedAIPaused`/`pausedRemaining`, and guarding WoW `12.0` Midnight tainted secret values (`issecretvalue`).
  - Subscribed to `ExwindTools` events (`EXBOSS_BOSS_TRANSITION`, `EXBOSS_FIXED_AI_EVENT_SCHEDULED`, `EXBOSS_FIXED_AI_EVENT_FINISHED`, `EXBOSS_TIMER_FIVE_SEC_REMAINING`, `EXBOSS_TIMELINE_HINT`, `ENCOUNTER_END`) in `register_addon_bridges()` with clean `UnregisterEvent` teardown in `unregister_addon_bridges()`.
  - Reconciled polled ExBoss timers in `EncounterState:update()` (preserving DBM/BigWigs/manual timers while dropping vanished ExBoss timers), added ExBoss `encounter_id` fallback, `EXBOSS_BOSS_TRANSITION` phase routing (`on_phase`), and common Chinese + English mechanic keywords in `EncounterState.classify_text()`.
  - Added ExBoss unit, secret-value safety, and end-to-end scenario tests (`tests/test_core_api.lua`, `tests/test_phase2_scenarios.lua`; `262/262 PASS` on Lua 5.4.6 & LuaJIT 2.1).

### Fixed
- **Live Sandbox `os == nil` Crash (`core/runtime_manager.lua:503`, `:49`, `:587`):** Replaced eager `os.clock()` calls inside `safe_now_us`, `tick_analysis`, and `tick_draw` with guarded `safe_now_sec` / `fallback_clock_sec` (`type(os) == "table" and type(os.clock) == "function"`), eliminating the `attempt to index a nil value` error reported in the live Project Sylvanas client.
- **UI `safe_require` Sandbox Guard (`ui/*.lua`):** Guarded `package.loaded` indexing in `safe_require` across `ui/hud.lua`, `ui/astro_ui.lua`, `ui/control_panel.lua`, and `ui/panels.lua`.
- **Drawing Flicker (`main.lua:44`):** Passed `force = true` (`runtime.tick_draw, runtime, true`) inside `core.register_on_render_callback` so immediate-mode `core.graphics.*` primitives render every frame instead of skipping sub-`33 ms` frames at 60–240 FPS.

## [0.2.0] — 2026-12-25

Phase 2 Independent Adversarial Audit, Optimization, and Validation Release Candidate (offline verified; live-client validation pending, `verified_live = 0`).

### Added
- **Independent Audit Report (`c287a88`):** `docs/INDEPENDENT_AUDIT_REPORT.md` documenting 15 findings (`[PERF-01]`, `[P2-BUG-01]`–`[P2-BUG-13]`, `[P2-INFO-01]`) prior to any production `.lua` modifications.
- **Phase 2 Regression & Scenario Suites (`67e269a`, `d38fcd6`):** `tests/test_phase2_audit.lua` (`13` tests) and `tests/test_phase2_scenarios.lua` (`74` tests covering 14 M+ scenarios, 14 Raid 10/20/30/40p scenarios, 14 Prediction `{1,3,5,10,30}`s & calibration tests, 16 Drawing/35-def audit tests, and 16 Boundary/API/Persistence/Lifecycle/Replay tests), raising suite total from `171` to **`258/258 PASS`** on both Lua 5.4.6 and LuaJIT 2.1.
- **100k Stress & Prediction Validation Harness (`d38fcd6`):** `tests/stress_phase2.lua` verifying `100,000` seeded randomized adversarial state transitions (`0` exceptions, `0` manual-control violations), `100,000` 40p endurance ticks (`0` exceptions, `bounds_ok=true`, zero retained leak verified post-`samples_us` free), and 40-scenario `{1,3,5,10,30}`s prediction MAE/RMSE/Pearson `r`.
- **CLI Benchmark Overrides (`d38fcd6`):** Optional `--warmup=N`, `--ticks=N`, `--endurance=N` flags in `tests/benchmark.lua`.
- **Read-Only Panel 9 Diagnostics (`fa772f9`):** Displays 7-status `APICapabilities` summary (`verified_live = 0`, `verified_offline = 5`, `total = 111`).
- **New Phase 2 Reports:** `docs/PERFORMANCE_COMPARISON.md`, `docs/PREDICTION_VALIDATION_REPORT.md`, `docs/ENCOUNTER_AUDIT_REPORT.md`.

### Changed & Optimized (`0f2bb5e`, `2037a29`)
- Split `engine/health_analysis.lua:analyze()` into 4 low-register functions; added `RingBuffer:at()`/`advance_slot()`/`set_slot()` in `core/util.lua`; pooled hot-path scratch buffers across `mana_model`, `prediction_engine`, `cooldown_analysis`, `recommendation_engine`, and `mistweaver` (`_POOLED_DIAG` + `pool ~= nil` snapshot trust guard); batched optimistic `pcall`s with per-item fallbacks; replaced `pairs()` clears with integer loops; removed redundant `raid_profile` deep copies; added plain-table fast paths in `drawing/geometry.lua` & `drawing/primitives.lua` and cached `drawing/palette.lua` resolvers.
- **Measured Impact (`50w/300m/2000e`, zero `jit.off()`):** LuaJIT trace aborts `30,374 -> 0`, blacklists `4,005 -> 0`, `mcode` flushes `88 -> 65`; Lua 5.4 p95 `-31.5%` to `-50.5%` (`40p PASS` at `1.513 ms`); LuaJIT p95 `-35.2%` to `-48.7%` (`40p med 0.503–0.671 ms`, beating `1.0 ms` stretch).

### Fixed (`fa772f9`, `67e269a`)
- **`[P2-BUG-01]`:** Cleared `GroupState._hash_parts` tail on roster shrink (`40p -> 5p`) and skipped unchanged sorting/hashing.
- **`[P2-BUG-02]`:** Preserved spec `alternatives_rejected`, `mistweaver_diag`, `priority_tier`, and `warnings` in `RecommendationEngine`.
- **`[P2-BUG-03]`:** Separated reactive `0s` emergency confidence from forecast-hold confidence clamped to `pred_conf`.
- **`[P2-BUG-04]`:** `Rushing Wind Kick (467307)` replaces `Rising Sun Kick (107428)` in `rsk_ready` and `tft_options`; updated `test_mistweaver.lua` #20 to cover both branches.
- **`[P2-BUG-05]`:** Suppressed `Sheilun's Gift`, Spiritfont/hard `EM` (`1.0s`), and non-Vivacious `Vivify` while moving; permitted instants, `Celestial Conduit (443028)`, and `Mana Tea (115294)` (`-40%` move speed).
- **`[P2-BUG-06]`:** Excluded co-healer RM/EM (`is_mine == false`) from personal coverage and reported `cohealer_count`.
- **`[P2-BUG-07]`:** Multi-encounter dynamic selection and string phase labels in `EncounterState` (`_active_encounter_def`).
- **`[P2-BUG-08]`:** Deterministic cleanup on encounter end, player death, zoning, spec swap, and `on_unload()`.
- **`[P2-BUG-09]`:** `Pool of Mists (173841)` 3 RM charges, `Zen Pulse` proc `446334`, `Sheilun's Gift` `399497`/`399510`, `Ancient Teachings` `388023`/`347553`, `Spear Hand Strike (116705)` `mistweaver_available = false`.
- **`[P2-BUG-10]`:** Default replay runner honors player `moving` flag and retains rejected alternatives.
- **`[P2-BUG-11]`:** 7-status `APICapabilities` taxonomy (`verified_live = 0`, `verified_offline = 5`, `total = 111`).
- **`[P2-BUG-12]`:** `EncounterBridge.build_default_library` compiles all 35 encounters (`18` S2 + `17` S3 PTR).
- **`[P2-BUG-13]`:** Delegated talent cache through captured `CombatState` snapshot to eliminate redundant spellbook probes.
- **`[P2-INFO-01]`:** Documented `Mana Tea` `0.0288` SimC scaled coeff vs `0.0300` configurable baseline.

### Known Limitations
- Live WoW Midnight validation not executed (`verified_live = 0`).
- Offline Lua 5.4 `5p`/`20p` p95 (`0.606`/`1.076 ms`) and Linux ASLR LuaJIT `mcode` arena flushes (`mcode_fail=65`, `p95 3.26–3.94 ms`) documented transparently in `docs/PERFORMANCE_COMPARISON.md`.
- Low-severity note `CFG-RANGE-01`: `Config.validate_and_merge` checks finiteness on `drawing.opacity` without rejecting finite out-of-range values (clamped at render time).

## [0.1.0-rc1] — 2026-12-24

Initial release candidate on dedicated branch `feat/sylvanas-healing-suite` (`SylvanasDPSSuite v1.1.0` preserved untouched on `main` at `1b4b838`).

### Added
- **Core Architecture (`2cfa4bc`):** `header.lua`, `main.lua`, `core/util.lua` (`percentiles`, pure-data `parse_lua_data`), `core/api_capabilities.lua` (`111` entries after `BUG-01`), `core/api_adapter.lua` (`58` read-only methods, zero cast APIs), `core/config.lua` (dual-season S2 default + S3 PTR flag, `manualControlOnly = true`), `core/persistence.lua`, `core/spec_registry.lua` (Healing Contract v3), `core/profiler.lua`, `core/group_model.lua`, vendored `astro_custom_ui/`.
- **Mistweaver Monk (`7982c93`):** Dual-season S2 (`12.1.7.71586 Live`) + S3 PTR (`12.2.0.71601 PTR`) spell/talent/tier-set registries (`specs/monk/*`), Essence Font (`353937`) removal marker (`11.0.0`), both Hero Trees, Apex modes, Vital Expenditure warning, Detox gating, unregistered `specs/_template/healer_spec_template.lua`.
- **Healing Intelligence Engine (`7982c93`):** 8 spec-independent modules (`engine/*`) covering CombatState, GroupState (40p), EncounterState, HealthAnalysis, ManaModel, CooldownAnalysis, PredictionEngine (`{1,3,5,10,30}` s w/ uncertainty), RecommendationEngine.
- **Encounter Drawing Engine (`7982c93`):** Geometry, 5 colorblind-friendly palettes, 11 primitives + 2D fallbacks, EncounterSchema, EncounterBridge, DrawEngine, `data/encounters_midnight_s2.lua` (18 S2 encounters), `data/encounters_midnight_s3_ptr.lua` (17 S3 PTR encounters).
- **Profiles, UI, Telemetry, Replay & Integration (`72499db`):** `profiles/*` (`EnvironmentDetector`, Mythic+ 5p, Raid 40p, `ProfileManager`), `ui/*` (7 tabs, 13 panels, HUD, control panel), `telemetry/*` (bounded buffers, 10 s death lookback, JSON/CSV/HTML, replay, 14-metric comparison), `tests/benchmark.lua`, `core/runtime_manager.lua`, hot-path optimizations.
- **QA & Adversarial Audit Suite (`6da0ec2`):** 7 test modules + `tests/run_tests.lua` (`171` meaningful tests incl. 500-step fuzzing, 600-tick endurance, static DFS/layer/no-cast/Lua-compat scans, `jq` JSON validation).
- **Complete 25-Document Suite:** Full architecture, API, mechanics, profiles, drawing, dual-season, prediction, extension, telemetry, benchmark, test, audit, fix, live-validation, risk, decision, and roadmap documentation.

### Fixed (`fd4aec0` & Wave Integration)
- Fixed all 20 independent adversarial audit defects (`[BUG-01]`–`[BUG-20]`) plus bonus `in_los == false` engine guard (`OBS-01`), bringing test results from `151/171` to **`171/171 PASS`** on both `Lua 5.4.6` and `LuaJIT 2.1.1703358377`.
- Highlights: multi-encounter `EncounterState` registry (`BUG-03`), `timer.eta_sec` in `EncounterBridge` (`BUG-10`), `Util.throttle_error` arg order (`BUG-02`), `ManaModel` `MAX_SAMPLES=480` (`BUG-04`), `MID2_4PC` RSK melee gating (`BUG-05`), dynamic `dispel_capabilities(ctx)` (`BUG-06`), `regen_potential` Mana Tea hook (`BUG-07`), dynamic S3 `external_absorb_ids(ctx)` (`BUG-08`), zero hardcoded `BUFF_TYPE_NAMES` (`BUG-09`), `hot_min_remaining=0` ring fix (`BUG-11`), `worst_subgroup` table unwrap (`BUG-12`), Panel 8 & 11 Telemetry keys (`BUG-13`/`BUG-14`), single `HUD.render` registration (`BUG-15`), self-contained replay shim (`BUG-16`), S3->S2 encounter purge (`BUG-17`), dual-form `on_spell_cast` (`BUG-18`), outer S3 `experimental=true` flags (`BUG-19`), pure Lua 5.1 `rotation_settings_ui.lua` (`BUG-20`).
- Earlier integration fixes: `APIAdapter.create_live()` & removed duplicate addon bridge registration in `main.lua`; `run_analysis_inner(self)` & `registry:get()` in `preflight()` (`core/runtime_manager.lua`).

### Known Limitations
- Live WoW Midnight client validation is **NOT EXECUTED** (`0` `verified`, `6` `pending_live_validation` APIs).
- `[PERF-01]` open for Phase 2 (LuaJIT default JIT trace thrashing; Lua 5.4 `40p` PASS, LuaJIT `-joff` `20p`/`40p` PASS).
