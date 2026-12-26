# Adversarial Engineering Audit Report — SylvanasHealingSuite `v0.1.0-rc1`

**Auditor:** Agent H (`heal_agent_h`, independent QA lead, read-only against production files)  
**Baseline Audited:** Commit `72499db` (test suite added at `6da0ec2`)  
**Remediation Commit:** `fd4aec0` (`2026-12-24`)  
**Scope:** All 56 Lua files (`33,055` lines) across `core/`, `engine/`, `specs/`, `profiles/`, `drawing/`, `data/`, `ui/`, `telemetry/`, `astro_custom_ui/`, `main.lua`, `header.lua`.

## 1. Executive Verdict

- **Pre-remediation:** `151/171` passed; `20` confirmed production defects (`2` High, `12` Medium, `6` Low) plus `1` High performance budget miss (`[PERF-01]`) identified with explicit red-to-green tests.
- **Post-remediation (`fd4aec0`):** **`171/171 passed, 0 failed`** on both `Lua 5.4.6` and `LuaJIT 2.1.1703358377`. **Zero** unresolved Critical defects. **Zero** unresolved functional High/Medium/Low defects from `[BUG-01]`–`[BUG-20]`. `[PERF-01]` remains transparently tracked as an open optimization item for Phase 2 (Lua 5.4 `40p` PASS, LuaJIT `-joff` `20p`/`40p` PASS, LuaJIT default JIT trace-thrashing documented).
- **Live-Client Validation:** **NOT EXECUTED** (offline Linux VM only).

## 2. Severity-Classified Findings Summary

| ID | Severity | Location | Summary | Status |
| --- | --- | --- | --- | --- |
| `BUG-03` | **High** | `engine/encounter_state.lua:248,326` | Single `_encounter_def` slot overwrote 18 S2 / 17 S3 encounters | **FIXED** (`fd4aec0`) |
| `BUG-10` | **High** | `drawing/encounter_bridge.lua:56` | `extract_remaining()` missed `timer.eta_sec`, stuck at full `duration` | **FIXED** (`fd4aec0`) |
| `PERF-01` | **High** | `engine/`, `specs/` (LuaJIT default JIT) | `5p`/`20p` Lua 5.4 p95 & LuaJIT default JIT trace thrashing miss `<0.5/<1.0/<2.0 ms` | **OPEN (Tracked)** — Phase 2 |
| `BUG-02` | **Medium** | `core/runtime_manager.lua:466` | `Util.throttle_error` arg order wrong; dropped `RUNTIME_ERROR` log | **FIXED** (`fd4aec0`) |
| `BUG-04` | **Medium** | `engine/mana_model.lua:13` | `MAX_SAMPLES=120` only covered ~5.95 s of 20 s window at 50 ms | **FIXED** (`fd4aec0`) |
| `BUG-05` | **Medium** | `specs/monk/mistweaver.lua:1555` | `MID2_4PC` free RSK recommended out of melee range (`or` vs `and`) | **FIXED** (`fd4aec0`) |
| `BUG-06` | **Medium** | `specs/monk/mistweaver.lua:37,1786` | Static `dispel_capabilities` hid Improved Detox from `GroupState` | **FIXED** (`fd4aec0`) |
| `BUG-07` | **Medium** | `specs/monk/mistweaver.lua:803` | `mana_model_hooks` lacked `regen_potential` | **FIXED** (`fd4aec0`) |
| `BUG-09` | **Medium** | `specs/monk/mistweaver.lua:82,401` | Hardcoded `BUFF_TYPE_NAMES` integers instead of `adapter:buff_types()` | **FIXED** (`fd4aec0`) |
| `BUG-11` | **Medium** | `drawing/draw_engine.lua:139` | `hot_min_remaining=0` with 0 HoTs rendered as `hot_expiring` | **FIXED** (`fd4aec0`) |
| `BUG-12` | **Medium** | `ui/hud.lua:114`, `ui/panels.lua:800,813` | Printed `worst_subgroup` table as `"Gtable: 0x..."` | **FIXED** (`fd4aec0`) |
| `BUG-13` | **Medium** | `ui/panels.lua:1520,1532` | Panel 11 read nonexistent `errors` & `ticks` keys | **FIXED** (`fd4aec0`) |
| `BUG-14` | **Medium** | `ui/panels.lua:1283` | Panel 8 read snake_case aura keys & absent `tel_sum.melee_uptime_pct` | **FIXED** (`fd4aec0`) |
| `BUG-15` | **Medium** | `ui/astro_ui.lua:862` | Double-registered `HUD.render` alongside `main.lua` | **FIXED** (`fd4aec0`) |
| `BUG-17` | **Medium** | `core/runtime_manager.lua:183` | Toggling S3 PTR -> S2 Live left S3 encounters registered | **FIXED** (`fd4aec0`) |
| `BUG-01` | **Low** | `core/api_capabilities.lua` | `core.play_sound_by_id` missing from catalog | **FIXED** (`fd4aec0`) |
| `BUG-08` | **Low** | `specs/monk/mistweaver.lua:1785` | Static S2 `external_absorb_ids` missed S3 `Void Cocoon` (`1325195`) | **FIXED** (`fd4aec0`) |
| `BUG-16` | **Low** | `telemetry/replay.lua:238` | Production replay lazily required `tests/mock_adapter` | **FIXED** (`fd4aec0`) |
| `BUG-18` | **Low** | `combat_state.lua:665`, `runtime_manager.lua:247` | Table-vs-positional `on_spell_cast` mismatch w/ `MockAdapter` | **FIXED** (`fd4aec0`) |
| `BUG-19` | **Low** | `data/encounters_midnight_s3_ptr.lua`, `runtime_manager.lua:94` | Outer S3 encounter tables omitted `experimental = true` | **FIXED** (`fd4aec0`) |
| `BUG-20` | **Low** | `astro_custom_ui/rotation_settings_ui.lua:1222,1526` | Two `goto` statements incompatible with pure Lua 5.1 | **FIXED** (`fd4aec0`) |
| `OBS-01` | **Low** | `engine/recommendation_engine.lua:436` | Engine lacked `in_los == false` target filtering for future specs | **FIXED** (`fd4aec0`) |

## 3. Clean Static Audit Confirmations

- **0** circular `require()` dependencies (DFS).
- **0** executable cast-sending API calls (`manualControlOnly = true` enforced end-to-end).
- **0** calls to documented absent Sylvanas APIs.
- **0** unsafe dynamic code execution (`load`/`loadstring`/`dofile`/`os.execute`/`io.popen`).
- **0** layer boundary leaks or hardcoded Mistweaver spell IDs in generic layers.
- **0** Lua 5.1/LuaJIT/5.4 incompatibility patterns across all 56 Lua files.

## 4. `v0.3.0` Static & Integration Verification Addendum (`2026-12-26`)

- **Scope Expanded:** `SylvanasHealingSuite` now comprises `68` Lua files (`49` production files including `execution/`, `engine/encounter_intelligence.lua`, and `drawing/presets.lua`; `12` test modules + runners/stress harnesses).
- **Automated Static Scans (`tests/test_v030_execution.lua`, `tests/test_adversarial_audit.lua`):**
  - **`0`** Blizzard protected WoW cast calls (`CastSpellByID`, `CastSpellByName`, `RunMacroText`, `UseAction`, `TargetUnit`) across all `49` production files including `execution/`.
  - **`0`** documented Sylvanas cast transports (`cast_target_spell`, `cast_position_spell`, `queue_spell_target`, `queue_spell_position`, `cast_safe`) outside `execution/`.
  - **`0`** `jit.off()` or `jit.opt` overrides anywhere in production code.
  - **`0`** Mistweaver spell IDs hardcoded outside `specs/monk/` and `data/`.
  - **`0`** unguarded `os.clock()` or `package.loaded` accesses (verified with `os == nil` sandbox tests in `test_core_api.lua` and `test_v030_execution.lua`).
  - **`0`** circular `require()` dependencies (DFS scan).
- **API Honesty:** **`verified_live = 0`** across all `135` cataloged entries (`113` read-only + `22` execution). Offline mocks never promote live status.
- **Unresolved Production Defects:** `0` Critical, `0` High functional defects. Offline performance tail (`[PERF-01]`) remains transparently documented in `docs/PERFORMANCE_REPORT.md` and `docs/PERFORMANCE_COMPARISON.md`.
