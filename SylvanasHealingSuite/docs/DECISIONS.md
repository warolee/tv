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

## ADR-007: Self-Contained Replay Shim & Dynamic Spec Descriptor Hooks
- **Date:** 2026-12-24
- **Status:** Accepted
- **Context:** Phase E adversarial audit found `telemetry/replay.lua` lazily importing `tests/mock_adapter` (`BUG-16`), and Mistweaver exporting static `dispel_capabilities` (`BUG-06`) and `external_absorb_ids` (`BUG-08`) that hid `Improved Detox` and S3 `Void Cocoon` from `GroupState`.
- **Decision:** Replace `tests/mock_adapter` in `telemetry/replay.lua` with a self-contained offline replay unit/adapter shim (zero `tests/` coupling in production code). Export `ctx`-aware functions for `dispel_capabilities` and `external_absorb_ids` on the Mistweaver Contract v3 descriptor (matching `core/spec_registry.lua`). Remove hardcoded `BUFF_TYPE_NAMES` integers (`BUG-09`).
- **Consequences:** Clean production dependency graph, accurate talent/season awareness in `GroupState`, and strict reliance on `adapter:buff_types()` for numeric dispel enums.

## ADR-008: Do Not Force Global `jit.off()` in Production (`[PERF-01]`)
- **Date:** 2026-12-24
- **Status:** Accepted
- **Context:** On Linux LuaJIT 2.1 CLI, default JIT exhibits trace thrashing (`5p 1.425 ms` med vs `0.450 ms` med under `-joff`).
- **Decision:** Do **not** call `jit.off()` inside production plugin code, because Project Sylvanas's embedded host VM may behave differently from standalone LuaJIT CLI. Report Lua 5.4, LuaJIT default, and LuaJIT `-joff` numbers transparently in `docs/PERFORMANCE_REPORT.md` and target root-trace stability in Phase 2 (`H-17`).

## ADR-009: Seven-Status API Capability Taxonomy (`verified_live = 0`)
- **Date:** 2026-12-25
- **Status:** Accepted
- **Context:** Phase 1 used a single `verified` status, risking confusion between offline stub checks and real live WoW client verification.
- **Decision:** Split `verified` into `verified_offline` (`5`) and `verified_live` (`0`) in `core/api_capabilities.lua` (`[P2-BUG-11]`), exposing all 7 statuses read-only in Panel 9 (`Panels.render_api_diagnostics`). Offline mock tests never promote entries to `verified_live`.

## ADR-010: Reactive Emergency vs Forecast Confidence Separation (`[P2-BUG-03]`)
- **Date:** 2026-12-25
- **Status:** Accepted
- **Context:** Degraded 5-second forecast confidence (`health_prediction` unavailable, few trend samples) previously pulled down confidence on immediate `0s` reactive emergencies (e.g., Life Cocoon on a critically injured tank).
- **Decision:** Keep reactive `0s` emergencies at their native reactive confidence while clamping forecast-driven holds/pre-ramps to `prediction.primary.confidence`.

## ADR-011: Zero-`jit.off()` Hot-Path Pooling & Batched Optimistic `pcall` Boundaries (`[PERF-01]`)
- **Date:** 2026-12-25
- **Status:** Accepted
- **Context:** Profiling revealed register-coalescing aborts in `health_analysis.lua`, `4,005` trace blacklists in `drawing/primitives.lua`, inner-loop `pcall` overhead, and heavy per-tick table allocation across engines and `mistweaver.lua`.
- **Decision:** Refactor hot paths with low-register splits, pooled scratch tables (`_POOLED_DIAG`, `RingBuffer:at()`), single optimistic batched `pcall`s with per-item safe fallback, integer array clearing, plain-table fast paths in `geometry.lua`/`primitives.lua`, and cached `palette.lua` resolvers — preserving all defensive checks and never calling `jit.off()` or altering `jit.opt`.

## ADR-012: Guard `combat` Snapshot Reuse Behind `pool ~= nil` (`M.recommend` vs `M.analyze`)
- **Date:** 2026-12-25
- **Status:** Accepted
- **Context:** `Mistweaver.recommend()` runs on the hot path directly after `CombatState:capture()` with `pool = _POOLED_DIAG`, whereas external callers and unit tests calling `Mistweaver.analyze(ctx)` may mutate unit state (`_channel_id`, `_moving`) after snapshot capture.
- **Decision:** Trust `combat.moving` and `combat.active_channel_spell_id` directly when `pool ~= nil` (avoiding redundant `pcall`s in steady-state ticks), while still polling the player unit on the public `M.analyze()` (`pool == nil`) path whenever the snapshot does not report them active.


