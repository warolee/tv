# Performance Report — SylvanasHealingSuite `v0.3.0`

**Benchmark Harness:** `tests/benchmark.lua` (measures **Analytical Update** and **Rendering/Drawing** separately), `tests/stress_v030.lua` (`100k` fuzz + `100k` 40p update endurance), & `tests/stress_phase2.lua` (`100k`-tick 40p endurance)  
**Hardware:** Linux `6.18.65 x86_64`, `4` vCPUs (`Intel(R) Xeon(R) CPU @ 2.30GHz`)  
**Runtimes:** `Lua 5.4.6` and `LuaJIT 2.1.1703358377` (default JIT; **no `jit.off()`**, **no `jit.opt` overrides**)  
**Code Baseline:** Commit `29111de` (`2026-12-26`) — see `docs/PERFORMANCE_COMPARISON.md` for side-by-side `v0.2.1-baseline` vs `v0.3.0` deltas.

> **Engineering Honesty Notice:** All measurements are exact offline VM benchmarks. Live Project Sylvanas client frame times were **NOT** executed and remain pending live validation. Unmet latency targets are reported transparently as **FAIL**.

## 1. Baseline-Parity Benchmark (`50` warmup / `300` measured / `2,000` endurance)

### Lua 5.4.6

| Size | Stage | median us (ms) | mean us (ms) | p95 us (ms) | p99 us (ms) | max us (ms) | raw dKB | gc retKB | Target | p95 Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| `5p` | analysis | `556.5` (`0.557`) | `658.9` (`0.659`) | `1102.2` (`1.102`) | `2028.2` (`2.028`) | `3431.0` (`3.431`) | `325.8` | `62.4` | `<0.5 ms` | **FAIL** |
| `5p` | drawing | `491.5` (`0.492`) | `396.4` (`0.396`) | `967.7` (`0.968`) | `1672.7` (`1.673`) | `2865.0` (`2.865`) | `247.0` | `8.1` | decoupled | — |
| `20p` | analysis | `941.5` (`0.941`) | `1072.0` (`1.072`) | `1887.7` (`1.888`) | `2418.3` (`2.418`) | `3181.0` (`3.181`) | `329.5` | `57.9` | `<1.0 ms` | **FAIL** |
| `20p` | drawing | `910.5` (`0.910`) | `710.4` (`0.710`) | `1686.1` (`1.686`) | `3424.1` (`3.424`) | `5177.0` (`5.177`) | `145.8` | `8.1` | decoupled | — |
| `40p` | analysis | `1337.5` (`1.337`) | `1403.1` (`1.403`) | `1730.1` (`1.730`) | `2373.1` (`2.373`) | `3600.0` (`3.600`) | `218.5` | `57.9` | `<2.0 ms` | **PASS** |
| `40p` | drawing | `1073.5` (`1.073`) | `822.3` (`0.822`) | `1623.2` (`1.623`) | `2054.3` (`2.054`) | `3720.0` (`3.720`) | `211.3` | `8.1` | decoupled | — |

Endurance (`40p`, `2,000` ticks): `0` exceptions, `Exports OK: true`, `Bounds OK: true`, `t200=2583.7 -> t700=3170.1 -> t2000=3319.4 KB` (`total=+735.8 KB`, `steady=+149.4 KB`).

### LuaJIT 2.1.1703358377 (Default JIT)

| Size | Stage | median us (ms) | mean us (ms) | p95 us (ms) | p99 us (ms) | max us (ms) | raw dKB | gc retKB | Target | p95 Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| `5p` | analysis | `954.5` (`0.955`) | `1308.9` (`1.309`) | `3339.4` (`3.339`) | `4135.3` (`4.135`) | `6764.0` (`6.764`) | `2278.1` | `888.9` | `<0.5 ms` | **FAIL** |
| `5p` | drawing | `174.0` (`0.174`) | `278.1` (`0.278`) | `1131.3` (`1.131`) | `1844.7` (`1.845`) | `3438.0` (`3.438`) | `1640.9` | `94.5` | decoupled | — |
| `20p` | analysis | `579.5` (`0.580`) | `1117.7` (`1.118`) | `4197.4` (`4.197`) | `5564.3` (`5.564`) | `7327.0` (`7.327`) | `2736.9` | `229.2` | `<1.0 ms` | **FAIL** |
| `20p` | drawing | `357.5` (`0.358`) | `440.0` (`0.440`) | `1450.0` (`1.450`) | `2344.9` (`2.345`) | `5187.0` (`5.187`) | `689.0` | `-952.0` | decoupled | — |
| `40p` | analysis | `926.5` (`0.926`) | `1510.6` (`1.511`) | `4893.1` (`4.893`) | `6683.3` (`6.683`) | `10256.0` (`10.256`) | `4189.1` | `520.4` | `<2.0 ms` | **FAIL** (med `<1ms`) |
| `40p` | drawing | `531.5` (`0.531`) | `539.1` (`0.539`) | `1604.0` (`1.604`) | `2965.0` (`2.965`) | `6149.0` (`6.149`) | `3842.1` | `107.8` | decoupled | — |

Endurance (`40p`, `2,000` ticks): `0` exceptions, `Exports OK: true`, `Bounds OK: true`, `t200=3577.2 -> t700=4229.6 -> t2000=3664.8 KB` (`total=+87.6 KB`, `steady=-564.8 KB`).

## 2. Steady-State Benchmark (`500` warmup / `1,000` measured / `2,000` endurance)

### Lua 5.4.6

| Size | Stage | median us (ms) | mean us (ms) | p95 us (ms) | p99 us (ms) | max us (ms) | raw dKB | gc retKB | Target | p95 Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| `5p` | analysis | `554.0` (`0.554`) | `568.7` (`0.569`) | `708.1` (`0.708`) | `894.0` (`0.894`) | `1188.0` (`1.188`) | `137.2` | `16.1` | `<0.5 ms` | **FAIL** |
| `5p` | drawing | `389.5` (`0.390`) | `275.0` (`0.275`) | `622.2` (`0.622`) | `720.0` (`0.720`) | `1126.0` (`1.126`) | `226.2` | `16.1` | decoupled | — |
| `20p` | analysis | `900.0` (`0.900`) | `922.6` (`0.923`) | `1090.1` (`1.090`) | `1252.1` (`1.252`) | `1490.0` (`1.490`) | `273.2` | `16.1` | `<1.0 ms` | **FAIL** |
| `20p` | drawing | `610.5` (`0.610`) | `531.7` (`0.532`) | `1121.0` (`1.121`) | `1222.0` (`1.222`) | `1389.0` (`1.389`) | `181.7` | `16.1` | decoupled | — |
| `40p` | analysis | `1347.0` (`1.347`) | `1367.9` (`1.368`) | `1534.1` (`1.534`) | `1710.0` (`1.710`) | `1840.0` (`1.840`) | `304.4` | `16.1` | `<2.0 ms` | **PASS** |
| `40p` | drawing | `996.5` (`0.997`) | `775.0` (`0.775`) | `1591.0` (`1.591`) | `1684.1` (`1.684`) | `1835.0` (`1.835`) | `537.1` | `16.1` | decoupled | — |

Endurance (`40p`, `2,000` ticks): `0` exceptions, `Exports OK: true`, `Bounds OK: true`, `t200=2583.5 -> t700=3169.9 -> t2000=3319.3 KB` (`steady=+149.4 KB`).

### LuaJIT 2.1.1703358377 (Default JIT)

| Size | Stage | median us (ms) | mean us (ms) | p95 us (ms) | p99 us (ms) | max us (ms) | raw dKB | gc retKB | Target | p95 Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| `5p` | analysis | `924.5` (`0.924`) | `1250.9` (`1.251`) | `3381.2` (`3.381`) | `5008.1` (`5.008`) | `9247.0` (`9.247`) | `981.8` | `-209.0` | `<0.5 ms` | **FAIL** |
| `5p` | drawing | `151.0` (`0.151`) | `164.4` (`0.164`) | `543.7` (`0.544`) | `1145.9` (`1.146`) | `2446.0` (`2.446`) | `2358.2` | `96.4` | decoupled | — |
| `20p` | analysis | `702.0` (`0.702`) | `1222.1` (`1.222`) | `3885.6` (`3.886`) | `6097.0` (`6.097`) | `8759.0` (`8.759`) | `585.0` | `70.5` | `<1.0 ms` | **FAIL** |
| `20p` | drawing | `371.0` (`0.371`) | `345.2` (`0.345`) | `919.1` (`0.919`) | `2278.4` (`2.278`) | `6631.0` (`6.631`) | `-325.4` | `-931.6` | decoupled | — |
| `40p` | analysis | `807.0` (`0.807`) | `1449.3` (`1.449`) | `4498.7` (`4.499`) | `7089.5` (`7.090`) | `10594.0` (`10.594`) | `4086.2` | `-120.8` | `<2.0 ms` | **FAIL** (med `<1ms`) |
| `40p` | drawing | `538.5` (`0.538`) | `469.5` (`0.469`) | `1174.6` (`1.175`) | `2762.1` (`2.762`) | `6103.0` (`6.103`) | `2138.4` | `96.9` | decoupled | — |

Endurance (`40p`, `2,000` ticks): `0` exceptions, `Exports OK: true`, `Bounds OK: true`, `t200=2725.7 -> t700=4049.8 -> t2000=4183.3 KB` (`steady=+133.5 KB`).

## 3. LuaJIT `-jv` Trace Diagnostics (`50` warmup / `300` measured)

- `traces = 57,584`
- **`aborts = 0`**
- **`blacklisted = 0`**
- `flushes = 80` (`mcode_fail = 80` — Linux `6.18.65 x86_64` ASLR 32 KB `mmap` arena flushes; up from `65` in `v0.2.0` due to the added `v0.3.0` subsystems sharing one process).

## 4. `100,000`-Tick 40p Endurance & `v0.3.0` Subsystem Stress

### `tests/stress_phase2.lua` (`100,000` 40p analytical updates)

| Runtime | CPU Time | min / med / mean (us) | p95 / p99 / max (us) | Spikes `>5ms` | CPU @ 10 Hz / 20 Hz | Exceptions | Bounds OK |
| --- | ---: | --- | --- | ---: | --- | ---: | --- |
| Lua 5.4.6 | `167.75s` | `1200.0 / 1315.0 / 1376.8` | `1726.0 / 2534.0 / 11519.0` | `30` | `1.38% / 2.75%` | `0` | `true` |
| LuaJIT 2.1 | `142.56s` | `227.0 / 591.0 / 1152.3` | `3949.1 / 6529.0 / 18112.0` | `2532` | `1.15% / 2.30%` | `0` | `true` |

Post-`samples_us` heap check: Lua 5.4 `t0=1837.9 -> tEnd=4868.6 -> freed=2820.9 KB` (`net vs t0=+983.0 KB`); LuaJIT `t0=2671.5 -> tEnd=4779.5 -> freed=3757.3 KB` (`net vs t0=+1085.8 KB`). Bounded caches: `_hp_trends=40/64`, `_talent_cache=1/16`, `_timers=2/64`, `_missing_since=0/64`, `snaps=600/600`, `recs=400/400`, `events=600/600`.

### `tests/stress_v030.lua` (`100,000` `v0.3.0` 40p updates incl. Exec + EI + DL)

| Runtime | Total Time | Memory `@10k -> @50k -> @100k` | Steady (`@10k -> @100k`) | Exceptions | Bounded State |
| --- | ---: | --- | ---: | ---: | --- |
| Lua 5.4.6 | `9.64s` | `1376.3 -> 1376.3 -> 1376.3 KB` | **`+0.0 KB`** | `0` | `Exec 256/64/1`, `EI 0/0`, `DL rebuilt=9000` |
| LuaJIT 2.1 | `2.43s` | `2366.2 -> 2367.0 -> 2368.0 KB` | **`+1.7 KB`** | `0` | `Exec 256/64/1`, `EI 0/0`, `DL rebuilt=9000` |

## 5. `v0.3.0` Optimizations Added

- **Bounded 512-Slot Display-List Cache (`drawing/draw_engine.lua`):** Replays unchanged immediate-mode frames within `1 / updateFrequencyHz` with zero geometry/translation churn and zero flicker, reducing steady-state Lua 5.4 drawing mean by `-35.5%` to `-38.3%`.
- **16-Entry FIFO Trig Cache (`drawing/geometry.lua`):** Reuses unit circle/arc trig tables across frames via angle-addition rotation.
- **Pooled Scratch Buffers:** Reused across `EncounterIntelligence`, `ExecutionEngine`, `Presets.resolve()`, and `DrawEngine` (incl. single `on_error` closure and Raid member prioritization).
- **Zero `jit.off()` / `jit.opt` overrides** (ADR-008).
