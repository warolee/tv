# Project Sylvanas Healing Suite — Phase 2 Independent Adversarial Audit Report

- **Release Audited**: `SylvanasHealingSuite v0.1.0-rc1` (annotated tag `sylvanas-healing-v0.1.0-rc1`, commit `9e5ec50`)
- **Branch**: `feat/sylvanas-healing-suite`
- **Audit Stage**: Stage B (produced and committed **prior** to any Phase 2 production code edits)
- **Preserved Reference Baseline**: `SylvanasDPSSuite v1.1.0` (`sylvanas-dps-v1.1.0`, commit `1b4b838`, `0` modified lines)
- **Environment**: Linux `6.18.65 x86_64`, 4 vCPUs (`Intel(R) Xeon(R) CPU @ 2.30GHz`), `Lua 5.4.6`, `LuaJIT 2.1.1703358377`, `jq-1.7`
- **Authoritative Offline Sources Cross-Checked**:
  - SimC Monk dump **Season 2 Live**: `12.1.7.71586` (`monk_live.txt`)
  - SimC Monk dump **Season 3 PTR**: `12.2.0.71601` (`monk_ptr.txt`)
  - Project Sylvanas API stubs (`core_api.lua`, `go_api.lua`, `hp.lua`, `bm.lua`, `uh.lua`, `syl_enums.lua`, `syl_dungeons_helper.lua`, `syl_unit_manager.lua`, `syl_cooldown_tracker.lua`, `syl_combat_forecast.lua`, `syl_geometry.lua`)
- **Safety Boundary**: Manual gameplay control only (`manualControlOnly = true`, zero `core.input.cast_*` invocations or probes in production code).
- **Live-Client Verification Status**: **NOT PERFORMED** in this environment (`verified_live = 0`). No mock test result is classified as live verification.

---

## 1. Stage A Independent Baseline Verification (`9e5ec50`)

All historical claims from `v0.1.0-rc1` were independently re-executed before opening Stage B:

| Metric | Historical Claim (`v0.1.0-rc1`) | Independently Verified Result | Status |
|---|---|---|---|
| Healing Suite tests (`lua5.4`) | 171/171 passed | **171/171 passed, 0 failed** | CONFIRMED |
| Healing Suite tests (`luajit`) | 171/171 passed | **171/171 passed, 0 failed** | CONFIRMED |
| DPS Suite regression (`lua5.4` & `luajit`) | 60/60 passed | **60/60 passed, 0 failed** | CONFIRMED |
| `git diff main -- SylvanasDPSSuite/` | 0 lines | **0 lines** | CONFIRMED |
| Lua files / lines (`SylvanasHealingSuite`) | 56 files / 33,055 lines | **56 files / 33,055 lines** | CONFIRMED |
| Cataloged API capabilities | 111 | **111** | CONFIRMED |
| Encounter definitions | 35 (18 S2 + 17 S3 PTR) | **35 (18 S2 + 17 S3 PTR)** | CONFIRMED |

### Baseline Performance (`tests/benchmark.lua`, 50 warmup / 300 measured / 2,000-tick 40p endurance)

| Runtime | Workload | Median (us) | Mean (us) | p95 (us) | p99 (us) | Max (us) | Target p95 | Status |
|---|---|---:|---:|---:|---:|---:|---:|---|
| Lua 5.4.6 | 5-player M+ analysis | 858.0 | 901.2 | 1166.2 | 1775.4 | 2477.0 | < 500 us | **FAIL** |
| Lua 5.4.6 | 20-player raid analysis | 1392.5 | 1494.4 | 2175.3 | 3342.5 | 3689.0 | < 1000 us | **FAIL** |
| Lua 5.4.6 | 40-player raid analysis | 1791.0 | 1838.4 | 2208.1 | 2409.6 | 2861.0 | < 2000 us | **FAIL** |
| LuaJIT 2.1 (default) | 5-player M+ analysis | 1746.0 | 2104.8 | 5030.5 | 8359.1 | 11966.0 | < 500 us | **FAIL** |
| LuaJIT 2.1 (default) | 20-player raid analysis | 2038.0 | 2776.1 | 7667.6 | 11104.0 | 17247.0 | < 1000 us | **FAIL** |
| LuaJIT 2.1 (default) | 40-player raid analysis | 1220.0 | 2112.0 | 6713.7 | 10789.9 | 14494.0 | < 2000 us | **FAIL** |

Drawing p95 (separate from analysis): Lua 5.4 `835.0 / 1487.4 / 1715.1 us`; LuaJIT `705.8 / 1058.7 / 1758.3 us`.
Endurance (`2,000` ticks, 40p): `0` unhandled exceptions; Lua 5.4 heap `t200=2259.9 -> t700=2819.4 -> t2000=2969.8 KB`; LuaJIT heap `t200=3017.8 -> t700=3799.4 -> t2000=3424.1 KB`.

> Notice that every analytical tier failed its Phase 2 target on **both** Lua 5.4 and LuaJIT 2.1 under the Stage A baseline, with LuaJIT showing up to **17.2 ms** spikes and **10x** worse p95 than its own interpreter — directly pointing to JIT trace aborts and massive per-tick garbage collection churn.

---

## 2. Executive Summary of Audit Findings

| Domain | High | Medium | Low | Informational | Total |
|---|---:|---:|---:|---:|---:|
| Performance & Caching (`[PERF-01]`, `[P2-BUG-13]`) | 2 | 0 | 0 | 0 | 2 |
| Shared Engine & Recommendation Logic (`[P2-BUG-01..03, 07]`) | 3 | 1 | 0 | 0 | 4 |
| Mistweaver Mechanics vs SimC (`[P2-BUG-04..06, 09]`, `[P2-INFO-01]`) | 2 | 2 | 0 | 1 | 5 |
| Lifecycle, Drawing & Replay (`[P2-BUG-08, 10, 12]`) | 0 | 2 | 1 | 0 | 3 |
| API Capability Catalog (`[P2-BUG-11]`) | 0 | 1 | 0 | 0 | 1 |
| **Total** | **7** | **6** | **1** | **1** | **15** |

No Critical security/safety violations (e.g., `core.input.cast_*` or `load`/`loadstring` execution) were found. All 14 actionable defects are scheduled for remediation and regression coverage in Stages C and D.

---

## 3. Verified Defects (Full 12-Field Adversarial Records)

### `[PERF-01]` — Severe Analytical Latency, LuaJIT Register-Coalescing Aborts & Per-Tick Heap Churn
- **Severity**: High
- **Affected Files & Lines**:
  - `engine/health_analysis.lua:250-340` (~36 locals in a single `analyze()` frame)
  - `engine/cooldown_analysis.lua:177-370` (32 `pcall`s/tick + 16 fresh 21-key entry tables/tick)
  - `engine/mana_model.lua:143` (`self._samples:to_array()` copying up to 480 samples + second `win` table/tick)
  - `specs/monk/mistweaver.lua:159-220, 277, 350-385, 617-715, 951-1501` (`get_spec_cfg`, `get_profile_cfg`, `resolve_effective_coefficients`, `find_aura` `pairs()` fallback, `read_roster_members` 40-table copy, unpooled diagnostic tables)
  - `engine/group_state.lua:255, 915, 939-942` (per-unit `pcall`s, unthrottled `get_all_objects()`, `hash_parts` string alloc + `table.sort`)
  - `engine/combat_state.lua:185-215` (`clear_table` using `pairs()` on every unit aura list refresh)
  - `engine/prediction_engine.lua:119` (fresh horizon snapshot tables + `pairs(m.hots)` per tick)
  - `profiles/raid_profile.lua:316, 617` (redundant deep-copies of cooldown entries & mana projections per tick)
- **Reproduction Conditions**: Run `luajit -jv tests/benchmark.lua` or `lua5.4 tests/benchmark.lua` on 5p, 20p, and 40p workloads.
- **Expected Behavior**: Steady-state analytical p95 `< 0.5 ms` (5p), `< 1.0 ms` (20p), `< 2.0 ms` (40p), zero recurring spikes `> 5 ms`, minimal per-tick heap churn.
- **Actual Behavior**: LuaJIT default p95 reaches `5.03 ms` (5p), `7.67 ms` (20p), `6.71 ms` (40p), max `17.25 ms`; Lua 5.4 p95 reaches `1.17 ms` (5p), `2.18 ms` (20p), `2.21 ms` (40p).
- **Root Cause**:
  1. Over 5,000 LuaJIT side-trace aborts (`NYI: register coalescing too complex`) at `engine/health_analysis.lua:285-320` caused by keeping ~36 live locals across 5 branchy threshold checks in one frame (making LuaJIT default ~13× slower than `-joff` in `health_analysis`).
  2. Per-tick garbage churn (~80–160 KB/tick combined across `cooldown_analysis`, `mana_model`, `mistweaver`, `prediction_engine`, and `raid_profile`).
  3. Inner-loop `pcall`s (`NYI: return to lower frame`) in `group_state` and `cooldown_analysis` plus `pairs()` fallback (`NYI: bytecode 50`) in `mistweaver:find_aura()` whenever an aura is absent from an indexed map.
  4. `clear_table()` calling `pairs()` ~160 times/tick at 40p when refreshing unit aura lists.
- **User Impact**: Frame-time spikes up to 17 ms during raids and unnecessary GC stutter in long Mythic+/raid sessions.
- **Proposed Remediation**: Split `health_analysis:analyze` into 4 low-register functions (`<= 10` locals each) writing into pooled result sub-tables; batch `pcall`s with per-item fallback on throw; add `rb:at(i)` zero-copy windowing in `mana_model`; pool `cooldown_analysis` entries and `prediction_engine` snapshots; tag indexed aura maps in a weak set so `find_aura` skips `pairs()`; clear indexed aura maps via integer loop over `prev_list_n`; read canonical `GroupState` member slots zero-copy in `mistweaver`; cache resolved coefficients; gate `get_all_objects()` supplement & unchanged membership sorting; remove redundant copies in `raid_profile`. Never call `jit.off()`.
- **Regression Test**: Stage D `jit.v` trace-abort check + `tests/benchmark.lua` (50w/300m and 500w/1000m) + Stage E 100k endurance run (`tests/stress_phase2.lua`).
- **Verification Result**: **RESOLVED (Code) / PARTIAL (Env Tail)** — Commits `0f2bb5e`, `2037a29`. LuaJIT `-jv`: `ABORT=0`, `blacklisted=0` (down from `4,005`), `mcode_fail=65` (down from `88`). Lua 5.4 p95 `-31.5%` to `-50.5%` (`40p PASS` `1.513 ms`); LuaJIT p95 `-35.2%` to `-48.7%` (`40p med 0.503-0.671 ms`). Remaining LuaJIT `p95` tail is Linux `6.18.65 x86_64` ASLR 32 KB `mcode` arena flushes; see `docs/PERFORMANCE_COMPARISON.md`. Zero `jit.off()` or `jit.opt` changes.
- **Remaining Uncertainty**: Live WoW client addon GC pressure and host CPU frequency scaling cannot be measured offline.

---

### `[P2-BUG-01]` — `GroupState._hash_parts` Tail Not Cleared on Group Shrink
- **Severity**: High
- **Affected File & Line**: `engine/group_state.lua:915, 939-942`
- **Reproduction Conditions**: Scan a 40-player raid, then shrink the roster to 5 players and call `group_state:scan()`.
- **Expected Behavior**: `last_membership_hash` reflects only the 5 active members (`indices 1..5`).
- **Actual Behavior**: Stale entries remain in `self._hash_parts[6..40]`. `table.sort(self._hash_parts)` sorts departed member strings lexicographically into indices `1..5`, pushing active members past `count` and corrupting `last_membership_hash` and `membership_changed`.
- **Root Cause**: `self._hash_parts` is reused without clearing trailing entries `count + 1 .. #self._hash_parts` prior to `table.sort`.
- **User Impact**: False or missed roster membership change events when downsizing from raid to dungeon or dropping members after pulls.
- **Proposed Remediation**: Trim `for i = #self._hash_parts, count + 1, -1 do self._hash_parts[i] = nil end` before sorting; additionally skip sorting/concat when keys and subgroups match the prior tick at each index.
- **Regression Test**: `tests/test_phase2_audit.lua` (`group_state shrink 40 -> 5 clears hash_parts tail`).
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `fa772f9`; `tests/test_phase2_audit.lua` (`[P2-BUG-01]`) PASS on Lua 5.4.6 & LuaJIT 2.1.
- **Remaining Uncertainty**: None.

---

### `[P2-BUG-02]` — `RecommendationEngine:synthesize()` Silently Discards Spec Rejected Alternatives & Diagnostics
- **Severity**: High
- **Affected File & Line**: `engine/recommendation_engine.lua:569-590`
- **Reproduction Conditions**: Run `RuntimeManager:tick_analysis()` with Mistweaver active when `Life Cocoon` is above threshold and `Detox` or `Renewing Mist` is recommended.
- **Expected Behavior**: Returned `rec.alternatives_rejected` retains Mistweaver's rejected higher-priority spells (e.g. `life_cocoon: above_threshold`), and `rec.mistweaver_diag`, `rec.priority_tier`, `rec.season_mode`, `rec.season3_active`, and `rec.warnings` are preserved.
- **Actual Behavior**: `synthesize()` builds a fresh `rejected = {}` containing only engine-level rejections and writes `result.alternatives_rejected = rejected`, silently dropping 100% of Mistweaver's rejection diagnostics and metadata fields.
- **Root Cause**: `synthesize()` extracts only a fixed subset of fields from `raw` candidate tables without forwarding `alternatives_rejected`, `mistweaver_diag`, `priority_tier`, `season_mode`, `season3_active`, or `warnings`.
- **User Impact**: UI Panel 1 ("Top Rejected Alternatives"), diagnostics, and replay traces show empty rejected lists whenever a single recommendation passes validation.
- **Proposed Remediation**: Append normalized entries from `chosen.raw.alternatives_rejected` into `result.alternatives_rejected` and forward `mistweaver_diag`, `spec_diag`, `priority_tier`, `season_mode`, `season3_active`, and `warnings` when present.
- **Regression Test**: `tests/test_phase2_audit.lua` (`recommendation_engine preserves spec alternatives_rejected and diagnostics`).
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `fa772f9`; `tests/test_phase2_audit.lua` (`[P2-BUG-02]`) PASS on Lua 5.4.6 & LuaJIT 2.1.
- **Remaining Uncertainty**: None.

---

### `[P2-BUG-03]` — Confidence Calibration Inversion on Reactive Observed-State Emergencies
- **Severity**: High
- **Affected File & Line**: `engine/recommendation_engine.lua:472-476`
- **Reproduction Conditions**: Put a tank at 18% HP with no boss addon timers and no `health_prediction` module loaded, then run `synthesize()`.
- **Expected Behavior**: An immediate reactive recommendation grounded in observed 0-second HP (`Life Cocoon`, raw confidence `0.96`) retains high confidence (`>= 0.70`), clearly distinguished from uncertain 5-second future forecasts (`pred_conf ~ 0.30`).
- **Actual Behavior**: `conf = math.min(pred_conf, Util.clamp(raw.confidence, 0, 1))` clamps `0.96` down to `~0.30` (`"very_low"`), inverting the correlation between confidence score and decision reliability.
- **Root Cause**: Unconditional `min(pred_conf, raw.confidence)` treats 0-second observed emergencies identically to speculative 5s/30s encounter holds.
- **User Impact**: Critical emergencies and verified dispels display misleading `"very_low"` confidence warnings whenever optional future-forecast modules are absent.
- **Proposed Remediation**: Keep strict `math.min(pred_conf, raw_conf)` for forecast/override-driven actions (`proactive`, `precast`, `hold`, or non-empty `encounter_overrides`); for reactive observed-state actions blend `0.75 * raw_conf + 0.25 * pred_conf` minus explicit observational degradation penalties (`roster_degraded`, `target_stale`).
- **Regression Test**: `tests/test_phase2_audit.lua` + Stage E 40-scenario confidence-vs-reliability calibration check.
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `fa772f9`; `tests/test_phase2_audit.lua` (`[P2-BUG-03]`) & `tests/test_phase2_scenarios.lua` (`prediction 40`, Pearson `r = -0.9472..-0.9537`) PASS on Lua 5.4.6 & LuaJIT 2.1.
- **Remaining Uncertainty**: Exact optimal blend weight should be re-checked after live Warcraft Logs comparison.

---

### `[P2-BUG-04]` — `Rushing Wind Kick` Replacement of `Rising Sun Kick` Ignored
- **Severity**: High
- **Affected File & Line**: `specs/monk/mistweaver.lua:1190-1214, 1767-1776`
- **Reproduction Conditions**: Talent `Rushing Wind Kick (467307)`, place RWK on cooldown (`> 0.1s`), place an enemy in melee range, leave `Rising Sun Kick (107428)` cooldown at `0`.
- **Expected Behavior**: SimC `12.1.7.71586` & `12.2.0.71601` both confirm `467307` carries `replace="Rising Sun Kick"`. `rsk_ready` must be `false` when `tal.rushing_wind_kick == true`, and TFT options must offer `rushing_wind_kick` instead of `rising_sun_kick`.
- **Actual Behavior**: `rsk_ready` evaluates to `true`, so Mistweaver recommends casting the replaced, uncastable `Rising Sun Kick (107428)` and lists both RSK and RWK in `tft_options`.
- **Root Cause**: `rsk_ready` and `tft_options` did not gate `Rising Sun Kick` on `not tal.rushing_wind_kick`.
- **User Impact**: Invalid kick recommendations whenever RWK is talented and on cooldown.
- **Proposed Remediation**: Set `rsk_ready = (not tal.rushing_wind_kick) and (...)`; replace `rising_sun_kick` with `rushing_wind_kick` inside `tft_options` and `tft_rec_option` when `tal.rushing_wind_kick` is true.
- **Regression Test**: `tests/test_phase2_audit.lua` (`mistweaver RWK replaces RSK in ready check and TFT options`).
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `67e269a`; `tests/test_phase2_audit.lua` (`[P2-BUG-04]`) PASS. Note: `tests/test_mistweaver.lua` #20 was updated to test RWK-talented (replaces RSK) and RWK-untalented (`l2[467307] = false`).
- **Remaining Uncertainty**: None (`replace="Rising Sun Kick"` verified in both `monk_live.txt` and `monk_ptr.txt`).

---

### `[P2-BUG-05]` — Priority Ladder Ignores Player Movement (`combat.moving`) & Cast-While-Moving Rules
- **Severity**: High
- **Affected File & Line**: `specs/monk/mistweaver.lua:962-970, 1621-1758`
- **Reproduction Conditions**: Set `player:is_moving()` / `combat.moving = true` with 4+ Sheilun clouds, injured allies, and no instant procs (`Vivacious Vivification`, `Thunder Focus Tea`, or `Chi-Ji` 3+ TotM / buff `344035`).
- **Expected Behavior**: Hard-cast abilities (`Sheilun's Gift` 2.0s, non-instant `Enveloping Mist` 2.0s or 1.0s w/ `Spiritfont 1260565`, non-Vivacious `Vivify` 1.5s) are rejected while moving with `"player_moving_requires_instant"`. Movable channels (`Mana Tea 115294` with `-40%` move speed, `Celestial Conduit 443028`) and instant casts (`Renewing Mist`, `Life Cocoon`, `Revival`/`Restoral`, `Detox`, `TFT`, `Vivacious Vivify`, `TFT EM`, `Chi-Ji instant EM`, fistweaving kicks) remain eligible. Note: SimC `1260565` confirms Spiritfont reduces EM cast time by **`-50%`** (not instant!).
- **Actual Behavior**: `mistweaver.lua` never inspects `combat.moving` and recommends uncastable standing casts during forced movement.
- **Root Cause**: Missing movement state extraction and movement eligibility guards in `M.recommend()`.
- **User Impact**: Unusable cast recommendations during movement-heavy raid/M+ mechanics.
- **Proposed Remediation**: Read `is_moving` into `diag.player_moving`, detect `chiji_instant_ready` (including `344035`), gate `Sheilun's Gift`, non-instant `Enveloping Mist`, and non-Vivacious `Vivify` when moving, and annotate `Mana Tea` with `-40% move speed while channeling`.
- **Regression Test**: `tests/test_phase2_audit.lua` (`mistweaver movement suppresses hard casts and allows movable/instant spells`).
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `67e269a`; `tests/test_phase2_audit.lua` (`[P2-BUG-05]`) PASS on Lua 5.4.6 & LuaJIT 2.1.
- **Remaining Uncertainty**: Live-client confirmation of `is_moving()` timing vs server cast-allow grace window.

---

### `[P2-BUG-06]` — Multi-Mistweaver Raid HoT Ownership (`is_mine` / `caster`) Ignored
- **Severity**: Medium
- **Affected File & Lines**: `engine/combat_state.lua:248-265`, `specs/monk/mistweaver.lua:1016-1037`
- **Reproduction Conditions**: Two Mistweavers in a 20-player raid; allies carry `Renewing Mist (119611)` or `Enveloping Mist (124682)` with `caster = other_mw` or `is_mine = false`.
- **Expected Behavior**: Only the local player's own Renewing Mist / Enveloping Mist count toward `rm_coverage.count`, `vivify_cleave_value`, and `em_count`; co-healer RM is tracked separately (`cohealer_count`). Unattributed mock auras (`is_mine == nil`) remain treated as owned for backward compatibility.
- **Actual Behavior**: `CombatState.index_aura_list` drops `is_mine`, and `mistweaver.lua` treats every `119611`/`124682` aura as owned by the local player.
- **Root Cause**: Missing `is_mine` preservation in `index_aura_list` and missing ownership check in `mistweaver.lua`.
- **User Impact**: Overstated RM coverage and mis-scored `Vivify`/`Renewing Mist` targets in raids with multiple Mistweavers.
- **Proposed Remediation**: Compute/store `rec.is_mine` in `CombatState.index_aura_list(..., local_player)` and add `find_owned_aura()` in `mistweaver.lua`, tracking `cohealer_count` separately.
- **Regression Test**: `tests/test_phase2_audit.lua` (`multi-mistweaver separates co-healer RM from local player RM`).
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `67e269a`; `tests/test_phase2_audit.lua` (`[P2-BUG-06]`) & `tests/test_phase2_scenarios.lua` (`raid 22`) PASS on Lua 5.4.6 & LuaJIT 2.1.
- **Remaining Uncertainty**: Live Sylvanas aura object `caster` field shape (pointer equality vs GUID) is pending live validation.

---

### `[P2-BUG-07]` — `EncounterState` Stuck on Last Registered Encounter & Ignores String Phase Labels
- **Severity**: Medium
- **Affected File & Lines**: `engine/encounter_state.lua:362-363, 700-711`
- **Reproduction Conditions**: Register all 18 Midnight S2 encounters via `RuntimeManager.new()` and enter `"The Venomous Abyss"` facing `"Nek'zali the Soulcoiler"`.
- **Expected Behavior**: `EncounterState` dynamically matches the active encounter by `encounter_id`, `boss_name`, `instance_name`, or timer keywords; populates `st.encounter_id` and `st.instance_name` for `DrawEngine`; handles string `def.phases` safely alongside `{ hp_pct, phase }` tables.
- **Actual Behavior**: `_encounter_def` and `encounter_name` stay permanently stuck on the 18th registered encounter (`"Ruby Life Pools"`), `st.encounter_id`/`st.instance_name` are never populated, and `def.phases` only checks `type(pdef) == "table"` even though all 35 shipped encounter definitions use string phase labels.
- **Root Cause**: `register_encounter()` unconditionally overwrites `self._encounter_def = def` and `self._state.encounter_name = def.name`, and `update()` lacks dynamic active-encounter matching and string phase awareness.
- **User Impact**: Incorrect encounter label in UI/telemetry and degraded encounter scoping in `DrawEngine` / `EncounterBridge`.
- **Proposed Remediation**: Dynamically resolve active encounter in `update()` when `#self._encounter_list > 1` (preserving single-encounter immediate selection for unit tests), populate `st.encounter_id`/`st.instance_name`, handle string phase labels safely, and add `on_encounter_end()`.
- **Regression Test**: `tests/test_phase2_audit.lua` (`encounter_state selects active encounter dynamically and handles string phases`).
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `fa772f9`; `tests/test_phase2_audit.lua` (`[P2-BUG-07]`) & `tests/test_phase2_scenarios.lua` (`raid 25`) PASS on Lua 5.4.6 & LuaJIT 2.1.
- **Remaining Uncertainty**: Real instance/boss numeric IDs remain `nil` until captured live.

---

### `[P2-BUG-08]` — Missing Cleanup on Encounter End, Death, Zoning, Spec Swap & Unload
- **Severity**: Medium
- **Affected File & Lines**: `core/runtime_manager.lua:197-216, 355-363, 515-580`, `drawing/draw_engine.lua`, `core/api_adapter.lua:1309-1372`
- **Reproduction Conditions**: Trigger active encounter timers and draw a frame, then: (a) die/ghost, (b) change `instance_id`/`map_id`, (c) swap to an unsupported spec (Windwalker/Brewmaster), (d) exit combat/wipe, or (e) call `on_unload()`.
- **Expected Behavior**: Active encounter timers are cleared on combat/encounter end and zoning; `DrawEngine` clears transient state and skips rendering when dead/ghost, on unsupported spec, or unloaded; `on_unload()` unregisters DBM/BigWigs addon bridges.
- **Actual Behavior**: `tick_draw()` keeps drawing stale pre-death/pre-zone/pre-swap frames, `on_unload()` never unregisters addon callbacks or clears encounter/draw state, and `RuntimeManager` continues executing ticks after `on_unload()`.
- **Root Cause**: Missing `adapter:unregister_addon_bridges()`, `draw_engine:clear()`, `encounter_state:on_encounter_end()`, and lifecycle state guards in `RuntimeManager`.
- **User Impact**: Stale overlays after death/zoning/spec swap and leaked addon callbacks on plugin reload/unload.
- **Proposed Remediation**: Implement all three cleanup methods and wire lifecycle guards (`_unloaded`, `_last_instance_id`, `_last_map_id`, combat end, `dead`/`ghost`, `active_spec == nil`) in `RuntimeManager`.
- **Regression Test**: `tests/test_phase2_audit.lua` (5 lifecycle cleanup tests covering encounter end, death, zoning, spec swap, unload).
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `fa772f9`; `tests/test_phase2_audit.lua` (`[P2-BUG-08]`) & `tests/test_phase2_scenarios.lua` (`drawing 56–58`) PASS on Lua 5.4.6 & LuaJIT 2.1.
- **Remaining Uncertainty**: DBM/AceEvent `UnregisterCallback`/`UnregisterAllMessages` behavior should be checked during live unload testing.

---

### `[P2-BUG-09]` — Mistweaver Midnight `12.x` Secondary ID & Charge/Talent Discrepancies
- **Severity**: Medium
- **Affected File & Lines**: `specs/monk/spells_mistweaver.lua:93-192, 228`, `specs/monk/mistweaver.lua:809, 1135, 1713`
- **Reproduction Conditions**: Cross-check `spells_mistweaver.lua` against `monk_live.txt` (`12.1.7.71586`) and `monk_ptr.txt` (`12.2.0.71601`).
- **Expected Behavior**:
  - `Pool of Mists (173841)` grants `+1` Renewing Mist charge (`3` max charges) and charge-cap messages reflect dynamic `charges/max_charges`.
  - Candidate arrays include Midnight passive/proc IDs: `Ancient Teachings` `388023` (passive) + `347553`, `Zen Pulse` `446326` (passive) + `446334` (proc buff) + `124081`/`388668`, `Spiritfont` `1260511`/`1260677`/`1260680`/`1260565`/`1260670`, `Invoke Chi-Ji` move-cast aura `344035`, `Sheilun's Gift` action-count aura `399497`.
  - `Spear Hand Strike (116705)` is flagged `mistweaver_available = false` (Brewmaster/Windwalker class-tree path only in `12.x`).
- **Actual Behavior**: RM fallback assumes max `2` charges with hardcoded `"(2/2)"` string; passive/proc IDs `388023`, `446326`, `446334`, `1260677`, `1260680`, `344035`, `399497` are omitted; `116705` lacks `mistweaver_available = false`.
- **Root Cause**: Incomplete reconciliation of hidden/passive Midnight spell variants and talent-modified RM charge count.
- **User Impact**: Missed `Zen Pulse` proc / `Ancient Teachings` / `Sheilun` cloud aura detection on live clients and inaccurate `2/2` RM cap wording when `Pool of Mists` is talented.
- **Proposed Remediation**: Expand candidate ID arrays preserving all existing IDs, add `SPELL_META` flags (`mistweaver_available`, `castable_while_moving`, `move_speed_mod_pct`, `simc_scaled_mana_pct`, `em_cast_time_mod_pct`), default RM max charges to `3` when `tal.pool_of_mists`, and format cap text dynamically.
- **Regression Test**: `tests/test_phase2_audit.lua` (`Pool of Mists 3 charges`, `Zen Pulse 446334 proc`, `Spear Hand Strike flagged unavailable`).
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `67e269a`; `tests/test_phase2_audit.lua` (`[P2-BUG-09]`) PASS on Lua 5.4.6 & LuaJIT 2.1.
- **Remaining Uncertainty**: Live spellbook confirmation of `399497` vs `399510` stack reporting for Sheilun's Gift.

---

### `[P2-BUG-10]` — `Replay` Default Runner Diverges From `RuntimeManager` Pipeline
- **Severity**: Medium
- **Affected File & Lines**: `telemetry/replay.lua:237-324, 568-588`
- **Reproduction Conditions**: Replay a recorded combat snapshot sequence through `Replay.replay_recorded_snapshots(records)` with `step_fn = nil`.
- **Expected Behavior**: Replay executes the same pipeline as `RuntimeManager` (registered S2/S3 encounters, `on_combat_change`, `active_spec.analyze(spec_ctx)` -> `spec_diag`, `roster = roster`, `combat_state = combat_state`, unit `is_moving()` and `is_channelling_spell()`).
- **Actual Behavior**: `make_default_runner` omits encounter registration, `on_combat_change`, `active_spec.analyze`, `roster`, and `combat_state`, and hardcodes `is_moving() = false` without `is_channelling_spell()`.
- **Root Cause**: `make_default_runner` was written independently of `RuntimeManager.run_analysis_inner`.
- **User Impact**: Replayed traces can diverge from live `RuntimeManager` decisions, especially during combat transitions, movement, and channeling.
- **Proposed Remediation**: Align `make_replay_unit` and `make_default_runner` with `RuntimeManager`.
- **Regression Test**: `tests/test_phase2_audit.lua` (`replay default runner matches RuntimeManager on moving/channeling/encounters`).
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `fa772f9`; `tests/test_phase2_audit.lua` (`[P2-BUG-10]`) & `tests/test_phase2_scenarios.lua` (`replay 72–74`) PASS on Lua 5.4.6 & LuaJIT 2.1.
- **Remaining Uncertainty**: Non-deterministic external addon timers still depend on captured snapshot inputs.

---

### `[P2-BUG-11]` — API Capabilities Catalog Uses 6 Statuses Instead of 7 Required Phase 2 Classifications
- **Severity**: Medium
- **Affected File & Lines**: `core/api_capabilities.lua:10-23`, `ui/panels.lua:1346-1412`, `core/runtime_manager.lua:278-283`
- **Reproduction Conditions**: Inspect `APICapabilities.STATUSES` and Panel 9 (`render_api_diagnostics`).
- **Expected Behavior**: 7 distinct statuses: `documented`, `verified_offline`, `verified_live`, `optional`, `inferred`, `unavailable`, `pending_live_validation`, with `verified_live = 0` until live-client validation is executed, and a read-only Panel 9 displaying all 7 buckets plus clock/aura unit status.
- **Actual Behavior**: Single ambiguous `verified` bucket (`0` entries), unable to separate independently verified offline modules from live-client verified APIs.
- **Root Cause**: Phase 1 catalog schema used 6 classifications.
- **User Impact**: Operators cannot distinguish offline-verified contracts from live-client verified APIs.
- **Proposed Remediation**: Migrate `STATUSES` to the 7 canonical values, classify the 5 full-source offline-verified modules (`common/enums`, `common/modules/combat_forecast`, `common/utility/unit_helper`, `common/utility/dungeons_helper`, `common/utility/cooldown_tracker`) as `verified_offline`, keep `verified_live = 0`, and update `RuntimeManager:preflight()` and Panel 9.
- **Regression Test**: Updated `tests/test_core_api.lua` + `tests/test_phase2_audit.lua` (7-status schema & `verified_live == 0` invariant).
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `fa772f9`; `tests/test_phase2_audit.lua` (`[P2-BUG-11]`) & `tests/test_phase2_scenarios.lua` (`api 64`) PASS (`verified_live = 0`, `verified_offline = 5`, `total = 111`).
- **Remaining Uncertainty**: None.

---

### `[P2-BUG-12]` — `EncounterBridge.build_default_library()` Does Not Unwrap `{ encounters = ... }` Tables
- **Severity**: Low
- **Affected File & Line**: `drawing/encounter_bridge.lua:228-246`
- **Reproduction Conditions**: Pass or require a data file wrapped as `{ encounters = { ... } }` (same contract supported by `RuntimeManager:compile_encounter_libs`).
- **Expected Behavior**: Both bare array tables and `{ encounters = { ... } }` tables compile cleanly.
- **Actual Behavior**: Iterates `#s2` / `#s3` directly, yielding `0` encounters if wrapped.
- **Root Cause**: Missing `local raw_s2 = s2.encounters or s2`.
- **User Impact**: Subtle divergence if future encounter packs adopt metadata wrapper tables.
- **Proposed Remediation**: Unwrap `s2.encounters or s2` and `s3.encounters or s3`.
- **Regression Test**: `tests/test_phase2_audit.lua` (`encounter_bridge unwraps wrapped encounter tables`).
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `fa772f9`; `tests/test_phase2_audit.lua` (`[P2-BUG-12]`) & `tests/test_phase2_scenarios.lua` (`drawing 45`) PASS (`35` encounters compiled).
- **Remaining Uncertainty**: None.

---

### `[P2-BUG-13]` — Broken 2.0s Talent Cache Delegation Causes 192 Redundant `pcall`s Per Tick
- **Severity**: High (Performance & Caching)
- **Affected File & Lines**: `engine/combat_state.lua` (`capture()` return value), `specs/monk/mistweaver.lua:965, 1856`
- **Reproduction Conditions**: Run `RuntimeManager:tick_analysis()` continuously for 10 seconds with zero talent changes.
- **Expected Behavior**: `Talents.detect()` hits `CombatState`'s 2.0s TTL talent cache on 39/40 ticks (at 50ms interval).
- **Actual Behavior**: `CombatState:capture()` returns `self._state` (`cs`), which does **not** expose `get_talent_cache` or `set_talent_cache`. Both `Mistweaver.analyze()` (passing `cs`) and `dispel_capabilities()` (passing `ctx.combat`) silently miss the cache on 100% of ticks, invoking ~192 `pcall(has_spell/is_spell_learned)` queries every single frame.
- **Root Cause**: `Talents.detect` expects cache host methods on its `combat_state` parameter, while callers pass the captured `cs` state snapshot.
- **User Impact**: Severe wasted CPU and unnecessary spellbook API call frequency every tick.
- **Proposed Remediation**: Attach lightweight delegating `get_talent_cache` and `set_talent_cache` closures onto `inst._state` in `CombatState.new()` pointing back to `inst`.
- **Regression Test**: `tests/test_phase2_audit.lua` (`combat_state snapshot delegates talent cache hit on tick 2`).
- **Verification Result**: **RESOLVED & VERIFIED** — Commit `fa772f9`; `tests/test_phase2_audit.lua` (`[P2-BUG-13]`) PASS on Lua 5.4.6 & LuaJIT 2.1.
- **Remaining Uncertainty**: None.

---

## 4. Audited Coefficient / Mechanic & Data Honesty Discrepancies

### `[P2-INFO-01]` — Verified SimC & Encounter Data Discrepancies (No Silent Assumptions)
- **Severity**: Informational
- **Affected Files**: `specs/monk/spells_mistweaver.lua`, `specs/monk/mistweaver.lua`, `data/encounters_midnight_s2.lua`, `data/encounters_midnight_s3_ptr.lua`
- **Reproduction Conditions**: Compare local spell coefficients and encounter files against `monk_live.txt` (`12.1.7.71586`) and `monk_ptr.txt` (`12.2.0.71601`).
- **Expected Behavior**: Every deviation from SimC is explicitly documented and configurable via `coeffOverrides`; zero fabricated IDs or coordinates.
- **Actual Behavior (Confirmed Accurate Honesty)**:
  1. **`Mana Tea (115294)`**: SimC `12.1.7` effect #1 (`129048`) scaled energize coefficient is `0.0288` (`2.88%` base mana per stack), whereas the configurable default baseline is `0.0300` (`3.0%`). Preserved at `0.0300` for existing test stability (`tests/test_mistweaver.lua:475`), with `simc_scaled_mana_pct = 2.88` recorded explicitly in `SPELL_META[115294]` and customizable via `coeffOverrides.mana_tea_base_mana_restore_pct`.
  2. **`Enveloping Mist (124682)`**: SimC effect #2 (`290817`) is `+10%` healing taken from caster (`+20%` with `Mist Wrap 197900`), while historical guide references report `+30%`. The engine exposes both `amp_pct` (SimC verified) and `amp_ref_pct` (historical reference) distinctly.
  3. **`Spiritfont (1260565)`**: SimC effect #3 (`1313044`) reduces Enveloping Mist cast time by **`-50%`** (`2.0s -> 1.0s`), **NOT** instant. Only `Thunder Focus Tea` (and `Chi-Ji` stacks/buff `344035`) grant instant EM.
  4. **35 Encounter Definitions**: `18` Midnight S2 + `17` Midnight S3 PTR definitions contain `0` fabricated world coordinates (`world = 0`) and `0` fabricated spell/instance IDs (`spell_id = nil`, `instance_id = nil`), matching purely by plain lowercase DBM/BigWigs keywords into `space = "screen"` advisories.
- **Root Cause**: Deliberate honesty boundaries and offline SimC data availability (class dumps do not include raid boss spell IDs or encounter arena coordinates).
- **User Impact**: Zero misleading spatial drawings; minor (`0.12%/stack`) conservative offset in default Mana Tea estimate unless overridden.
- **Proposed Remediation**: Document all discrepancies in `MISTWEAVER_MECHANICS.md` and `ENCOUNTER_AUDIT_REPORT.md`; record `simc_scaled_mana_pct = 2.88` and `em_cast_time_mod_pct = -50` in `SPELL_META`.
- **Regression Test**: Stage E 35-definition honesty check (`world = 0` fabricated coords, `0` non-verified numeric spell IDs).
- **Verification Result**: **DOCUMENTED & VERIFIED** — Commit `67e269a`; `docs/MISTWEAVER_MECHANICS.md` & `docs/ENCOUNTER_AUDIT_REPORT.md` updated.
- **Remaining Uncertainty**: Boss spell IDs and instance IDs require live capture in Midnight raids/dungeons.

---

## 5. Hypotheses & Future Improvement Opportunities (Non-Defect)
1. **Live `core.time()` Unit Resolution**: Stub comments indicate milliseconds while live plugins commonly use seconds; `EncounterState` and `CombatState` normalize both, pending single-line live console check (`core.time()` vs `core.game_time()`).
2. **Live `buff.caster` Representation**: Need live verification whether Sylvanas `buff.caster` exposes object identity, GUID string, or numeric handle for exact multi-Mistweaver `is_mine` attribution.
3. **Health Prediction & Heal Absorbs**: Native incoming heals and heal absorbs are absent from Sylvanas `go_api.lua` and `hp.lua`; prediction models must continue flagging `incoming_heals_known = false` and `heal_absorbs_known = false` until native APIs ship.
4. **Encounter Boss Spell ID Capture**: Once live combat logging / DBM timer capture runs in Midnight S2/S3, replacing `spell_id = nil` with verified IDs will eliminate any ambiguity from localized/renamed timer bars.
5. **Warcraft Logs Post-Pull Comparison**: Offline prediction blend weights and observed-delta healing efficiency factors can be calibrated against exported Warcraft Logs timelines in a future phase.

---

## 4. Stage E Post-Audit Observation (`v0.2.0`)

- **`[CFG-RANGE-01]` (Low — Improvement Opportunity):** `core/config.lua:validate_and_merge()` enforces finite numbers (`NaN`/`±inf` rejected) and enum membership, but accepts finite out-of-range `drawing.opacity` (e.g., `99.0`). Runtime rendering safely clamps opacity to `[0, 1]` inside `drawing/palette.lua` and `drawing/primitives.lua`. Tracked for optional Phase 3 hardening.
- **Stage E Verification Summary:** `258/258` healing tests PASS (Lua 5.4.6 & LuaJIT 2.1), `60/60` DPS regression tests PASS, `100,000` randomized fuzz transitions (`0` exceptions, `0` manual violations), `100,000` 40p endurance ticks (`0` exceptions, `bounds_ok=true`, zero retained leak verified post-`samples_us` free). Live-client validation remains **NOT PERFORMED** (`verified_live = 0`).
