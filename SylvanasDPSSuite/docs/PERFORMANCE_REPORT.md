# SylvanasDPSSuite — Performance Report

> **Measurement Stage:** **Wave 5 Final Release (`v1.1.0`, functional commit `bcfb9a8`)**  
> **Scope Note:** All benchmarks below execute offline over `MockAdapter` and do not include live WoW client C++ `core.object_manager` traversal or ImGui rendering overhead. Live frame impact must be validated in-client via the Diagnostics tab (`rec.eval_time_us` / `Telemetry:summary()`). No numbers in this report are estimated or extrapolated — every value is transcribed verbatim from executed runs.

## Test Runtimes

- `Lua 5.4.6  Copyright (C) 1994-2023 Lua.org, PUC-Rio`
- `LuaJIT 2.1.1703358377 -- Copyright (C) 2005-2023 Mike Pall. https://luajit.org/`
- Harness: `tests/benchmark.lua` (`WARMUP_TICKS = 650` before every timed section; `os.clock()` monotonic CPU timing).

---

## 1. End-to-End Baseline & Wave Progression (Recorded Verbatim)

### v1.0.1 Baseline (`a71e959`)

| Runtime | Scenario | Ticks | Total (ms) | Avg (us/tick) | Raw Heap Delta (KB) | Post-GC Retained (KB) |
|---|---|---:|---:|---:|---:|---:|
| `Lua 5.4.6` | Single-Target (1 enemy) | 10,000 | 2119.12 | 211.91 | 666.86 | 0.00 |
| `Lua 5.4.6` | Sustained AoE (8 enemies) | 10,000 | 3515.66 | 351.57 | 422.91 | 0.00 |
| `LuaJIT 2.1.1703358377` | Single-Target (1 enemy) | 10,000 | 892.13 | 89.21 | 386.72 | 17.88 |
| `LuaJIT 2.1.1703358377` | Sustained AoE (8 enemies) | 10,000 | 1597.84 | 159.78 | 621.16 | 8.85 |

#### v1.0.1 `Lua 5.4.6` Per-Subsystem Profile (3,000 iters)

| Subsystem | Single-Target (us) | Sustained AoE (8) (us) |
|---|---:|---:|
| `spec.recommend (w/APL)` | 47.04 | 103.12 |
| `spec.recommend (noAPL)` | 18.30 | 22.54 |
| `cooldown_mgr` | 19.58 | 19.62 |
| `combat_state` | 18.98 | 18.23 |
| `target_eval` | 17.44 | 104.06 |
| `predictive` | 7.32 | 7.70 |
| `resource_pred` | 7.18 | 7.57 |
| `telemetry` | 4.14 | 3.85 |
| `def+int` | 3.30 | 3.85 |
| `encounter` | 2.12 | 2.84 |

### Post-Wave 1 (Single-pcall `Util.safe_method` + Cached `degraded_capabilities`)

Wave Gate 1 initially spiked `Lua 5.4.6` AoE(8) to `497.11 us/tick` (due to two `pcall`s per `Util.safe_method` call and uncached per-tick `degraded_capabilities()` sorting/allocation). Collapsing `Util.safe_method`/`safe_method1` to a single `pcall` with a private `NO_METHOD` sentinel and caching `_degraded_cache` alongside `_caps_cache` produced:

| Runtime | Scenario | Ticks | Total (ms) | Avg (us/tick) | Raw Heap Delta (KB) | Post-GC Retained (KB) |
|---|---|---:|---:|---:|---:|---:|
| `Lua 5.4.6` | Single-Target (1 enemy) | 10,000 | 1926.74 | 192.67 | 258.25 | 0.00 |
| `Lua 5.4.6` | Sustained AoE (8 enemies) | 10,000 | 3464.23 | 346.42 | 300.51 | 0.00 |
| `LuaJIT 2.1` | Single-Target (1 enemy) | 10,000 | 861.11 | 86.11 | 418.73 | 17.20 |
| `LuaJIT 2.1` | Sustained AoE (8 enemies) | 10,000 | 1592.83 | 159.28 | 674.22 | 26.02 |

---

## 2. Isolated Subsystem Microbenchmarks (`run_subsystems(3000)`)

Measured with `tests/benchmark.lua:run_subsystems(3000)` (`650` warmup ticks before each timed loop, `collectgarbage("collect")` between subsystems). Does **not** load `core/runtime_manager` or any `specs/*` module.

### Progression: `BEFORE` Wave 2 → `AFTER` Wave 2 (Run 2) → **Final `v1.1.0` (`bcfb9a8`, after `safe_aura_list` empty-table fix)**

| Runtime | Scenario | `BEFORE` (`cs / te / cm` = sum us) | `AFTER` Wave 2 (`cs / te / cm` = sum us) | **Final `v1.1.0`** (`cs / te / cm` = sum us) | Final vs `BEFORE` |
|---|---|---|---|---|---|
| `Lua 5.4.6` | ST(1) | `17.84 / 15.51 / 14.78` = `48.13` | `17.04 / 13.72 / 14.17` = `44.93` | **`12.17 / 12.81 / 13.69` = `38.67`** | **-19.7%** (`cs -31.8%`) |
| `Lua 5.4.6` | Cleave(3) | `18.20 / 41.94 / 16.39` = `76.52` | `17.28 / 34.36 / 14.46` = `66.10` | **`12.25 / 32.90 / 14.21` = `59.36`** | **-22.4%** (`cs -32.7%`) |
| `Lua 5.4.6` | AoE(8) | `19.37 / 108.36 / 15.77` = `143.49` | `17.34 / 86.77 / 14.94` = `119.05` | **`12.09 / 82.84 / 13.91` = `108.84`** | **-24.1%** (`te -23.6%`) |
| `LuaJIT 2.1` | ST(1) | `9.93 / 10.67 / 7.00` = `27.61` | `4.08 / 2.97 / 5.71` = `12.77` | **`3.10 / 2.55 / 5.50` = `11.14`** | **-59.7% (2.48x faster)** |
| `LuaJIT 2.1` | Cleave(3) | `9.90 / 27.94 / 7.95` = `45.79` | `4.12 / 6.62 / 5.34` = `16.08` | **`2.95 / 6.26 / 5.46` = `14.67`** | **-68.0% (3.12x faster)** |
| `LuaJIT 2.1` | AoE(8) | `11.08 / 68.91 / 6.99` = `86.98` | `4.24 / 15.47 / 5.38` = `25.08` | **`2.99 / 14.96 / 5.30` = `23.26`** | **-73.3% (3.74x faster)** |

### Key Empirical Finding: `Util.safe_num(Util.safe_method(...))` vs Batched Fast-Path `pcall`

During Wave 2 profiling on `Lua 5.4.6` (50,000-call microbench):

- `Util.safe_num(Util.safe_method(obj, "get_health", 1), 1)`: **`0.424 us/call`**
- `pcall(function() return obj:get_health() end)` (closure): **`0.205 us/call`**
- `pcall(module_fn, obj)` (zero-closure): **`0.106 us/call`**
- `pcall(obj.get_health, obj)` (direct method): **`0.085 us/call`**
- Batched `pcall(read_4_methods, obj, pt)`: **`0.257 us / 4 calls` (`0.064 us/call`)**

Replacing per-field `Util.safe_num(Util.safe_method(...))` wrappers in the first draft improved `LuaJIT 2.1` by ~3x (eliminating `FNEW` trace aborts), **but** regressed `Lua 5.4.6` due to extra call frames and sentinel/type checks per getter. Switching to a **batched zero-closure fast-path `pcall`** with a **fault-isolated per-field `Util.safe_method` / `Util.safe_method1` / `Util.safe_num` slow path** on error recovered full fault tolerance while achieving major speedups on **both** `Lua 5.4.6` and `LuaJIT 2.1`.

Furthermore, fixing Agent F Defect #2 (`safe_aura_list()` returning empty `{}` directly instead of falling back to `get_auras()` when `get_buffs()`/`get_debuffs()` succeeds with 0 entries) eliminated the redundant fallback `pcall` per empty aura list per tick, cutting another ~`5–6 us` off `combat_state` and ~`4 us` off AoE `target_eval` on `Lua 5.4.6` (and ~`1.1–1.3 us` off `combat_state` on `LuaJIT 2.1`).

> **Noise Note:** Transient VM jitter passes were occasionally observed (e.g., one Wave 2 pass spiked ~1.5x uniformly; one Wave 4 Lua 5.4 ST pass printed `321.90 us` while the immediately preceding/following runs printed `177–179 us`). Final `v1.1.0` numbers below come from the single clean end-to-end release run.

---

## 3. Integrated End-to-End Benchmarks (`Wave Gate 2` and Final `v1.1.0` `bcfb9a8`)

### Wave Gate 2 End-to-End Snapshot (Verbatim)

| Runtime | Scenario | Ticks | Warmup | Total (ms) | Avg (us/tick) | Raw Heap Delta (KB) | Post-GC Retained (KB) | Cache Bounds |
|---|---|---:|---:|---:|---:|---:|---:|---|
| `Lua 5.4.6` | Single-Target (1 enemy) | 10,000 | 650 | 1752.54 | 175.25 | 525.26 | 0.00 | N/A |
| `Lua 5.4.6` | Cleave (3 enemies) | 10,000 | 650 | 2475.60 | 247.56 | 490.97 | 0.00 | N/A |
| `Lua 5.4.6` | Sustained AoE (8 enemies) | 10,000 | 650 | 3497.47 | 349.75 | 325.93 | 0.00 | N/A |
| `Lua 5.4.6` | Long-Session Churn (200 transient) | 5,000 | 650 | 1159.24 | 231.85 | 1224.04 | 174.09 | `_hp_history=26/256`, `_empowered_dots=36/128`, `bounded=true` |
| `LuaJIT 2.1.1703358377` | Single-Target (1 enemy) | 10,000 | 650 | 591.07 | 59.11 | 1744.60 | 3.88 | N/A |
| `LuaJIT 2.1.1703358377` | Cleave (3 enemies) | 10,000 | 650 | 830.14 | 83.01 | 914.92 | 1.26 | N/A |
| `LuaJIT 2.1.1703358377` | Sustained AoE (8 enemies) | 10,000 | 650 | 1107.50 | 110.75 | 201.27 | 1.92 | N/A |
| `LuaJIT 2.1.1703358377` | Long-Session Churn (200 transient) | 5,000 | 650 | 458.66 | 91.73 | 733.39 | -213.35 | `_hp_history=26/256`, `_empowered_dots=36/128`, `bounded=true` |

### Final Wave 5 Release `v1.1.0` (`bcfb9a8`, Verbatim)

| Runtime | Scenario | Ticks | Warmup | Total (ms) | Avg (us/tick) | Delta vs `v1.0.1` | Raw Heap Delta (KB) | Post-GC Retained (KB) | Cache Bounds |
|---|---|---:|---:|---:|---:|---:|---:|---:|---|
| `Lua 5.4.6` | Single-Target (1 enemy) | 10,000 | 650 | 1770.71 | **177.07** | **-16.4%** | 877.81 | **-0.05** | N/A |
| `Lua 5.4.6` | Cleave (3 enemies) | 10,000 | 650 | 2548.01 | **254.80** | New scenario | 859.74 | **0.00** | N/A |
| `Lua 5.4.6` | Sustained AoE (8 enemies) | 10,000 | 650 | 3523.21 | **352.32** | +0.2% (parity w/ Caustic Spatter + `target_if` + tier detection) | 898.06 | **0.00** | N/A |
| `Lua 5.4.6` | Long-Session Churn (200 transient) | 5,000 | 650 | 1081.95 | **216.39** | New scenario | 873.12 | 174.09* | `_hp_history=26/256`, `_empowered_dots=36/128`, `bounded=true` |
| `LuaJIT 2.1.1703358377` | Single-Target (1 enemy) | 10,000 | 650 | 609.40 | **60.94** | **-31.7% (1.46x faster)** | 1460.91 | **0.36** | N/A |
| `LuaJIT 2.1.1703358377` | Cleave (3 enemies) | 10,000 | 650 | 858.30 | **85.83** | New scenario | 1518.28 | **6.96** | N/A |
| `LuaJIT 2.1.1703358377` | Sustained AoE (8 enemies) | 10,000 | 650 | 1073.38 | **107.34** | **-32.8% (1.49x faster)** | 870.74 | **2.66** | N/A |
| `LuaJIT 2.1.1703358377` | Long-Session Churn (200 transient) | 5,000 | 650 | 403.86 | **80.77** | New scenario | 1155.84 | 317.55* | `_hp_history=26/256`, `_empowered_dots=36/128`, `bounded=true` |

*\*Honest Churn Retention Explanation:* In `bench_churn_scenario()`, the 650 warmup ticks run at a constant simulated clock while the 5,000 timed ticks advance `adapter:set_time(100 + i * 0.05)` and cast Garrote on 200 distinct transient units. This performs a one-time saturation of the fixed-capacity telemetry ring buffers (`_snapshots` capacity 600, `_casts` capacity 200), live-add `_hp_history` (26 active entries within the 30s TTL / 256 cap), and `_empowered_dots` (36 entries within the 45s TTL / 128 cap). Because LuaJIT's incremental GC baseline fluctuates across a single `collectgarbage("collect")` call, Churn post-GC retention varied between `-213.35 KB` (Wave Gate 2) and `317.55 KB` (Wave 5 final run), while steady-state **ST / Cleave / AoE post-GC retention** was consistently `0.00 KB` on `Lua 5.4.6` and `0.36–6.96 KB` on `LuaJIT 2.1`. All transient caches stayed strictly bounded (`bounded=true` on every run).

---

## 4. Summary of `v1.1.0` Performance Optimizations & Bounds

- **`core/util.lua` & `core/api_adapter.lua`**: Single-`pcall` `Util.safe_method` / `safe_method1` via `NO_METHOD` sentinel; zero-closure hot getters; 5s cached `capabilities()` and `_degraded_cache`.
- **`engine/combat_state.lua`**: Batched zero-closure fast-path `pcall` + per-field fault-isolated slow path; `set_spec_hooks(hooks)`; talent cache (`<= 16`, TTL `2.0s`); equipped item ID cache (TTL `5.0s`); `index_unit_auras` with `out_map` reuse; `safe_aura_list` empty-table fast return (no spurious `get_auras()` fallback); `_empowered_dots` hard cap `<= 128` + TTL pruning; OOC empty `_spell_learned_cache` reuse.
- **`engine/target_eval.lua`**: Single-`pcall` `classify_obj` + batched `read_enemy_fast`; hoisted `br_me` / position / range; skipped out-of-range aura/TTD work; `dist_3d` NaN/inf/overflow guard; skip `table.sort` when `#allies <= 1`; `_hp_history` 30s TTL + hard cap `<= 256`.
- **`engine/cooldown_mgr.lua`**: Cached learned offensive racials (10s TTL, OOC/spec-change invalidation); numeric horizon threshold loop; zero-closure trinket CD reads.
- **`engine/apl_engine.lua` & `specs/rogue/assassination.lua`**: Reusable `ev:reset()`; hoisted `APL_EVALUATOR`, `apl_action_ready`, and `APL_CTX`; O(1) `APL_RESOLVERS` dispatch table; local `eval_node()` removing nested `pcall` frames; pre-computed `TALENT_LIST` and talent caching. (Isolated 8-target AoE `Assa.recommend` w/ full APL measured `99.12 us/tick` on `Lua 5.4.6` and `29.50 us/tick` on `LuaJIT 2.1` in Wave 2 Agent B verification.)
- **`telemetry/telemetry.lua` & `telemetry/replay.lua`**: Disabled telemetry skips hot-path snapshot/cast allocations; pure-data `deserialize_recording` + `replay_recorded_snapshots`; zero-closure `safe_unit_name`.
- **`tests/benchmark.lua`**: Added Cleave(3), Long-Session Churn (200 transient enemies), `650`-tick warmup across all scenarios, and isolated `run_subsystems(iters)`.
