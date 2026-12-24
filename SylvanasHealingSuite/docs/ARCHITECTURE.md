# Architecture — SylvanasHealingSuite `v0.1.0-rc1`

## 1. System Overview

`SylvanasHealingSuite` is a standalone, strictly informational, manual-control healing intelligence and encounter visualization plugin for World of Warcraft Midnight (Season 2 `12.1.7.71586 Live` default + Season 3 `12.2.0.71601 PTR` feature-flagged). It lives alongside the untouched `SylvanasDPSSuite` (`v1.1.0`, `60/60 PASS`).

## 2. Layered Dependency Diagram (Verified Acyclic via DFS)

```mermaid
flowchart TD
  Main["main.lua / header.lua"] --> Core["core/* (Adapter, Capabilities, Config, Persistence, Registry, Profiler, GroupModel, RuntimeManager)"]
  Main --> UI["ui/* + astro_custom_ui/*"]
  Core --> Engine["engine/* (Combat, Group, Encounter, Health, Mana, Cooldown, Prediction, Recommendation)"]
  Core --> Specs["specs/* (init, monk/*, _template/*)"]
  Core --> Drawing["drawing/* + data/* (S2 + S3 PTR)"]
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
- `0` executable `core.input.cast_*` calls anywhere in the suite.

## 3. Repository Structure (`56` Lua files, `33,055` lines)

| Directory | Files | Lines | Responsibility |
| --- | ---: | ---: | --- |
| `/` (`header.lua`, `main.lua`) | `2` | `93` | Plugin entry point, lifecycle hooks, single HUD render callback |
| `core/` | `9` | `4,346` | Adapter, capabilities (111), config, persistence, Contract v3 registry, profiler, group model, `RuntimeManager` |
| `engine/` | `8` | `5,198` | Spec-independent 8-module analytical healing engine |
| `specs/` | `5` | `3,387` | Mistweaver Monk (S2+S3 PTR) + unregistered healer template |
| `profiles/` | `4` | `3,088` | Environment detector, Mythic+ (5p), Raid (up to 40p), manager |
| `drawing/` + `data/` | `8` | `3,926` | Geometry, 5 colorblind palettes, 11 primitives, schema, bridge, `DrawEngine`, 18 S2 + 17 S3 PTR encounters |
| `ui/` + `astro_custom_ui/` | `5` | `4,698` | Astro Custom UI (7 tabs, 13 panels, HUD, control panel, Lua 5.1-safe vendored UI) |
| `telemetry/` | `3` | `2,604` | Bounded ring-buffer telemetry, pure-data replay shim, 14-metric comparison |
| `tests/` | `11` | `5,715` | Framework, mock adapter, benchmark/endurance harness, 171 QA & adversarial tests |

## 4. Fault Isolation & Decoupled Timing

- **Analysis Loop:** `analysisIntervalMs = 50` (20 Hz). Exceptions inside `run_analysis_inner(self)` replace `last_rec` with fail-safe `RUNTIME_ERROR`, clear `last_analysis = nil`, record to `telemetry.api_failures`, and log via properly ordered `Util.throttle_error`.
- **Drawing Loop:** `drawIntervalMs = 33` (30 Hz). Top-level `pcall` around `draw_engine:render()` isolates graphics faults in `draw_failures` without ever interrupting or clearing recommendations.
- **Disabled State:** `runtime.enabled == false` emits fail-safe `SUITE_DISABLED` and clears `last_analysis`.
