# Test Report — SylvanasHealingSuite `v0.3.0`

**Date:** `2026-12-26`  
**Branch:** `feat/sylvanas-healing-suite`  
**Runtimes Tested:** `Lua 5.4.6` & `LuaJIT 2.1.1703358377` (Linux `6.18.65 x86_64`, `jq-1.7`)  
**Live-Client Status:** **NOT EXECUTED** (`verified_live = 0` across `135` API entries; see `docs/LIVE_VALIDATION_CHECKLIST.md`).

## 1. Automated Test & Stress Summary

| Suite | Runtime | Result | Exit Code |
| --- | --- | --- | ---: |
| `SylvanasHealingSuite/tests/run_tests.lua` (12 modules, `v0.3.0`) | **Lua 5.4.6** | **`362/362 passed, 0 failed`** | **`0`** |
| `SylvanasHealingSuite/tests/run_tests.lua` (12 modules, `v0.3.0`) | **LuaJIT 2.1.1703358377** | **`362/362 passed, 0 failed`** | **`0`** |
| `SylvanasHealingSuite/tests/stress_v030.lua` (`100k` fuzz + `100k` 40p) | **Lua 5.4.6** | **`0` exc, steady `+0.0 KB`** | **`0`** |
| `SylvanasHealingSuite/tests/stress_v030.lua` (`100k` fuzz + `100k` 40p) | **LuaJIT 2.1.1703358377** | **`0` exc, steady `+1.7 KB`** | **`0`** |
| `SylvanasHealingSuite/tests/stress_phase2.lua` (`100k` fuzz + `100k` 40p + 40p pred) | **Lua 5.4.6** | **`fuzz=true endurance=true prediction=true`** (`0` exc, `0` violations) | **`0`** |
| `SylvanasHealingSuite/tests/stress_phase2.lua` (`100k` fuzz + `100k` 40p + 40p pred) | **LuaJIT 2.1.1703358377** | **`fuzz=true endurance=true prediction=true`** (`0` exc, `0` violations) | **`0`** |
| `SylvanasDPSSuite/tests/run_tests.lua` (regression, untouched) | **Lua 5.4.6** | **`60/60 passed, 0 failed`** | **`0`** |
| `SylvanasDPSSuite/tests/run_tests.lua` (regression, untouched) | **LuaJIT 2.1.1703358377** | **`60/60 passed, 0 failed`** | **`0`** |

## 2. Test Module Breakdown (`362` Tests Across `12` Modules)

| Test Module | Tests | Coverage |
| --- | ---: | --- |
| `tests/test_core_api.lua` | `28` | `util`, pure-data parser, `api_capabilities` (`113`), `api_adapter` (DBM/BigWigs + ExBoss/ExwindTools + Midnight secret-value guards), `config`, `persistence`, `spec_registry` v3, `profiler`, `group_model`, `runtime_manager` (`os == nil` sandbox test), `[BUG-01..02]` |
| `tests/test_healing_engine.lua` | `28` | All 8 `engine/*` modules, clock regression, ms/sec aura norm, subgroups, disconnect grace, bounded caches, `[BUG-03..04]` |
| `tests/test_mistweaver.lua` | `28` | S2/S3 PTR, Essence Font removed (`11.0.0`), Hero Trees, Apex, Vital Expenditure, Detox, RWK-talented/untalented, `[BUG-05..09]` |
| `tests/test_profiles.lua` | `18` | `environment_detector`, `mythic_plus_profile`, `raid_profile` (up to 40p), `profile_manager` |
| `tests/test_drawing.lua` | `24` | `geometry`, 5 colorblind palettes, 11 primitives + 2D fallback, `encounter_schema` (35 defs), `encounter_bridge`, `draw_engine`, `[BUG-10..11]` |
| `tests/test_ui_telemetry_replay.lua` | `23` | `astro_ui`, 13 panels, `hud` (every-frame `tick_draw(true)`), `control_panel`, `telemetry` exports, `replay`, `comparison`, `[BUG-12..16]` |
| `tests/test_adversarial_audit.lua` | `25` | Static DFS/no-cast/absent-API/dynamic-exec/layer/MW-ID/Lua-compat scans, 500-step fuzz, 600-tick endurance, `jq` JSON, `[BUG-17..20]` |
| `tests/test_phase2_audit.lua` | `13` | Phase 2 regression suite verifying `[P2-BUG-01]` through `[P2-BUG-13]` |
| `tests/test_phase2_scenarios.lua` | `75` | **14** M+ 5p, **14** Raid 10/20/30/40p, **14** Prediction `{1,3,5,10,30}`s + Pearson correlation, **16** Drawing & 35-def audit, **17** Boundary/API/Persistence/Lifecycle/Replay/ExBoss integration |
| `tests/test_v030_execution.lua` | `40` | Execution API (`22`), `manual`/`simulated`/`live` backends, all 12 safety gates, pause/keybind/manual override, `issecretvalue()`, channel protection & emergency cancel, bounded buffers, `replay_with_execution`, telemetry exports, static protected-API/transport/`jit.off`/MW-ID scans, `os == nil` sandbox |
| `tests/test_v030_encounter_intel.lua` | `28` | Reliability weighting, `1.5s` cross-source dedupe & corroboration, confirmation status, reschedule/cancel ring buffers, EN/CN `periodic_damage`, M+ boss/trash separation, Raid priority, `30s` CD planner & overlap/gap warnings, phase/encounter history, S2/S3 filtering, NaN/negative ETA guards |
| `tests/test_v030_visualization.lua` | `32` | 7 presets, `colorOverrides` non-mutation, `high_contrast.soak` cyan preservation, 16-entry FIFO trig cache, `arrow_head_points`, `thickness_scale`, `directional_line`, `stack_spread_indicator`, `progress_bar_2d`, 17 overlays, anti-fabrication downgrade, Developer overlay, 512-slot DL replay/invalidation, Raid 40p cap, UI/HUD bidirectional sync |
| **Total** | **`362`** | **`0` failures on Lua 5.4.6 & LuaJIT 2.1** |

## 3. Stress & Endurance Evidence

### `tests/stress_v030.lua` (`v0.3.0` Execution + Encounter Intelligence + Display-List)
- **Lua 5.4.6:** `100,000` fuzz transitions (`10.84s`, `0` exc, `1042.7 -> 1407.8 KB`, `+365.1 KB`); `100,000` 40p updates (`9.64s`, `0` exc, `@10k=1376.3 -> @50k=1376.3 -> @100k=1376.3 KB`, **steady `+0.0 KB`**); `Exec history=256 failures=64 dedupe=1`, `EI cancelled=0 resched=0`, `DL rebuilt=9000 replayed=0`.
- **LuaJIT 2.1:** `100,000` fuzz transitions (`32.76s`, `0` exc, `1066.0 -> 2061.6 KB`, `+995.7 KB`); `100,000` 40p updates (`2.43s`, `0` exc, `@10k=2366.2 -> @50k=2367.0 -> @100k=2368.0 KB`, **steady `+1.7 KB`**); `Exec history=256 failures=64 dedupe=1`, `EI cancelled=0 resched=0`, `DL rebuilt=9000 replayed=0`.

### `tests/stress_phase2.lua` (`100k` Fuzz + `100k` 40p Endurance + 40-Scenario Prediction)
- **Part 1 — `100,000` Seeded Randomized Adversarial State Transitions (`0..40p`, `500` draws):**
  - Lua 5.4.6: `82.00s` — `exceptions=0 | manual_violations=0 | bad_conf=0 | empty_reason=0`
  - LuaJIT 2.1: `219.93s` — `exceptions=0 | manual_violations=0 | bad_conf=0 | empty_reason=0`
- **Part 2 — `100,000` Analytical 40-Player Endurance Updates (`warmup=500`):**
  - Lua 5.4.6: `167.75s`, `min=1200.0`, `med=1315.0`, `mean=1376.8`, `p95=1726.0`, `p99=2534.0`, `max=11519.0 us`, `spikes>5ms=30`, `est_cpu_10Hz=1.38%`, `20Hz=2.75%`, `after samples_us freed=2820.9 KB`, `bounds_ok=true`, `exceptions=0`.
  - LuaJIT 2.1: `142.56s`, `min=227.0`, `med=591.0`, `mean=1152.3`, `p95=3949.1`, `p99=6529.0`, `max=18112.0 us`, `spikes>5ms=2532`, `est_cpu_10Hz=1.15%`, `20Hz=2.30%`, `after samples_us freed=3757.3 KB`, `bounds_ok=true`, `exceptions=0`.
- **Part 3 — 40-Scenario Prediction Validation (`r` unchanged):** `1s=-0.9472`, `3s=-0.9537`, `5s=-0.9510`, `10s=-0.9499`, `30s=-0.9478`.
- **Overall:** `fuzz=true endurance=true prediction=true` on both runtimes.

## 4. Syntax, Bytecode & Static Invariants

- `luac5.4 -p` and `luajit -bl` pass on all `68` `.lua` files under `SylvanasHealingSuite/`.
- Zero circular `require()` dependencies, zero Blizzard protected casts (`CastSpellByID`/`CastSpellByName`/`RunMacroText`/`UseAction`/`TargetUnit`), zero cast transports outside `execution/`, zero `jit.off`/`jit.opt` calls, zero forbidden dynamic execution, zero upward `engine/` imports, zero Mistweaver IDs outside `specs/monk/` and `data/`, zero unguarded `os.clock()`/`package.loaded` accesses.
- `SylvanasDPSSuite/` untouched (`git diff main -- SylvanasDPSSuite/` empty, `60/60 PASS`).
