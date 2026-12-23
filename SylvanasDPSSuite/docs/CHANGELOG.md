# Changelog

All notable changes to `SylvanasDPSSuite` are documented in this file using Semantic Versioning (`MAJOR.MINOR.PATCH`).

## [1.0.0] - 2026-12-23
### Added
- Complete multi-layer DPS architecture (`core/`, `engine/`, `specs/`, `ui/`, `telemetry/`, `data/`, `tests/`).
- `APIAdapter` isolating Project Sylvanas Core API, IZI SDK, and optional BW/DBM bridges with offline `MockAdapter` parity.
- `CombatState`, `TargetEval` (with DPS cluster & Healer ally triage), `ResourcePred` (1s–30s), `CooldownMgr`, `Movement`, `DefensiveEngine`, `InterruptEngine`.
- `EncounterEngine` supporting BigWigs, DBM, spell-cast callbacks, and Midnight Season 1/2 mechanic profiles.
- `PredictiveEngine` evaluating 1s/3s/5s/10s/15s/30s horizons with immediate vs delayed comparisons.
- Executable SimC `APLEngine` with AST parser, conditional evaluator, and explicit unsupported-expression reporting.
- `Assassination Rogue` reference module (Midnight 12.1.7, Deathstalker & Fatebound, Implacable Apex, Crimson Tempest bleed spreading, Darkest Night 7-CP logic, Deathmark/Kingsbane/Vanish sync).
- Astro Custom UI (`rogue` theme) with Dashboard, Rotation, Encounter, Diagnostics, and Profiles tabs, plus Control Panel, 2D HUD pill, and native `core.menu` fallback.
- Structured Telemetry (`JSON`, `CSV`, self-contained `HTML` audit report) and deterministic offline Combat Replay engine.
- Automated Lua 5.4 unit, integration, 12-scenario regression, API contract, replay, and 10k-tick benchmark test suite.
