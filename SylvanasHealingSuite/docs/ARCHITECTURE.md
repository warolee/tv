# Architecture — SylvanasHealingSuite `v0.2.0`

## 1. System Overview

`SylvanasHealingSuite` (`v0.2.0`) is a standalone, strictly informational, manual-control healing intelligence and encounter visualization plugin for World of Warcraft Midnight (Season 2 `12.1.7.71586 Live` default + Season 3 `12.2.0.71601 PTR` feature-flagged). It lives alongside the untouched `SylvanasDPSSuite` (`v1.1.0`, `60/60 PASS`).

## 2. Layered Dependency Diagram (Verified Acyclic via DFS)

```mermaid
flowchart TD
  Main["main.lua / header.lua"] --> Core["core/* (Adapter, Capabilities [7-status], Config, Persistence, Registry v3, Profiler, GroupModel, RuntimeManager)"]
  Main --> UI["ui/* + astro_custom_ui/* (13 panels, Panel 9 read-only API diag)"]
  Core --> Engine["engine/* (Combat, Group, Encounter, Health, Mana, Cooldown, Prediction, Recommendation)"]
  Core --> Specs["specs/* (init, monk/*, _template/*)"]
  Core --> Drawing["drawing/* + data/* (18 S2 + 17 S3 PTR, 0 world coords)"]
  Core --> Profiles["profiles/* (EnvDetector, M+, Raid, Manager)"]
  Core --> Telemetry["telemetry/* (Telemetry, Replay, Comparison)"]
  UI --> Core
  Profiles --> Core
  Drawing --> Core
  Telemetry --> Core
```

**Verified Invariants:**
- `0` circular `require()` dependencies.
- `0` upward imports from `engine/` to `specs/`, `ui/`, `drawing/`, `telemetry/`, or `profiles/`.
- `0` `core.*` direct accesses outside `core/api_adapter.lua`, `main.lua`, and `ui/`/`astro_custom_ui/`.
- `0` Mistweaver spell IDs hardcoded outside `specs/monk/`.
- `0` executable `core.input.cast_*` calls anywhere in the suite (`100,000` fuzz transitions `manual_violations=0`).

## 3. Phase 2 Performance & Fault-Isolation Architecture (`v0.2.0`)

- **Pooled Scratch Buffers & Zero-Copy Fast Paths:** `ManaModel`, `PredictionEngine`, `CooldownAnalysis`, `HealthAnalysis` (4 low-register passes), `RecommendationEngine` (`_spec_ctx`), and `Mistweaver.recommend()` (`_POOLED_DIAG`) reuse internal scratch tables across steady-state ticks while preserving fresh-table returns on public `Mistweaver.analyze()` (`pool == nil`). `RingBuffer:at()`, `advance_slot()`, and `set_slot()` eliminate array copies.
- **Batched Optimistic `pcall` Boundaries:** `group_state`, `cooldown_analysis`, `talents_mistweaver`, and `mistweaver` attempt a single batched `pcall` per tick and fall back seamlessly to isolated per-item `pcall`s if any single API throws — preserving defensive isolation without inner-loop `pcall` trace aborts.
- **Snapshot Reuse Guard (ADR-012):** `combat.moving` and `combat.active_channel_spell_id` are trusted directly when `pool ~= nil` (immediately post-`CombatState:capture()`), while `Mistweaver.analyze()` (`pool == nil`) still probes the live unit if inactive in the snapshot.
- **Plain-Table Drawing Fast Paths:** `geometry.lua`, `primitives.lua`, and `palette.lua` (`RESOLVER_CACHE`) eliminate `pcall` probing and closure allocation on plain coordinate/color tables (`0` LuaJIT trace blacklists).
- **Decoupled Timing & Cleanup (`[P2-BUG-08]`):** `analysisIntervalMs = 50` (20 Hz) and `drawIntervalMs = 33` (30 Hz). Encounter end, player death, zoning, spec swap, and `on_unload()` deterministically reset `EncounterState` timers and invoke `DrawEngine:clear()`.

## 4. QA & Verification Layout (`9` Test Modules + `stress_phase2.lua`)

- `tests/run_tests.lua` executes `9` suites totaling **`258/258 PASS`** on both `Lua 5.4.6` and `LuaJIT 2.1.1703358377` (including `tests/test_phase2_audit.lua` `13` tests + `tests/test_phase2_scenarios.lua` `74` tests).
- `tests/benchmark.lua` supports `--warmup=N --ticks=N --endurance=N` and benchmarks analysis and drawing separately.
- `tests/stress_phase2.lua` runs `100,000` seeded adversarial state transitions, `100,000` 40p endurance ticks, and 40-scenario `{1,3,5,10,30}`s prediction validation.
