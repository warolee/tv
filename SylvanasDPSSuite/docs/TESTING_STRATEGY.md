# Testing Strategy — SylvanasDPSSuite

## 1. Objectives
Every subsystem and rotation rule must be verified deterministically **outside** the live WoW client via `lua5.4 tests/run_tests.lua`, without fabricating gameplay validation. Live in-game verification checklist items are tracked separately from offline automated proof.

## 2. Test Pyramid

1. **Unit Tests (`tests/test_core_and_engines.lua`)**
   - `Config` & `Persistence`: profile switching, import/export round-trip, corrupted payload rejection, schema migration.
   - `ClassRegistry`: multi-spec registration, spec auto-selection, unsupported spec dormancy.
   - `CombatState`: resource reading, buff/debuff stacks & remaining time, Pandemic `30%` refresh threshold calculation, multi-ID spell resolution.
   - `TargetEval`: cluster counting, TTD calculation, short-lived vs boss classification, CC-weak/immune filtering, ally triage sorting.
   - `ResourcePred`: 1s/3s/5s/10s/15s/30s Energy & CP projection, time-to-cap, overcap detection.
   - `CooldownMgr`: cooldown & charge recharge forecasting, Deathmark/Kingsbane alignment, TTD gating.
   - `EncounterEngine`: BW/DBM timer ingestion, stale timer cleanup, forced-movement CD hold, priority-add pooling, raid-wide defensive triggers, interrupt conflicts.
   - `PredictiveEngine`: immediate vs delayed trade-off scoring across horizons.
   - `APLEngine`: tokenization, AST parsing, operator precedence (`&`, `|`, `!`, `>?`, `<?`, arithmetic), variable resolution, unsupported-expression reporting.
   - `DefensiveEngine` & `InterruptEngine`: physical vs magical split, non-overlap lockout, cast-progress delay, priority kick filtering.

2. **Rotation Integration & Regression Tests (`tests/test_assassination.lua`)**
   - Single-target Deathstalker (Garrote -> Deathstalker's Mark -> Rupture -> Deathmark + Kingsbane + Envenom sync -> 7-CP Darkest Night Envenom + 6-CP Shiv trick).
   - Single-target Fatebound (5+ CP Envenom/Rupture, Ambush proc, Thistle Tea recovery).
   - Sustained AoE (Crimson Tempest bleed spreading -> Fan of Knives -> Envenom + Scent of Blood CD gate).
   - Short-lived enemies (TTD < threshold holds Deathmark/Kingsbane & skips low-value Rupture).
   - Priority-target encounter (`Mark for Death` swap / focus bleed priority).
   - Resource starvation (graceful `pool` / `wait` recommendation + Thistle Tea).
   - Resource overcapping (high-energy Envenom priority + telemetry overcap detection).
   - Cooldown desynchronization (Kingsbane held briefly for imminent Deathmark vs sent on >52s CD).
   - Movement-heavy encounter (EncounterEngine forced movement in 3s delays Deathmark).
   - Unexpected target loss (mid-combat target despawn/death cleanly recovers without nil errors).
   - Missing API data (degraded `MockAdapter` with missing `health_prediction` / `DBM` / `get_ping`).
   - Unsupported talents / APL tokens (reported in `diagnostics.unsupported_expressions`, never crashed).
   - Patch spell-ID variants (`196819` vs `32645` Envenom, `1247227` vs `121411` Crimson Tempest).

3. **API Contract Tests (`tests/test_core_and_engines.lua`)**
   - Inspects `core/api_adapter.lua` call sites against the verified Sylvanas API surface (`API_CAPABILITIES.md`) and asserts strict adapter isolation (no `specs/*` or `engine/*` module directly indexes global `core`).

4. **Combat Replay & Telemetry Export Tests (`tests/test_replay_and_telemetry.lua`)**
   - Multi-phase fight recording -> JSON export -> CSV export -> HTML audit report generation -> deterministic offline replay verifying identical recommendation sequence & evaluation reasons.

5. **Performance Benchmarks (`tests/benchmark.lua`)**
   - Measures `10,000` full Brain + Assassination evaluation ticks in both Single-Target and 8-target AoE scenarios using wall-clock microsecond timing and `collectgarbage("count")` memory delta.
