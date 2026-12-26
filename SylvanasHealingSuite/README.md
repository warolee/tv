# SylvanasHealingSuite (`v0.3.0`)

A modular healing intelligence, encounter-aware adaptive visualization, and opt-in execution suite for **Project Sylvanas** targeting **World of Warcraft Midnight** — supporting **Season 2 (`12.1.7.71586 Live`, default)** and **Season 3 readiness (`12.2.0.71601 PTR`, feature-flagged)**.

> **Execution Safety Invariant:** Fresh configs default to **`execution.enabled = false`** and **`execution.mode = "manual"`** (strictly advisory, zero casts). Opt-in execution (`simulated` / `live`) lives exclusively inside `execution/` behind 12 safety gates, software pause, `pauseKeyVk`, manual-cast override, and Midnight `12.0` `issecretvalue()` fail-closed guards. Blizzard protected functions (`CastSpellByID`, `CastSpellByName`, `RunMacroText`, `UseAction`, `TargetUnit`) are **never** invoked or bypassed.

> **Preserved Baseline:** `SylvanasDPSSuite v1.1.0` remains completely untouched on `main` (`60/60 PASS` on Lua 5.4.6 & LuaJIT 2.1).

## Key Capabilities

- **Healing Execution Engine (`execution/`):** Swappable `manual` / `simulated` / `live` (`spell_queue` -> `izi_sdk` -> `core.input`) backends, 12 safety gates, `22`-entry execution API catalog (`113` read-only + `22` execution = **`135` total**, `verified_live = 0`), bounded diagnostics (`256/64/64`), and deterministic `Replay.replay_with_execution()`.
- **Advanced Encounter Intelligence (`engine/encounter_intelligence.lua`, Layer 4b):** Unifies ExBoss (`fixed`, `fixed_ai`, `trash`, `blizzard`), ExwindTools, DBM, BigWigs/LittleWigs, and live casts with reliability weighting, `1.5s` cross-source deduplication & corroboration, confirmation status, reschedule/cancel tracking, EN/CN `periodic_damage`, M+ boss/trash split, Raid prioritization, `30s` cooldown planner, and bounded history (`32`/`24`).
- **Adaptive Visualization Engine (`drawing/`, `data/`):** **17** overlay elements + Developer diagnostic overlay, **7** presets (`minimal`, `mythic_plus`, `raid`, `mistweaver`, `encounter`, `developer`, `custom`), **5** colorblind palettes (**25** roles + non-mutating `colorOverrides`), bounded **16-entry** FIFO trig cache, Raid-scalable member prioritization, strict anti-fabrication screen-space downgrade, **512-slot** immediate-mode display-list cache (flicker-free), and **18 S2 Live** + **17 S3 PTR** encounters (`0` fabricated world coords).
- **Exclusive Specialization — Mistweaver Monk** (`class_id = 10`, Sylvanas `spec_id = 2` / Retail `270`): audited against SimC **`12.1.7.71586 Live`** and **`12.2.0.71601 PTR`** — `RWK (467307)` replaces `RSK (107428)`, `Spiritfont (1260565)`, moving-cast suppression matrix, multi-Mistweaver `is_mine` ownership, `Pool of Mists (173841)`, `Zen Pulse` `446334`, `Sheilun's Gift` `399497`/`399510`, `execution_meta` channel/move rules, dual-season tier sets (`MID1`/`MID2` Live, `MID3` PTR feature-flagged).
- **Healing Contract v3 (`core/spec_registry.lua`):** Ready for Restoration Shaman and Holy Paladin without core/engine/execution rewrites (`specs/_template/healer_spec_template.lua`).
- **Profiles, UI & Telemetry (`profiles/`, `ui/`, `telemetry/`):** Mythic+ (`5p`) and Raid (`40p`) profiles, Astro Custom UI (7 tabs, 13 panels, bidirectional execution/preset sync, Control Panel pause toggle, HUD `MANUAL`/`SIM`/`LIVE` + `|PAUSED`/`|OVR`), bounded telemetry (incl. `executions <= 300` & encounter history, 10 s death lookback, JSON/CSV/HTML), deterministic replay.

## Quick Verification (Offline Linux)

```bash
cd SylvanasHealingSuite
lua5.4 tests/run_tests.lua                                     # 362/362 passed
luajit tests/run_tests.lua                                     # 362/362 passed
lua5.4 tests/benchmark.lua --warmup=50 --ticks=300             # 5p/20p/40p + 2k endurance
luajit tests/benchmark.lua --warmup=500 --ticks=1000           # steady-state JIT
lua5.4 tests/stress_v030.lua                                   # 100k v0.3.0 fuzz + 100k 40p
luajit tests/stress_v030.lua
lua5.4 tests/stress_phase2.lua                                 # 100k fuzz + 100k 40p + pred audit
luajit tests/stress_phase2.lua
```

## `v0.3.0` Status Snapshot

- **Automated Tests:** **`362/362 PASS`** (`12` modules on Lua `5.4.6` & `LuaJIT 2.1.1703358377`); `SylvanasDPSSuite` **`60/60 PASS`** (untouched)
- **Stress & Endurance:** `stress_v030` (`100k` fuzz + `100k` 40p, `0` exc, steady `+0.0 KB` Lua 5.4 / `+1.7 KB` LuaJIT) & `stress_phase2` (`fuzz=true endurance=true prediction=true`, `0` exc, `0` manual violations, `bounds_ok=true`) on both runtimes
- **Performance (`500w/1000m`, zero `jit.off()`):** LuaJIT `-jv` `aborts=0`, `blacklisted=0`, `mcode_fail=80`; Lua 5.4 `40p` analysis **PASS** (`1.534 ms` p95, `max 1.840 ms`), drawing mean **`-35.5%` to `-38.3%`** vs `v0.2.0`; Lua 5.4 `5p`/`20p` p95 `0.708`/`1.090 ms` (**FAIL**); LuaJIT `40p` med `0.807 ms` / p95 `4.499 ms` (**FAIL**, Linux ASLR `mcode` flushes — see `docs/PERFORMANCE_COMPARISON.md`)
- **API Catalog (`135` total entries, 7 statuses):** `113` read-only (`core/api_capabilities.lua`) + `22` execution (`execution/execution_api.lua`); **`0` verified_live**
- **Live-Client Validation:** **NOT EXECUTED** (see `docs/LIVE_VALIDATION_CHECKLIST.md`)

## Documentation Index (`33` Docs Total)

- **New `v0.3.0` Docs (`5`):** `docs/EXECUTION_ENGINE_DESIGN.md`, `docs/EXECUTION_API_CAPABILITIES.md`, `docs/ENCOUNTER_INTELLIGENCE.md`, `docs/ADAPTIVE_VISUALIZATION.md`, `docs/DRAWING_PRESETS.md`
- **Updated Core & Validation Docs:** `README.md`, `docs/ARCHITECTURE.md`, `docs/API_CAPABILITIES.md`, `docs/HEALING_ENGINE_DESIGN.md`, `docs/ENCOUNTER_DEFINITION_GUIDE.md`, `docs/PERFORMANCE_REPORT.md`, `docs/PERFORMANCE_COMPARISON.md`, `docs/TEST_REPORT.md`, `docs/AUDIT_REPORT.md`, `docs/FIX_REGISTER.md`, `docs/LIVE_VALIDATION_CHECKLIST.md`, `docs/KNOWN_ISSUES.md`, `docs/RISK_REGISTER.md`, `docs/ROADMAP.md`, `docs/CHANGELOG.md`
- **Phase 1–2 Reference Docs:** `docs/INDEPENDENT_AUDIT_REPORT.md`, `docs/PREDICTION_VALIDATION_REPORT.md`, `docs/ENCOUNTER_AUDIT_REPORT.md`, `docs/MISTWEAVER_MECHANICS.md`, `docs/ENCOUNTER_DRAWING_ENGINE.md`, `docs/DECISIONS.md`, `docs/ORCHESTRATION_PLAN.md`, `docs/TASK_REGISTER.md`, `docs/MYTHIC_PLUS_PROFILE.md`, `docs/RAID_PROFILE.md`, `docs/SEASON_3_COMPATIBILITY.md`, `docs/PREDICTION_MODEL.md`, `docs/SPEC_EXTENSION_GUIDE.md`, `docs/TELEMETRY_SCHEMA.md`
