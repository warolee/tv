# Task Register — SylvanasHealingSuite Phase 1 (`v0.1.0-rc1`)

| Task ID | Phase | Owner | Deliverable | Dependencies | Status | Commit |
| --- | --- | --- | --- | --- | --- | --- |
| `H-01` | A — Discovery | Orchestrator | Audit `SylvanasDPSSuite v1.1.0` (`60/60 PASS`), create branch `feat/sylvanas-healing-suite` | None | **DONE** | `2cfa4bc` |
| `H-02` | A — Discovery | Orchestrator | Inspect Project Sylvanas `_api` stubs & Midnight S2 (`12.1.7.71586`) / S3 (`12.2.0.71601 PTR`) SimC dumps | `H-01` | **DONE** | `2cfa4bc` |
| `H-03` | B — Architecture | Orchestrator | Healing Contract v3, dual-season design, ADR-001..ADR-006 | `H-02` | **DONE** | `2cfa4bc` |
| `H-04` | C — Core | Agent A | `core/*` (except `runtime_manager`), `astro_custom_ui/`, `tests/test_framework.lua`, `tests/mock_adapter.lua` | `H-03` | **DONE** | `2cfa4bc` |
| `H-06` | C — Spec | Agent B | `specs/monk/*` (S2+S3 PTR), `specs/init.lua`, `specs/_template/healer_spec_template.lua` | `H-04` | **DONE** | `7982c93` |
| `H-07` | C — Engine | Agent C | 8-module specialization-independent `engine/*` | `H-04` | **DONE** | `7982c93` |
| `H-08` | C — Drawing | Agent E | `drawing/*` (11 primitives, 5 colorblind palettes) + `data/encounters_midnight_s2.lua` (18) + `data/encounters_midnight_s3_ptr.lua` (17) | `H-04` | **DONE** | `7982c93` |
| `H-09` | C — Profiles | Agent D | `profiles/*` (`EnvironmentDetector`, Mythic+, Raid 40p, `ProfileManager`) | `H-07` | **DONE** | `72499db` |
| `H-10` | C — UI | Agent F | `ui/*` (7 tabs, 13 panels, HUD, control panel) | `H-04`, `H-07`, `H-08` | **DONE** | `72499db` |
| `H-11` | C — Telemetry | Agent G | `telemetry/*` (telemetry, replay, comparison) + `tests/benchmark.lua` | `H-04`, `H-07`, `H-08` | **DONE** | `72499db` |
| `H-12` | D — Integration | Orchestrator | `core/runtime_manager.lua`, `main.lua`, hot-path opts, Wave 3 smoke gate | `H-06`..`H-11` | **DONE** | `72499db` |
| `H-13` | E — Audit & QA | Agent H | Independent adversarial audit + `171` automated tests (`151/171`, `20` bug repros) | `H-12` | **DONE** | `6da0ec2` |
| `H-14` | E — Remediation | Orchestrator | Remediate `[BUG-01]`–`[BUG-20]` + `OBS-01`, verify `171/171 PASS` (Lua 5.4 & LuaJIT), final benchmarks | `H-13` | **DONE** | `fd4aec0` |
| `H-15` | G — Docs & RC | Orchestrator | Complete all 25 required docs, tag `sylvanas-healing-v0.1.0-rc1`, push branch & tag | `H-14` | **IN PROGRESS** | — |
| `H-16` | Phase 2 | TBD | Live-client validation (`docs/LIVE_VALIDATION_CHECKLIST.md`) | `H-15` | **OPEN** | — |
| `H-17` | Phase 2 | TBD | Resolve `[PERF-01]` LuaJIT default JIT trace thrashing | `H-14` | **OPEN** | — |
