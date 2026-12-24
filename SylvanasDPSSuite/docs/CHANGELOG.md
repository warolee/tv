# Changelog

All notable changes to `SylvanasDPSSuite` are documented in this file using Semantic Versioning (`MAJOR.MINOR.PATCH`).

## [1.1.0] - 2026-12-24 (commit `bcfb9a8`, tag `sylvanas-dps-v1.1.0`)
### Added
- **Multi-Spec Architecture & Extension Template (Wave 1 — Agent A)**:
  - Upgraded `ClassRegistry` to `CONTRACT_VERSION = 2` with `validate_spec()`, `unregister()`, `contract_version()`, and optional v2 hook validation (`combat_state_hooks`, `resource_model`, `defensive_kit`, `interrupt_kit`, `watched_cooldowns`, `cooldown_sync_pairs`, `telemetry_auras`, `config_defaults`, `validate_config`, `role = "dps" | "healer" | "tank"`).
  - Created `specs/init.lua` to decouple `core/runtime_manager.lua` from direct `specs/rogue/*` requires.
  - Created unregistered `specs/_template/spec_template.lua` and [SPEC_EXTENSION_GUIDE.md](SPEC_EXTENSION_GUIDE.md).
  - Generalized `DefensiveEngine` (`kit.entries` + `convert_legacy_kit`), `InterruptEngine` (`kit.stops` priority array), `ResourcePred` (`primary_resource`, `bonus_energy_regen_per_sec`), and `RotationEngine` (`set_spec_hooks` reset on `UNSUPPORTED_SPEC`, `resource_model`, `target_name`, `tier_set`, `prediction_comparisons`, `degraded_capabilities`).
- **API Resilience & Capability Caching (Wave 1 — Agent C)**:
  - Added `Util.safe_num`, `Util.safe_method`, and `Util.safe_method1` (single-`pcall` with private `NO_METHOD` sentinel, Lua 5.1/LuaJIT/5.4 safe, preserving `false`/`nil`).
  - Added `APIAdapter:get_spell_resource_cost()` (documented `core.spell_book.get_spell_costs`), `get_equipped_item_ids()`, 5s-cached `capabilities(force_refresh)`, and cached `degraded_capabilities(force_refresh)` with numeric clamping (GCD `[0.5, 5.0]`, ping `[0, 5000]`, cooldowns `>= 0`).
  - Added `MockAdapter` parity methods (`set_spell_cost`, `get_spell_resource_cost`, `set_equipped_item_ids`, `get_equipped_item_ids`, `get_izi_spell`, `degraded_capabilities`) and 5s capability caching.
  - Created [LIVE_VALIDATION_CHECKLIST.md](LIVE_VALIDATION_CHECKLIST.md) (13 WoW Midnight `12.1.7` checks; explicitly `NOT EXECUTED`).
- **Assassination Rogue Completion & SimC Parity (Wave 2 — Agent B)**:
  - Added Midnight tier-set passive IDs (`MID1_2PC=1264856`, `MID1_4PC=1264857`, `MID2_2PC=1296590`, `MID2_4PC=1296591`), `causticSpatterRouting`/`tierSetOverride` config keys with enum validation, pre-computed `TALENT_LIST`, guarded talent caching, 4-tier detection (`override` > `passive_aura` > `garrote_cost_inference` `<= 35` > `none`), Garrote 35/45 Energy gating, and `mid2_2pc` Envenom chain window awareness.
  - Implemented Caustic Spatter (`421975`/`421976`) AoE routing (apply/anchor/re-anchor on dying `<4s` TTD/Kingsbane routing/toggle off) and `crimson_tempest,target_if=max:dot.rupture.remains`.
  - Added `target_if=max/min/first:<expr>`, `cycle_targets=1`, `ev:reset()`, and error-safe `_eval_target`/`_current_action` restoration to `engine/apl_engine.lua`; exported `Assassination.build_descriptor(adapter)`.
  - Updated `data/apl_rogue_assassination.lua` with `cycle_targets=1`, `target_if=max:dot.rupture.remains`, non-dagger `fan_of_knives`, and documented upstream omissions; added APL tokens for Caustic Spatter, Kingsbane, Deathmark, Lingering Darkness, and Midnight set bonuses.
- **Performance, Telemetry & Pure-Data Replay (Wave 2 — Agent D)**:
  - Added `CombatState:set_spec_hooks()`, talent cache (`<= 16`, TTL `2.0s`), equipped item ID cache (TTL `5.0s`), `index_unit_auras()` with `out_map` reuse, and hard cap `_empowered_dots <= 128`.
  - Added `TargetEval` batched fast-path reads, hoisted `br_me`, `dist_3d` NaN/inf/overflow guard, `#allies <= 1` sort skip, and `_hp_history <= 256` hard cap + 30s TTL.
  - Added `CooldownMgr` 10s racial cache and numeric horizon threshold loop.
  - Added dynamic sorted HTML-escaped aura uptime cards, `diagnostic_summary()`, and disabled-telemetry alloc skipping in `telemetry/telemetry.lua`; pure-data `Replay.deserialize_recording()` and `Replay.replay_recorded_snapshots()` in `telemetry/replay.lua`.
  - Expanded `tests/benchmark.lua` with Cleave(3), Long-Session Churn (200 transient enemies), `650`-tick warmup, and isolated `run_subsystems(iters)`.
- **UI & Diagnostics (Wave 3 — Agent E)**:
  - Added `cb_apl_diag`, `cb_assa_caustic`, and `combo_tier_override` with bidirectional `push_to_menu`/`sync_from_menu` in `ui/astro_ui.lua`.
  - Upgraded Dashboard (confidence bar, tier set + source, degraded/error banners, dynamic uptimes), Diagnostics (prediction comparisons, buffer fills, `useAplDiagnostics` toggle), Profiles (verified Export/Import Profile with honest I/O banners), HUD (`SWAP ->`, confidence %, amber/red status), and ControlPanel health badges (`[ERR]`/`[CRIT]`/`[DEG]`).
- **Independent QA & Phase 2 Docs (Waves 4–5 — Agent F & Orchestrator)**:
  - Added `tests/test_phase2_integration.lua` (`P2-QA-01`..`P2-QA-12`), bringing total automated tests to **`60/60 passed, 0 failed`** on both `Lua 5.4.6` and `LuaJIT 2.1`.
  - Added [ORCHESTRATION_PLAN.md](ORCHESTRATION_PLAN.md), [TASK_REGISTER.md](TASK_REGISTER.md), [PERFORMANCE_REPORT.md](PERFORMANCE_REPORT.md), and [INTEGRATION_REPORT.md](INTEGRATION_REPORT.md).

### Fixed (Wave Gate 1 & Wave 5 QA Defect Remediation)
- Collapsed `Util.safe_method`/`safe_method1` from 2 `pcall`s to 1 `pcall` (`NO_METHOD` sentinel) and cached `_degraded_cache` alongside `_caps_cache` (`core/api_adapter.lua`, `tests/mock_adapter.lua`), removing a transient Wave Gate 1 `Lua 5.4` AoE spike (`497 -> 346 us`).
- `core/runtime_manager.lua`: formatted `preflight()` degraded capability table entries by `.capability`/`.name` instead of printing `table: 0x...` addresses (Agent F Defect #1).
- `engine/combat_state.lua`: `safe_aura_list()` returns empty `{}` from `get_buffs()`/`get_debuffs()` directly instead of falling back to mixed `get_auras()` (Agent F Defect #2), and logs warnings when `on_spell_cast` hooks throw.
- `engine/apl_engine.lua`: filtered non-finite (`NaN`/`±inf`) scores in `target_if=max/min` selection (Agent F Defect #3).
- `core/config.lua`: rejected `NaN`/`±inf` inside numeric config arrays such as `prediction.horizons` (Agent F Defect #4).
- `core/util.lua`: guarded `±inf` in `Util.round()` (Agent F Defect #5).
- `telemetry/telemetry.lua` & `telemetry/replay.lua`: sourced export version strings from `Config.SUITE_VERSION` (`1.1.0`) and included `tier_set` in `Replay` trace entries; updated stale `core/persistence.lua:3` header comment and `docs/SPEC_EXTENSION_GUIDE.md:130`.

### Performance (Final `v1.1.0` vs `v1.0.1` Baseline)
- `LuaJIT 2.1`: ST `89.21 -> 60.94 us/tick` (**`-31.7%`**), AoE(8) `159.78 -> 107.34 us/tick` (**`-32.8%`**).
- `Lua 5.4.6`: ST `211.91 -> 177.07 us/tick` (**`-16.4%`**), AoE(8) `351.57 -> 352.32 us/tick` (`+0.2%` with Caustic Spatter + `target_if` + tier detection).

## [1.0.1] - 2026-12-23 (tag `sylvanas-dps-v1.0.1-baseline`, commits `09c9f45` / `a71e959`)
### Fixed (Adversarial Engineering Audit Remediation — commit `09c9f45`)
- **SimC `APLEngine` (`engine/apl_engine.lua`)**:
  - Fixed reversed min/max operators to match `simulationcraft/simc` `engine/sim/expressions.cpp` (`<?` = max, `>?` = min).
  - Replaced invalid `/` division with SimC `%` division (div-by-0 -> `0`) and added `%%` (`math.fmod` remainder), `^` (logical XOR), `floor()`/`ceil()`, unary `+`/`@`, and floating-point comparison operators (`~=`, `~!=`, `~<`, `~<=`, `~>`, `~>=`).
  - Added strict expression validation rejecting unbalanced parentheses, empty `()`, truncated operands, and trailing tokens.
  - Implemented Kleene three-valued taint propagation so unsupported expressions and syntax errors never produce valid TRUE conditions via zero/fallback substitution.
  - Implemented complete SimC `variable` operations (`set`, `add`, `sub`, `mul`, `div`, `pow`, `mod`, `min`, `max`, `floor`, `ceil`, `reset`, `setif` with `default`/`condition`/`value_else`, `print`, `report`, plus explicit unsupported-op reporting).
  - Scoped unqualified `remains`/`pmultiplier`/`refreshable` tokens to the current APL action being evaluated.
- **Runtime Fail-Safe & Lifecycle (`core/runtime_manager.lua`, `main.lua`)**:
  - Invalidated stale `last_rec`, `last_snap`, and `last_ctx` on runtime errors (`RUNTIME_ERROR`) and when disabled (`SUITE_DISABLED`).
  - Wired optional `core.register_on_legit_spell_cast_callback`, routed `main.on_update` errors into telemetry, engaged `DefensiveEngine` lockout on manual player defensive casts in Recommend-Only mode, and guarded throttle/lockout timers against backward clock jumps.
- **API Contracts & Timestamps (`core/api_adapter.lua`, `engine/combat_state.lua`, `engine/target_eval.lua`)**:
  - Removed erroneous `* 1000` on `core.game_time()` in `APIAdapter:game_time_ms()`.
  - Fixed `APIAdapter:write_data_file()` to return `false` when file I/O APIs are absent.
  - Supported callable-table WoW `LibStub` (`GetLibrary` / `__call`) for BigWigs `AceEvent-3.0` detection & registration and retained the BigWigs listener table on the adapter.
  - Preserved 3600s weapon poison durations, normalized millisecond aura/cast timestamps relative to `game_time_ms`, and extracted channel cast start/end times in `TargetEval`.
- **Combat Logic & Encounter Engine (`engine/combat_state.lua`, `specs/rogue/assassination.lua`, `engine/encounter_engine.lua`, `data/encounters_midnight.lua`, `engine/defensive_engine.lua`, `engine/movement.lua`, `engine/resource_pred.lua`)**:
  - Reset empowered Garrote `pmultiplier` to `1.0` immediately when Garrote expires (`remains <= 0`) or exceeds 45s TTL, fixing a critical ST Garrote/Vanish stall.
  - Replaced broken regex-pipe `|` strings in `data/encounters_midnight.lua` with plain keyword arrays so DBM/BigWigs bar text heuristics actually match; added bar-text cancellation matching for `BigWigs_StopBar`.
  - Fixed `allowPooling = false`, LoS wait gate (`ASSA_OUT_OF_LOS`), `Movement.is_facing`, `DefensiveEngine` Feint HP% fallback when `health_prediction` is absent, and `ResourcePred` Mana horizon projection.
  - Decoupled hardcoded Rogue logic out of shared `PredictiveEngine`, `DefensiveEngine`, `InterruptEngine`, `EncounterEngine`, and `Telemetry` via spec-declared metadata hooks.
- **Persistence & Config Security (`core/util.lua`, `core/config.lua`, `core/persistence.lua`)**:
  - Replaced `load`/`loadstring` with a pure-Lua data-only parser (`Util.parse_lua_data`), eliminating arbitrary code/loop/string-metatable DoS risks across Lua 5.1, LuaJIT, and Lua 5.4.
  - Added strict schema type validation (`Config.validate_and_merge`) on import and persistence load, and quoted Lua reserved keyword keys in `Util.serialize_lua`.
- **Long-Session Memory Bounds (`engine/target_eval.lua`, `engine/combat_state.lua`, `core/util.lua`)**:
  - Added periodic TTL pruning for `_hp_history` (30s), `_empowered_dots` (45s), and a 256-label cap on `LAST_ERROR_AT`.
- **Telemetry & Replay (`telemetry/telemetry.lua`, `telemetry/replay.lua`, `core/util.lua`)**:
  - Fixed RFC 8259 JSON encoding (empty arrays `[]`, full `U+0000..U+001F` escaping via LuaJIT-safe byte loop avoiding Lua 5.1 `\000` pattern crash), RFC 4180 CSV escaping, HTML `&#39;` escaping + error section, and OOC overcap state reset.
  - Expanded `Replay.traces_equal` to deep-compare the full deterministic recommendation payload.
- **UI State Consistency (`ui/astro_ui.lua`, `ui/panels.lua`, `ui/control_panel.lua`)**:
  - Added bidirectional `push_to_menu` callback on profile switches so next-frame `sync_from_menu` no longer clobbers selected profiles.
  - Rendered and synced `combo_rot_mode`, reconciled `kb_cooldowns` <-> `cb_use_cds`, fixed `get_kb_toggle` Lua boolean ternary bug, checked `export_report` failure returns, and moved `control_panel_helper:on_update` into `on_update`.

### Added
- `tests/test_audit_regressions.lua` (22 adversarial regression tests verified red-on-baseline -> green-on-fix across both `Lua 5.4.6` and `LuaJIT 2.1`).
- `docs/AUDIT_REPORT.md` and `docs/FIX_REGISTER.md`.
- Steady-state post-GC memory retention measurement in `tests/benchmark.lua`.

## [1.0.0] - 2026-12-23 (Baseline tag `sylvanas-dps-v1.0.0-baseline`, commit `74f2d02`)
### Added
- Initial multi-layer DPS architecture (`core/`, `engine/`, `specs/`, `ui/`, `telemetry/`, `data/`, `tests/`).
- `APIAdapter`, `CombatState`, `TargetEval`, `ResourcePred`, `CooldownMgr`, `Movement`, `EncounterEngine`, `DefensiveEngine`, `InterruptEngine`, `PredictiveEngine`, `APLEngine`, `RotationEngine`, and `Assassination Rogue` reference module.
- Astro Custom UI (`rogue` theme), Control Panel, 2D HUD pill, native `core.menu` fallback, Telemetry (`JSON`/`CSV`/`HTML`), Replay harness, and initial 26-test Lua 5.4 suite.
