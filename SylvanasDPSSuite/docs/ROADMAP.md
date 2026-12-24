# Implementation Roadmap — SylvanasDPSSuite

## Phase 0 — Discovery & Architecture Validation (Complete)
- Audit existing `warolee/tv` codebase (`astro_custom_ui`, `MythicMechanicsSuite`, `MidnightFallsDirge`, `ScienceAHBot`).
- Audit Sylvanas `_api` stubs (`core.lua`, `game_object.lua`, `enums.lua`, `buff_db.lua`, `modules/*`, `utility/*`) and IZI SDK examples (`celestial_unholy_death_knight`, `fire_mage_example`).
- Verify WoW Midnight 12.x (12.0.5 / 12.1.7) Rogue spell/buff/talent IDs and APLs against `simulationcraft/simc` (`midnight` branch).
- Install `lua5.4` / `luac5.4` for deterministic offline testing and benchmarking.
- Produce `ARCHITECTURE.md`, `API_CAPABILITIES.md`, `ROADMAP.md`, `DECISIONS.md`, `RISK_REGISTER.md`, and `TESTING_STRATEGY.md`.

## Phase 1 — Core Foundation & Configuration (Complete in v1.0.0)
- Implement `core/util.lua` (fault boundaries, throttled errors, ring buffers).
- Implement `core/api_adapter.lua` (strict Live Sylvanas + Offline Mock boundary).
- Implement `core/config.lua` and `core/persistence.lua` (profiles, import/export, schema-versioned `scripts_data/` save/load).
- Implement `core/class_registry.lua` (multi-spec DPS & future Healer registration).

## Phase 2 — Combat State, Targets, Resources & Cooldowns (Complete in v1.0.1)
- Implement `engine/combat_state.lua` (per-tick snapshot caching, buff/debuff/pandemic tracking, ms/sec clock normalization, TTL-pruned empowered DoT snapshots).
- Implement `engine/target_eval.lua` (enemy clusters, priority targets, smoothed TTD with heal reset & TTL pruning, channel timestamps, ally triage hook).
- Implement `engine/resource_pred.lua` (1s/3s/5s/10s/15s/30s Energy/CP/Mana forecasting & overcap checks).
- Implement `engine/cooldown_mgr.lua` (cooldown & charge forecasting, sync checks, TTD gating, trinkets/racials).
- Implement `engine/movement.lua` (standing/moving timers, range, facing dot-product, LoS).

## Phase 3 — Encounter, Defensive, Interrupt & Predictive Engines (Complete in v1.0.1)
- Implement `engine/encounter_engine.lua` (BW/DBM bridge with table-LibStub + bar-text cancellation, plain keyword heuristics, Midnight profiles, spec-agnostic explainable overrides).
- Implement `engine/defensive_engine.lua` (physical/magical incoming damage, HP% Feint/Evasion fallback when `health_prediction` is absent, spec-declared defensive kit).
- Implement `engine/interrupt_engine.lua` (interruptible cast scanner, progress gating, channel-conflict warnings, spec-declared interrupt kit).
- Implement `engine/predictive_engine.lua` (1s–30s horizon evaluator comparing immediate vs delayed actions via spec-declared `cooldown_sync_pairs`).

## Phase 4 — SimC APL Engine & Rotation Synthesis (Complete in v1.0.1)
- Implement `engine/apl_engine.lua` (SimC `%`/`%%`/`<?`/`>?`/`^`/`floor`/`ceil`/`+`/`@` operators, strict parser validation, Kleene 3-valued taint propagation, full SimC variable operations, action-scoped DoT tokens).
- Implement `engine/rotation_engine.lua` (unified recommendation pipeline with `reason_code`, `reason`, `alternatives_rejected`, and `encounter_overrides`).

## Phase 5 — Assassination Rogue Reference Module (Complete in v1.0.1)
- Implement `specs/rogue/spells_rogue.lua` and `specs/rogue/talents_rogue.lua` (Midnight 12.1.7 verified IDs).
- Implement `specs/rogue/assassination.lua` (Deathstalker + Fatebound, Implacable Apex, Improved Garrote snapshotting with expiry reset, Crimson Tempest bleed spreading, Deathmark+Kingsbane+Vanish sync, Darkest Night 7-CP pooling/FoK 1-CP cap, Envenom chaining, Thistle Tea, Mark for Death, Poisons, Tricks of the Trade).
- Embed curated 30-line `data/apl_rogue_assassination.lua` subset and validate SimC parity.

## Phase 6 — UI, Telemetry, Replay & Adversarial QA Audit (Complete in v1.0.1)
- Implement `ui/astro_ui.lua` (bidirectional `push_to_menu` sync, `combo_rot_mode`, `kb_cooldowns` reconciliation), `ui/panels.lua`, `ui/hud.lua`, `ui/control_panel.lua`.
- Implement `telemetry/telemetry.lua` (RFC 8259 JSON, RFC 4180 CSV, HTML audit with errors) and `telemetry/replay.lua` (deep structural determinism comparison).
- Run 48 automated tests + 10k-tick steady-state retention benchmarks on both `Lua 5.4.6` and `LuaJIT 2.1`; record results in `AUDIT_REPORT.md`, `FIX_REGISTER.md`, and `TEST_REPORT.md`.

## Phase 7 — Future Spec & Feature Expansion (Post-v1.0.1)
- Add Midnight tier-set bonus detection and `Caustic Spatter` (`421976`) target-priority routing in `specs/rogue/assassination.lua`.
- Add `specs/rogue/outlaw.lua` and `specs/rogue/subtlety.lua`.
- Add Healer archetype module (`role = "healer"`) leveraging `TargetEval.allies`, `ResourcePred` Mana horizons, and `DefensiveEngine` triage.
- Integrate Warcraft Logs CSV/JSON import into `telemetry/replay.lua` for automated post-raid rotation diffing and execute live WoW Midnight client validation.
