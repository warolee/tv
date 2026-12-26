# Roadmap — SylvanasHealingSuite

## Phase 1 — Mistweaver Monk & Encounter Visualization (`v0.1.0-rc1`) — **COMPLETE (Offline)**

- [x] Standalone plugin architecture & Healing Contract v3 (`core/spec_registry.lua`).
- [x] API capability catalog (`111` entries in `v0.1.0-rc1` baseline; later `113` in `v0.2.1`, `113 + 22 = 135` in `v0.3.0`) & read-only `APIAdapter` (`58` methods, zero cast APIs).
- [x] Specialization-independent 8-module healing engine (`engine/*`).
- [x] Mistweaver Monk dual-season implementation (`12.1.7.71586 Live` default + `12.2.0.71601 PTR` feature-flagged).
- [x] Mythic+ (`5p`) and Raid (up to `40p`) analytical profiles + `EnvironmentDetector`.
- [x] Encounter drawing engine (11 primitives, 5 colorblind presets, 18 S2 + 17 S3 PTR encounters, fault isolation).
- [x] Astro Custom UI (7 tabs, 13 panels, compact/expanded HUD, health badges).
- [x] Bounded telemetry (10 s death lookback, JSON/CSV/HTML), pure-data deterministic replay shim, 14-metric comparison.
- [x] Phase 1 adversarial audit (`171/171 PASS` on Lua 5.4.6 & LuaJIT 2.1, `20/20` `[BUG-01]`–`[BUG-20]` fixed).

## Phase 2 — Independent Adversarial Audit, Optimization & Validation (`v0.2.0` / `v0.2.1`) — **COMPLETE (Offline)**

- [x] Stage A: Preserved baseline (`sylvanas-healing-v0.1.0-rc1` @ `9e5ec50`), re-verified `171/171` + `60/60` DPS, recorded baseline benchmarks.
- [x] Stage B (`c287a88`): Produced `docs/INDEPENDENT_AUDIT_REPORT.md` (15 findings) prior to any production `.lua` edits.
- [x] Stage C1 (`fa772f9`) & C2 (`67e269a`): Remediated `[P2-BUG-01]`–`[P2-BUG-13]` & `[P2-INFO-01]`, SimC `12.1.7`/`12.2.0` alignment, 7-status API catalog (`verified_live = 0`), Panel 9 read-only diagnostics, lifecycle cleanup, and `test_phase2_audit.lua`.
- [x] Stage D (`0f2bb5e`, `2037a29`): Eliminated LuaJIT trace aborts (`30,374 -> 0`) and blacklists (`4,005 -> 0`); reduced Lua 5.4 p95 by `-31.5%` to `-50.5%` (`40p PASS`) and LuaJIT p95 by `-35.2%` to `-48.7%` (`40p med 0.503–0.671 ms`), zero `jit.off()`.
- [x] Stage E (`d38fcd6`): Added `74` Phase 2 scenario tests (`258/258 PASS` on Lua 5.4.6 & LuaJIT 2.1) + `tests/stress_phase2.lua`.
- [x] `v0.2.1` (`ca39e10`, `47c2cad`, `78b5e99`, tagged `sylvanas-healing-v0.2.1-baseline`): Added `ExBoss` & `ExwindTools` optional bridges (`111 -> 113` read-only entries, `262/262 PASS`), guarded live sandbox `os == nil`/`package.loaded`, and fixed immediate-mode drawing flicker.

## Phase 3 — Healing Execution & Encounter Intelligence (`v0.3.0`) — **COMPLETE (Offline)**

- [x] Opt-in `execution/` engine (`b1ec656`, `2960b8d`): 22-entry execution API catalog (`113 + 22 = 135` total, `verified_live = 0`), `manual`/`simulated`/`live` backends, 12 safety gates, pause/keybind/`on_legit_spell_cast` override, Midnight `12.0` secret-value guards, zero Blizzard protected APIs.
- [x] Unified `engine/encounter_intelligence.lua` (`f3a347c`): cross-source reliability, `1.5s` dedupe/corroboration, confirmation status, reschedule/cancel tracking, `periodic_damage`, M+ boss/trash split, Raid prioritization, `30s` cooldown planner, Mistweaver `execution_meta`.
- [x] Adaptive Visualization (`1f8502f`): 17 overlays + Developer overlay, `drawing/presets.lua` (7 presets), 4 new palette roles + non-mutating `colorOverrides`, 16-entry FIFO trig cache, anti-fabrication downgrade, 512-slot display-list cache.
- [x] UI, Telemetry & Replay (`74ce082`, `2960b8d`): Tab 1 execution/preset sync, Control Panel pause toggle, HUD `MANUAL`/`SIM`/`LIVE` + `|PAUSED`/`|OVR`, bounded execution/encounter telemetry, deterministic `Replay.replay_with_execution()`.
- [x] Expanded QA (`29111de`): **`362/362 PASS`** on Lua 5.4.6 & LuaJIT 2.1 (`60/60` DPS untouched), `tests/stress_v030.lua` + `tests/stress_phase2.lua`, 5 new docs + full release documentation.

## Phase 4 — Live-Client Validation, Calibration & Additional Healer Specs (`v0.4.0+`) — **NEXT**

- [ ] Execute `docs/LIVE_VALIDATION_CHECKLIST.md` inside live WoW Midnight `12.1.7` and `12.2.0 PTR` clients; promote confirmed APIs across all `135` entries from `pending_live_validation`/`verified_offline` to `verified_live`.
- [ ] Validate live execution transports (`spell_queue`, `izi_sdk`, `core.input.cast_*`, `cancel_spells`) and `issecretvalue()` taint behavior.
- [ ] Measure Windows Project Sylvanas LuaJIT `mcode` latency (`p95` across `5p/20p/40p` without Linux ASLR 32 KB `mmap` flushes).
- [ ] Capture verified live boss `spell_id` and `instance_id` values across all 35 encounters.
- [ ] Calibrate prediction damping and Mistweaver heuristics against live Warcraft Logs exports (`Enveloping Mist`, `Mana Tea 0.0288 vs 0.0300`, `Resplendent Mist`).
- [ ] Add **Restoration Shaman** (`specs/shaman/`) and **Holy Paladin** (`specs/paladin/`) using Healing Contract v3 + `execution_meta` without modifying core/engine/execution.
- [ ] Optionally enforce numeric range checks on `Config.validate_and_merge` (`CFG-RANGE-01`).
- [ ] Promote confirmed Season 3 (`12.2.0`) definitions to default active upon Blizzard Season 3 live launch.
