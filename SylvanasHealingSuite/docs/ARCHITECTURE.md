# Architecture — SylvanasHealingSuite `v0.3.0`

## 1. System Overview

`SylvanasHealingSuite` (`v0.3.0`) is a standalone, modular healing intelligence, adaptive visualization, and opt-in execution suite for World of Warcraft Midnight (Season 2 `12.1.7.71586 Live` default + Season 3 `12.2.0.71601 PTR` feature-flagged). Fresh configs default to `execution.enabled = false` and `execution.mode = "manual"` (strictly advisory). It lives alongside the untouched `SylvanasDPSSuite` (`v1.1.0`, `60/60 PASS`).

## 2. Layered Dependency Diagram (Verified Acyclic via DFS)

```mermaid
flowchart TD
  Main["main.lua / header.lua (v0.3.0)"] --> Core["core/* (Adapter, Capabilities [113], Config, Persistence, Registry v3, Profiler, GroupModel, RuntimeManager)"]
  Main --> UI["ui/* + astro_custom_ui/* (7 tabs, 13 panels, exec + preset sync)"]
  Core --> Engine["engine/* (Combat, Group, Encounter, EncounterIntel [4b], Health, Mana, Cooldown, Prediction, Recommendation)"]
  Core --> Exec["execution/* (ExecutionAPI [22], Backend [manual/sim/live], Engine [12 gates])"]
  Core --> Specs["specs/* (init, monk/* [exec metadata], _template/*)"]
  Core --> Drawing["drawing/* + data/* (17 overlays, 7 presets, 5 palettes, 512-slot DL, 18 S2 + 17 S3 PTR)"]
  Core --> Profiles["profiles/* (EnvDetector, M+, Raid, Manager)"]
  Core --> Telemetry["telemetry/* (Telemetry, Replay + replay_with_execution, Comparison)"]
  UI --> Core
  Profiles --> Core
  Drawing --> Core
  Telemetry --> Core
```

**Verified Invariants:**
- `0` circular `require()` dependencies (DFS scan).
- `0` upward imports from `engine/` to `specs/`, `ui/`, `drawing/`, `telemetry/`, `profiles/`, or `execution/`.
- `0` Blizzard protected WoW cast calls (`CastSpellByID`, `CastSpellByName`, `RunMacroText`, `UseAction`, `TargetUnit`) anywhere in production code including `execution/`.
- `0` cast transport calls (`cast_target_spell`, `cast_position_spell`, `queue_spell_target`, `queue_spell_position`, `cast_safe`) outside `execution/`.
- `0` Mistweaver spell IDs hardcoded outside `specs/monk/` and `data/`.
- `0` `jit.off()` or `jit.opt` overrides anywhere in production code.
- `0` unguarded `os.clock()` or `package.loaded` accesses (live sandbox safe).

## 3. `v0.3.0` Subsystem Additions

### 3.1 Healing Execution Engine (`execution/`)
- Decoupled from `engine/` and `specs/`: fresh configs default to `execution.enabled = false`, `execution.mode = "manual"`, and retain `manualControlOnly = true` validation for backward compatibility with all 262 pre-`v0.3.0` regression tests.
- 3 swappable backends (`manual`, `simulated`, `live`), 12 ordered safety gates, pause/resume/keybind/`on_legit_spell_cast` manual override, Midnight `12.0` `issecretvalue()` fail-closed guards, and bounded rings (`history = 256`, `failures = 64`, `dedupe = 64`).
- Mistweaver-specific channel/movement/mana metadata is passed strictly via `rec.execution_meta` from `specs/monk/mistweaver.lua` (see `docs/EXECUTION_ENGINE_DESIGN.md`).

### 3.2 Advanced Encounter Intelligence (`engine/encounter_intelligence.lua`, Layer 4b)
- Unifies ExBoss (`fixed`, `fixed_ai`, `trash`, `blizzard`), ExwindTools, DBM, BigWigs/LittleWigs, and live casts.
- Implements source reliability weighting, `1.5s` cross-source deduplication & corroboration, confirmation status (`confirmed` / `inferred` / `uncertain`), reschedule/cancel tracking (`<= 64` each), `periodic_damage` classification (EN/CN), M+ boss-vs-trash split, profile-aware prioritization, `30s` cooldown planner with overlap/gap warnings, and bounded encounter/phase history (`24` / `32`; see `docs/ENCOUNTER_INTELLIGENCE.md`).

### 3.3 Adaptive Visualization Engine (`drawing/`)
- Keeps immediate-mode `tick_draw(runtime, true)` per frame (anti-flicker fix `78b5e99`) while adding a **512-slot bounded display-list cache** replayed within `1 / updateFrequencyHz` whenever visual state and config are unchanged.
- Adds `drawing/presets.lua` (7 presets), 4 new semantic palette roles (`protection`, `cooldown`, `mana`, `health`) + non-mutating `colorOverrides`, bounded 16-entry FIFO trig cache (`drawing/geometry.lua`), `thickness_scale` / `directional_line` / `stack_spread_indicator` / `progress_bar_2d`, 17 overlay elements + Developer overlay, Raid-scalable member prioritization, and strict screen-space downgrade when world coordinates are unverified (see `docs/ADAPTIVE_VISUALIZATION.md` and `docs/DRAWING_PRESETS.md`).

## 4. Phase 2 Performance & Fault-Isolation Foundation (`v0.2.0`, Preserved)

- **Pooled Scratch Buffers & Zero-Copy Fast Paths:** `ManaModel`, `PredictionEngine`, `CooldownAnalysis`, `HealthAnalysis` (4 low-register passes), `RecommendationEngine`, `EncounterIntelligence`, `ExecutionEngine`, `DrawEngine`, and `Mistweaver.recommend()` (`_POOLED_DIAG`) reuse internal scratch tables across steady-state ticks while preserving fresh-table returns on public `Mistweaver.analyze()` (`pool == nil`).
- **Batched Optimistic `pcall` Boundaries:** `group_state`, `cooldown_analysis`, `talents_mistweaver`, and `mistweaver` attempt a single batched `pcall` per tick with isolated per-item fallbacks.
- **Plain-Table Drawing Fast Paths:** `geometry.lua`, `primitives.lua`, and `palette.lua` (`RESOLVER_CACHE`) keep LuaJIT `-jv` at **`0` aborts** and **`0` blacklists**.
- **Lifecycle Cleanup (`[P2-BUG-08]`):** Encounter end, player death, zoning, spec swap, and `on_unload()` deterministically reset `EncounterState`, `EncounterIntelligence`, `ExecutionEngine`, and `DrawEngine:clear()`.

## 5. QA & Verification Layout (`12` Test Modules + `2` Stress Harnesses)

- `tests/run_tests.lua` executes `12` suites totaling **`362/362 PASS`** on both `Lua 5.4.6` and `LuaJIT 2.1.1703358377` (`262` baseline + `40` execution + `28` encounter intel + `32` visualization).
- `tests/benchmark.lua` supports `--warmup=N --ticks=N --endurance=N` and benchmarks analysis and drawing separately.
- `tests/stress_phase2.lua` and `tests/stress_v030.lua` each run `100,000` seeded adversarial state transitions and `100,000` 40p endurance ticks.
