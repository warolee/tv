# Phase 2 Task & Dependency Register (`v1.0.1` → `v1.1.0`)

All tasks completed for release `v1.1.0` (functional commit `bcfb9a8`, tag `sylvanas-dps-v1.1.0`).

| ID | Wave | Owner | Task Description | Depends On | Files | Status |
|---|---|---|---|---|---|---|
| `P2-01` | 0 | Orchestrator | Tag `a71e959` as `sylvanas-dps-v1.0.1-baseline` and push tag | — | Git tag | Done |
| `P2-02` | 0 | Orchestrator | Create `ORCHESTRATION_PLAN.md` and `TASK_REGISTER.md` | — | `docs/ORCHESTRATION_PLAN.md`, `docs/TASK_REGISTER.md` | Done |
| `P2-03` | 1 | Agent C | Add `Util.safe_num`, `Util.safe_method`, `Util.safe_method1` (Lua 5.1/LuaJIT/5.4 safe) | `P2-01` | `core/util.lua` | Done |
| `P2-04` | 1 | Agent C | Zero-closure sanitized getters, `get_spell_resource_cost`, `get_equipped_item_ids`, cached `capabilities()`, `degraded_capabilities()` | `P2-03` | `core/api_adapter.lua` | Done |
| `P2-05` | 1 | Agent C | Parity methods in `MockAdapter` (`set_spell_cost`, `get_spell_resource_cost`, `get_equipped_item_ids`, `get_izi_spell`, `degraded_capabilities`) | `P2-04` | `tests/mock_adapter.lua` | Done |
| `P2-06` | 1 | Agent C | Update `API_CAPABILITIES.md` and create `LIVE_VALIDATION_CHECKLIST.md` | `P2-04` | `docs/API_CAPABILITIES.md`, `docs/LIVE_VALIDATION_CHECKLIST.md` | Done |
| `P2-07` | 1 | Agent A | Upgrade `ClassRegistry` to `CONTRACT_VERSION = 2` (`validate_spec`, `unregister`, `contract_version`) | `P2-01` | `core/class_registry.lua` | Done |
| `P2-08` | 1 | Agent A | Decouple `RuntimeManager` from Rogue via `specs/init.lua`; expose `degraded_capabilities()` & enhanced `preflight()` | `P2-07` | `specs/init.lua`, `core/runtime_manager.lua` | Done |
| `P2-09` | 1 | Agent A | Generalize `DefensiveEngine`, `InterruptEngine`, `ResourcePred`, and `RotationEngine` hooks | `P2-07` | `engine/defensive_engine.lua`, `engine/interrupt_engine.lua`, `engine/resource_pred.lua`, `engine/rotation_engine.lua` | Done |
| `P2-10` | 1 | Agent A | Create `specs/_template/spec_template.lua` and `docs/SPEC_EXTENSION_GUIDE.md` | `P2-07`, `P2-09` | `specs/_template/spec_template.lua`, `docs/SPEC_EXTENSION_GUIDE.md` | Done |
| `P2-11` | 2 | Agent B | Add `causticSpatterRouting`, `tierSetOverride` config keys and `M.TIER_SETS` IDs | Gate 1 | `core/config.lua`, `specs/rogue/spells_rogue.lua` | Done |
| `P2-12` | 2 | Agent B | Pre-computed talent list, talent caching, and Midnight tier-set detection (override / passive / Garrote cost inference) | `P2-11` | `specs/rogue/talents_rogue.lua` | Done |
| `P2-13` | 2 | Agent B | Add `target_if=max/min/first`, `cycle_targets=1`, and reusable `ev:reset()` to `APLEngine` | Gate 1 | `engine/apl_engine.lua` | Done |
| `P2-14` | 2 | Agent B | Add `build_descriptor`, hoisted APL evaluator/precomputed context, Caustic Spatter AoE routing, tier-set behavior, updated APL subset | `P2-12`, `P2-13` | `specs/rogue/assassination.lua`, `data/apl_rogue_assassination.lua` | Done |
| `P2-15` | 2 | Agent D | Eliminate per-tick closures in `CombatState`; add `set_spec_hooks`, talent cache, `index_unit_auras`, equipped item cache | Gate 1 | `engine/combat_state.lua` | Done |
| `P2-16` | 2 | Agent D | Eliminate per-enemy closures in `TargetEval`; hoist `br_me`, guard `dist_3d` NaN/inf, cap `_hp_history` at 256 | Gate 1 | `engine/target_eval.lua` | Done |
| `P2-17` | 2 | Agent D | Cache racials & numeric horizon loop in `CooldownMgr`; zero-closure trinket CD reads | Gate 1 | `engine/cooldown_mgr.lua` | Done |
| `P2-18` | 2 | Agent D | Dynamic HTML aura cards & `diagnostic_summary()` in `Telemetry`; pure-data `deserialize_recording` / `replay_recorded_snapshots` in `Replay` | Gate 1 | `telemetry/telemetry.lua`, `telemetry/replay.lua` | Done |
| `P2-19` | 2 | Agent D | Expand `benchmark.lua` (ST, Cleave, AoE, Long-Session Churn) and write `PERFORMANCE_REPORT.md` | `P2-15`–`P2-18` | `tests/benchmark.lua`, `docs/PERFORMANCE_REPORT.md` | Done |
| `P2-20` | 3 | Agent E | Add `cb_apl_diag`, `cb_assa_caustic`, `combo_tier_override` with bidirectional sync in `astro_ui.lua` | Gate 2 | `ui/astro_ui.lua` | Done |
| `P2-21` | 3 | Agent E | Upgrade Dashboard (confidence bar, tier set, degraded banner, dynamic uptimes), Diagnostics, Profiles (export/import), and HUD | `P2-20` | `ui/panels.lua`, `ui/hud.lua`, `ui/control_panel.lua` | Done |
| `P2-22` | 4 | Agent F | Independent review + `tests/test_phase2_integration.lua` (`P2-QA-01`..`P2-QA-12`) wired into `tests/run_tests.lua` | Gate 3 | `tests/test_phase2_integration.lua`, `tests/run_tests.lua` | Done |
| `P2-23` | 5 | Orchestrator | Remediate 5 QA defects + Low cleanups, bump `v1.1.0`, re-run full Lua 5.4 + LuaJIT + `jq` verification, commit functional changes separately (`bcfb9a8`) | Gate 4 | `header.lua`, `main.lua`, `core/config.lua`, `core/persistence.lua`, `core/runtime_manager.lua`, `core/util.lua`, `engine/apl_engine.lua`, `engine/combat_state.lua`, `telemetry/telemetry.lua`, `telemetry/replay.lua` | Done |
| `P2-24` | 5 | Orchestrator | Update all remaining docs (`ORCHESTRATION_PLAN.md`, `TASK_REGISTER.md`, `ARCHITECTURE.md`, `PERFORMANCE_REPORT.md`, `INTEGRATION_REPORT.md`, `TEST_REPORT.md`, `KNOWN_ISSUES.md`, `RISK_REGISTER.md`, `ROADMAP.md`, `CHANGELOG.md`, `README.md`), commit docs, tag `sylvanas-dps-v1.1.0`, push | `P2-23` | `docs/*`, `README.md` | Done |

> **Wave Gate 1 Orchestrator Fix (inline)**: After Gate 1 revealed a `Lua 5.4` AoE spike (`497.11 us/tick`), collapsed `Util.safe_method`/`safe_method1` from 2 `pcall`s to 1 `pcall` via private `NO_METHOD` sentinel (`core/util.lua`) and cached `degraded_capabilities()` alongside `_caps_cache` (`core/api_adapter.lua`, `tests/mock_adapter.lua`), reducing AoE to `346.42 us/tick`.
