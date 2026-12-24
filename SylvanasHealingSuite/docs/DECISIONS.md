# Architecture Decision Records — SylvanasHealingSuite

## ADR-001: Separate Directory & Dedicated Branch (`feat/sylvanas-healing-suite`)
- **Date:** 2026-12-24
- **Status:** Accepted
- **Context:** The existing `SylvanasDPSSuite` v1.1.0 runs cleanly in the live client and passes `60/60` offline tests. The user explicitly requested a new `SylvanasHealingSuite` directory, preserving `SylvanasDPSSuite`, on a separate development branch.
- **Decision:** Branch `feat/sylvanas-healing-suite` from `main` (`1b4b838`). Create `SylvanasHealingSuite/` as a standalone Project Sylvanas plugin (copying `astro_custom_ui/` locally because Sylvanas resolves `require(...)` per plugin root). Leave `SylvanasDPSSuite/` untouched.
- **Consequences:** Zero risk of regressing the working DPS Suite; self-contained deployment folder in Sylvanas `scripts/`.

## ADR-002: Strictly Informational / Manual-Control Safety Boundary
- **Date:** 2026-12-24
- **Status:** Accepted
- **Context:** Phase 1 explicitly requires leaving gameplay inputs under manual player control while providing analysis, visualizations, and recommendations.
- **Decision:** `SylvanasHealingSuite` NEVER exposes or invokes `core.input.cast_*`. Static QA scan (`test_adversarial_audit.lua`) enforces zero cast-API references across all production files.

## ADR-003: Dual-Season Architecture — Season 2 Live Default + Season 3 PTR Feature Flag
- **Date:** 2026-12-24
- **Status:** Accepted
- **Context:** User requested building for both Season 2 (live `12.1.7.71586`) and Season 3 readiness (`12.2.0.71601 PTR`). Unconfirmed PTR tuning must not silently alter live Season 2 behavior.
- **Decision:** Default `seasonMode = "season2_live"` (`season3Experimental = false`) loads Season 2 tier sets (`1296619`/`1296620`), live coefficients, and Season 2 encounters (`data/encounters_midnight_s2.lua`). Enabling `seasonMode = "season3_ptr"` or `season3Experimental = true` layers `specs/monk/season3_compat.lua` (`MID3` Void Cocoon `1322239`/`1322240`/`1325195`, Dec 3/15 PTR tuning) and `data/encounters_midnight_s3_ptr.lua` (`experimental = true`).

## ADR-004: Honest Handling of Documented Project Sylvanas API Gaps
- **Date:** 2026-12-24
- **Status:** Accepted
- **Context:** Verified `bluesilvi/project-sylvanas` `legacy/_api` stubs lack `get_all_players`, `get_all_enemies`, `get_aura_by_id`, `register_on_combat_log_callback`, `core.game_ui.get_instance_info`, native raid subgroup index, native `is_connected`, incoming heals from other healers, heal-absorb numeric values, and native `polygon`/`arc` draw primitives.
- **Decision:** Every API dependency is classified in `core/api_capabilities.lua`. Missing features degrade cleanly with explicit source/uncertainty tags (`subgroup_source = "virtual_index"`, `connection_source = "inferred_from_visibility_and_position"`, `measurement_mode = "observed_delta_estimated"`, `unknown_factors` in `PredictionEngine`). Encounter drawings never fabricate world coordinates for timer-only alerts.

## ADR-005: Healing Specialization Contract v3 (`core/spec_registry.lua`)
- **Date:** 2026-12-24
- **Status:** Accepted
- **Context:** Phase 1 implements Mistweaver Monk exclusively, but Restoration Shaman and Holy Paladin must be addable later without core rewrites.
- **Decision:** Generalize spec contracts to `CONTRACT_VERSION = 3` covering `spell_registry`, `talent_registry`, `hot_aura_ids`, `external_absorb_ids`, `dispel_capabilities`, `watched_cooldowns`, `mana_model_hooks`, `combat_state_hooks`, `resource_model`, `analyze(ctx)`, `recommend(ctx)`, `config_defaults`, `validate_config`, and `season_overlay`. Zero Mistweaver spell IDs appear in `core/`, `engine/`, `drawing/`, `profiles/`, `ui/`, or `telemetry/`.

## ADR-006: Decoupled Analysis & Rendering Loops with Top-Level Fault Isolation
- **Date:** 2026-12-24
- **Status:** Accepted
- **Context:** Encounter drawing must never crash or stall healing analysis, and frame-rate rendering differs from analytical cadence.
- **Decision:** `RuntimeManager` maintains independent `analysisIntervalMs` (default `50 ms`) and `drawIntervalMs` (default `33 ms`) clocks guarded against backward clock jumps. `tick_draw()` runs inside top-level `pcall`, logging failures to `draw_failures` without modifying or clearing `last_rec`. `tick_analysis()` failures replace `last_rec` with fail-safe `RUNTIME_ERROR` so stale advice is never shown.
