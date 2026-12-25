# Performance Report — SylvanasHealingSuite `v0.2.0`

**Benchmark Harness:** `tests/benchmark.lua` (measures **Analytical Update** and **Rendering/Drawing** separately) & `tests/stress_phase2.lua` (`100,000`-tick 40p endurance)  
**Hardware:** Linux `6.18.65 x86_64`, `4` vCPUs (`Intel(R) Xeon(R) CPU @ 2.30GHz`)  
**Runtimes:** `Lua 5.4.6` and `LuaJIT 2.1.1703358377` (default JIT; **no `jit.off()`**, **no `jit.opt` overrides**)  
**Optimized Commit:** `2037a29` (`2026-12-25`) — see `docs/PERFORMANCE_COMPARISON.md` for side-by-side `v0.1.0-rc1` vs `v0.2.0` deltas.

> **Engineering Honesty Notice:** All measurements are exact offline VM benchmarks. Live Project Sylvanas client frame times were **NOT** executed and remain pending live validation.

## 1. Baseline-Parity Benchmark (`50` warmup / `300` measured / `2,000` endurance)

### Lua 5.4.6

| Size | Stage | median us (ms) | mean us (ms) | p95 us (ms) | p99 us (ms) | max us (ms) | raw dKB | gc retKB | Target | p95 Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| `5p` | analysis | `521.5` (`0.521`) | `526.4` (`0.526`) | `606.0` (`0.606`) | `728.1` (`0.728`) | `887.0` (`0.887`) | `366.3` | `59.3` | `<0.5 ms` | **FAIL** |
| `5p` | drawing | `490.0` (`0.490`) | `508.3` (`0.508`) | `676.0` (`0.676`) | `789.1` (`0.789`) | `870.0` (`0.870`) | `290.0` | `8.1` | decoupled | — |
| `20p` | analysis | `872.5` (`0.872`) | `896.7` (`0.897`) | `1076.1` (`1.076`) | `1306.5` (`1.307`) | `1423.0` (`1.423`) | `114.2` | `57.9` | `<1.0 ms` | **FAIL** |
| `20p` | drawing | `920.0` (`0.920`) | `984.2` (`0.984`) | `1651.7` (`1.652`) | `2006.4` (`2.006`) | `2103.0` (`2.103`) | `450.4` | `8.1` | decoupled | — |
| `40p` | analysis | `1316.5` (`1.316`) | `1341.4` (`1.341`) | `1513.4` (`1.513`) | `1682.2` (`1.682`) | `1944.0` (`1.944`) | `324.2` | `57.9` | `<2.0 ms` | **PASS** |
| `40p` | drawing | `1275.0` (`1.275`) | `1318.1` (`1.318`) | `1610.7` (`1.611`) | `1747.3` (`1.747`) | `2057.0` (`2.057`) | `531.5` | `8.1` | decoupled | — |

Endurance (`40p`, `2,000` ticks): `0` exceptions, `Bounds OK: true`, `t200=2354.3 -> t700=2915.6 -> t2000=3064.9 KB` (`steady=+149.4 KB`).

### LuaJIT 2.1.1703358377 (Default JIT)

| Size | Stage | median us (ms) | mean us (ms) | p95 us (ms) | p99 us (ms) | max us (ms) | raw dKB | gc retKB | Target | p95 Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| `5p` | analysis | `908.0` (`0.908`) | `1256.9` (`1.257`) | `3258.5` (`3.258`) | `4161.3` (`4.161`) | `5026.0` (`5.026`) | `3652.6` | `741.4` | `<0.5 ms` | **FAIL** |
| `5p` | drawing | `138.0` (`0.138`) | `255.5` (`0.255`) | `830.8` (`0.831`) | `1383.9` (`1.384`) | `2629.0` (`2.629`) | `1161.7` | `64.8` | decoupled | — |
| `20p` | analysis | `760.0` (`0.760`) | `1319.1` (`1.319`) | `3936.0` (`3.936`) | `6378.4` (`6.378`) | `10606.0` (`10.606`) | `1499.6` | `180.3` | `<1.0 ms` | **FAIL** |
| `20p` | drawing | `272.0` (`0.272`) | `409.8` (`0.410`) | `1234.8` (`1.235`) | `1999.0` (`1.999`) | `3055.0` (`3.055`) | `2.1` | `-908.2` | decoupled | — |
| `40p` | analysis | `670.5` (`0.671`) | `1289.1` (`1.289`) | `3881.9` (`3.882`) | `5812.7` (`5.813`) | `12355.0` (`12.355`) | `2228.5` | `-184.1` | `<2.0 ms` | **FAIL** (med `<1ms`) |
| `40p` | drawing | `275.5` (`0.275`) | `438.8` (`0.439`) | `1221.7` (`1.222`) | `2182.6` (`2.183`) | `3580.0` (`3.580`) | `1538.7` | `61.4` | decoupled | — |

Endurance (`40p`, `2,000` ticks): `0` exceptions, `Bounds OK: true`, `t200=3249.1 -> t700=3912.7 -> t2000=3913.8 KB` (`steady=+1.1 KB`).

## 2. Steady-State Benchmark (`500` warmup / `1,000` measured / `2,000` endurance)

- **Lua 5.4.6:** `5p` `med=571.0 / p95=740.0 us`; `20p` `med=914.5 / p95=1154.0 us`; `40p` `med=1374.0 / p95=1561.2 us` (**PASS**); Drawing p95 `602.0 / 1078.1 / 1492.0 us`; `gc retKB = 16.1 KB` flat across all 6 rows.
- **LuaJIT 2.1:** `5p` `med=1009.5 / p95=3433.6 us`; `20p` `med=776.5 / p95=4690.6 us`; `40p` `med=601.5 / p95=3675.2 us` (`med < 1.0 ms` stretch!); Drawing med `92.0 / 173.0 / 240.0 us` (p95 `506.0 / 908.2 / 1204.3 us`).

## 3. `100,000`-Tick 40p Endurance & Estimated CPU Utilization (`tests/stress_phase2.lua`)

| Runtime | CPU Time | min / med / mean (us) | p95 / p99 / max (us) | Spikes `>5ms` | CPU @ 10 Hz / 20 Hz | Exceptions |
| --- | ---: | --- | --- | ---: | --- | ---: |
| Lua 5.4.6 | `167.10s` | `1184.0 / 1298.0 / 1371.9` | `1846.0 / 2539.0 / 13960.0` | `42` | `1.37% / 2.74%` | `0` |
| LuaJIT 2.1 | `103.64s` | `221.0 / 503.0 / 918.0` | `3091.0 / 5472.0 / 22108.0` | `1324` | `0.92% / 1.84%` | `0` |

Bounded caches after `100,000` ticks: `_hp_trends=40/64`, `_talent_cache=1/16`, `_timers=2/64`, `_missing_since=0/64`, telemetry rings `snaps=600/600`, `recs=400/400`, `events=600/600`. Zero retained leak confirmed after freeing the harness's `samples_us` array (`Lua 5.4 15k`: `t10k=2965.7 -> t15k=2965.2 -> freed=2709.4 KB`).

## 4. Phase 2 Optimizations Applied (`0f2bb5e`, `2037a29`)

1. Split `engine/health_analysis.lua:analyze()` into 4 low-register functions (`ha_pass_hp`, `ha_pass_trends`, `ha_pass_dispels`, `ha_finalize`) eliminating register-coalescing aborts.
2. Added `RingBuffer:at()`, `advance_slot()`, `set_slot()` in `core/util.lua` and pooled `ManaModel` / `PredictionEngine` / `CooldownAnalysis` / `RecommendationEngine` / `Mistweaver` scratch buffers.
3. Replaced inner-loop `pcall`s with single optimistic batched `pcall` + safe per-item fallback in `group_state.lua`, `cooldown_analysis.lua`, `talents_mistweaver.lua`, and `mistweaver.lua`.
4. Replaced `pairs()` clearing with integer loops in `combat_state.lua` and `group_state.lua`.
5. Fast-pathed metatable-less plain tables in `drawing/geometry.lua` and `drawing/primitives.lua`, and cached `Palette` resolvers in `drawing/palette.lua` — driving LuaJIT `-jv` `ABORT=0` and `blacklisted=0`.
6. Guarded `combat.moving` and `combat.active_channel_spell_id` snapshot reuse with `pool ~= nil` so direct `Mistweaver.analyze()` calls still observe post-capture unit mutations.
7. Remaining LuaJIT `p95` tail is caused solely by Linux `6.18.65 x86_64` ASLR 32 KB `mcode` arena flushes (`mcode_fail=65`); standalone 5p analysis without flushes (`212` traces) runs in **`202 us` (`0.202 ms`)**.
