# Performance Report — SylvanasHealingSuite `v0.1.0-rc1`

**Benchmark Harness:** `tests/benchmark.lua` (measures **Analytical Update** and **Rendering/Drawing** separately)  
**Hardware:** Linux `6.18.65 x86_64`, `4` vCPUs (`Intel(R) Xeon(R) CPU @ 2.30GHz`)  
**Runtimes:** `Lua 5.4.6` and `LuaJIT 2.1.1703358377` (both default JIT mode and `-joff` pure interpreter mode)  
**Workload:** `50` warmup ticks, `300` measured ticks per group size (`5p`, `20p`, `40p`) running full `CombatState`, `GroupState`, `EncounterState`, `HealthAnalysis`, `ManaModel`, `CooldownAnalysis`, `PredictionEngine`, `RecommendationEngine`, real `Mistweaver` Contract v3, `DrawEngine`, and `Telemetry`. Endurance: `2000` ticks at `40p` with periodic injected graphics and API faults.  
**Commit:** `fd4aec0` (`2026-12-24`).

> **Engineering Honesty Notice:** Performance numbers below are exact offline measurements from this VM. Live Project Sylvanas client frame times were **NOT** executed and will differ depending on game-client Lua host, addons, and encounter complexity.

## 1. Lua 5.4.6

| Size | Stage | median us (ms) | mean us (ms) | p95 us (ms) | p99 us (ms) | max us (ms) | raw dKB | gc retKB | Target | p95 Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| `5p` | analysis | `785.5` (`0.785`) | `797.4` (`0.797`) | `902.1` (`0.902`) | `962.3` (`0.962`) | `1285.0` (`1.285`) | `483.0` | `59.6` | `<0.5 ms` | **FAIL** |
| `5p` | drawing | `505.0` (`0.505`) | `531.9` (`0.532`) | `698.1` (`0.698`) | `775.3` (`0.775`) | `1465.0` (`1.465`) | `247.8` | `8.1` | decoupled | — |
| `20p` | analysis | `1183.0` (`1.183`) | `1241.9` (`1.242`) | `1545.5` (`1.545`) | `1875.5` (`1.875`) | `2315.0` (`2.315`) | `434.7` | `59.6` | `<1.0 ms` | **FAIL** |
| `20p` | drawing | `936.0` (`0.936`) | `969.0` (`0.969`) | `1147.0` (`1.147`) | `1266.0` (`1.266`) | `1654.0` (`1.654`) | `122.5` | `8.1` | decoupled | — |
| `40p` | analysis | `1689.5` (`1.689`) | `1699.2` (`1.699`) | `1867.5` (`1.868`) | `2053.9` (`2.054`) | `2512.0` (`2.512`) | `521.2` | `59.7` | `<2.0 ms` | **PASS** |
| `40p` | drawing | `1367.0` (`1.367`) | `1389.5` (`1.389`) | `1617.2` (`1.617`) | `1841.8` (`1.842`) | `3780.0` (`3.780`) | `173.5` | `8.1` | decoupled | — |

**Endurance (`40p`, `2000` ticks):** `Exceptions: 0 | Exports OK: true | Bounds OK: true`  
Bounded caches: `_hp_trends=64/64`, `_talent_cache=16/16`, `_timers=64/64`, `draw_recent_errors=64`.  
Telemetry fills: `snaps=600/600`, `recs=400/400`, `events=600/600`, `casts=300/300`, `deaths=13/50`, `api_fail=20/200`, `draw_fail=40/200`, `a_lat=512/512`, `d_lat=512/512`.  
Memory (post-GC): `t200=2259.9 KB -> t700 (post-fill)=2819.4 KB -> t2000=2969.8 KB` (`total=+709.9 KB`, `steady=+150.4 KB`).

## 2. LuaJIT 2.1.1703358377 — Default JIT (`[PERF-01]` Trace Thrashing Observed)

| Size | Stage | median us (ms) | mean us (ms) | p95 us (ms) | p99 us (ms) | max us (ms) | raw dKB | gc retKB | Target | p95 Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| `5p` | analysis | `1425.5` (`1.425`) | `1663.2` (`1.663`) | `3348.1` (`3.348`) | `5080.7` (`5.081`) | `12162.0` (`12.162`) | `2435.7` | `423.0` | `<0.5 ms` | **FAIL** |
| `5p` | drawing | `200.5` (`0.200`) | `277.6` (`0.278`) | `773.3` (`0.773`) | `1260.9` (`1.261`) | `1396.0` (`1.396`) | `-235.7` | `-915.8` | decoupled | — |
| `20p` | analysis | `1574.0` (`1.574`) | `2550.9` (`2.551`) | `7860.2` (`7.860`) | `10209.1` (`10.209`) | `17002.0` (`17.002`) | `3617.3` | `540.4` | `<1.0 ms` | **FAIL** |
| `20p` | drawing | `270.5` (`0.270`) | `361.6` (`0.362`) | `1073.3` (`1.073`) | `1782.1` (`1.782`) | `2376.0` (`2.376`) | `549.5` | `46.8` | decoupled | — |
| `40p` | analysis | `1527.0` (`1.527`) | `2031.0` (`2.031`) | `4396.4` (`4.396`) | `7170.1` (`7.170`) | `9223.0` (`9.223`) | `2210.5` | `-81.4` | `<2.0 ms` | **FAIL** |
| `40p` | drawing | `391.0` (`0.391`) | `507.7` (`0.508`) | `1136.3` (`1.136`) | `2232.1` (`2.232`) | `2285.0` (`2.285`) | `881.1` | `38.0` | decoupled | — |

**Endurance (`40p`, `2000` ticks):** `Exceptions: 0 | Exports OK: true | Bounds OK: true`  
Memory (post-GC): `t200=3072.2 KB -> t700 (post-fill)=3446.9 KB -> t2000=3818.6 KB` (`total=+746.4 KB`, `steady=+371.7 KB`).

## 3. LuaJIT 2.1.1703358377 — Pure Interpreter (`-joff`)

| Size | Stage | median us (ms) | mean us (ms) | p95 us (ms) | p99 us (ms) | max us (ms) | raw dKB | gc retKB | Target | p95 Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| `5p` | analysis | `449.5` (`0.450`) | `494.8` (`0.495`) | `745.0` (`0.745`) | `1133.4` (`1.133`) | `1276.0` (`1.276`) | `1410.0` | `54.6` | `<0.5 ms` | **FAIL** (med **PASS**) |
| `5p` | drawing | `279.0` (`0.279`) | `319.0` (`0.319`) | `645.6` (`0.646`) | `927.0` (`0.927`) | `1139.0` (`1.139`) | `1336.4` | `4.1` | decoupled | — |
| `20p` | analysis | `664.0` (`0.664`) | `710.6` (`0.711`) | `993.7` (`0.994`) | `1349.4` (`1.349`) | `1561.0` (`1.561`) | `1149.0` | `54.6` | `<1.0 ms` | **PASS** |
| `20p` | drawing | `477.0` (`0.477`) | `544.0` (`0.544`) | `816.6` (`0.817`) | `1492.2` (`1.492`) | `1643.0` (`1.643`) | `304.9` | `4.1` | decoupled | — |
| `40p` | analysis | `948.5` (`0.948`) | `1003.2` (`1.003`) | `1415.3` (`1.415`) | `1894.2` (`1.894`) | `1997.0` (`1.997`) | `681.7` | `54.5` | `<2.0 ms` | **PASS** |
| `40p` | drawing | `640.5` (`0.641`) | `731.2` (`0.731`) | `1335.3` (`1.335`) | `1943.2` (`1.943`) | `2080.0` (`2.080`) | `2512.2` | `4.1` | decoupled | — |

**Endurance (`40p`, `2000` ticks):** `Exceptions: 0 | Exports OK: true | Bounds OK: true`  
Memory (post-GC): `t200=2127.2 KB -> t700 (post-fill)=2659.2 KB -> t2000=2807.2 KB` (`total=+679.9 KB`, `steady=+148.0 KB`).

## 4. Analysis & `[PERF-01]` Root Cause

- Notice LuaJIT default (`5p 1.425 ms`) runs **~3.2× slower** than LuaJIT `-joff` (`0.450 ms`) and even slower than `40p` default (`1.527 ms`). Verbose trace logging (`jit.v`) confirms repeated **trace aborts / NYI trace thrashing** (`pcall` boundaries, `pairs()`, `table.sort` comparators, and register coalescing around hot-loop tables) rather than raw algorithmic cost.
- **No global `jit.off()` is called in production code**, because Project Sylvanas's embedded Lua runtime characteristics differ from standalone LuaJIT CLI. Instead, `RuntimeManager` throttles analysis to `analysisIntervalMs = 50` (20 Hz) and drawing to `drawIntervalMs = 33` (30 Hz), keeping CPU share modest (`~3.4%` of one core at `40p` in Lua 5.4, `~1.9%` in LuaJIT `-joff`).
- Phase 2 optimization target: replace remaining `pcall`/closure/table-alloc paths in `group_state.lua` and `mistweaver.lua` `read_roster_members()` so default LuaJIT compiles stable root traces and beats Lua 5.4 across all sizes.

## 5. Optimizations Completed in Phase 1

1. Zero-closure `_invoke0`/`_invoke1`/`_invoke3`/`_invoke4`/`_invoke5` + `NO_METHOD` sentinel in `specs/monk/mistweaver.lua` and `specs/monk/talents_mistweaver.lua`.
2. Eliminated `lookup = {}` allocation and added O(1) hash fast path in `find_aura()`.
3. Cached `_watched_cache` (2 s), `_learned_cache` (5 s), `_name_cache` in `engine/cooldown_analysis.lua`.
4. Cached `_hot_id_set`, `_absorb_id_set`, `_dispel_caps` (2 s TTL per spec/season) in `engine/group_state.lua`.
5. Hoisted alive-member, HoT-expiry, and timeline scans into reusable flat scratch arrays in `engine/prediction_engine.lua`.
6. Split `engine/health_analysis.lua` member loop into 3 focused passes to reduce register pressure.
7. Reused `ctx.spec_diag` inside `Mistweaver.recommend()` and forwarded `combat_state` through `recommendation_engine.lua`.
