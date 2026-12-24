# Adversarial Engineering Audit Report — SylvanasDPSSuite

- **Audited Baseline**: `v1.0.0` — Git commit `74f2d02` (preserved as annotated tag `sylvanas-dps-v1.0.0-baseline`)
- **Remediated Build**: `v1.0.1` — Git commit `09c9f45` (functional corrections + regression tests)
- **Audit Date**: `2026-12-23`
- **Verification Runtimes**: `Lua 5.4.6` (`luac5.4` + `lua5.4`) and `LuaJIT 2.1.1703358377` (`Lua 5.1` ABI, matching Project Sylvanas)
- **Authoritative Sources Consulted**:
  - `simulationcraft/simc` (`midnight` branch): `engine/sim/expressions.cpp`, `engine/action/variable.cpp`, `ActionPriorityLists/default/rogue_assassination.simc`, and SimulationCraft Wiki (`Action-List-Conditional-Expressions.md`, `ActionLists.md`)
  - `bluesilvi/project-sylvanas` (`main` branch): `legacy/_api/core.lua`, `legacy/_api/game_object.lua`, `legacy/_api/common/enums.lua`, `legacy/_api/common/modules/health_prediction.lua`, `legacy/_api/common/modules/buff_manager.lua`, `legacy/_api/common/utility/control_panel_helper.lua`, `legacy/_api/common/utility/plugin_helper.lua`, `legacy/_api/common/utility/unit_helper.lua`, `legacy/_api/common/utility/spell_helper.lua`, plus `izi/celestial_unholy_death_knight/main.lua` and `legacy/fire_mage_example/main.lua`
  - Existing workspace plugins in `warolee/tv`: `astro_custom_ui/rotation_settings_ui.lua`, `MythicMechanicsSuite/`

---

## Executive Summary

An adversarial line-by-line audit of `SylvanasDPSSuite v1.0.0` (`74f2d02`) **independently confirmed all 7 preliminary findings** and uncovered **17 additional concrete defects** across API contracts, LuaJIT/Lua 5.1 runtime compatibility, persistence/import security, combat rotation logic, long-session memory bounds, telemetry export integrity, UI state synchronization, and documentation accuracy.

Before applying any correction, a dedicated 22-test adversarial regression suite (`tests/test_audit_regressions.lua`) was executed against the unmodified `v1.0.0` baseline, yielding **`1/22 passed, 21 failed`** (the sole pass being the static forbidden-API guard `AUDIT-20`). Additionally, testing on real `LuaJIT 2.1` caught an extra Lua 5.1 runtime crash (`malformed pattern (missing ']')` on embedded `\000` in `core/util.lua`) that `Lua 5.4` silently accepted.

### Severity Breakdown

| Severity | Confirmed Findings | Remediated in `v1.0.1` | Partially Mitigated / Documented |
|---|---:|---:|---:|
| **Critical** | 7 | 7 | 0 |
| **High** | 9 | 9 | 0 |
| **Medium** | 7 | 7 | 0 |
| **Low** | 1 | 1 | 0 |
| **Total** | **24** | **24** | **0** |

> **Verification Boundary**: All unit tests, regression tests, replay checks, JSON validation (`jq`), and 10,000-tick benchmarks ran offline in `Lua 5.4.6` and `LuaJIT 2.1` using `tests/mock_adapter.lua` and mocked `core`/`LibStub` environments. **Live WoW Midnight 12.1.7 client injection inside Project Sylvanas has NOT been executed in this Linux VM environment** and remains an explicit open limitation.

---

## Detailed Findings

### Critical Findings

#### `AUDIT-01` [Critical] — Reversed SimulationCraft Min (`>?`) and Max (`<?`) Operators
- **Source (`74f2d02`)**: `engine/apl_engine.lua:282-283`
- **Authoritative Spec**: `simulationcraft/simc` (`midnight`) `engine/sim/expressions.cpp:135-146, 212-230` and `Action-List-Conditional-Expressions.md:60-61`:
  - `<?` lexes to `TOK_MAX` (`std::max(l, r)`).
  - `>?` lexes to `TOK_MIN` (`std::min(l, r)`).
- **Defect**: `apl_engine.lua` mapped `>?` to `math.max` and `<?` to `math.min` — exact inversion. On `data/apl_rogue_assassination.lua:11`, `(2*talent.scent_of_blood.rank*spell_targets.fan_of_knives>?20)` on 2 targets evaluated `8 >? 20` as `20` instead of `8`, making the Scent of Blood cooldown gate unsatisfiable on 2–4 targets.
- **Reproduced Baseline Evidence**: `AUDIT-01` failed on `74f2d02`: `8>?20 must evaluate to min(8,20)=8 (expected 8, got 20)`.
- **Remediation (`09c9f45`)**: Swapped operator evaluation in `engine/apl_engine.lua` (`<?` -> `math.max`, `>?` -> `math.min`). Verified PASS on Lua 5.4 & LuaJIT 2.1.

#### `AUDIT-02` [Critical] — Incorrect SimulationCraft Division Syntax (`/`) and Missing Modulus (`%%`), XOR (`^`), `floor()`/`ceil()`, Unary `+`/`@`
- **Source (`74f2d02`)**: `engine/apl_engine.lua:26-35, 93-100, 278-281`
- **Authoritative Spec**: `engine/sim/expressions.cpp:92-97` (`%` = `TOK_DIV`, `%%` = `TOK_MOD` via `std::fmod` preserving dividend sign; `/` is reserved as SimC option separator and invalid in expressions) and `Action-List-Conditional-Expressions.md:38-46, 57-63, 79`.
- **Defect**: Tokenizer recognized `/` instead of `%`, dropped `%` and `%%` as unknown tokens, and omitted `floor()`, `ceil()`, unary `+`/`@`, logical `^`, and floating-point comparisons (`~=`, `~!=`, `~<`, `~<=`, `~>`, `~>=`).
- **Reproduced Baseline Evidence**: `AUDIT-02` failed on `74f2d02`: `3%2 must equal 1.5 (expected 1.5, got 3)`.
- **Remediation (`09c9f45`)**: Implemented SimC `%` division (div-by-0 -> `0`), `%%` C-style remainder (`math.fmod`, mod-by-0 -> `0`), `^` XOR, `floor()`/`ceil()`, unary `+`/`@`, FP comparisons at exact SimC precedence; `/` inside expressions now yields an explicit parse error. Verified PASS.

#### `AUDIT-03` [Critical] — APL Expression Parser Never Validated Complete Token Consumption or Balanced Parentheses
- **Source (`74f2d02`)**: `engine/apl_engine.lua:65-82, 150`
- **Defect**:
  - Line 71 (`if peek() and peek().type == ")" then consume() end`) silently accepted unclosed `(`.
  - Line 150 (`return parse_or()`) ignored trailing tokens (`pos <= #tokens`), so `1+2)` or `combo_points>=5 trailing_junk` silently evaluated only the valid prefix as TRUE.
  - Line 67 (`if not t then return { kind = "num", val = 0 } end`) turned truncated expressions like `combo_points>=` into `combo_points>=0` (TRUE).
- **Reproduced Baseline Evidence**: `AUDIT-03` failed on `74f2d02`: `Malformed expression '(1+2' must NOT evaluate as true (expected nil, got table)`.
- **Remediation (`09c9f45`)**: Enforced balanced parentheses, non-empty `()`, required operands, and full token consumption (`pos <= #tokens` emits `parse_error`), feeding parse failures into the unsupported-expression taint pipeline. Verified PASS across 7 malformed cases.

#### `AUDIT-04` [Critical] — Unsupported Expressions Produced Valid TRUE Conditions via Zero/Fallback Substitution
- **Source (`74f2d02`)**: `engine/apl_engine.lua:245-260, 311-313`; also baked into `tests/test_core_and_engines.lua:203`
- **Defect**: When an identifier returned `supported == false`, `eval_ast` substituted `val or 0` and kept evaluating. Consequently, `!buff.unknown.up` (`!0 -> 1`), `buff.unknown.remains<=5` (`0 <= 5 -> 1`), `buff.unknown.stack=0` (`0 == 0 -> 1`), and `raid_event.adds.in>10` (`999 > 10 -> 1`) all evaluated to TRUE.
- **Reproduced Baseline Evidence**: `AUDIT-04` failed on `74f2d02`: `Tainted condition '!buff.unknown.up' must NOT evaluate to true (expected nil, got table)`.
- **Remediation (`09c9f45`)**: Implemented Kleene three-valued taint propagation (`eval_ast -> num, tainted`) across all operators and APL variables. Known-false `&` and known-true `|` short-circuit deterministically; any expression whose truth value depends on an unsupported token or parse error remains tainted and cannot satisfy an action guard. Updated `test_core_and_engines.lua` accordingly. Verified PASS.

#### `AUDIT-07` [Critical] — Stale Recommendations Survived Runtime Failures and Suite Disabling
- **Source (`74f2d02`)**: `core/runtime_manager.lua:160-190`
- **Defect**: `tick()` ended with `return res_rec or self.last_rec` without clearing `self.last_rec`, `self.last_snap`, or `self.last_ctx` when `Util.try` caught a runtime exception or when `cfg.runtime.enabled == false`. After a mid-combat crash, callers and HUD continued displaying the pre-crash recommendation (e.g., `deathmark`).
- **Reproduced Baseline Evidence**: `AUDIT-07` failed on `74f2d02`: `Stale deathmark must NOT survive a runtime failure (unexpected deathmark)`.
- **Remediation (`09c9f45`)**: Captured `local ok, err = Util.try(...)`; on failure or disabled state, cleared `last_snap`/`last_ctx` and replaced `last_rec` with an explicit fail-safe wait recommendation (`RUNTIME_ERROR` or `SUITE_DISABLED`). Verified PASS.

#### `AUDIT-08` [Critical] — `APIAdapter:game_time_ms()` Multiplied Already-Millisecond `core.game_time()` by 1000
- **Source (`74f2d02`)**: `core/api_adapter.lua:179`
- **Authoritative Spec**: `bluesilvi/project-sylvanas` `legacy/_api/core.lua:76-80` (`Get the current game time in milliseconds since the start of the game`).
- **Defect**: `return self._core.game_time() * 1000` produced microseconds (1000x inflation) whenever `izi_sdk` was absent.
- **Reproduced Baseline Evidence**: `AUDIT-08/11/12` failed on `74f2d02`: `core.game_time() is already ms and must not be multiplied by 1000 (expected 543210, got 543210000)`.
- **Remediation (`09c9f45`)**: Returned `self._core.game_time()` directly without multiplying by `1000`. Verified PASS.

#### `AUDIT-18` [Critical] — Empowered Garrote `pmultiplier` Never Reset on Debuff Expiry, Permanently Blocking Single-Target Garrote & Vanish
- **Source (`74f2d02`)**: `engine/combat_state.lua:150-155`, `specs/rogue/assassination.lua:274, 373, 399`
- **Defect**: Casting Garrote from Stealth stored `pmultiplier = 1.5` in `_empowered_dots[tostring(target)][703]` indefinitely. Once that empowered Garrote expired (`garrote_rem == 0`), `get_dot_pmultiplier` continued returning `1.5`, failing `garrote_pmult <= 1.0` in both the ST Garrote refresh rule and the offensive Vanish rule for the remainder of the fight.
- **Reproduced Baseline Evidence**: `AUDIT-15/18` failed on `74f2d02`: `After empowered Garrote expires, Rogue MUST reapply Garrote (not stuck at pmult=1.5) (expected garrote, got mutilate)`.
- **Remediation (`09c9f45`)**: Updated `CombatState:get_dot_pmultiplier(target, spell_id, current_remains)` to immediately clear and return `1.0` when `current_remains <= 0` or entry exceeds 45s TTL, and passed `garrote_rem` from `assassination.lua`. Verified PASS.

---

### High Findings

#### `AUDIT-05` [High] — Incomplete SimulationCraft `variable` Operation Semantics
- **Source (`74f2d02`)**: `engine/apl_engine.lua:194-202, 315-318`
- **Authoritative Spec**: `simulationcraft/simc` (`midnight`) `engine/action/variable.cpp:18-41, 265-335` and `ActionLists.md:365-387`.
- **Defect**: Ignored `op=`, `default=`, `condition=`, and `value_else=`; blindly overwrote variables with `val_ast or 1`.
- **Reproduced Baseline Evidence**: `AUDIT-05` failed on `74f2d02`: `All variable ops must match SimC variable.cpp semantics`.
- **Remediation (`09c9f45`)**: Implemented `set`, `add`, `sub`, `mul`, `div` (div-by-0 -> `0`), `pow`, `mod` (`math.fmod`, mod-by-0 -> `0`), `min`, `max`, `floor`, `ceil`, `reset`, `setif` (`condition`/`value`/`value_else`), `default=`, `print`, `report`, plus explicit unsupported reporting for unknown `op=` values. Verified PASS.

#### `AUDIT-06` [High] — Replay Determinism Check Compared Only 3 of 15+ Recommendation Fields
- **Source (`74f2d02`)**: `telemetry/replay.lua:35-43, 57-69`
- **Defect**: `traces_equal(a, b)` checked only `action_id`, `reason_code`, and `spell_id`, ignoring `reason`, `category`, `target_name`, `confidence`, `hero_tree`, `encounter_overrides`, `alternatives_rejected`, `unsupported_expressions`, `apl_parity`, and `context_summary`.
- **Reproduced Baseline Evidence**: `AUDIT-06` failed on `74f2d02`: `traces_equal must detect differing reason text (expected false, got true)`.
- **Remediation (`09c9f45`)**: Expanded trace projection to all deterministic recommendation fields (excluding wall-clock `eval_time_us`) and replaced `traces_equal` with recursive structural deep comparison reporting exact mismatch paths. Verified PASS.

#### `AUDIT-09` [High] — `EncounterEngine` Keyword Fallbacks Used Regex `|` Inside Lua `string.match` (100% Dead Code)
- **Source (`74f2d02`)**: `data/encounters_midnight.lua:34-42`, `engine/encounter_engine.lua:27`
- **Defect**: Lua patterns do NOT support regex alternation `|`. Patterns like `"soak|eruption|nova|..."` matched only literal pipe-containing text, dropping all unmapped DBM/BigWigs timer bars.
- **Reproduced Baseline Evidence**: `AUDIT-09/23` failed on `74f2d02`: `Keyword 'eruption' must match 'Void Eruption' without spell ID (expected true, got false)`.
- **Remediation (`09c9f45`)**: Replaced pipe-delimited strings with plain lowercase keyword arrays in `data/encounters_midnight.lua` and matched with `low:find(word, 1, true)` in `engine/encounter_engine.lua`. Verified PASS.

#### `AUDIT-10` [High] — Aura Duration Corruption (3600s Poisons -> 3.6s), Millisecond Clock Mismatch (< 1e7), and Missing Channel Cast Timestamps
- **Source (`74f2d02`)**: `engine/combat_state.lua:43-53`, `engine/target_eval.lua:94-95`
- **Defect**:
  1. `if dur > 1000 then dur = dur / 1000 end` divided 1-hour poison durations (`3600` sec) down to `3.6` sec.
  2. `exp > 1e7 and now < 1e7` failed whenever WoW uptime was under 2.77 hours (`game_time < 1e7` ms), producing ~1,800,000s remaining times.
  3. `TargetEval` never queried `get_active_channel_cast_start_time()` / `get_active_channel_cast_end_time()` (`legacy/_api/game_object.lua:210-212`) and never normalized ms cast times to `snap.now`.
- **Reproduced Baseline Evidence**: `AUDIT-10` failed (`expected 3600, got 3.6`); `AUDIT-10b` failed (`Channel start/end times must be extracted`).
- **Remediation (`09c9f45`)**: Added `normalize_aura_times` in `CombatState` and `normalize_cast_times` + channel getter queries in `TargetEval` keyed off `snap.game_time_ms` vs `snap.now`. Verified PASS.

#### `AUDIT-11` [High] — `APIAdapter:write_data_file()` Returned `true` When File I/O API Was Missing
- **Source (`74f2d02`)**: `core/api_adapter.lua:596-610`, `ui/panels.lua:183-195`
- **Defect**: When `self._core` or `core.write_data_file` was absent, `pcall` returned `true`, falsely clearing `Persistence._dirty` and logging `"Exported ..."` in UI.
- **Reproduced Baseline Evidence**: Verified in `AUDIT-08/11/12` (returned `true` on mocked core lacking `write_data_file`).
- **Remediation (`09c9f45`)**: Returned `false` immediately when `core.write_data_file` is absent; `ui/panels.lua` now checks the boolean result and warns on failure. Verified PASS.

#### `AUDIT-12` [High] — WoW Table-Based `LibStub` Rejected by `type(libstub) == "function"`, Preventing BigWigs Bridge Registration
- **Source (`74f2d02`)**: `core/api_adapter.lua:138, 629-645`
- **Defect**: Standard WoW `LibStub` is a callable table (`type(LibStub) == "table"` with `GetLibrary` + `__call` metamethod), not a bare Lua function. Additionally, `listener` was an unretained local variable, and `get_spell_charges` returned `1, 1` when `get_spell_charge` was absent even on cooldown.
- **Reproduced Baseline Evidence**: Verified in `AUDIT-08/11/12` with realistic callable-table `LibStub`.
- **Remediation (`09c9f45`)**: Added `resolve_ace_event()` handling both function and table `LibStub`, retained `self._bw_listener`, and aligned `get_spell_charges` fallback with cooldown state. Verified PASS.

#### `AUDIT-13` [High] — Persistence & Profile Import Used `load`/`loadstring` (String-Metatable / Infinite-Loop DoS), Accepted Type-Corrupting Config Payloads, and Broke on Lua Keyword Keys
- **Source (`74f2d02`)**: `core/config.lua:273-296`, `core/persistence.lua:65-104`, `core/util.lua:171, 191`
- **Defect**:
  1. `load(..., "t", {})` / `setfenv(chunk, {})` still allows infinite loops (`while true do end`) and shared string-metatable method calls (`('a'):rep(1e8)`).
  2. Merging unvalidated tables allowed `return { runtime = 'broken', rotation = 42 }` to overwrite config subtables with primitives, crashing the next tick.
  3. `Util.serialize_lua` emitted unquoted Lua keywords (`{end=1}`), producing invalid syntax.
- **Reproduced Baseline Evidence**: `AUDIT-13` failed on `74f2d02`: `cfg.runtime must remain a table after malformed import (expected table, got string)`.
- **Remediation (`09c9f45`)**: Implemented pure-Lua data-only parser `Util.parse_lua_data` (zero `load`/`loadstring` execution, bounded size & nesting depth), schema type validator `Config.validate_and_merge`, keyword quoting, and deterministic cross-version string quoting. Verified PASS.

#### `AUDIT-15` [High] — Unbounded Long-Session Memory Leaks in `TargetEval._hp_history`, `CombatState._empowered_dots`, and `Util.LAST_ERROR_AT`
- **Source (`74f2d02`)**: `engine/target_eval.lua:25, 37-53`, `engine/combat_state.lua:80, 141-146`, `core/util.lua:7, 35, 65`
- **Defect**: Unit tables keyed by `tostring(unit)` were never evicted after mobs died/despawned, growing monotonically across a raid/M+ session; `TargetEval` also never reset TTD history on boss heal/evade.
- **Reproduced Baseline Evidence**: `AUDIT-15b` failed on `74f2d02`: `Stale TargetEval._hp_history entries must be pruned after TTL (got 120)`.
- **Remediation (`09c9f45`)**: Added periodic TTL pruning (`30s` for `_hp_history`, `45s` for `_empowered_dots`, `256`-label cap on `LAST_ERROR_AT`), heal/evade reset in `_estimate_ttd`, and post-GC steady-state retention assertions in `tests/benchmark.lua` (measured `0.00 KB` retained delta over 10k ticks in Lua 5.4). Verified PASS.

#### `AUDIT-16` [High] — Telemetry Export & Accuracy Defects (Invalid JSON Empty Arrays & Control Chars, Unescaped CSV, Inter-Pull Overcap Bleed, LuaJIT Pattern Crash)
- **Source (`74f2d02`)**: `telemetry/telemetry.lua:12-18, 77-89, 102-123, 206-290`, `core/util.lua:203-251`
- **Defect**:
  1. Empty JSON arrays (`decisions`, `casts`, `snapshots`, `errors`) serialized as `{}` instead of `[]`.
  2. `Util.encode_json` left ASCII control chars (`U+0000`–`U+001F`) unescaped; an initial pattern-based fix with `\000` also exposed a LuaJIT 2.1 `malformed pattern (missing ']')` crash.
  3. `export_csv` did not quote/escape commas or quotes per RFC 4180.
  4. Leaving combat never reset `last_energy`/`last_cp`, falsely triggering energy overcap on tick 1 of the next pull.
  5. Shared `Telemetry` hardcoded Rogue spell IDs (`32645`, `703`, `1943`) and omitted recorded errors from HTML audit reports.
- **Reproduced Baseline Evidence**: `AUDIT-16` failed on `74f2d02` (`"decisions":{}` instead of `[]`); LuaJIT run exposed `\000` pattern crash before byte-loop fix.
- **Remediation (`09c9f45`)**: Added `Util.json_array`, LuaJIT-safe byte-loop `json_escape`, `Util.csv_escape`, OOC state reset, spec-declared `telemetry_auras()`, HTML `&#39;` escaping + error table. Verified PASS on Lua 5.4, LuaJIT 2.1, and `jq`.

#### `AUDIT-17` [High] — Severe UI State Desynchronization (Profile Switches Clobbered Next Frame; Dead `kb_cooldowns` & `combo_rot_mode`)
- **Source (`74f2d02`)**: `ui/astro_ui.lua:33, 37, 70-129, 229, 266-274`, `ui/panels.lua:163-195`, `ui/control_panel.lua:24-26`
- **Defect**:
  1. `astro_ui.lua:229` omitted the `on_profile_applied` callback to `Panels.render_profiles`, so clicking Raid/Mythic+/Training Dummy/Open World was immediately overwritten on the next frame by stale menu element values during `sync_from_menu`.
  2. `kb_cooldowns` was displayed on Dashboard and Control Panel but never synced in `sync_from_menu`.
  3. `combo_rot_mode` was created with 0-based default index `0` (docs specify 1-based), never added to the Rotation tab, and never synced.
  4. F9 toggle called `:set_state()` without falling back to `:set()` and never updated `cfg.ui.windowOpen`.
  5. `control_panel_helper:on_update` ran in the render callback instead of `on_update`.
- **Reproduced Baseline Evidence**: `AUDIT-17` failed on `74f2d02`: `Profile switch to training_dummy must survive next ui_ctrl.sync() (expected false, got true)`.
- **Remediation (`09c9f45`)**: Implemented bidirectional `push_to_menu` wired to `render_profiles`, oscillation-free `kb_cooldowns` <-> `cb_use_cds` reconciliation, rendered & synced `combo_rot_mode` via `combo_list`, safe `:set`/`:set_state` helper, and moved `cp_helper:on_update` into `ui_ctrl.sync()`. Verified PASS.

---

### Medium Findings

#### `AUDIT-14` [Medium] — Lifecycle & Error Telemetry Gaps (`legit_spell_cast`, Recommend-Mode Defensive Lockout, Backward Clock Freeze)
- **Source (`74f2d02`)**: `main.lua:16-35`, `core/runtime_manager.lua:121-175`
- **Defect**: `main.lua` never wired `core.register_on_legit_spell_cast_callback` (despite documenting it) and did not route `main.on_update` UI errors to `telemetry:record_error`. Manual defensive casts in Recommend-Only mode never engaged `DefensiveEngine` lockout. Backward clock jumps permanently froze throttled `tick()`.
- **Reproduced Baseline Evidence**: `AUDIT-14` failed on `74f2d02`: `Manual defensive cast via on_spell_cast must engage DefensiveEngine lockout`.
- **Remediation (`09c9f45`)**: Wired `register_on_legit_spell_cast_callback`, routed `main.on_update` errors to telemetry, triggered `defensive:mark_used` on player defensive casts, and added backward-clock guards in `RuntimeManager` and `DefensiveEngine`. Verified PASS.

#### `AUDIT-19` [Medium] — Rotation Logic & Fallback Bugs (`allowPooling=false`, Action-Scoped APL Tokens, `DefensiveEngine` Feint Fallback, OOC Stealth Guard)
- **Source (`74f2d02`)**: `specs/rogue/assassination.lua:96-102, 180, 215-226, 461-465`, `engine/defensive_engine.lua:78`
- **Defect**:
  1. `cfg.rotation.allowPooling == false` (Open World profile) still returned `pool_energy` instead of spending Envenom.
  2. Unqualified APL tokens `remains`/`refreshable`/`pmultiplier` resolved to Garrote even while evaluating `rupture`.
  3. APL `action_ready_fn` omitted `garrote` cooldown checks.
  4. `DefensiveEngine` required `inc_pct >= 8` for Feint, breaking HP% fallback when `health_prediction` was absent.
  5. OOC Auto-Stealth needlessly required `cd.vanish`.
- **Reproduced Baseline Evidence**: `AUDIT-19/21` (`unexpected pool_energy`), `AUDIT-19b` (Feint fallback failed), and `AUDIT-19c` (`unexpected rupture`) all failed on `74f2d02`.
- **Remediation (`09c9f45`)**: Fixed all five conditions cleanly and decoupled spec kits (`defensive_kit`, `interrupt_kit`, `cooldown_sync_pairs`, `telemetry_auras`) out of shared engines into `Assassination`. Verified PASS.

#### `AUDIT-20` [Medium] — Documentation vs. Implementation Discrepancies Across 7 Files
- **Source (`74f2d02`)**: `data/apl_rogue_assassination.lua:2-3`, `docs/API_CAPABILITIES.md:19,22,51,52,59`, `docs/TEST_REPORT.md:23,24,29,48,63`, `docs/TESTING_STRATEGY.md:36`, `docs/ARCHITECTURE.md:105,162`, `docs/ROADMAP.md:17,21,35`, `docs/RISK_REGISTER.md:5-11`
- **Defect**: Multiple docs overstated or misnamed implemented behavior: claimed `apl_rogue_assassination.lua` (30 curated lines) was the full upstream APL (49 lines); wrong settings filename (`sylvanas_dps_suite_settings.lua` vs `SylvanasDPSSuite/user_settings.lua`); wrong profile ID (`dummy` vs `training_dummy`); wrong override names & field (`rec.eval_us` vs `rec.eval_time_us`); claimed unimplemented tier-set detection & Caustic Spatter rotation logic; claimed `api_adapter.lua` forbidden-API test existed before `AUDIT-20` added it; referenced nonexistent test function names in `RISK_REGISTER.md`.
- **Remediation**: Corrected all documentation in the separate documentation commit following `09c9f45` and added static forbidden-API check `AUDIT-20` to `tests/test_audit_regressions.lua`.

#### `AUDIT-21` [Medium] — Dead `cfg.movement.trackFacing`, Unchecked LoS Gate in Assassination, and Missing Mana Projection in `ResourcePred`
- **Source (`74f2d02`)**: `engine/movement.lua:10-33`, `specs/rogue/assassination.lua:240`, `engine/resource_pred.lua:17-66`
- **Defect**: `Movement` never computed `is_facing` despite `cfg.movement.trackFacing`; `Assassination` ignored `ctx.movement.in_los` and hardcoded `6.5` yds; `ResourcePred` documented Mana projection for Healers without computing it.
- **Reproduced Baseline Evidence**: `AUDIT-19/21` (LoS check) and `AUDIT-21b` (`is_facing == nil`, mana projection missing) failed on `74f2d02`.
- **Remediation (`09c9f45`)**: Implemented dot-product `is_facing`, enforced `ASSA_OUT_OF_LOS` and `ctx.movement.in_melee`, and added `mana` / `projected_mana` across all horizons. Verified PASS.

#### `AUDIT-22` [Medium] — Shared Engines Hardcoded Rogue-Specific Logic (`PredictiveEngine`, `EncounterEngine`, `DefensiveEngine`, `InterruptEngine`, `Telemetry`)
- **Source (`74f2d02`)**: `engine/predictive_engine.lua:54-81`, `engine/encounter_engine.lua:212,244`, `engine/defensive_engine.lua:7-12`, `engine/interrupt_engine.lua:8-10`, `telemetry/telemetry.lua:116-120`
- **Defect**: Shared Brain engines hardcoded Rogue spell IDs and spell names, violating the multi-spec separation requirement.
- **Remediation (`09c9f45`)**: Refactored all five shared modules to consume spec-declared hooks (`cooldown_sync_pairs`, `defensive_kit`, `interrupt_kit`, `telemetry_auras`) via `RotationEngine` while retaining backward-compatible defaults for standalone unit tests. Verified PASS.

#### `AUDIT-23` [Medium] — `BigWigs_StopBar` Key vs. Text Mismatch Never Cancelled Active BigWigs Timers
- **Source (`74f2d02`)**: `core/api_adapter.lua:634-639`, `engine/encounter_engine.lua:73-77`
- **Defect**: `BigWigs_StartBar` keyed `_timers` by `tostring(key)` while `BigWigs_StopBar` passed bar `text`, so `cancel_timer` looked up the wrong key and left cancelled bars active until expiration.
- **Reproduced Baseline Evidence**: Verified in `AUDIT-09/23` (`cancel_timer("Void Eruption")` failed to clear timer stored under `"bw_key_1"`).
- **Remediation (`09c9f45`)**: Stored `raw_text` on every timer and updated `EncounterEngine:cancel_timer` to match by `id`, `raw_text`, or `name`. Verified PASS.

#### `AUDIT-24` [Low] — Test Harness Gaps (`MockAdapter` Missing Channel Methods, Benchmark Missing Post-GC Measurement, Scenario 12 Incomplete)
- **Source (`74f2d02`)**: `tests/mock_adapter.lua:71-73`, `tests/benchmark.lua:41-59`, `tests/test_assassination.lua:231-243`
- **Defect**: `MockAdapter` lacked `get_active_channel_cast_start_time`/`end_time`; `benchmark.lua` only warmed up 50 ticks (inside the 600-slot ring buffer) and omitted post-GC retained heap measurement; Scenario 12 skipped `1752` Mutilate, `121411` Crimson Tempest, and `unsupported_expressions` assertions.
- **Remediation (`09c9f45`)**: Added channel methods to `MockAdapter`, 650-tick ring-buffer-saturating warmup + post-GC retention assertions to `benchmark.lua`/`run_tests.lua`, and complete assertions to Scenario 12. Verified PASS.

---

## Remaining Limitations (Unchanged After Remediation)

1. **No Live WoW Midnight 12.1.7 / Project Sylvanas Execution**: All verification occurred offline in `Lua 5.4.6` and `LuaJIT 2.1` via `MockAdapter` and stubbed `core`/`LibStub` globals. Live game-object userdata behavior, `core.register_on_unload_callback` presence, `core.write_data_file` permissions, and real frame-time overhead require in-client verification.
2. **Curated Assassination APL Subset**: `data/apl_rogue_assassination.lua` implements a 30-line curated subset of upstream `rogue_assassination.simc` (49 actions). Upstream lines covering `precombat` consumables/flasks, `potion`, `use_items` trinket-slot sync variables, and `invoke_external_buff` remain intentionally omitted or handled by `CooldownMgr`.
3. **Unimplemented Midnight Sub-Mechanics**: Tier-set bonus detection and `Caustic Spatter` (`421976`) proc-target routing are not yet implemented in `specs/rogue/assassination.lua`.
4. **Empty Persistence Migrations**: `core/persistence.lua` schema version is `1` with an empty `MIGRATIONS` table; schema-upgrade paths will be exercised when `v2` is introduced.
5. **Single Reference Specialization**: Only Assassination Rogue is implemented; Outlaw, Subtlety, and Healer modules remain scheduled for Phase 7.
