# Orchestration Plan — SylvanasDPSSuite Phase 2 (`v1.0.1` → `v1.1.0`)

> **Status:** **COMPLETE** — Release `v1.1.0` functional commit `bcfb9a8`, annotated tag `sylvanas-dps-v1.1.0`.  
> **Verification:** `60/60 passed, 0 failed` on both `Lua 5.4.6` and `LuaJIT 2.1.1703358377`, `luac5.4 -p` and `luajit -bl` exit `0`, `jq` JSON validation `true`. Live WoW Midnight `12.1.7` validation: **NOT EXECUTED** (offline Linux VM only; see [LIVE_VALIDATION_CHECKLIST.md](LIVE_VALIDATION_CHECKLIST.md)).

## 1. Mission & Baseline

- **Baseline Tag**: `sylvanas-dps-v1.0.1-baseline` (`a71e959` on `main`; prior tag `sylvanas-dps-v1.0.0-baseline` on `74f2d02`)
- **Functional Commit**: `bcfb9a8` (`feat(SylvanasDPSSuite): Phase 2 multi-spec contracts, Assassination completion, and perf optimization (v1.1.0)`)
- **Target Release Tag**: `sylvanas-dps-v1.1.0`
- **Measured `v1.0.1` Offline Baseline (`Lua 5.4.6` & `LuaJIT 2.1.1703358377`)**:
  - Test Suite: `48/48 PASS` on both `Lua 5.4.6` and `LuaJIT 2.1`
  - Syntax: `luac5.4 -p` and `luajit -bl` exit `0`
  - `Lua 5.4.6` (10,000 ticks after 650-tick warmup): ST `211.91 us/tick` (`2119.12 ms`, raw heap `666.86 KB`, post-GC retained `0.00 KB`); 8-target AoE `351.57 us/tick` (`3515.66 ms`, raw heap `422.91 KB`, post-GC retained `0.00 KB`)
  - `LuaJIT 2.1` (10,000 ticks after 650-tick warmup): ST `89.21 us/tick` (`892.13 ms`, raw heap `386.72 KB`, post-GC retained `17.88 KB`); 8-target AoE `159.78 us/tick` (`1597.84 ms`, raw heap `621.16 KB`, post-GC retained `8.85 KB`)
  - Hot-Path Profile (`Lua 5.4.6`, 3,000 iters):
    - ST (1 enemy): `spec.recommend (w/APL) 47.04 us` (`noAPL 18.30 us`), `cooldown_mgr 19.58 us`, `combat_state 18.98 us`, `target_eval 17.44 us`, `predictive 7.32 us`, `resource_pred 7.18 us`, `telemetry 4.14 us`, `def+int 3.30 us`, `encounter 2.12 us`.
    - AoE (8 enemies): `target_eval 104.06 us`, `spec.recommend (w/APL) 103.12 us` (`noAPL 22.54 us`), `cooldown_mgr 19.62 us`, `combat_state 18.23 us`, `predictive 7.70 us`, `resource_pred 7.57 us`, `def+int 3.85 us`, `telemetry 3.85 us`, `encounter 2.84 us`.

## 2. Execution & Isolation Strategy

- **Environment Workspace Constraint**: Isolated git worktrees and branched subagent workspaces are **not** supported in this runtime environment (`Workspace: "inherit"` only), and repository `.cursorrules` mandates committing directly on `main`.
- **Conflict Prevention**: Concurrent conflicting edits were prevented strictly via **disjoint file ownership tables per wave** and **sequential dependency gates** verified by the orchestrator before dispatching the next wave.

## 3. Agent Roster & File Ownership

| Agent | Subagent Type | Exclusive File Ownership | Wave | Status |
|---|---|---|---|---|
| **Agent A** | `agent_a_arch` | `core/class_registry.lua`, `core/runtime_manager.lua`, `specs/init.lua`, `specs/_template/spec_template.lua`, `engine/defensive_engine.lua`, `engine/interrupt_engine.lua`, `engine/resource_pred.lua`, `engine/rotation_engine.lua`, `docs/SPEC_EXTENSION_GUIDE.md` | Wave 1 | Complete |
| **Agent C** | `agent_c_api` | `core/util.lua`, `core/api_adapter.lua`, `tests/mock_adapter.lua`, `docs/API_CAPABILITIES.md`, `docs/LIVE_VALIDATION_CHECKLIST.md` | Wave 1 | Complete |
| **Agent B** | `agent_b_assa` | `core/config.lua`, `specs/rogue/spells_rogue.lua`, `specs/rogue/talents_rogue.lua`, `specs/rogue/assassination.lua`, `data/apl_rogue_assassination.lua`, `engine/apl_engine.lua` | Wave 2 | Complete |
| **Agent D** | `agent_d_perf` | `engine/combat_state.lua`, `engine/target_eval.lua`, `engine/cooldown_mgr.lua`, `telemetry/telemetry.lua`, `telemetry/replay.lua`, `tests/benchmark.lua`, `docs/PERFORMANCE_REPORT.md` | Wave 2 | Complete |
| **Agent E** | `agent_e_ui` | `ui/astro_ui.lua`, `ui/panels.lua`, `ui/hud.lua`, `ui/control_panel.lua` | Wave 3 | Complete |
| **Agent F** | `agent_f_qa` | `tests/test_phase2_integration.lua`, `tests/run_tests.lua` (read-only audit of all other files) | Wave 4 | Complete |

## 4. Dependency Wave Graph & Outcomes

```mermaid
flowchart LR
    W0["Wave 0: Tag v1.0.1 & Plan (Done)"] --> W1A["Wave 1: Agent A (Arch/Contracts) (Done)"]
    W0 --> W1C["Wave 1: Agent C (API/Resilience) (Done)"]
    W1A --> G1["Gate 1: 48/48 + single-pcall/cache fix (PASS)"]
    W1C --> G1
    G1 --> W2B["Wave 2: Agent B (Assassination/APL) (Done)"]
    G1 --> W2D["Wave 2: Agent D (Perf/Telemetry/Replay) (Done)"]
    W2B --> G2["Gate 2: 48/48 + ST/Cleave/AoE/Churn (PASS)"]
    W2D --> G2
    G2 --> W3E["Wave 3: Agent E (UI/UX) (Done)"]
    W3E --> G3["Gate 3: 48/48 + verify_ui.lua (PASS)"]
    G3 --> W4F["Wave 4: Agent F (Independent QA) (Done)"]
    W4F --> G4["Gate 4: 56/60 -> 5 real defects reported"]
    G4 --> W5["Wave 5: Fixes + v1.1.0 (bcfb9a8) -> 60/60 PASS"]
```

## 5. Mandatory Wave Gates & Safety Invariants

- **Wave Gate Command** (from `SylvanasDPSSuite/`):
  `find . -name '*.lua' -print0 | xargs -0 -n1 luac5.4 -p && find . -name '*.lua' -print0 | xargs -0 -n1 luajit -bl >/dev/null && lua5.4 tests/run_tests.lua && luajit tests/run_tests.lua`
- **Final Wave 5 Result (`bcfb9a8`)**:
  - `Lua 5.4.6`: `60/60 passed, 0 failed` | ST `177.07 us/tick` (`-16.4%` vs `v1.0.1`), Cleave(3) `254.80 us/tick`, AoE(8) `352.32 us/tick` (`+0.2%`), Churn(200) `216.39 us/tick` (`_hp_history=26/256`, `_empowered_dots=36/128`, `bounded=true`).
  - `LuaJIT 2.1.1703358377`: `60/60 passed, 0 failed` | ST `60.94 us/tick` (`-31.7%` vs `v1.0.1`), Cleave(3) `85.83 us/tick`, AoE(8) `107.34 us/tick` (`-32.8%`), Churn(200) `80.77 us/tick` (`_hp_history=26/256`, `_empowered_dots=36/128`, `bounded=true`).
- **Safety Invariant**: Recommend-Only remains the default. `RuntimeManager:execute_recommendation` may only execute when `config.runtime.executionMode == "assist"` AND `runtime.assist_active == true` (verified by `P2-QA-11`).
- **Honesty Constraint**: Zero fabricated API capabilities, live-client validation results, or benchmark measurements.
