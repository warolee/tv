# Test & Validation Report

- **Build**: `SylvanasDPSSuite v1.1.0` (target WoW Midnight 12.x / `12.1.7`, functional commit `bcfb9a8`, tag `sylvanas-dps-v1.1.0`)
- **Prior Baselines**: `v1.0.0` (`74f2d02`, tag `sylvanas-dps-v1.0.0-baseline`), `v1.0.1` (`a71e959`, tag `sylvanas-dps-v1.0.1-baseline`)
- **Verified Runtimes**:
  - `Lua 5.4.6` (`luac5.4 -p` + `lua5.4 tests/run_tests.lua`)
  - `LuaJIT 2.1.1703358377` (`Lua 5.1` ABI, `luajit -bl` + `luajit tests/run_tests.lua`)
  - `jq` (RFC 8259 JSON syntax & schema verification on `Telemetry:export_json()`)
- **Live WoW Client Execution**: **NOT EXECUTED (0 / 13 checklist sections run)** in this Linux VM environment. All tests execute offline via `tests/mock_adapter.lua` and mocked `core`/`LibStub` stubs. See [LIVE_VALIDATION_CHECKLIST.md](LIVE_VALIDATION_CHECKLIST.md).

---

## 1. Historical Baseline Context

- **`v1.0.0` (`74f2d02`)**: Adversarial audit regression suite (`tests/test_audit_regressions.lua`) reproduced `1/22 passed, 21 failed` prior to remediation; LuaJIT also caught a `\000` pattern crash in `json_escape`.
- **`v1.0.1` (`a71e959`)**: All 24 audit defects remediated → `48/48 passed, 0 failed` on both `Lua 5.4.6` and `LuaJIT 2.1`.
- **Phase 2 Wave 4 (`agent_f_qa`)**: Independent QA review + `tests/test_phase2_integration.lua` (`P2-QA-01`..`P2-QA-12`) yielded `56/60 passed, 4 failed` identically on both runtimes, reproducing 5 real defects (`preflight()` table formatting, `safe_aura_list()` empty-table fallback, `target_if` NaN poisoning, `Config` numeric array finiteness, `Util.round(±inf)`). All 5 were remediated in `bcfb9a8`.

---

## 2. Static Syntax Verification (`v1.1.0`, `bcfb9a8`)

```sh
find . -name '*.lua' -print0 | xargs -0 -n1 luac5.4 -p
find . -name '*.lua' -print0 | xargs -0 -n1 luajit -bl >/dev/null
```

- **`luac5.4 -p`**: Exit code `0` across all `.lua` files (`core/`, `engine/`, `data/`, `specs/`, `telemetry/`, `ui/`, `tests/`, `astro_custom_ui/`, `header.lua`, `main.lua`).
- **`luajit -bl`**: Exit code `0` across all `.lua` files.

---

## 3. Automated Test Suite (`60/60 passed, 0 failed` on BOTH Lua 5.4.6 & LuaJIT 2.1)

```sh
lua5.4 tests/run_tests.lua
luajit tests/run_tests.lua
```

- **Suite 1: Core & Brain Subsystems (`12/12 PASS`)** — Config profiles/import-export, Persistence debounce/corruption guard, ClassRegistry multi-spec & dormant fallback, CombatState pandemic & Improved Garrote snapshot, TargetEval filtering/selection/tank ally, ResourcePred 1s–30s horizons, EncounterEngine timers/overrides, DefensiveEngine magic/physical routing, InterruptEngine delay/channel conflict, APLEngine parsing/unsupported tokens, Architecture contract, RuntimeManager OOC/dormant/on_unload/UI safety.
- **Suite 2: Assassination Rogue 12-Scenario Regression Suite (`12/12 PASS`)** — Deathstalker ST, Fatebound ST, Sustained AoE Crimson Tempest spread, Short-lived TTD gating, Priority-target Mark for Death swap, Resource starvation Thistle Tea/wait, Overcapping Envenom dump, CD desync hold, Movement-heavy Deathmark delay, Unexpected target loss, Missing API data degradation, Unsupported APL expressions & Patch spell-ID variants.
- **Suite 3: Telemetry & Deterministic Replay (`2/2 PASS`)** — Deep deterministic replay equality (`Replay.traces_equal`) and valid JSON/CSV/HTML exports.
- **Suite 4: Adversarial Audit Regression Suite (`22/22 PASS`)** — `AUDIT-01` through `AUDIT-21b` unchanged from `v1.0.1`.
- **Suite 5: Phase 2 Independent QA & Adversarial Integration (`12/12 PASS`)** — `tests/test_phase2_integration.lua`:
  - `P2-QA-01`: Multi-spec Healer zero-bleed-through (`set_spec_hooks` Rogue → Healer → `nil` → Rogue, `ResourcePred` mana & `bonus_energy_regen_per_sec`, sorted HTML-escaped aura cards + XSS rejection + legacy fallback, `defensive_kit.entries` & `interrupt_kit.stops`).
  - `P2-QA-02`: `ClassRegistry` Contract v2 (`CONTRACT_VERSION == 2`, `Assassination.build_descriptor(ad)` & `spec_template.lua` validation, invalid hook rejection, `unregister`, `RotationEngine` `UNSUPPORTED_SPEC` hook reset).
  - `P2-QA-03`: Caustic Spatter AoE target routing (apply highest-HP healthy, anchor `421976`, re-anchor when carrier `TTD < 4s`, Kingsbane AoE routing, `causticSpatterRouting = false`, `crimson_tempest,target_if=max:dot.rupture.remains`).
  - `P2-QA-04`: Midnight tier-set precedence (`override` > `passive_aura` > `garrote_cost_inference` > `none`), bogus `0` cost ignored, invalid runtime override fallback to `"auto"`, Garrote Energy gating 35 vs 45, `mid2_2pc` Envenom chain window awareness, `rec.tier_set` attached.
  - `P2-QA-05`: `APLEngine` `target_if=max/min/first`, `NaN`/`±inf` candidate filtering, `cycle_targets=1`, invalid `target_if` operator reporting, `_eval_target`/`_current_action` restoration on thrown error, `ev:reset()`, and new Assassination APL tokens.
  - `P2-QA-06`: `NaN`/`±inf`/throwing API resilience across `Util.safe_num`/`safe_method`/`safe_method1`/`round`, `APIAdapter` clamping (`GCD [0.5, 5.0]`, `ping [0, 5000]`, `cd >= 0`), `CombatState` (`safe_aura_list` empty `{}` non-fallback + throwing getters), and `TargetEval` (`dist_3d` NaN/inf/overflow).
  - `P2-QA-07`: `APIAdapter` 5s capability cache + backward clock jump + `_degraded_cache` invalidation, `get_spell_resource_cost` (multi-resource, 0-cost, `min_cost`, flat struct, fallback), `get_equipped_item_ids`, `RuntimeManager:degraded_capabilities()` & `preflight()` capability-name formatting.
  - `P2-QA-08`: Pure-data `Replay.deserialize_recording` round-trip, code/metatable/bytecode/depth/size DoS rejection, deterministic `replay_recorded_snapshots`, and `traces_equal` deep diff.
  - `P2-QA-09`: Bounded caches (`_hp_history <= 256` within TTL & `0` after TTL, `_empowered_dots <= 128`, talent cache `<= 16` + `false` preservation + backward clock, racial cache 10s TTL/OOC/reset), `Telemetry` disabled allocation skip, `diagnostic_summary()`, and `Config.validate_and_merge` rejection including `NaN`/`±inf` inside numeric arrays.
  - `P2-QA-10`: UI `v1.1.0` bidirectional sync (`cb_apl_diag`, `cb_assa_caustic`, `combo_tier_override`), 0-based combo fallback, broken checkbox resilience, Profile switch push, Export/Import honesty (success, I/O failure, invalid payload), HUD confidence/`SWAP ->`/error/disabled, ControlPanel `[ERR]`/`[CRIT]`/`[DEG]` badges.
  - `P2-QA-11`: Recommend-Only invariant (`recommend` + `assist_active=true` casts 0; `assist` + `assist_active=false` casts 0; `assist` + `assist_active=true` casts 1 with throttle; `RUNTIME_ERROR` and `SUITE_DISABLED` clear stale `last_rec` and `last_ctx`).
  - `P2-QA-12`: Static codebase scan across all production `.lua` files (layer isolation, DFS circular-`require` check across 40 files, forbidden APIs, Lua 5.1/LuaJIT/5.4 hazards).

### JSON Export Validation (`jq`)
```sh
lua5.4 -e 'package.path="./?.lua;"..package.path; local T=require("telemetry/telemetry").new(require("core/config").new()); io.write(T:export_json())' \
  | jq -e '.version == "1.1.0" and .decisions == [] and .errors == [] and .casts == [] and .snapshots == [] and .suite == "SylvanasDPSSuite"'
```
- **Result**: `true` (exit code `0`). Prior Wave 4 populated-payload `jq` check (quotes, newlines, `\001` control char) also exited `0`.

---

## 4. Performance & Steady-State Memory Benchmarks (`tests/benchmark.lua`, `v1.1.0` `bcfb9a8`)

Measured after `650`-tick warmup per scenario. Full progression vs `v1.0.1` (`a71e959`) and isolated subsystem microbenchmarks are in [PERFORMANCE_REPORT.md](PERFORMANCE_REPORT.md).

### `Lua 5.4.6`

| Scenario | Ticks | Total Elapsed | Avg Tick Latency | Raw Heap Delta | Post-GC Retained | Bounds |
|---|---:|---:|---:|---:|---:|---|
| Single-Target (`1` enemy) | `10,000` | `1770.71 ms` | `177.07 us/tick` (`-16.4%` vs `v1.0.1`) | `877.81 KB` | **`-0.05 KB`** | — |
| Cleave (`3` enemies) | `10,000` | `2548.01 ms` | `254.80 us/tick` | `859.74 KB` | **`0.00 KB`** | — |
| Sustained AoE (`8` enemies) | `10,000` | `3523.21 ms` | `352.32 us/tick` (`+0.2%` vs `v1.0.1`) | `898.06 KB` | **`0.00 KB`** | — |
| Long-Session Churn (`200` transient) | `5,000` | `1081.95 ms` | `216.39 us/tick` | `873.12 KB` | `174.09 KB` | `_hp_history=26/256`, `_empowered_dots=36/128`, `bounded=true` |

### `LuaJIT 2.1.1703358377` (Lua 5.1 ABI)

| Scenario | Ticks | Total Elapsed | Avg Tick Latency | Raw Heap Delta | Post-GC Retained | Bounds |
|---|---:|---:|---:|---:|---:|---|
| Single-Target (`1` enemy) | `10,000` | `609.40 ms` | `60.94 us/tick` (`-31.7%` vs `v1.0.1`) | `1460.91 KB` | **`0.36 KB`** | — |
| Cleave (`3` enemies) | `10,000` | `858.30 ms` | `85.83 us/tick` | `1518.28 KB` | **`6.96 KB`** | — |
| Sustained AoE (`8` enemies) | `10,000` | `1073.38 ms` | `107.34 us/tick` (`-32.8%` vs `v1.0.1`) | `870.74 KB` | **`2.66 KB`** | — |
| Long-Session Churn (`200` transient) | `5,000` | `403.86 ms` | `80.77 us/tick` | `1155.84 KB` | `317.55 KB` | `_hp_history=26/256`, `_empowered_dots=36/128`, `bounded=true` |

> **Note**: Offline `MockAdapter` measurements only; see [PERFORMANCE_REPORT.md](PERFORMANCE_REPORT.md) for the Churn ring-buffer saturation note and isolated `run_subsystems(3000)` speedups (`LuaJIT 2.1`: ST `2.48x`, Cleave `3.12x`, AoE(8) `3.74x` faster).
