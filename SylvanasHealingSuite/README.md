# SylvanasHealingSuite (`v0.2.0`)

A modular, strictly informational (**manual-control only**), encounter-aware healing intelligence and visualization suite for **Project Sylvanas** targeting **World of Warcraft Midnight** — supporting **Season 2 (`12.1.7.71586 Live`, default)** and **Season 3 readiness (`12.2.0.71601 PTR`, feature-flagged)**.

> **Safety Invariant:** `SylvanasHealingSuite` performs **zero** automated spell casting (`manualControlOnly = true`, zero `core.input.cast_*` calls anywhere in production code; `0` violations across `100,000` randomized fuzz transitions). All gameplay inputs stay under manual player control.

> **Preserved Baseline:** `SylvanasDPSSuite v1.1.0` remains completely untouched on `main` (`60/60 PASS` on Lua 5.4.6 & LuaJIT 2.1).

## Key Capabilities

- **Exclusive Specialization — Mistweaver Monk** (`class_id = 10`, Sylvanas `spec_id = 2` / Retail `270`): audited against SimC **`12.1.7.71586 Live`** and **`12.2.0.71601 PTR`** — `RWK (467307)` replaces `RSK (107428)`, `Spiritfont (1260565)` `-50%` EM cast time (`2.0s -> 1.0s`), moving-cast suppression matrix (`Mana Tea 115294` `-40%` move speed & `Celestial Conduit 443028` allowed), multi-Mistweaver `is_mine` aura ownership, `Pool of Mists (173841)` 3 RM charges, `Zen Pulse` `446334`, `Sheilun's Gift` `399497`/`399510`, `Spear Hand Strike (116705)` unavailable, `Essence Font (353937)` removed in `11.0.0`, `Vital Expenditure` 3× mana warning, dynamic `Improved Detox (388874)`, dual-season tier sets (`MID1`/`MID2` Live default, `MID3` Void Cocoon PTR feature-flagged).
- **Healing Contract v3 (`core/spec_registry.lua`):** Ready for Restoration Shaman and Holy Paladin without core rewrites (`specs/_template/healer_spec_template.lua`).
- **8-Module Specialization-Independent Healing Engine (`engine/`):** CombatState, GroupState (40p, `_hash_parts` shrink-safe), EncounterState (multi-encounter dynamic selection, string phase labels, DBM/BigWigs + **ExBoss / ExwindTools** live timer & phase bridge with Midnight `12.0` secret-value guards), HealthAnalysis (4 low-register passes), ManaModel (`RingBuffer:at()`, `480` samples), CooldownAnalysis, PredictionEngine (`{1, 3, 5, 10, 30}` s damped horizons with uncertainty & `unknown_factors`), and RecommendationEngine (reactive `0s` vs forecast confidence split, LoS/range/dead/disconnected guards).
- **Dual Analytical Profiles (`profiles/`):** Mythic+ (`5p`) and Raid (up to `40p`, 8 subgroups with `subgroup_source`) with automatic `EnvironmentDetector`.
- **Encounter Drawing Engine (`drawing/`, `data/`):** 11 informational primitives + 2D fallbacks, 5 cached colorblind-friendly presets, **18 S2 Live** (`37` mechanics) + **17 S3 PTR** (`17` mechanics) encounters, **`0` fabricated world coordinates**, `0` LuaJIT trace blacklists, lifecycle cleanup & top-level `pcall` fault isolation.
- **Astro Custom UI (`ui/`, `astro_custom_ui/`):** 7 tabs, 13 panels (incl. read-only **Panel 9** 7-status API diagnostics), compact/expanded HUD (rendered once via `main.lua`), `[ERR]/[CRIT]/[DEG]` control-panel badges.
- **Telemetry, Replay & Comparison (`telemetry/`):** Bounded ring buffers (`0 KB` leak verified post-`samples_us` free), 10 s death lookback, JSON (`jq` verified) / CSV / XSS-escaped HTML exports, deterministic pure-data replay shim honoring `moving` flag.

## Quick Verification (Offline Linux)

```bash
cd SylvanasHealingSuite
lua5.4 tests/run_tests.lua                                     # 260/260 passed
luajit tests/run_tests.lua                                     # 260/260 passed
lua5.4 tests/benchmark.lua --warmup=50 --ticks=300             # 5p/20p/40p + 2k endurance
luajit tests/benchmark.lua --warmup=500 --ticks=1000           # steady-state JIT
lua5.4 tests/stress_phase2.lua                                 # 100k fuzz + 100k 40p endurance + pred audit
luajit tests/stress_phase2.lua
```

## `v0.2.0` Status Snapshot

- **Automated Tests:** **`260/260 PASS`** (`9` modules on Lua `5.4.6` & `LuaJIT 2.1.1703358377`)
- **Stress & Endurance:** **`100,000`** fuzz transitions + **`100,000`** 40p endurance ticks (`0` exceptions, `0` manual violations, `bounds_ok=true`, `0 KB` retained leak verified) on both runtimes
- **Performance (`v0.1.0-rc1 -> v0.2.0`, `50w/300m`, zero `jit.off()`):** LuaJIT aborts `30,374 -> 0`, blacklists `4,005 -> 0`; Lua 5.4 `40p` **PASS** (`1.513 ms` p95), `5p`/`20p` p95 `0.606`/`1.076 ms` (`-48%`/`-51%`); LuaJIT `40p` median **`0.503–0.671 ms`** (`p95 3.26–3.94 ms` due to Linux ASLR `mcode` arena flushes — see `docs/PERFORMANCE_COMPARISON.md`)
- **API Catalog (`113` entries, 7 statuses):** `78` documented, `5` verified_offline, **`0` verified_live**, `9` optional, `2` inferred, `13` unavailable, `6` pending_live_validation
- **Live-Client Validation:** **NOT EXECUTED** (see `docs/LIVE_VALIDATION_CHECKLIST.md`)

## Phase 2 Documentation Index (`28` Docs Total)

- **New Phase 2 Reports:** `docs/INDEPENDENT_AUDIT_REPORT.md`, `docs/PERFORMANCE_COMPARISON.md`, `docs/PREDICTION_VALIDATION_REPORT.md`, `docs/ENCOUNTER_AUDIT_REPORT.md`
- **Updated Core Docs:** `README.md`, `docs/ARCHITECTURE.md`, `docs/API_CAPABILITIES.md`, `docs/MISTWEAVER_MECHANICS.md`, `docs/ENCOUNTER_DRAWING_ENGINE.md`, `docs/ENCOUNTER_DEFINITION_GUIDE.md`, `docs/PERFORMANCE_REPORT.md`, `docs/TEST_REPORT.md`, `docs/FIX_REGISTER.md`, `docs/LIVE_VALIDATION_CHECKLIST.md`, `docs/KNOWN_ISSUES.md`, `docs/RISK_REGISTER.md`, `docs/DECISIONS.md`, `docs/ROADMAP.md`, `docs/CHANGELOG.md`
- **Phase 1 Reference Docs:** `docs/ORCHESTRATION_PLAN.md`, `docs/TASK_REGISTER.md`, `docs/HEALING_ENGINE_DESIGN.md`, `docs/MYTHIC_PLUS_PROFILE.md`, `docs/RAID_PROFILE.md`, `docs/SEASON_3_COMPATIBILITY.md`, `docs/PREDICTION_MODEL.md`, `docs/SPEC_EXTENSION_GUIDE.md`, `docs/TELEMETRY_SCHEMA.md`, `docs/AUDIT_REPORT.md`
