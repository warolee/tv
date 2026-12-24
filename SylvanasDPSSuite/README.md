# SylvanasDPSSuite

Production-grade, modular **Project Sylvanas** DPS analysis, predictive encounter intelligence, and rotation recommendation suite for World of Warcraft **Midnight (12.x / 12.1.7)**, with **Assassination Rogue** as the initial reference specialization.

## Highlights

- **Strict Multi-Layer Architecture**: Complete separation between data acquisition (`core/api_adapter.lua`), cached combat state (`engine/combat_state.lua`), decision engines (`engine/*.lua`), specialization logic (`specs/*`), configuration (`core/config.lua`, `core/persistence.lua`), presentation (`ui/*`), and telemetry/replay (`telemetry/*`).
- **Explainable Recommendations**: Every recommendation returns a machine-readable `reason_code`, human-readable `reason`, `confidence`, `alternatives_rejected`, `encounter_overrides`, and `eval_time_us`.
- **Smart Encounter Engine**: Integrates BigWigs, LittleWigs, DBM, cast polling, and Midnight Season 1/2 encounter profiles across 1s–30s lookahead horizons (delaying major CDs before forced movement/invuln, pooling before add spawns, warning on channel/interrupt conflicts, preparing `Feint`/`Cloak`/`Evasion`).
- **SimulationCraft APL Engine**: Parses and evaluates Midnight SimC APLs, bridges live-observable conditions, and explicitly logs any unsupported SimC expressions (`unsupported_expressions`).
- **Assassination Rogue Reference Module**: Supports Deathstalker & Fatebound Hero Trees, Implacable Apex, Improved Garrote snapshotting, Crimson Tempest bleed spreading, Deathmark+Kingsbane+Vanish sync, Darkest Night 7-CP pooling, Envenom chaining, Thistle Tea, Mark for Death, Poisons, and Tricks of the Trade.
- **Telemetry & Deterministic Replay**: Exports JSON, CSV, and self-contained HTML combat audit reports; replays recorded scenarios offline through the real decision brain.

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

- [ARCHITECTURE.md](docs/ARCHITECTURE.md) — Workspace audit, multi-layer design, dependency graph
- [API_CAPABILITIES.md](docs/API_CAPABILITIES.md) — Verified Project Sylvanas API capability matrix
- [ROADMAP.md](docs/ROADMAP.md) — Phased roadmap
- [DECISIONS.md](docs/DECISIONS.md) — Architecture Decision Records
- [RISK_REGISTER.md](docs/RISK_REGISTER.md) — Risks & mitigations
- [TESTING_STRATEGY.md](docs/TESTING_STRATEGY.md) — Test pyramid & scenarios
- [AUDIT_REPORT.md](docs/AUDIT_REPORT.md) — Adversarial engineering audit findings & evidence
- [FIX_REGISTER.md](docs/FIX_REGISTER.md) — Defect remediation & cross-runtime verification tracker
- [TEST_REPORT.md](docs/TEST_REPORT.md) — Executed Lua 5.4 & LuaJIT 2.1 test and benchmark results
- [CHANGELOG.md](docs/CHANGELOG.md) — Version history
- [KNOWN_ISSUES.md](docs/KNOWN_ISSUES.md) — Documented limitations
