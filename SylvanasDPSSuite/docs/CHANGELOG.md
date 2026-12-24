# Changelog

All notable changes to `SylvanasDPSSuite` are documented in this file using Semantic Versioning (`MAJOR.MINOR.PATCH`).

## [1.0.1] - 2026-12-23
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
