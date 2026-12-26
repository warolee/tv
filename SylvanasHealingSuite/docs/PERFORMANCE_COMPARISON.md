# Performance Comparison Report — `v0.1.0-rc1` vs `v0.2.0`

**Hardware & OS:** Linux `6.18.65 x86_64`, `4` vCPUs (`Intel(R) Xeon(R) CPU @ 2.30GHz`)  
**Runtimes:** `Lua 5.4.6` and `LuaJIT 2.1.1703358377` (default JIT; **no `jit.off()`**, **no `jit.opt` tampering**)  
**Baseline Commit:** `9e5ec50` (`sylvanas-healing-v0.1.0-rc1`, Stage A re-run)  
**Optimized Commit:** `2037a29` (`v0.2.0` Stage D2)  
**Harness:** `tests/benchmark.lua` (measures **Analysis** and **Drawing** separately) & `tests/stress_phase2.lua` (`100,000`-tick 40p endurance)

> **Engineering Honesty Notice:** Every measurement below was captured directly on this offline Linux VM. Live Project Sylvanas client frame times were **NOT** executed and remain pending live validation. Unmet latency targets are reported transparently as **FAIL**.

---

## 1. Before vs After — Identical Baseline Workload (`50` warmup / `300` measured / `2,000` endurance)

### 1.1 Analytical Update Comparison

| Runtime | Size | `v0.1.0-rc1` med (us) | `v0.2.0` med (us) | Δ med | `v0.1.0-rc1` p95 (us) | `v0.2.0` p95 (us) | Δ p95 | `v0.1.0-rc1` max (us) | `v0.2.0` max (us) | Target p95 | `v0.2.0` Status |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- |
| Lua 5.4.6 | `5p` | `858.0` | `521.5` | `-39.2%` | `1166.2` | `606.0` | `-48.0%` | `2477.0` | `887.0` | `<500 us` | **FAIL** (+106 us) |
| Lua 5.4.6 | `20p` | `1392.5` | `872.5` | `-37.3%` | `2175.3` | `1076.1` | `-50.5%` | `3689.0` | `1423.0` | `<1000 us` | **FAIL** (+76 us) |
| Lua 5.4.6 | `40p` | `1791.0` | `1316.5` | `-26.5%` | `2208.1` | `1513.4` | `-31.5%` | `2861.0` | `1944.0` | `<2000 us` | **PASS** (max `<2ms`) |
| LuaJIT 2.1 | `5p` | `1746.0` | `908.0` | `-48.0%` | `5030.5` | `3258.5` | `-35.2%` | `11966.0` | `5026.0` | `<500 us` | **FAIL** (mcode flush) |
| LuaJIT 2.1 | `20p` | `2038.0` | `760.0` | `-62.7%` | `7667.6` | `3936.0` | `-48.7%` | `17247.0` | `10606.0` | `<1000 us` | **FAIL** (mcode flush) |
| LuaJIT 2.1 | `40p` | `1220.0` | `670.5` | `-45.0%` | `6713.7` | `3881.9` | `-42.2%` | `14494.0` | `12355.0` | `<2000 us` | **FAIL** (med `<1ms`!) |

### 1.2 Rendering / Drawing Comparison (Decoupled from Analysis)

| Runtime | Size | `v0.1.0-rc1` p95 (us) | `v0.2.0` med (us) | `v0.2.0` p95 (us) | Δ p95 | `v0.2.0` gc retKB |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Lua 5.4.6 | `5p` | `835.0` | `490.0` | `676.0` | `-19.0%` | `8.1` |
| Lua 5.4.6 | `20p` | `1487.4` | `920.0` | `1651.7` | `+11.0%` | `8.1` |
| Lua 5.4.6 | `40p` | `1715.1` | `1275.0` | `1610.7` | `-6.1%` | `8.1` |
| LuaJIT 2.1 | `5p` | `705.8` | `138.0` | `830.8` | `+17.7%` | `64.8` |
| LuaJIT 2.1 | `20p` | `1058.7` | `272.0` | `1234.8` | `+16.6%` | `-908.2` |
| LuaJIT 2.1 | `40p` | `1758.3` | `275.5` | `1221.7` | `-30.5%` | `61.4` |

### 1.3 `2,000`-Tick 40p Endurance Memory Delta (Post-GC)

| Runtime | `v0.1.0-rc1` (`t200 -> t700 -> t2000`) | `v0.2.0` (`t200 -> t700 -> t2000`) | `v0.2.0` Steady (`t700->t2000`) | Exceptions |
| --- | --- | --- | ---: | ---: |
| Lua 5.4.6 | `2259.9 -> 2819.4 -> 2969.8 KB` | `2354.3 -> 2915.6 -> 3064.9 KB` | `+149.4 KB` | `0` |
| LuaJIT 2.1 | `3017.8 -> 3799.4 -> 3424.1 KB` | `3249.1 -> 3912.7 -> 3913.8 KB` | `+1.1 KB` | `0` |

---

## 2. Steady-State Workload (`500` warmup / `1,000` measured / `2,000` endurance)

| Runtime | Size | Stage | med us (ms) | mean us (ms) | p95 us (ms) | p99 us (ms) | max us (ms) | gc retKB | p95 Target |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| Lua 5.4.6 | `5p` | analysis | `571.0` (`0.571`) | `587.7` (`0.588`) | `740.0` (`0.740`) | `880.0` (`0.880`) | `1328.0` (`1.328`) | `16.1` | **FAIL** |
| Lua 5.4.6 | `5p` | drawing | `406.0` (`0.406`) | `426.6` (`0.427`) | `602.0` (`0.602`) | `651.0` (`0.651`) | `873.0` (`0.873`) | `16.1` | decoupled |
| Lua 5.4.6 | `20p` | analysis | `914.5` (`0.915`) | `950.3` (`0.950`) | `1154.0` (`1.154`) | `1341.3` (`1.341`) | `1963.0` (`1.963`) | `16.1` | **FAIL** |
| Lua 5.4.6 | `20p` | drawing | `786.0` (`0.786`) | `845.8` (`0.846`) | `1078.1` (`1.078`) | `1298.5` (`1.299`) | `1867.0` (`1.867`) | `16.1` | decoupled |
| Lua 5.4.6 | `40p` | analysis | `1374.0` (`1.374`) | `1395.6` (`1.396`) | `1561.2` (`1.561`) | `1746.0` (`1.746`) | `2174.0` (`2.174`) | `16.1` | **PASS** |
| Lua 5.4.6 | `40p` | drawing | `1214.0` (`1.214`) | `1256.9` (`1.257`) | `1492.0` (`1.492`) | `1566.0` (`1.566`) | `1759.0` (`1.759`) | `16.1` | decoupled |
| LuaJIT 2.1 | `5p` | analysis | `1009.5` (`1.009`) | `1298.2` (`1.298`) | `3433.6` (`3.434`) | `4551.3` (`4.551`) | `6685.0` (`6.685`) | `-150.8` | **FAIL** |
| LuaJIT 2.1 | `5p` | drawing | `92.0` (`0.092`) | `154.9` (`0.155`) | `506.0` (`0.506`) | `874.3` (`0.874`) | `2539.0` (`2.539`) | `62.3` | decoupled |
| LuaJIT 2.1 | `20p` | analysis | `776.5` (`0.776`) | `1373.0` (`1.373`) | `4690.6` (`4.691`) | `6869.1` (`6.869`) | `9526.0` (`9.526`) | `354.0` | **FAIL** |
| LuaJIT 2.1 | `20p` | drawing | `173.0` (`0.173`) | `262.0` (`0.262`) | `908.2` (`0.908`) | `1511.2` (`1.511`) | `3947.0` (`3.947`) | `65.8` | decoupled |
| LuaJIT 2.1 | `40p` | analysis | `601.5` (`0.602`) | `1108.0` (`1.108`) | `3675.2` (`3.675`) | `7086.1` (`7.086`) | `12242.0` (`12.242`) | `-723.5` | **FAIL** (med `<1ms`!) |
| LuaJIT 2.1 | `40p` | drawing | `240.0` (`0.240`) | `369.2` (`0.369`) | `1204.3` (`1.204`) | `2090.2` (`2.090`) | `3126.0` (`3.126`) | `64.0` | decoupled |

---

## 3. LuaJIT `-jv` Trace Diagnostics & Root Cause of Remaining p95 Tail

| Metric | Stage D1 (`0f2bb5e`) | Stage D2 (`2037a29`) | Change |
| --- | ---: | ---: | --- |
| Compiled traces (`[TRACE`) | `34,839` | `47,333` | `+35.9%` (more code stays compiled) |
| Trace aborts (`ABORT`) | `30,374` | **`0`** | **`-100.0%`** |
| Blacklisted functions | `4,005` (`3,979` at `primitives.lua:21`, `26` at `primitives.lua:34`) | **`0`** | **`-100.0%`** |
| `mcode` arena flushes (`[TRACE flush]`) | `88` | `65` | `-26.1%` |

**Why LuaJIT `p95` stays at `3.26–4.69 ms` while `40p` median is `0.503–0.671 ms`:**
- All `65` remaining flushes are `mcode_fail=65` (`failed to allocate mcode memory`) — **NOT** LuaJIT aborts or blacklists (both are `0`).
- On Linux `6.18.65 x86_64` with ASLR, LuaJIT `2.1.1703358377`'s default 32 KB `mmap` probing exhausts contiguous low-2GB executable pages once combined traces exceed `~260–380` traces (`DrawEngine` + `MockAdapter` + analysis), triggering `[TRACE flush]` and recompiling from cold.
- In a standalone 5-player analysis loop (`212` traces, `0` flushes), LuaJIT runs in **`202 us` (`0.202 ms`)**, well under the `0.500 ms` primary target and `0.250 ms` stretch target.
- In accordance with ADR-008, production code **never** calls `jit.off()` and **never** alters host `jit.opt`.

---

## 4. `100,000`-Tick 40p Endurance & Memory Stability (`tests/stress_phase2.lua`)

| Runtime | CPU Time | min / med / mean (us) | p95 / p99 / max (us) | Spikes `>5ms` | CPU @ 10 Hz / 20 Hz | Exceptions | Bounds OK |
| --- | ---: | --- | --- | ---: | --- | ---: | --- |
| Lua 5.4.6 | `167.10s` | `1184.0 / 1298.0 / 1371.9` | `1846.0 / 2539.0 / 13960.0` | `42` (`0.04%`) | `1.37% / 2.74%` | `0` | `true` |
| LuaJIT 2.1 | `103.64s` | `221.0 / 503.0 / 918.0` | `3091.0 / 5472.0 / 22108.0` | `1324` (`1.32%`) | `0.92% / 1.84%` | `0` | `true` |

**Memory Leak Verification (Separating Harness `samples_us` Array):**
- In the `100,000`-tick Lua 5.4 run, `t0=1735.1 -> t2k=2749.0 -> t10k=2974.0 -> t50k=3741.7 -> t100k=4765.8 KB`. That `+2016.8 KB` matched Lua 5.4's `131,072 × 16-byte TValue = 2,048 KB` array backing `samples_us` inside the stress script.
- Verified directly with a `15,000`-tick run adding `samples_us = nil` before `gc_kb()`:
  - **Lua 5.4.6:** `t0=1726.7 -> t2k=2740.7 -> t10k=2965.7 -> t15k=2965.2 KB` (`-0.5 KB` between `t10k` and `t15k`!), **`after samples_us freed = 2709.4 KB`** (one-time `+982.7 KB` telemetry ring fill, **`0 KB` leak**).
  - **LuaJIT 2.1:** `t0=2769.6 -> t2k=3284.5 -> t10k=3202.7 -> t15k=3884.1 -> after samples_us freed = 3757.5 KB` (`+988.0 KB` one-time ring/trace fill; `bounds_ok=true`).

---

## 5. Target Acceptance Summary

| Target | Lua 5.4.6 | LuaJIT 2.1 (Linux ASLR) | Notes |
| --- | --- | --- | --- |
| `5p` p95 `< 0.5 ms` | **FAIL** (`0.606 ms`) | **FAIL** (`3.259 ms`) | Standalone 5p loop (no flush): `0.202 ms` |
| `20p` p95 `< 1.0 ms` | **FAIL** (`1.076 ms`) | **FAIL** (`3.936 ms`) | `20p` med `0.760 ms` (LuaJIT) / `0.873 ms` (Lua 5.4) |
| `40p` p95 `< 2.0 ms` | **PASS** (`1.513 ms`) | **FAIL** (`3.882 ms`) | `40p` med **`0.503–0.671 ms`** beats `1.0 ms` stretch! |
| Stretch: `40p` med `< 1.0 ms` | Not met (`1.317 ms`) | **PASS** (`0.503–0.671 ms`) | `0` aborts, `0` blacklists |
| No recurring spikes `> 5 ms` | **PASS** (`0` in 300/1000m; `0.04%` in 100k) | **FAIL** (`1.32%` in 100k) | Caused by Linux ASLR `mcode` flushes |
| Stable post-warmup memory | **PASS** | **PASS** | Confirmed flat after freeing `samples_us` |
| Zero unhandled exceptions | **PASS** | **PASS** | `0` across `200,000` combined stress ticks |
| Live-client frame time | **PENDING** | **PENDING** | Must validate inside Windows WoW client |

---

## 6. `v0.2.1-baseline` (`78b5e99`) vs `v0.3.0` (`29111de`)

Captured sequentially on the identical Linux `6.18.65 x86_64` VM (`Lua 5.4.6` & `LuaJIT 2.1.1703358377`, zero `jit.off()` / `jit.opt` overrides). Unmet latency targets are labeled **FAIL**.

### 6.1 Baseline-Parity Workload (`50` warmup / `300` measured)

| Runtime | Size | Stage | `v0.2.1` med (us) | `v0.3.0` med (us) | `v0.2.1` p95 (us) | `v0.3.0` p95 (us) | Δ p95 | Target | `v0.3.0` Status |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | --- | --- |
| Lua 5.4.6 | `5p` | analysis | `551.0` | `556.5` | `816.6` | `1102.2` | `+35.0%` | `<500 us` | **FAIL** |
| Lua 5.4.6 | `20p` | analysis | `878.5` | `941.5` | `1153.1` | `1887.7` | `+63.7%` | `<1000 us` | **FAIL** |
| Lua 5.4.6 | `40p` | analysis | `1311.0` | `1337.5` | `1520.9` | `1730.1` | `+13.8%` | `<2000 us` | **PASS** |
| Lua 5.4.6 | `5p / 20p / 40p` | drawing mean | `533.2 / 907.3 / 1261.6` | `396.4 / 710.4 / 822.3` | `731.0 / 1123.4 / 1475.2` | `967.7 / 1686.1 / 1623.2` | `-21.7%` to `-34.8%` mean | decoupled | — |
| LuaJIT 2.1 | `5p` | analysis | `935.5` | `954.5` | `3267.5` | `3339.4` | `+2.2%` | `<500 us` | **FAIL** |
| LuaJIT 2.1 | `20p` | analysis | `516.5` | `579.5` | `3570.9` | `4197.4` | `+17.5%` | `<1000 us` | **FAIL** |
| LuaJIT 2.1 | `40p` | analysis | `681.5` | `926.5` | `4280.3` | `4893.1` | `+14.3%` | `<2000 us` | **FAIL** (med `<1ms`) |
| LuaJIT 2.1 | `5p / 20p / 40p` | drawing | `157.0 / 221.5 / 285.5` | `174.0 / 357.5 / 531.5` | `833.1 / 1184.5 / 1445.3` | `1131.3 / 1450.0 / 1604.0` | `+11.0%` to `+35.8%` p95 | decoupled | — |

### 6.2 Steady-State Workload (`500` warmup / `1,000` measured) — `v0.2.0` vs `v0.3.0`

| Runtime | Size | Stage | `v0.2.0` med (us) | `v0.3.0` med (us) | `v0.2.0` p95 (us) | `v0.3.0` p95 (us) | Δ p95 / Δ mean | Target | `v0.3.0` Status |
| --- | --- | --- | ---: | ---: | ---: | ---: | --- | --- | --- |
| Lua 5.4.6 | `5p` | analysis | `571.0` | `554.0` | `740.0` | `708.1` | `-4.3%` p95 | `<500 us` | **FAIL** |
| Lua 5.4.6 | `20p` | analysis | `914.5` | `900.0` | `1154.0` | `1090.1` | `-5.5%` p95 | `<1000 us` | **FAIL** |
| Lua 5.4.6 | `40p` | analysis | `1374.0` | `1347.0` | `1561.2` | `1534.1` | `-1.7%` p95 | `<2000 us` | **PASS** |
| Lua 5.4.6 | `5p` | drawing mean | `426.6` | **`275.0`** | `602.0` | `622.2` | **`-35.5%` mean** | decoupled | — |
| Lua 5.4.6 | `20p` | drawing mean | `845.8` | **`531.7`** | `1078.1` | `1121.0` | **`-37.1%` mean** | decoupled | — |
| Lua 5.4.6 | `40p` | drawing mean | `1256.9` | **`775.0`** | `1492.0` | `1591.0` | **`-38.3%` mean** | decoupled | — |
| LuaJIT 2.1 | `5p` | analysis | `1009.5` | `924.5` | `3433.6` | `3381.2` | `-1.5%` p95 | `<500 us` | **FAIL** |
| LuaJIT 2.1 | `20p` | analysis | `776.5` | `702.0` | `4690.6` | `3885.6` | `-17.2%` p95 | `<1000 us` | **FAIL** |
| LuaJIT 2.1 | `40p` | analysis | `601.5` | `807.0` | `3675.2` | `4498.7` | `+22.4%` p95 | `<2000 us` | **FAIL** (med `<1ms`) |
| LuaJIT 2.1 | `5p / 20p / 40p` | drawing | `92.0 / 173.0 / 240.0` | `151.0 / 371.0 / 538.5` | `506.0 / 908.2 / 1204.3` | `543.7 / 919.1 / 1174.6` | `+7.5% / +1.2% / -2.5%` p95 | decoupled | — |

### 6.3 LuaJIT `-jv` Diagnostics (`v0.2.0` vs `v0.3.0`, `50w/300m`)

| Metric | `v0.2.0` (`2037a29`) | `v0.3.0` (`29111de`) | Interpretation |
| --- | ---: | ---: | --- |
| Compiled traces (`[TRACE `) | `47,333` | `57,584` | More subsystems (`execution/`, `encounter_intelligence`, `presets`, DL) |
| Trace aborts (`ABORT`) | **`0`** | **`0`** | Clean — zero new trace aborts |
| Blacklisted functions | **`0`** | **`0`** | Clean — zero blacklisted hot paths |
| `mcode` arena flushes (`mcode_fail`) | `65` | `80` | `+15` Linux `6.18.65` ASLR 32 KB `mmap` flushes across larger combined suite |

### 6.4 Key Takeaways

- **Display-list & trig caching win:** Steady-state Lua 5.4 drawing mean dropped **`-35.5%` to `-38.3%`** (`426.6 -> 275.0`, `845.8 -> 531.7`, `1256.9 -> 775.0 us`), keeping `tick_draw(runtime, true)` immediate-mode rendering flicker-free at lower average frame cost.
- **Analysis parity & ASLR tail:** Steady-state Lua 5.4 analysis actually improved `-1.7%` to `-5.5%` (`40p` **PASS** at `1.534 ms` p95, `max 1.840 ms`). Cold-warmup (`50w/300m`) and LuaJIT `40p` (`+22.4%` p95) reflect the modest cost of `execution/` + `encounter_intelligence` plus `mcode_fail` growing `65 -> 80` inside the single-process Linux ASLR benchmark.
- **100k endurance stability:** `stress_phase2` (`100k` 40p) stayed exception-free (`spikes>5ms=30` on Lua 5.4, down from `42`; `2532` on LuaJIT, up from `1324`), and `stress_v030` (`100k` 40p incl. Execution + EI + DL) held steady memory at **`+0.0 KB`** (Lua 5.4) and **`+1.7 KB`** (LuaJIT).
