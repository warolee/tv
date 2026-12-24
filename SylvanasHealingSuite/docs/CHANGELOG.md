# Changelog — SylvanasHealingSuite

All notable changes are documented in [Keep a Changelog](https://keepachangelog.com/) format.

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
