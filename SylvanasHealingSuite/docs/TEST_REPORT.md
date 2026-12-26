# Test Report — SylvanasHealingSuite `v0.2.0`

**Date:** `2026-12-25`  
**Branch:** `feat/sylvanas-healing-suite`  
**Runtimes Tested:** `Lua 5.4.6` & `LuaJIT 2.1.1703358377` (Linux `6.18.65 x86_64`, `jq-1.7`)  
**Live-Client Status:** **NOT EXECUTED** (`verified_live = 0`; see `docs/LIVE_VALIDATION_CHECKLIST.md`).

## 1. Automated Test & Stress Summary

| Suite | Runtime | Result | Exit Code |
| --- | --- | --- | --- |
| `SylvanasHealingSuite/tests/run_tests.lua` (9 modules, `v0.2.0+exboss`) | **Lua 5.4.6** | **`262/262 passed, 0 failed`** | **`0`** |
| `SylvanasHealingSuite/tests/run_tests.lua` (9 modules, `v0.2.0+exboss`) | **LuaJIT 2.1.1703358377** | **`262/262 passed, 0 failed`** | **`0`** |
| `SylvanasHealingSuite/tests/stress_phase2.lua` (`100k` fuzz + `100k` 40p endurance + 40p pred) | **Lua 5.4.6** | **`fuzz=true endurance=true prediction=true`** (`0` exc, `0` violations) | **`0`** |
| `SylvanasHealingSuite/tests/stress_phase2.lua` (`100k` fuzz + `100k` 40p endurance + 40p pred) | **LuaJIT 2.1.1703358377** | **`fuzz=true endurance=true prediction=true`** (`0` exc, `0` violations) | **`0`** |
| `SylvanasDPSSuite/tests/run_tests.lua` (regression, untouched) | **Lua 5.4.6** | **`60/60 passed, 0 failed`** | **`0`** |
| `SylvanasDPSSuite/tests/run_tests.lua` (regression, untouched) | **LuaJIT 2.1.1703358377** | **`60/60 passed, 0 failed`** | **`0`** |

## 2. Test Module Breakdown (`262` Tests Across `9` Modules)

| Test Module | Tests | Coverage |
| --- | ---: | --- |
| `tests/test_core_api.lua` | `28` | `util`, pure-data parser, `api_capabilities` (`113`), `api_adapter` (DBM/BigWigs + **ExBoss/ExwindTools** + Midnight secret-value guards), `config`, `persistence`, `spec_registry` v3, `profiler`, `group_model`, `runtime_manager` (`os == nil` sandbox test), `[BUG-01..02]` |
| `tests/test_healing_engine.lua` | `28` | All 8 `engine/*` modules, clock regression, ms/sec aura norm, subgroups, disconnect grace, bounded caches, `[BUG-03..04]` |
| `tests/test_mistweaver.lua` | `28` | S2/S3 PTR, Essence Font removed (`11.0.0`), Hero Trees, Apex, Vital Expenditure, Detox, RWK-talented/untalented (#20 updated per `[P2-BUG-04]`), `[BUG-05..09]` |
| `tests/test_profiles.lua` | `18` | `environment_detector`, `mythic_plus_profile`, `raid_profile` (up to 40p), `profile_manager` |
| `tests/test_drawing.lua` | `24` | `geometry`, 5 colorblind palettes, 11 primitives + 2D fallback, `encounter_schema` (35 defs), `encounter_bridge`, `draw_engine`, `[BUG-10..11]` |
| `tests/test_ui_telemetry_replay.lua` | `23` | `astro_ui`, 13 panels, `hud` (every-frame `tick_draw(true)`), `control_panel`, `telemetry` exports, `replay`, `comparison`, `[BUG-12..16]` |
| `tests/test_adversarial_audit.lua` | `25` | Static DFS/no-cast/absent-API/dynamic-exec/layer/MW-ID/Lua-compat scans, 500-step fuzz, 600-tick endurance, `jq` JSON, `[BUG-17..20]` |
| `tests/test_phase2_audit.lua` | `13` | Phase 2 regression suite verifying `[P2-BUG-01]` through `[P2-BUG-13]` |
| `tests/test_phase2_scenarios.lua` | `75` | **14** M+ 5p scenarios, **14** Raid 10/20/30/40p scenarios, **14** Prediction `{1,3,5,10,30}`s + 40-scenario Pearson correlation, **16** Drawing & 35-def audit tests, **17** Boundary/API/Persistence/Lifecycle/Replay/**ExBoss** integration tests |
| **Total** | **`262`** | **`0` failures on Lua 5.4.6 & LuaJIT 2.1** |

## 3. Stress & Endurance Evidence (`tests/stress_phase2.lua`)

- **Part 1 — `100,000` Seeded Randomized Adversarial State Transitions (`0..40p`, `math.randomseed(20261225)`, `500` draws):**
  - Lua 5.4.6: `81.61s` — `exceptions=0 | manual_violations=0 | bad_conf=0 | empty_reason=0`
  - LuaJIT 2.1: `207.04s` — `exceptions=0 | manual_violations=0 | bad_conf=0 | empty_reason=0`
- **Part 2 — `100,000` Analytical 40-Player Endurance Updates (`warmup=500`):**
  - Lua 5.4.6: `167.10s`, `med=1298.0 us`, `mean=1371.9 us`, `p95=1846.0 us`, `p99=2539.0 us`, `max=13960.0 us`, `spikes>5ms=42`, `est_cpu_10Hz=1.37%`, `bounds_ok=true`, `exceptions=0`
  - LuaJIT 2.1: `103.64s`, `med=503.0 us`, `mean=918.0 us`, `p95=3091.0 us`, `p99=5472.0 us`, `max=22108.0 us`, `spikes>5ms=1324`, `est_cpu_10Hz=0.92%`, `bounds_ok=true`, `exceptions=0`
  - Post-`samples_us` heap check (`15k` ticks): Lua 5.4 `t10k=2965.7 -> t15k=2965.2 -> freed=2709.4 KB` (`0 KB` leak).
- **Part 3 — 40-Scenario Prediction Validation:** See `docs/PREDICTION_VALIDATION_REPORT.md` (`r = -0.9472` to `-0.9537`).

## 4. Syntax, Bytecode & Static Invariants

- `luac5.4 -p` and `luajit -bl` pass on every `.lua` file under `SylvanasHealingSuite/`.
- Zero circular `require()` dependencies, zero executable `core.input.cast_*` calls, zero forbidden dynamic execution, zero upward `engine/` imports, zero Mistweaver IDs in generic layers, zero Lua 5.1/LuaJIT/5.4 incompatibilities.
- `SylvanasDPSSuite/` untouched (`git diff main -- SylvanasDPSSuite/` empty, `60/60 PASS`).
