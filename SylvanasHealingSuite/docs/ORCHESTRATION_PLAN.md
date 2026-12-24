# Orchestration Plan — SylvanasHealingSuite Phase 1 (`v0.1.0-rc1`)

> **Branch:** `feat/sylvanas-healing-suite` (branched from `main` at `1b4b838`; `SylvanasDPSSuite/` remains completely untouched and verified at `60/60`).  
> **Target Seasons:** Dual-season support — **WoW Midnight Season 2 (`12.1.7.71586 Live`, default active mode)** + **WoW Midnight Season 3 (`12.2.0.71601 PTR`, feature-flagged experimental readiness)**.  
> **Exclusive Specialization:** Mistweaver Monk (`role = "healer"`), architected via **Healing Contract v3** so Restoration Shaman and Holy Paladin can plug in later without core rewrites (not implemented in Phase 1).  
> **Safety Boundary:** **Strictly Manual Control / Informational Only** — zero `core.input.cast_*` invocations anywhere in `SylvanasHealingSuite/`.

## 1. Execution & Isolation Strategy

- Branched subagent workspaces are unsupported in this environment (`Workspace: "inherit"` only), so concurrent workstreams are isolated through **strictly disjoint file ownership per wave** and **mandatory sequential Wave Gates**.
- Every wave gate validates `luac5.4 -p` + `luajit -bl` + layer/safety invariants + smoke or full test runs on both `Lua 5.4.6` and `LuaJIT 2.1.1703358377`.

## 2. 8-Agent Roster & Exclusive File Ownership

| Agent | Subagent Type | Wave | Exclusive Files Owned |
|---|---|---|---|
| **Agent A** | `heal_agent_a` | Wave 1 | `header.lua`, `main.lua`, `core/util.lua`, `core/api_capabilities.lua`, `core/api_adapter.lua`, `core/config.lua`, `core/persistence.lua`, `core/spec_registry.lua`, `core/profiler.lua`, `core/group_model.lua`, `tests/test_framework.lua`, `tests/mock_adapter.lua` |
| **Agent B** | `heal_agent_b` | Wave 2 | `specs/init.lua`, `specs/_template/healer_spec_template.lua`, `specs/monk/spells_mistweaver.lua`, `specs/monk/talents_mistweaver.lua`, `specs/monk/season3_compat.lua`, `specs/monk/mistweaver.lua` |
| **Agent C** | `heal_agent_c` | Wave 2 | `engine/combat_state.lua`, `engine/group_state.lua`, `engine/encounter_state.lua`, `engine/health_analysis.lua`, `engine/mana_model.lua`, `engine/cooldown_analysis.lua`, `engine/prediction_engine.lua`, `engine/recommendation_engine.lua` |
| **Agent E** | `heal_agent_e` | Wave 2 | `drawing/geometry.lua`, `drawing/palette.lua`, `drawing/primitives.lua`, `drawing/encounter_schema.lua`, `drawing/encounter_bridge.lua`, `drawing/draw_engine.lua`, `data/encounters_midnight_s2.lua`, `data/encounters_midnight_s3_ptr.lua` |
| **Agent D** | `heal_agent_d` | Wave 3 | `profiles/environment_detector.lua`, `profiles/mythic_plus_profile.lua`, `profiles/raid_profile.lua`, `profiles/profile_manager.lua` |
| **Agent F** | `heal_agent_f` | Wave 3 | `ui/astro_ui.lua`, `ui/panels.lua`, `ui/hud.lua`, `ui/control_panel.lua` |
| **Agent G** | `heal_agent_g` | Wave 3 | `telemetry/telemetry.lua`, `telemetry/replay.lua`, `telemetry/comparison.lua`, `tests/benchmark.lua` |
| **Orchestrator** | Integration | Wave 3 | `core/runtime_manager.lua`, `main.lua` (wire all 10 layers cleanly post-Wave 2/3) |
| **Agent H** | `heal_agent_h` | Wave 4 | `tests/test_core_api.lua`, `tests/test_healing_engine.lua`, `tests/test_mistweaver.lua`, `tests/test_profiles.lua`, `tests/test_drawing.lua`, `tests/test_ui_telemetry_replay.lua`, `tests/test_adversarial_audit.lua`, `tests/run_tests.lua` (read-only on production code) |

## 3. 10-Layer Separation Contract

1. **API Data Acquisition**: `core/api_adapter.lua` + `core/api_capabilities.lua` (zero `core.input.cast_*`)
2. **Normalized Combat State**: `engine/combat_state.lua`
3. **Group State**: `engine/group_state.lua` + `core/group_model.lua`
4. **Encounter State**: `engine/encounter_state.lua`
5. **Healing Analysis**: `engine/health_analysis.lua`, `engine/mana_model.lua`, `engine/cooldown_analysis.lua`
6. **Mistweaver-Specific Mechanics**: `specs/monk/*` (registered via `specs/init.lua` & `core/spec_registry.lua` Contract v3)
7. **Prediction Models**: `engine/prediction_engine.lua` (`{ 1, 3, 5, 10, 30 }`s w/ explicit uncertainty & unknown factors)
8. **Recommendation Generation**: `engine/recommendation_engine.lua` (strictly `manual_control = true`)
9. **Rendering & Visualization**: `drawing/*` (top-level `pcall` isolated; failures never interrupt healing analysis)
10. **Telemetry & Replay**: `telemetry/*` (bounded ring buffers, death lookback, pure-data deterministic replay, encounter comparison)

## 4. Performance Targets (Offline Reference Benchmarks, Measured Separately)

- 5-player analytical update: `< 0.5 ms` (`500 us`)
- 20-player analytical update: `< 1.0 ms` (`1000 us`)
- 40-player analytical update: `< 2.0 ms` (`2000 us`)
- Configurable drawing frequency (`drawIntervalMs = 33`, decoupled from `analysisIntervalMs = 50`)
- Report `median`, `mean`, `p95`, `p99`, and `max` on both `Lua 5.4.6` and `LuaJIT 2.1.1703358377`.
