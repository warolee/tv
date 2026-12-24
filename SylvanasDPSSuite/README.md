# SylvanasDPSSuite (`v1.1.0`)

Production-grade, modular **Project Sylvanas** DPS analysis, predictive encounter intelligence, and rotation recommendation platform for World of Warcraft **Midnight (12.x / 12.1.7)**, with **Assassination Rogue** as the reference specialization and **Contract v2** multi-specialization interfaces ready for DPS, Healer, and Tank modules.

> **Status**: `60/60` offline tests passing on both `Lua 5.4.6` and `LuaJIT 2.1.1703358377` (functional commit `bcfb9a8`, tag `sylvanas-dps-v1.1.0`). Live in-game WoW Midnight `12.1.7` validation has **not** yet been executed — see [LIVE_VALIDATION_CHECKLIST.md](docs/LIVE_VALIDATION_CHECKLIST.md).

## Highlights

- **Strict Multi-Layer Architecture (`Contract v2`)**: Complete separation between data acquisition (`core/api_adapter.lua`), cached combat state (`engine/combat_state.lua`), decision engines (`engine/*.lua`), specialization bootstrap (`specs/init.lua`), configuration (`core/config.lua`, `core/persistence.lua`), presentation (`ui/*`), and telemetry/replay (`telemetry/*`). Includes unregistered [spec_template.lua](specs/_template/spec_template.lua) and [SPEC_EXTENSION_GUIDE.md](docs/SPEC_EXTENSION_GUIDE.md).
- **Explainable & Safe Recommendations**: Recommend-Only by default (`executionMode == "assist"` AND `assist_active == true` required to cast). Every recommendation carries `reason_code`, `reason`, `confidence`, `target_name`, `tier_set`, `alternatives_rejected`, `encounter_overrides`, `degraded_capabilities`, and `eval_time_us`.
- **Smart Encounter & Predictive Engine**: Integrates BigWigs, LittleWigs, DBM, cast polling, and Midnight Season 1/2 encounter profiles across `1s–30s` lookahead horizons, with generalized `defensive_kit.entries` and `interrupt_kit.stops` arrays.
- **SimulationCraft APL Engine**: Parses Midnight SimC APLs with full operator/variable/Kleene 3-valued taint semantics, `target_if=max/min/first:<expr>` (NaN-safe), `cycle_targets=1`, and explicit reporting of unsupported expressions.
- **Assassination Rogue Reference Module**: Deathstalker & Fatebound Hero Trees, Midnight tier-set detection (`1264856`, `1264857`, `1296590`, `1296591` via override / passive aura / Garrote Energy cost inference), **Caustic Spatter** (`421975`/`421976`) AoE anchor/apply/re-anchor & Kingsbane routing, Improved Garrote snapshotting, Crimson Tempest `max:dot.rupture.remains` spread, Deathmark+Kingsbane+Vanish sync, Darkest Night 7-CP pooling, and `mid2_2pc` Envenom chain awareness.
- **Performance & Memory Bounds**: Batched zero-closure fast-path `pcall` getters, cached capabilities/talents/racials/equipped items, and bounded transient caches (`_hp_history <= 256`, `_empowered_dots <= 128`, talent cache `<= 16`). `LuaJIT 2.1`: ST `60.94 us/tick` (`-31.7%` vs `v1.0.1`), AoE(8) `107.34 us/tick` (`-32.8%`).
- **Astro Custom UI & Telemetry/Replay**: Bidirectional `cb_apl_diag`, `cb_assa_caustic`, and `combo_tier_override` sync, verified Export/Import Profile with honest failure banners, dynamic HTML-escaped aura uptime cards, `diagnostic_summary()`, RFC 8259 JSON / RFC 4180 CSV / HTML exports, and pure-data `Replay.deserialize_recording()`.

## Installation (Project Sylvanas)

1. Copy the `SylvanasDPSSuite/` directory into your Project Sylvanas `scripts/` folder.
2. `astro_custom_ui/` is already bundled inside `SylvanasDPSSuite/astro_custom_ui/`.
3. Load plugins in Sylvanas (`header.lua` + `main.lua`). Press **F9** (or use the native menu *"Sylvanas DPS Suite"*) to open the Astro UI window.

## Running Offline Tests & Benchmarks

```bash
cd SylvanasDPSSuite
lua5.4 tests/run_tests.lua
luajit tests/run_tests.lua
```

## Documentation

- [ORCHESTRATION_PLAN.md](docs/ORCHESTRATION_PLAN.md) — Phase 2 multi-agent wave plan & outcomes
- [TASK_REGISTER.md](docs/TASK_REGISTER.md) — Phase 2 task & dependency register (`P2-01`–`P2-24`)
- [INTEGRATION_REPORT.md](docs/INTEGRATION_REPORT.md) — Consolidated Phase 2 reports from Agents A–F & `v1.1.0` sign-off
- [PERFORMANCE_REPORT.md](docs/PERFORMANCE_REPORT.md) — Verbatim `v1.0.1` vs `v1.1.0` Lua 5.4 & LuaJIT benchmarks
- [SPEC_EXTENSION_GUIDE.md](docs/SPEC_EXTENSION_GUIDE.md) — How to implement new specs under Contract v2
- [LIVE_VALIDATION_CHECKLIST.md](docs/LIVE_VALIDATION_CHECKLIST.md) — 13-section live WoW Midnight `12.1.7` checklist (`NOT EXECUTED`)
- [ARCHITECTURE.md](docs/ARCHITECTURE.md) — Multi-layer design, directory tree & acyclic dependency graph
- [API_CAPABILITIES.md](docs/API_CAPABILITIES.md) — Verified Project Sylvanas API capability matrix
- [ROADMAP.md](docs/ROADMAP.md) — Phased roadmap (`v1.0.0` → `v1.1.0` → `v1.2.0+`)
- [DECISIONS.md](docs/DECISIONS.md) — Architecture Decision Records
- [RISK_REGISTER.md](docs/RISK_REGISTER.md) — Risks & test-verified mitigations
- [TESTING_STRATEGY.md](docs/TESTING_STRATEGY.md) — Test pyramid & scenarios
- [AUDIT_REPORT.md](docs/AUDIT_REPORT.md) — `v1.0.0` adversarial engineering audit findings & evidence
- [FIX_REGISTER.md](docs/FIX_REGISTER.md) — `v1.0.1` defect remediation tracker
- [TEST_REPORT.md](docs/TEST_REPORT.md) — Executed `v1.1.0` Lua 5.4 & LuaJIT 2.1 `60/60` test & benchmark report
- [CHANGELOG.md](docs/CHANGELOG.md) — Version history
- [KNOWN_ISSUES.md](docs/KNOWN_ISSUES.md) — Documented limitations & backlog items
