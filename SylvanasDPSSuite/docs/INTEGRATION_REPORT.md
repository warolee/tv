# Phase 2 Integration & Engineering Sign-Off Report (`v1.1.0`)

- **Release Target**: `SylvanasDPSSuite v1.1.0` (`midnight-12.1.7`)
- **Baseline Tag**: `sylvanas-dps-v1.0.1-baseline` (`a71e959`)
- **Functional Commit**: `bcfb9a8` (`feat(SylvanasDPSSuite): Phase 2 multi-spec contracts, Assassination completion, and perf optimization (v1.1.0)`)
- **Release Tag**: `sylvanas-dps-v1.1.0`
- **Verified Runtimes**: `Lua 5.4.6` (`luac5.4 -p`, `lua5.4 tests/run_tests.lua`), `LuaJIT 2.1.1703358377` (`luajit -bl`, `luajit tests/run_tests.lua`), `jq` (RFC 8259 JSON export validation)
- **Live WoW Client Status**: **NOT EXECUTED** (0 / 13 sections in [LIVE_VALIDATION_CHECKLIST.md](LIVE_VALIDATION_CHECKLIST.md) run; offline Linux VM only).

---

## 1. Executive Summary & Acceptance Criteria Verification

| Phase 2 Acceptance Criterion | Status | Evidence |
|---|---|---|
| All original 48 tests continue passing | **PASS** | `48/48` existing tests pass unchanged inside the `60/60` suite on both `Lua 5.4.6` and `LuaJIT 2.1`. |
| New functionality has dedicated regression coverage | **PASS** | `tests/test_phase2_integration.lua` (`P2-QA-01`..`P2-QA-12`) wired into `tests/run_tests.lua` → `60/60 passed, 0 failed` on both runtimes. |
| Lua 5.4 and LuaJIT 2.1 compatibility maintained | **PASS** | `luac5.4 -p` and `luajit -bl` exit `0` across all `.lua` files; `P2-QA-12` confirms zero bare `table.unpack`, `\000` in patterns, `//`, or `goto`. |
| Zero unresolved Critical or High defects | **PASS** | All 5 real defects surfaced by Agent F (`3 Medium`, `2 Low`) fixed in `bcfb9a8` before release sign-off. |
| No silent failures or stale recommendations | **PASS** | `RUNTIME_ERROR` / `SUITE_DISABLED` clear `last_rec` (`AUDIT-07`, `P2-QA-11`); `CombatState` logs warnings when `on_spell_cast` hooks throw; UI never claims I/O success on failure (`P2-QA-10`). |
| No unexplained performance regressions | **PASS** | `LuaJIT 2.1`: ST `-31.7%` (`89.21 -> 60.94 us`), AoE(8) `-32.8%` (`159.78 -> 107.34 us`). `Lua 5.4.6`: ST `-16.4%` (`211.91 -> 177.07 us`), AoE(8) `+0.2%` (`351.57 -> 352.32 us` while adding Caustic Spatter routing + `target_if` + tier detection). |
| No unbounded memory growth | **PASS** | Steady-state ST/Cleave/AoE post-GC retention `0.00 KB` (Lua 5.4) / `0.36–6.96 KB` (LuaJIT); Churn(200) caches strictly bounded (`_hp_history=26/256`, `_empowered_dots=36/128`, talent cache `<= 16`, `bounded=true`). |
| Clear specialization extension interfaces | **PASS** | `ClassRegistry.CONTRACT_VERSION = 2`, `specs/init.lua`, `specs/_template/spec_template.lua`, and [SPEC_EXTENSION_GUIDE.md](SPEC_EXTENSION_GUIDE.md); zero additional specs prematurely added. |
| Recommend-Only safety boundary preserved | **PASS** | Verified in `P2-QA-11`: `cast_target_spell` fires **only** when `executionMode == "assist"` AND `assist_active == true`. |
| Live-client limitations explicitly documented | **PASS** | [API_CAPABILITIES.md](API_CAPABILITIES.md), [LIVE_VALIDATION_CHECKLIST.md](LIVE_VALIDATION_CHECKLIST.md), [KNOWN_ISSUES.md](KNOWN_ISSUES.md), and [TEST_REPORT.md](TEST_REPORT.md) explicitly note zero live runs. |

---

## 2. Final Performance vs `v1.0.1` Baseline

| Runtime | Scenario | `v1.0.1` (`a71e959`) | Final `v1.1.0` (`bcfb9a8`) | Latency Delta | Post-GC Retained |
|---|---|---:|---:|---:|---:|
| `Lua 5.4.6` | ST (1 enemy, 10k ticks) | `211.91 us/tick` | **`177.07 us/tick`** | **-16.4%** | `-0.05 KB` |
| `Lua 5.4.6` | Cleave (3 enemies, 10k ticks) | — | **`254.80 us/tick`** | New | `0.00 KB` |
| `Lua 5.4.6` | AoE (8 enemies, 10k ticks) | `351.57 us/tick` | **`352.32 us/tick`** | `+0.2%` | `0.00 KB` |
| `Lua 5.4.6` | Churn (200 transient, 5k ticks) | — | **`216.39 us/tick`** | New | `174.09 KB` (`26/256`, `36/128`) |
| `LuaJIT 2.1` | ST (1 enemy, 10k ticks) | `89.21 us/tick` | **`60.94 us/tick`** | **-31.7% (1.46x)** | `0.36 KB` |
| `LuaJIT 2.1` | Cleave (3 enemies, 10k ticks) | — | **`85.83 us/tick`** | New | `6.96 KB` |
| `LuaJIT 2.1` | AoE (8 enemies, 10k ticks) | `159.78 us/tick` | **`107.34 us/tick`** | **-32.8% (1.49x)** | `2.66 KB` |
| `LuaJIT 2.1` | Churn (200 transient, 5k ticks) | — | **`80.77 us/tick`** | New | `317.55 KB` (`26/256`, `36/128`) |

Full subsystem progression and Churn ring-buffer saturation notes are in [PERFORMANCE_REPORT.md](PERFORMANCE_REPORT.md).

---

## 3. Orchestrator Wave Gate & Defect Resolution Log

1. **Wave Gate 1 (Post Agents A & C)**:
   - `48/48 PASS` on both runtimes, but `Lua 5.4.6` AoE(8) regressed transiently from `351.57 us` to `497.11 us`.
   - **Root causes identified & fixed immediately**:
     - `core/util.lua`: collapsed `Util.safe_method` / `Util.safe_method1` from 2 `pcall`s to 1 `pcall` via private `NO_METHOD` sentinel (preserving hostile `__index` protection and `false`/`nil` returns).
     - `core/api_adapter.lua` & `tests/mock_adapter.lua`: cached `_degraded_cache` alongside `_caps_cache` (eliminating per-tick `pairs()`/`sort()` allocations).
   - Post-fix Gate 1: `Lua 5.4.6` ST `192.67 us` / AoE `346.42 us`; `LuaJIT 2.1` ST `86.11 us` / AoE `159.28 us`.
2. **Wave Gate 2 (Post Agents B & D)**:
   - `48/48 PASS` on both runtimes; `LuaJIT 2.1` ST `59.11 us` / AoE `110.75 us`; Churn caches bounded (`26/256`, `36/128`).
3. **Wave Gate 3 (Post Agent E)**:
   - `48/48 PASS` on both runtimes; Agent E UI harness `verify_ui.lua` passed on both runtimes.
4. **Wave Gate 4 (Post Agent F Independent QA)**:
   - `56/60 PASS`, 4 honest failing assertions exposing **5 real production defects** (zero circular deps, zero forbidden APIs, zero layer violations, zero Lua 5.1/5.4 hazards, `jq` pass).
5. **Wave 5 Orchestrator Remediation (included in `bcfb9a8`)**:
   - **Defect #1 [Medium]** `core/runtime_manager.lua:179-186` — extracted `entry.capability`/`entry.name` in `preflight()` instead of `tostring(table)`.
   - **Defect #2 [Medium]** `engine/combat_state.lua:189-205` — `safe_aura_list()` returns empty `{}` from `get_buffs()`/`get_debuffs()` directly instead of falling back to mixed `get_auras()` (also sped up isolated `combat_state` by ~5 us on Lua 5.4 and ~1.1 us on LuaJIT!).
   - **Defect #3 [Medium]** `engine/apl_engine.lua:647-653` — filtered non-finite (`NaN`/`±inf`) candidates in `target_if` max/min selection.
   - **Defect #4 [Low]** `core/config.lua:309-316` — rejected `NaN`/`±inf` inside numeric config arrays (e.g. `prediction.horizons`).
   - **Defect #5 [Low]** `core/util.lua:178` — guarded `±inf` in `Util.round()`.
   - **Additional Wave 5 Cleanups**: bumped version to `1.1.0` (`header.lua`, `main.lua`, `core/config.lua`), wired `telemetry/telemetry.lua` to `Config.SUITE_VERSION`, logged warnings on throwing `on_spell_cast` hooks (`engine/combat_state.lua`), added `tier_set` to `Replay` trace entries (`telemetry/replay.lua`), fixed stale `core/persistence.lua:3` header comment, and aligned `docs/SPEC_EXTENSION_GUIDE.md:130` (`tier_set` `table|string`).

---

## 4. Consolidated Agent Reports

### Agent A — Architecture & Shared Engine (`agent_a_arch`, Wave 1)

1. **Completed Work**
   - `core/class_registry.lua`: added `M.CONTRACT_VERSION = 2`, `contract_version()`, `validate_spec(spec)` (dot/colon/instance), `unregister(key_or_class, maybe_spec_id)`, optional v2 hook validation (`watched_cooldowns`, `cooldown_sync_pairs`, `defensive_kit`, `interrupt_kit`, `telemetry_auras`, `resource_model`, `spell_registry`, `talent_registry`, `combat_state_hooks`, `count_active_bleeds`, `config_defaults`, `validate_config`, `contract_version`, `spec_name`, `has_venomous_wounds`), `role` supporting `"dps" | "healer" | "tank"`, and stale `_by_pair` pruning.
   - `specs/init.lua` & `core/runtime_manager.lua`: created centralized bootstrap `specs/init.lua` (`register_all`, `active_modules`), removed direct `specs/rogue/*` require from `core/`, guarded `combat_state:set_spec_hooks(...)`, added `rm:degraded_capabilities()`, enhanced `rm:preflight()` (optional 3rd `report` return), supported table/function `defensive_kit` in `on_spell_cast`, preserved `RUNTIME_ERROR`/`SUITE_DISABLED` stale-rec clearing and Recommend-Only boundary.
   - Engine generalizations: `engine/defensive_engine.lua` (`kit.entries` + `convert_legacy_kit` + updated `is_defensive_spell`), `engine/interrupt_engine.lua` (`kit.stops` priority array + legacy compat), `engine/resource_pred.lua` (`opts.bonus_energy_regen_per_sec` & `opts.primary_resource`), `engine/rotation_engine.lua` (spec-switch `set_spec_hooks` reset on `UNSUPPORTED_SPEC`, `resource_model` hook, attached `target_name`, `tier_set`, `prediction_comparisons`, `degraded_capabilities`).
   - Created unregistered `specs/_template/spec_template.lua` (placeholder ID `0` only) and `docs/SPEC_EXTENSION_GUIDE.md`.
2. **Exact Modified Files**: Modified `core/class_registry.lua`, `core/runtime_manager.lua`, `engine/defensive_engine.lua`, `engine/interrupt_engine.lua`, `engine/resource_pred.lua`, `engine/rotation_engine.lua`; Created `specs/init.lua`, `specs/_template/spec_template.lua`, `docs/SPEC_EXTENSION_GUIDE.md`.
3. **Test Evidence Run**: `luac5.4 -p` and `luajit -bl` exit `0` on all 8 Lua files; isolated Lua 5.4 & LuaJIT smoke tests PASS; boundary & compat scan OK (`tests/run_tests.lua` deferred to Wave Gate 1, which passed `48/48`).
4. **Unresolved Issues**: None after Wave 2/4 integration (fallback wrapper replaced by `Assassination.build_descriptor`; `preflight()` table formatting defect caught by Agent F and fixed in Wave 5).
5. **Dependencies**: Guarded `set_spec_hooks` and `degraded_capabilities` fulfilled by Agents C and D; `build_descriptor` fulfilled by Agent B.
6. **Recommendations**: Align `combat_state:set_spec_hooks` keys with `spec_template.lua` (`stealth_buff_ids`, `dot_snapshots`, `on_spell_cast`) — completed in Wave 2; add integration tests for `validate_spec`, `assist` gating, v2 kits, and spec switching — completed in Wave 4 (`P2-QA-01`, `P2-QA-02`, `P2-QA-11`).

### Agent C — API Compatibility & Runtime Resilience (`agent_c_api`, Wave 1)

1. **Completed Work**
   - `core/util.lua`: added `M.safe_num(v, fallback)`, `M.safe_method(obj, method_name, fallback)`, `M.safe_method1(obj, method_name, arg1, fallback)` (Lua 5.1/LuaJIT/5.4 safe, preserves `false`/`nil`).
   - `core/api_adapter.lua`: eliminated closure allocations in hot getters; sanitized GCD (`[0.5, 5.0]` fallback `1.0`), ping (`[0, 5000]`), cooldowns (`>= 0`), charges, incoming damage, and clocks; added `get_spell_resource_cost` (documented `core.spell_book.get_spell_costs`), `get_equipped_item_ids` (`get_equipped_items` / slot `1..19` fallback), 5s-cached `capabilities(force_refresh)` with backward-clock guard, and `degraded_capabilities(force_refresh)`. Zero calls to documented absent APIs.
   - `tests/mock_adapter.lua`: parity `spell_costs`, `set_spell_cost`, `get_spell_resource_cost`, `set_equipped_item_ids`, `get_equipped_item_ids`, `get_izi_spell`, `degraded_capabilities`, and 5s capability cache.
   - `docs/API_CAPABILITIES.md` updated (including `core.time()` comment-vs-plugin clock discrepancy and absence of `spell_helper:get_spell_cost`); created `docs/LIVE_VALIDATION_CHECKLIST.md` (13 sections, explicitly `NOT EXECUTED`).
2. **Exact Modified Files**: `core/util.lua`, `core/api_adapter.lua`, `tests/mock_adapter.lua`, `docs/API_CAPABILITIES.md`, `docs/LIVE_VALIDATION_CHECKLIST.md`.
3. **Test Evidence Run**: `luac5.4 -p` and `luajit -bl` exit `0`; forbidden-API/compat grep clean; isolated Lua 5.4 (`SMOKE_OK`) and LuaJIT (`LUAJIT_SMOKE_OK`) smoke tests PASS.
4. **Unresolved Issues**: Live WoW Midnight `12.1.7` verification pending (`core.time()` units, `get_spell_costs` shape, `get_equipped_items`, hidden tier passives); empty `get_equipped_items()` falls back to slot `1..19` probe.
5. **Dependencies**: Wave Gate 1 verified `48/48` on both runtimes; live client required for checklist execution.
6. **Recommendations**: Execute Section 1 (`core.time()` vs `core.game_time()`) first during live testing; add unit tests for new `Util`/`APIAdapter` helpers (completed in `P2-QA-06`, `P2-QA-07`).

### Agent B — Assassination Rogue & SimC Parity (`agent_b_assa`, Wave 2)

1. **Completed Work**
   - `core/config.lua` & `specs/rogue/spells_rogue.lua`: added `causticSpatterRouting = true`, `tierSetOverride = "auto"`, `M.TIER_SET_OVERRIDES` enum validation, `M.TIER_SETS` (`MID1_2PC=1264856`, `MID1_4PC=1264857`, `MID2_2PC=1296590`, `MID2_4PC=1296591`), clarified `CAUSTIC_SPATTER={421976}` (talent `421975`) and `KINGSBANE={385627, 394095}`.
   - `specs/rogue/talents_rogue.lua`: pre-computed `TALENT_LIST`, guarded `combat_state:get_talent_cache/set_talent_cache` (TTL `2.0s`), strict 4-tier detection (`override` > `passive_aura` > `garrote_cost_inference` `<= 35` > `none`), exposed `t.tier_set` and `t.garrote_energy_cost`.
   - `engine/apl_engine.lua`: added `target_if=max/min/first:<expr>`, `cycle_targets=1`, `ev:reset()`, local `eval_node()`, guaranteed `_eval_target`/`_current_action` restoration on error, invalid `target_if` op reporting, strict SimC op/variable/Kleene taint preservation.
   - `specs/rogue/assassination.lua` & `data/apl_rogue_assassination.lua`: exported `M.build_descriptor(adapter)` (Contract v2, `combat_state_hooks`, `resource_model`, v2 `defensive_kit.entries`/`interrupt_kit.stops`), hoisted `APL_EVALUATOR`/`apl_action_ready`/`APL_CTX`, O(1) `APL_RESOLVERS`, new APL tokens (`dot.caustic_spatter.*`, `active_dot.caustic_spatter`, `dot.kingsbane.*`, `debuff.deathmark.*`, `buff.lingering_darkness.*`, `cooldown.{deathmark,kingsbane}.ready`, `set_bonus.*`), Garrote 35 vs 45 energy gating, `mid2_2pc` Envenom chain awareness, Caustic Spatter AoE routing (apply/anchor/re-anchor `<4s` TTD/Kingsbane/toggle), `crimson_tempest,target_if=max:dot.rupture.remains`, `tier_set` in `spec_diag`, and documented omitted upstream `rogue_assassination.simc` lines.
2. **Exact Modified Files**: `core/config.lua`, `specs/rogue/spells_rogue.lua`, `specs/rogue/talents_rogue.lua`, `specs/rogue/assassination.lua`, `data/apl_rogue_assassination.lua`, `engine/apl_engine.lua`.
3. **Test Evidence Run**: `luac5.4 -p` and `luajit -bl` exit `0` on all 6 files; isolated smoke checks PASS on both runtimes; isolated 8-target AoE `Assa.recommend` w/ full APL (5,000 ticks): `99.12 us/tick` (`Lua 5.4.6`), `29.50 us/tick` (`LuaJIT 2.1`).
4. **Unresolved Issues**: Live-client checks pending (`get_spell_costs(703)`, hidden tier passives, enemy nameplate `421976`); `main_hand.dagger`/`off_hand.dagger` remain optimistic `1` pending weapon-subclass helper; `raid_event.adds.{in,remains}` remain explicitly flagged unsupported when no `add_spawn` timer exists.
5. **Dependencies**: Consumes Agent D's `combat_state` talent cache & `set_spec_hooks`; UI consumes `Config.TIER_SET_OVERRIDES`.
6. **Recommendations**: Add QA tests for tier detection, Caustic Spatter routing, `target_if`/`cycle_targets`, and `build_descriptor` (completed in `P2-QA-02`..`P2-QA-05`); confirm hidden passive visibility in live client.

### Agent D — Performance & Telemetry (`agent_d_perf`, Wave 2)

1. **Completed Work**
   - `engine/combat_state.lua`: batched zero-closure fast-path `pcall` + per-field fault-isolated slow path; `set_spec_hooks(hooks)` with clean neutral reset on `nil`; `get_talent_cache`/`set_talent_cache` (`<= 16`, TTL `2.0s`, `false` preserved, backward-clock guard); `reset()`; 5s equipped item ID cache; `index_unit_auras` with `out_map` reuse; `_empowered_dots <= 128` + TTL pruning; avoided empty OOC `_spell_learned_cache` reallocs.
   - `engine/target_eval.lua`: single-`pcall` `classify_obj` + batched `read_enemy_fast`; hoisted `br_me`/positions; skipped out-of-range aura/TTD work; reused `cs:index_unit_auras`; `dist_3d` NaN/inf/overflow guard; skip `table.sort` when `#allies <= 1`; 30s TTL + hard cap `<= 256` on `_hp_history`; `reset()`.
   - `engine/cooldown_mgr.lua`: 10s racial cache (OOC/spec/reset invalidation); numeric horizon threshold loop; zero-closure trinket CD reads.
   - `telemetry/telemetry.lua` & `telemetry/replay.lua`: dynamic sorted HTML-escaped aura uptime cards (with legacy fallback); pure `diagnostic_summary()`; skip allocs when disabled; pure-data `deserialize_recording` + deterministic `replay_recorded_snapshots`; preserved `traces_equal`.
   - `tests/benchmark.lua` & `docs/PERFORMANCE_REPORT.md`: added Cleave(3), Long-Session Churn (200 transient), 650-tick warmup, and isolated `run_subsystems(iters)`.
2. **Exact Modified Files**: `engine/combat_state.lua`, `engine/target_eval.lua`, `engine/cooldown_mgr.lua`, `telemetry/telemetry.lua`, `telemetry/replay.lua`, `tests/benchmark.lua`, `docs/PERFORMANCE_REPORT.md`.
3. **Test Evidence Run**: `luac5.4 -p` and `luajit -bl` exit `0`; static boundary/compat scan PASS; 44-assertion isolated smoke suite PASS on both `Lua 5.4.6` and `LuaJIT 2.1`; Wave 2 isolated subsystem improvements: Lua 5.4 `-6.6% / -13.6% / -17.0%`, LuaJIT `-53.8% / -64.9% / -71.2%`.
4. **Unresolved Issues**: End-to-end table deferred cleanly to Wave Gate 2 / Wave 5 (now populated in [PERFORMANCE_REPORT.md](PERFORMANCE_REPORT.md)); `telemetry.lua` version synced to `Config.SUITE_VERSION` in Wave 5.
5. **Dependencies**: `RuntimeManager` passes `combat_state_hooks` (populated by Agent B); Agent B consumes talent cache.
6. **Recommendations**: Fix empty `get_buffs()` → `get_auras()` fallback (completed in Wave 5 Defect #2 fix!), promote smoke checks to permanent QA tests (completed in Wave 4), source `telemetry.lua` version from `Config.SUITE_VERSION` (completed in Wave 5).

### Agent E — UI & User Experience (`agent_e_ui`, Wave 3)

1. **Completed Work**
   - `ui/astro_ui.lua`: added `cb_apl_diag`, `cb_assa_caustic`, and `combo_tier_override` (1-based `{ "Auto", "None", "MID1 2pc", "MID1 4pc", "MID2 2pc", "MID2 4pc" }` with 0-based fallback) with `pcall`-guarded bidirectional `push_to_menu`/`sync_from_menu`, preserving `theme = "rogue"` and `AUDIT-17`.
   - `ui/panels.lua`: Dashboard (red/amber banners, stale-rec suppression, target, clamped confidence % + bar, wrapped reason, tier set + source, dynamic sorted aura uptime bars); Diagnostics (degraded capabilities, `useAplDiagnostics` toggle, unsupported exprs, overrides, rejected alts, prediction comparisons, `diagnostic_summary()` buffer fills, errors/warnings); Profiles (preset switch push + Export/Import Profile to `scripts_data/SylvanasDPSSuite/profiles/exported_profile.lua` strictly verifying I/O and validation results with inline status banners).
   - `ui/hud.lua`: confidence %, `SWAP -> <target_name>` on non-primary swaps, amber/red degraded/critical/`RUNTIME_ERROR`/`SUITE_DISABLED` status (never renders stale recs).
   - `ui/control_panel.lua`: nil-safe, hides unbound key `999`, health badges `[ERR]`/`[CRIT]`/`[DEG]` on Assist toggle.
2. **Exact Modified Files**: `ui/astro_ui.lua`, `ui/panels.lua`, `ui/hud.lua`, `ui/control_panel.lua`.
3. **Test Evidence Run**: `luac5.4 -p` and `luajit -bl` exit `0`; static scan clean; scratch `verify_ui.lua` `UI_VERIFY_ALL_PASSED` on both runtimes; `tests/run_tests.lua` `48/48 passed, 0 failed` on both runtimes.
4. **Unresolved Issues**: None within UI scope. Noted `MockAdapter:degraded_capabilities()` labels missing `dbm`/`bigwigs` as `"degraded"` vs `"optional"` on live adapter (UI handles both cleanly); `combo_tier_override` placed in `astro_custom_ui` only (native `combobox:render` overload unverified live).
5. **Dependencies**: `Config`, `Util.clamp`, `persistence:export_report`, `adapter:write_data_file`/`read_data_file`, `runtime:degraded_capabilities()`, `telemetry:diagnostic_summary()`.
6. **Recommendations**: Add permanent UI QA tests (completed in `P2-QA-10`); consider `export_profile_file`/`import_profile_file` helpers in `core/persistence.lua`; verify layout live in-client.

### Agent F — Independent QA & Adversarial Regression (`agent_f_qa`, Wave 4)

1. **Completed Work**
   - Read-only adversarial review of all Wave 1–3 files: zero circular deps (DFS across 40 suite `.lua` files), zero forbidden APIs, zero layer violations, zero Lua 5.1/LuaJIT/5.4 hazards, honest docs verified.
   - Created `tests/test_phase2_integration.lua` (`P2-QA-01`..`P2-QA-12`) and wired line 11 into `tests/run_tests.lua`.
2. **Exact Modified Files**: Created `tests/test_phase2_integration.lua`; Modified `tests/run_tests.lua`. Zero production edits.
3. **Test Evidence Run**: `luac5.4 -p` and `luajit -bl` exit `0`; `jq` empty+populated JSON checks exit `0`; `lua5.4 tests/run_tests.lua` and `luajit tests/run_tests.lua` → `56/60 passed, 4 failed` (reproducing 5 real production defects). Post-Wave-5 re-run: **`60/60 passed, 0 failed`** on both runtimes.
4. **Unresolved Issues**: All 5 confirmed defects (#1 `preflight()` table formatting, #2 `safe_aura_list()` empty-table fallback, #3 `target_if` NaN poisoning, #4 `Config` numeric array finiteness, #5 `Util.round(±inf)`) and Low items #6, #9, #10, #11 were **resolved in Wave 5 (`bcfb9a8`)**. Remaining Low/Info backlog items recorded in [KNOWN_ISSUES.md](KNOWN_ISSUES.md): Thistle Tea AoE `target.ttd < 10`, `engine/movement.lua` `compute_facing` NaN guard, `ui/panels.lua` reading `adapter._logs`, and live-client checklist execution.
5. **Dependencies**: Wave 5 fixes (completed) and live WoW Midnight `12.1.7` validation (pending).
6. **Recommendations**: Fix defects #1–#5 (done), keep `P2-QA-12` permanent (done), address Low cleanups (done for #6/#9/#10/#11 + `Replay` `tier_set`), and run `LIVE_VALIDATION_CHECKLIST.md` Check #1 first in live client.

---

## 5. Orchestrator Sign-Off

`SylvanasDPSSuite v1.1.0` (`bcfb9a8`) satisfies **all** Phase 2 offline acceptance criteria across both `Lua 5.4.6` and `LuaJIT 2.1.1703358377`. Approved for release tagging as **`sylvanas-dps-v1.1.0`** with live-client validation explicitly pending per [LIVE_VALIDATION_CHECKLIST.md](LIVE_VALIDATION_CHECKLIST.md).
