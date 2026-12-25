# Risk Register — SylvanasHealingSuite `v0.2.0`

| ID | Risk | Likelihood | Impact | Mitigation | Residual Status |
| --- | --- | --- | --- | --- | --- |
| `R-01` | `core.time` units differ in live Sylvanas (`ms` vs `s`) | Medium | High | Marked `pending_live_validation`; interval checks & aura normalizers guard ms/sec explicitly; live checklist verifies first | Open — Live Check |
| `R-02` | Live `common/enums.buff_type` integer values differ from mocks | Medium | Medium | Hardcoded `BUFF_TYPE_NAMES` removed (`[BUG-09]`); resolved strictly via `adapter:buff_types()` | Mitigated |
| `R-03` | Season 3 PTR (`12.2.0`) tuning changes or breaks mechanics | High | Medium | S2 Live is default; S3 PTR feature-flagged, `experimental = true`, purged on toggle off (`[BUG-17]`/`[BUG-19]`), `coeffOverrides` supported | Mitigated |
| `R-04` | LuaJIT `mcode` arena flushes (`[PERF-01]`) spike frame time on some hosts | Low–Med | Medium | Code aborts/blacklists eliminated (`0`/`0`); `40p` median `0.503–0.671 ms`; decoupled `50 ms` / `33 ms` loops; verify live Windows VM behavior | Open — Live Check |
| `R-05` | Missing/malformed APIs crash runtime or leave stale advice | Low | High | `pcall` isolation on every boundary, fail-safe `RUNTIME_ERROR`/`SUITE_DISABLED`, `100,000`-step fuzzing on both runtimes (`0` exceptions) | Mitigated |
| `R-06` | Drawing error breaks healing recommendations | Low | High | Top-level `pcall` in `tick_draw()` + bounded `_recent_errors <= 64`; verified via fault injection tests | Mitigated |
| `R-07` | Memory leak during multi-hour raid nights | Very Low | High | All ring buffers & caches hard-capped; `100,000`-tick 40p endurance (`0` exceptions, `bounds_ok=true`) + post-`samples_us` heap check confirms `0 KB` leak | Mitigated |
| `R-08` | Unverified boss spell IDs cause false mechanic alerts | Low | Medium | All unverified `spell_id`/`instance_id` left `nil`; all 35 definitions verified `0` fabricated world coords | Mitigated |
| `R-09` | Accidental cast execution violates manual-control boundary | Very Low | Critical | Zero cast APIs in adapter; static QA scan fails build on any executable `core.input.cast_*`; `100,000` fuzz transitions `manual_violations=0` | Mitigated |
| `R-10` | Regression in stable `SylvanasDPSSuite v1.1.0` | Very Low | High | Isolated directory + branch; verified `git diff main -- SylvanasDPSSuite/` empty and `60/60 PASS` | Mitigated |
| `R-11` | Multi-Mistweaver raid inflates Renewing Mist coverage | Low | Medium | `find_owned_aura` excludes `is_mine == false` from personal coverage and reports `cohealer_count` separately (`[P2-BUG-06]`) | Mitigated |
| `R-12` | Out-of-range finite `drawing.opacity` in manually edited config | Low | Low | Runtime `Palette.resolve`/`Primitives.to_color` clamps `[0, 1]`; consider adding range bounds in `Config.validate_and_merge` (`CFG-RANGE-01`) | Accepted / Low |
