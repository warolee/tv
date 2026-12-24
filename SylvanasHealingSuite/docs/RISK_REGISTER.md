# Risk Register — SylvanasHealingSuite `v0.1.0-rc1`

| ID | Risk | Likelihood | Impact | Mitigation | Residual Status |
| --- | --- | --- | --- | --- | --- |
| `R-01` | `core.time` units differ in live Sylvanas (`ms` vs `s`) | Medium | High | Marked `pending_live_validation`; interval checks & aura normalizers guard ms/sec explicitly; live checklist verifies first | Open — Live Check |
| `R-02` | Live `common/enums.buff_type` integer values differ from mocks | Medium | Medium | Hardcoded `BUFF_TYPE_NAMES` removed (`[BUG-09]`); resolved strictly via `adapter:buff_types()` | Mitigated |
| `R-03` | Season 3 PTR (`12.2.0`) tuning changes or breaks mechanics | High | Medium | S2 Live is default; S3 PTR feature-flagged, `experimental = true`, purged on toggle off (`[BUG-17]`/`[BUG-19]`), `coeffOverrides` supported | Mitigated |
| `R-04` | LuaJIT trace thrashing (`[PERF-01]`) spikes frame time in 40p Raid | Medium | Medium | Decoupled `50 ms` / `33 ms` loops, primitive caps, Phase 2 trace-stability optimization planned | Open — Phase 2 |
| `R-05` | Missing/malformed APIs crash runtime or leave stale advice | Medium | High | `pcall` isolation on every boundary, fail-safe `RUNTIME_ERROR`/`SUITE_DISABLED`, 500-step adversarial fuzzing (`0` crashes) | Mitigated |
| `R-06` | Drawing error breaks healing recommendations | Low | High | Top-level `pcall` in `tick_draw()` + bounded `_recent_errors <= 64`; verified via fault injection tests | Mitigated |
| `R-07` | Memory leak during multi-hour raid nights | Low | High | All ring buffers & caches hard-capped (`64`/`16`/`128`/`480`/`600`); 2,000-tick endurance verified bounded | Mitigated |
| `R-08` | Unverified boss spell IDs cause false mechanic alerts | Medium | Medium | All unverified `spell_id`/`instance_id` left `nil`; timer-only alerts never fabricate world coords | Mitigated |
| `R-09` | Accidental cast execution violates manual-control boundary | Very Low | Critical | Zero cast APIs in adapter; static QA scan fails build on any executable `core.input.cast_*`; `manualControlOnly = true` enforced | Mitigated |
| `R-10` | Regression in stable `SylvanasDPSSuite v1.1.0` | Very Low | High | Isolated directory + branch; verified `git diff main -- SylvanasDPSSuite/` empty and `60/60 PASS` | Mitigated |
