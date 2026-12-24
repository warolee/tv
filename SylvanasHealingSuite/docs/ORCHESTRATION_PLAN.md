# Orchestration Plan — SylvanasHealingSuite Phase 1 (`v0.1.0-rc1`)

**Coordinator:** Principal Software Architect / Orchestrator  
**Branch:** `feat/sylvanas-healing-suite` (branched from `main` `1b4b838`)  
**Preserved Baseline:** `SylvanasDPSSuite v1.1.0` (`60/60 PASS`, untouched).

## Multi-Agent Workstream Execution (All Waves Complete)

| Wave | Agent | Workstream / Ownership | Commit(s) | Final Status |
| --- | --- | --- | --- | --- |
| Discovery | Orchestrator | Workspace audit, `bluesilvi/project-sylvanas` API stubs, SimC `monk_live.txt` (`12.1.7`) & `monk_ptr.txt` (`12.2.0`) dumps, DPS baseline | — | **DONE** |
| Wave 1 | Agent A (`heal_agent_a`) | `core/*`, `astro_custom_ui/`, `tests/test_framework.lua`, `tests/mock_adapter.lua`, initial ADRs | `2cfa4bc` | **DONE** |
| Wave 2 | Agent B (`heal_agent_b`) | `specs/monk/*` (S2 Live + S3 PTR), `specs/init.lua`, `specs/_template/healer_spec_template.lua` | `7982c93` | **DONE** |
| Wave 2 | Agent C (`heal_agent_c`) | 8-module healing engine (`engine/*`) | `7982c93` | **DONE** |
| Wave 2 | Agent E (`heal_agent_e`) | Encounter drawing engine (`drawing/*`) + 18 S2 & 17 S3 PTR encounter definitions (`data/*`) | `7982c93` | **DONE** |
| Wave 3 | Agent D (`heal_agent_d`) | `profiles/*` (`EnvironmentDetector`, Mythic+, Raid, `ProfileManager`) | `72499db` | **DONE** |
| Wave 3 | Agent F (`heal_agent_f`) | `ui/*` (Astro Custom UI 7 tabs, 13 panels, HUD, control panel) | `72499db` | **DONE** |
| Wave 3 | Agent G (`heal_agent_g`) | `telemetry/*`, `tests/benchmark.lua` (5p/20p/40p + 2,000-tick endurance) | `72499db` | **DONE** |
| Integration | Orchestrator | `core/runtime_manager.lua`, `main.lua`, hot-path optimizations | `72499db` | **DONE** |
| Wave 4 | Agent H (`heal_agent_h`) | Read-only adversarial source audit + 171-test suite (`tests/test_*.lua`, `tests/run_tests.lua`) | `6da0ec2` | **DONE** |
| Wave 5 | Orchestrator | Remediation of all 20 `[BUG-01]`–`[BUG-20]` + `OBS-01`, final verification (`171/171 PASS`), final benchmarks | `fd4aec0` | **DONE** |
| Wave 5 | Orchestrator | All 25 required docs + release tag `sylvanas-healing-v0.1.0-rc1` | Docs commit | **DONE** |

## Coordination Rules Enforced

- Strict file ownership with zero overlapping edits across parallel subagents.
- Read-only independence for Agent H (`heal_agent_h`) against all production directories.
- Red-to-green verification: Agent H committed 20 failing `[BUG-*]` repro tests before remediation; Commit `fd4aec0` flipped all 20 to PASS without weakening assertions.
- Zero fabricated live-client claims, boss spell IDs, world coordinates, or benchmark figures.
