# Test Report — SylvanasHealingSuite `v0.1.0-rc1`

**Date:** `2026-12-24`  
**Branch:** `feat/sylvanas-healing-suite`  
**HEAD Verified:** `fd4aec0` (post-remediation)  
**Runtimes Tested:** `Lua 5.4.6` & `LuaJIT 2.1.1703358377` (Linux `6.18.65 x86_64`, `jq-1.7`)  
**Live-Client Status:** **NOT EXECUTED** (offline sandbox only — see `docs/LIVE_VALIDATION_CHECKLIST.md`).

## 1. Automated Suite Summary

| Suite | Runtime | Result | Exit Code |
| --- | --- | --- | --- |
| `SylvanasHealingSuite/tests/run_tests.lua` (pre-remediation `6da0ec2`) | Lua 5.4.6 / LuaJIT 2.1 | `151/171 passed, 20 failed` (20 confirmed bug repros `[BUG-01]`–`[BUG-20]`) | `1` |
| `SylvanasHealingSuite/tests/run_tests.lua` (post-remediation `fd4aec0`) | **Lua 5.4.6** | **`171/171 passed, 0 failed`** | **`0`** |
| `SylvanasHealingSuite/tests/run_tests.lua` (post-remediation `fd4aec0`) | **LuaJIT 2.1.1703358377** | **`171/171 passed, 0 failed`** | **`0`** |
| `SylvanasDPSSuite/tests/run_tests.lua` (regression, untouched) | **Lua 5.4.6** | **`60/60 passed, 0 failed`** | **`0`** |
| `SylvanasDPSSuite/tests/run_tests.lua` (regression, untouched) | **LuaJIT 2.1.1703358377** | **`60/60 passed, 0 failed`** | **`0`** |

## 2. Syntax Verification

- `find . -name '*.lua' -print0 | xargs -0 -n1 luac5.4 -p` — **PASS** (all 56 `.lua` files)
- `find . -name '*.lua' -print0 | xargs -0 -I{} sh -c 'luajit -bl "{}" >/dev/null'` — **PASS** (all 56 `.lua` files)

## 3. Test Module Breakdown (171 Tests)

| Test Module | Tests | Coverage |
| --- | ---: | --- |
| `tests/test_core_api.lua` | `26` | `util`, `percentiles`, pure-data parser, `api_capabilities` (111 entries), `api_adapter`, `config`, `persistence`, `spec_registry` v3, `profiler`, `group_model`, `runtime_manager`, `[BUG-01]`, `[BUG-02]` |
| `tests/test_healing_engine.lua` | `28` | All 8 `engine/*` modules, clock regression, ms/sec aura norm, virtual/native subgroups, disconnect grace, bounded caches, `[BUG-03]`, `[BUG-04]` |
| `tests/test_mistweaver.lua` | `28` | S2 Live default, S3 PTR feature flag, Essence Font removed (`11.0.0`), both Hero Trees, Apex, Vital Expenditure, Detox gating, Life Cocoon/Revival/Restoral/Sheilun's/TFT/RM/Vivify/EM/Fistweaving/Mana Tea, template, `[BUG-05]`–`[BUG-09]` |
| `tests/test_profiles.lua` | `18` | `environment_detector`, `mythic_plus_profile`, `raid_profile` (up to 40p, `<= 20` reports), `profile_manager` |
| `tests/test_drawing.lua` | `24` | `geometry`, 5 colorblind `palette` presets, 11 `primitives` + 2D fallbacks, `encounter_schema` (S2 18 + S3 PTR 17), `encounter_bridge`, `draw_engine` fault isolation, `[BUG-10]`, `[BUG-11]` |
| `tests/test_ui_telemetry_replay.lua` | `22` | `astro_ui` bidirectional sync, all 13 panels, `hud` compact/expanded, `control_panel` badges, `telemetry` bounded buffers + 10s death lookback + JSON/CSV/HTML escaping, `replay` pure-data determinism & DoS guards, `comparison`, `[BUG-12]`–`[BUG-16]` |
| `tests/test_adversarial_audit.lua` | `25` | Static DFS cycle check, zero-cast scan, absent-API scan, forbidden dynamic exec scan, layer isolation, zero MW IDs in generic layers, Lua 5.1/LuaJIT/5.4 compat scan, 500-step randomized fuzz (250 S2 + 250 S3), 600-tick 40p endurance w/ S2->S3->S2 toggle, `jq empty` JSON check, `[BUG-17]`–`[BUG-20]` |
| **Total** | **`171`** | **0 failures on Lua 5.4.6 & LuaJIT 2.1** |

## 4. Static Audit & Integrity Checks

- **DFS `require()` circular dependencies:** `0`
- **Executable `core.input.cast_*` calls:** `0` (metadata string in `core/api_capabilities.lua` allowlisted only)
- **Documented absent Sylvanas API calls:** `0`
- **Forbidden dynamic execution (`load`/`loadstring`/`dofile`/`os.execute`/`io.popen`):** `0`
- **`core.*` access outside `api_adapter`/`main`/`ui`:** `0`
- **Upward `engine/` imports (`specs`/`ui`/`drawing`/`telemetry`/`profiles`):** `0`
- **Hardcoded Mistweaver spell IDs in generic layers:** `0`
- **Lua 5.1/LuaJIT/5.4 incompat (`table.unpack`, `//`, `goto`, `\000` in patterns, ternary trap):** `0`
- **`SylvanasDPSSuite/` git diff vs `main`:** empty
