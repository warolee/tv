# SylvanasHealingSuite (`v0.1.0-rc1`)

A modular, strictly informational (**manual-control only**), encounter-aware healing intelligence and visualization suite for **Project Sylvanas** targeting **World of Warcraft Midnight** — supporting **Season 2 (`12.1.7.71586 Live`, default)** and **Season 3 readiness (`12.2.0.71601 PTR`, feature-flagged)**.

> **Safety Invariant:** `SylvanasHealingSuite` performs **zero** automated spell casting (`manualControlOnly = true`, zero `core.input.cast_*` calls anywhere in production code). All gameplay inputs stay under manual player control.

> **Preserved Baseline:** `SylvanasDPSSuite v1.1.0` remains completely untouched on `main` (`60/60 PASS` on Lua 5.4.6 & LuaJIT 2.1).

## Key Capabilities

- **Exclusive Phase 1 Specialization — Mistweaver Monk** (`class_id = 10`, Sylvanas `spec_id = 2` / Retail `270`): full spell/talent/Hero Tree (`Conduit of the Celestials` & `Master of Harmony`)/Apex (`Spiritfont` vs `Apexless`) coverage, Essence Font (`353937`) explicitly marked removed in `11.0.0`, `Vital Expenditure` 3× mana warning, dynamic `Improved Detox` (`388874`) Poison/Disease support, dual-season tier sets (`MID1`/`MID2` Live default, `MID3` Void Cocoon PTR feature-flagged).
- **Healing Contract v3 (`core/spec_registry.lua`):** Ready for Restoration Shaman and Holy Paladin in Phase 3 without core rewrites (template in `specs/_template/healer_spec_template.lua`).
- **8-Module Specialization-Independent Healing Engine (`engine/`):** CombatState, GroupState (up to 40p), EncounterState (multi-encounter registry), HealthAnalysis, ManaModel (`20 s` window, `480` samples), CooldownAnalysis, PredictionEngine (`{1, 3, 5, 10, 30}` s with explicit uncertainty & `unknown_factors`), and RecommendationEngine (LoS/range/dead/disconnected guards).
- **Dual Analytical Profiles (`profiles/`):** Mythic+ (`5p`) and Raid (up to `40p`, 8 subgroups with `subgroup_source`) with automatic `EnvironmentDetector`.
- **Encounter Drawing Engine (`drawing/`, `data/`):** 11 informational primitives + 2D fallbacks, 5 colorblind-friendly presets, **18 S2 Live** + **17 S3 PTR** encounters, zero fabricated world coordinates, top-level `pcall` fault isolation.
- **Astro Custom UI (`ui/`, `astro_custom_ui/`):** 7 tabs, all 13 panels, compact/expanded HUD (rendered once via `main.lua`), `[ERR]/[CRIT]/[DEG]` control-panel badges, Lua 5.1/LuaJIT/5.4 compatible.
- **Telemetry, Replay & Comparison (`telemetry/`):** Bounded ring buffers, 10 s death lookback, RFC 8259 JSON (`jq` verified) / RFC 4180 CSV / XSS-escaped HTML exports, pure-data self-contained deterministic replay shim, 14-metric encounter comparison.

## Quick Verification (Offline Linux)

```bash
cd SylvanasHealingSuite
lua5.4 tests/run_tests.lua    # 171/171 passed, 0 failed
luajit tests/run_tests.lua    # 171/171 passed, 0 failed
lua5.4 tests/benchmark.lua    # 5p/20p/40p + 2000-tick endurance
luajit tests/benchmark.lua    # default JIT (see [PERF-01])
luajit -joff tests/benchmark.lua
```

## Status Snapshot

- **Automated Tests:** `171/171 PASS` (Lua `5.4.6` & `LuaJIT 2.1.1703358377`)
- **API Catalog:** `111` entries (`83` documented, `13` unavailable, `7` optional, `6` pending_live_validation, `2` inferred, `0` verified)
- **Live-Client Validation:** **NOT EXECUTED** (see `docs/LIVE_VALIDATION_CHECKLIST.md`)
- **Open Performance Item:** `[PERF-01]` (see `docs/PERFORMANCE_REPORT.md` — Lua 5.4 `40p` PASS, LuaJIT `-joff` `20p`/`40p` PASS, LuaJIT default JIT exhibits trace thrashing)

## Documentation Index (25 Files)

`README.md` and `docs/`: `ARCHITECTURE.md`, `ORCHESTRATION_PLAN.md`, `TASK_REGISTER.md`, `API_CAPABILITIES.md`, `HEALING_ENGINE_DESIGN.md`, `MISTWEAVER_MECHANICS.md`, `MYTHIC_PLUS_PROFILE.md`, `RAID_PROFILE.md`, `ENCOUNTER_DRAWING_ENGINE.md`, `ENCOUNTER_DEFINITION_GUIDE.md`, `SEASON_3_COMPATIBILITY.md`, `PREDICTION_MODEL.md`, `SPEC_EXTENSION_GUIDE.md`, `TELEMETRY_SCHEMA.md`, `PERFORMANCE_REPORT.md`, `TEST_REPORT.md`, `AUDIT_REPORT.md`, `FIX_REGISTER.md`, `LIVE_VALIDATION_CHECKLIST.md`, `KNOWN_ISSUES.md`, `RISK_REGISTER.md`, `DECISIONS.md`, `ROADMAP.md`, `CHANGELOG.md`.
