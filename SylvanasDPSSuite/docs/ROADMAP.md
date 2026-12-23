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

## Phase 2 — Combat State, Targets, Resources & Cooldowns (Complete in v1.0.0)
- Implement `engine/combat_state.lua` (per-tick snapshot caching, buff/debuff/pandemic tracking, talent/hero/tier detection).
- Implement `engine/target_eval.lua` (enemy clusters, priority targets, smoothed TTD, ally triage hook).
- Implement `engine/resource_pred.lua` (1s/3s/5s/10s/15s/30s Energy/CP/Mana forecasting & overcap checks).
- Implement `engine/cooldown_mgr.lua` (cooldown & charge forecasting, sync checks, TTD gating, trinkets/racials).
- Implement `engine/movement.lua` (standing/moving timers, range, facing, LoS).

## Phase 3 — Encounter, Defensive, Interrupt & Predictive Engines (Complete in v1.0.0)
- Implement `engine/encounter_engine.lua` (BW/DBM bridge + Midnight encounter profiles + explainable overrides).
- Implement `engine/defensive_engine.lua` (physical/magical incoming damage + encounter raid/tank alerts).
- Implement `engine/interrupt_engine.lua` (interruptible cast scanner, progress gating, channel-conflict warnings).
- Implement `engine/predictive_engine.lua` (1s–30s horizon evaluator comparing immediate vs delayed actions).

## Phase 4 — SimC APL Engine & Rotation Synthesis (Complete in v1.0.0)
- Implement `engine/apl_engine.lua` (SimC APL parser, expression AST evaluator, variable/call-list execution, unsupported-expression reporting).
- Implement `engine/rotation_engine.lua` (unified recommendation pipeline with `reason_code`, `reason`, `alternatives_rejected`, and `encounter_overrides`).

## Phase 5 — Assassination Rogue Reference Module (Complete in v1.0.0)
- Implement `specs/rogue/spells_rogue.lua` and `specs/rogue/talents_rogue.lua` (Midnight 12.1.7 verified IDs).
- Implement `specs/rogue/assassination.lua` (Deathstalker + Fatebound, Implacable Apex, Improved Garrote snapshotting, Crimson Tempest bleed spreading, Deathmark+Kingsbane+Vanish sync, Darkest Night 7-CP pooling/Shiv trick, Envenom chaining, Caustic Spatter, Thistle Tea, Mark for Death, Poisons).
- Embed `data/apl_rogue_assassination.lua` and validate SimC parity.

## Phase 6 — UI, Telemetry, Replay & Quality Assurance (Complete in v1.0.0)
- Implement `ui/astro_ui.lua`, `ui/panels.lua`, `ui/hud.lua`, `ui/control_panel.lua` (Dashboard, Rotation, Encounter, Diagnostics, Profiles).
- Implement `telemetry/telemetry.lua` (JSON/CSV/HTML combat audit export) and `telemetry/replay.lua` (offline deterministic replay).
- Run comprehensive unit, integration, 12-scenario regression, API contract, replay, and 10k-tick performance benchmarks; record results in `TEST_REPORT.md`.

## Phase 7 — Future Spec Expansion (Post-v1.0.0)
- Add `specs/rogue/outlaw.lua` (Roll the Bones Midnight stages, Gravedigger, Preparation, Coup de Grace) and `specs/rogue/subtlety.lua` (Ancient Arts, Shadow Dance alignment, Secret Technique).
- Add Healer archetype module (`role = "healer"`) leveraging `TargetEval.allies` and `DefensiveEngine` triage.
- Integrate Warcraft Logs CSV/JSON import into `telemetry/replay.lua` for automated post-raid rotation diffing.
