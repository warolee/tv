# Testing Strategy — SylvanasDPSSuite

## 1. Objectives
Every subsystem and rotation rule must be verified deterministically **outside** the live WoW client via both `lua5.4 tests/run_tests.lua` and `luajit tests/run_tests.lua` (Lua 5.1 ABI), without fabricating gameplay validation. Live in-game verification checklist items are tracked separately in `KNOWN_ISSUES.md` and `TEST_REPORT.md`.

## 2. Test Pyramid

1. **Unit Tests (`tests/test_core_and_engines.lua` — 12 tests)**
   - `Config` & `Persistence`: profile switching, pure-data import/export round-trip, corrupted payload rejection, debounced flush.
   - `ClassRegistry`: multi-spec registration, spec auto-selection, unsupported spec dormancy.
   - `CombatState`: resource reading, buff/debuff stacks & remaining time, Pandemic `30%` refresh threshold, stealth-empowered Garrote snapshot.
   - `TargetEval`: cluster counting, TTD calculation, CC-weak/immune filtering, ally triage sorting.
   - `ResourcePred`: 1s/3s/5s/10s/15s/30s Energy, CP & Mana projection, time-to-cap, overcap detection.
   - `EncounterEngine`: BW/DBM timer ingestion, stale timer cleanup, overrides.
   - `APLEngine`: tokenization, AST parsing, variables, `call_action_list`, Kleene taint rejection, unsupported-token reporting.
   - `DefensiveEngine` & `InterruptEngine`: physical vs magical split, cast-progress delay, channel-conflict warnings.
   - `RuntimeManager` lifecycle & nil-safe headless UI initialization.

2. **Rotation Integration & Regression Tests (`tests/test_assassination.lua` — 12 scenarios)**
   - Single-target Deathstalker (synced `Deathmark` -> `Kingsbane` -> `Vanish` -> 6-CP `Fan of Knives` -> 7-CP `Darkest Night` `Envenom`).
   - Single-target Fatebound (`5+ CP` `Envenom` chain, `Mutilate` filler).
   - Sustained AoE (`Crimson Tempest` bleed spreading + `Scent of Blood` CD gate).
   - Short-lived enemies (TTD gating skips `Deathmark`/`Rupture` -> `Envenom`).
   - Priority-target encounter (`Mark for Death` swap).
   - Resource starvation (`Thistle Tea` -> `wait_energy`).
   - Resource overcapping (high-energy `Envenom` + telemetry overcap tracking).
   - Cooldown desynchronization (`Deathmark` held 3s for `Kingsbane`).
   - Movement-heavy encounter (upcoming forced movement delays `Deathmark`).
   - Unexpected target loss (mid-combat target death recovers cleanly).
   - Missing API data (degraded capabilities fall back gracefully).
   - Unsupported APL expressions & Patch spell-ID variants (`196819` Envenom, `1752` Mutilate, `121411` Crimson Tempest, `raid_event.adds.in`).

3. **Adversarial Audit Regression & API Contract Tests (`tests/test_audit_regressions.lua` — 22 tests)**
   - Reproduces and locks down every finding from `AUDIT_REPORT.md` (`AUDIT-01` through `AUDIT-24`), including SimC operator/variable/parser/taint semantics, deep replay equality, runtime fail-safe invalidation, `core/api_adapter.lua` forbidden-API scan (`AUDIT-20`), table-`LibStub` BigWigs bridge, plain keyword matching, pure-data parser security & schema validation, TTL cache pruning, RFC 8259 JSON / RFC 4180 CSV integrity, and bidirectional UI state sync.

4. **Combat Replay & Telemetry Export Tests (`tests/test_replay_and_telemetry.lua` — 2 tests)**
   - Multi-phase fight recording -> JSON export (`jq`-validated) -> CSV export -> HTML audit report -> strict deep-equality deterministic offline replay.

5. **Performance & Steady-State Retention Benchmarks (`tests/benchmark.lua`)**
   - Warms up 650 ticks (saturating telemetry ring buffers), then measures `10,000` full Brain + Assassination ticks in Single-Target and 8-target AoE under both `Lua 5.4.6` and `LuaJIT 2.1`, asserting sub-millisecond ST latency and bounded post-GC retained heap growth (`< 256 KB`).
