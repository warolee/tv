# Task & Dependency Register — SylvanasHealingSuite Phase 1 (`v0.1.0-rc1`)

| ID | Wave | Owner | Task | Depends On | Files | Status |
|---|---|---|---|---|---|---|
| `H-01` | 0 | Orchestrator | Phase A discovery, DPS baseline (`60/60`), Sylvanas API stubs, SimC `12.1.7`/`12.2.0` dumps, S2+S3 data | — | scratch/ | Done |
| `H-02` | 0 | Orchestrator | Branch `feat/sylvanas-healing-suite`, scaffold dirs, copy `astro_custom_ui/`, initial docs | `H-01` | `SylvanasHealingSuite/*` | Done |
| `H-03` | 1 | Agent A | Core utils (`percentiles`, single-`pcall` safe helpers, RFC 8259 JSON, pure-data parser), `api_capabilities.lua`, `api_adapter.lua` (no cast APIs) | `H-02` | `core/util.lua`, `core/api_capabilities.lua`, `core/api_adapter.lua` | Pending |
| `H-04` | 1 | Agent A | Dual-season `config.lua` (`season2_live` default + `season3_ptr`), `persistence.lua`, `spec_registry.lua` (Contract v3), `profiler.lua`, `group_model.lua` | `H-03` | `core/config.lua`, `core/persistence.lua`, `core/spec_registry.lua`, `core/profiler.lua`, `core/group_model.lua` | Pending |
| `H-05` | 1 | Agent A | `header.lua`, bootstrap `main.lua`, `tests/test_framework.lua`, `tests/mock_adapter.lua` (1–40 players, shields, dispels, graphics mock) | `H-04` | `header.lua`, `main.lua`, `tests/test_framework.lua`, `tests/mock_adapter.lua` | Pending |
| `H-06` | 2 | Agent B | Mistweaver spell/talent/tier DB (S2 live `12.1.7` + Essence Font non-applicable), `season3_compat.lua` (PTR `12.2.0`), `mistweaver.lua`, `specs/init.lua`, `healer_spec_template.lua` | Gate 1 | `specs/*` | Pending |
| `H-07` | 2 | Agent C | Spec-independent 10-layer healing engine (`combat_state`, `group_state`, `encounter_state`, `health_analysis`, `mana_model`, `cooldown_analysis`, `prediction_engine`, `recommendation_engine`) | Gate 1 | `engine/*` | Pending |
| `H-08` | 2 | Agent E | Encounter drawing engine (`geometry`, `palette` colorblind presets, `primitives`, `encounter_schema`, `encounter_bridge`, `draw_engine`) + S2 live & S3 PTR encounter datasets | Gate 1 | `drawing/*`, `data/*` | Pending |
| `H-09` | 3 | Agent D | `environment_detector`, `mythic_plus_profile`, `raid_profile`, `profile_manager` (S2 + S3 aware) | Gate 2 | `profiles/*` | Pending |
| `H-10` | 3 | Agent F | Astro UI (13 panel views, compact/expanded, M+/Raid presets, S2/S3 selector, colorblind selector, honest Export/Import, HUD, ControlPanel) | Gate 2 | `ui/*` | Pending |
| `H-11` | 3 | Agent G | Bounded healing telemetry (10s death lookback, JSON/CSV/HTML), pure-data deterministic replay, encounter comparison, 5p/20p/40p analysis & draw benchmarks + endurance | Gate 2 | `telemetry/*`, `tests/benchmark.lua` | Pending |
| `H-12` | 3 | Orchestrator | Integrate full 10-layer runtime in `core/runtime_manager.lua` and `main.lua` (decoupled analysis/draw intervals, fault isolation, zero casts) | `H-09`–`H-11` | `core/runtime_manager.lua`, `main.lua` | Pending |
| `H-13` | 4 | Agent H | Independent adversarial audit + `>= 150` meaningful tests across 7 suites + `tests/run_tests.lua` + `jq` + DPS regression verification | Gate 3 | `tests/test_*.lua`, `tests/run_tests.lua` | Pending |
| `H-14` | 5 | Orchestrator | Remediate confirmed Agent H defects, re-run full Lua 5.4/LuaJIT suites + benchmarks + endurance + DPS Suite untouched check | `H-13` | Owning files | Pending |
| `H-15` | 5 | Orchestrator | Create/update all 25 required docs, tag `sylvanas-healing-v0.1.0-rc1`, push `feat/sylvanas-healing-suite --tags` | `H-14` | `README.md`, `docs/*` (25 files total) | Pending |
