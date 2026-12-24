# Roadmap — SylvanasHealingSuite

## Phase 1 — Mistweaver Monk & Encounter Visualization (`v0.1.0-rc1`) — **COMPLETE (Offline)**

- [x] Standalone plugin architecture & Healing Contract v3 (`core/spec_registry.lua`).
- [x] API capability catalog (`111` entries) & read-only `APIAdapter` (`58` methods, zero cast APIs).
- [x] Specialization-independent 8-module healing engine (`engine/*`).
- [x] Mistweaver Monk dual-season implementation (`12.1.7.71586 Live` default + `12.2.0.71601 PTR` feature-flagged).
- [x] Mythic+ (`5p`) and Raid (up to `40p`) analytical profiles + `EnvironmentDetector`.
- [x] Encounter drawing engine (11 primitives, 5 colorblind presets, 18 S2 + 17 S3 PTR encounters, fault isolation).
- [x] Astro Custom UI (7 tabs, 13 panels, compact/expanded HUD, health badges).
- [x] Bounded telemetry (10 s death lookback, JSON/CSV/HTML), pure-data deterministic replay shim, 14-metric comparison.
- [x] Independent adversarial audit (`171/171 PASS` on Lua 5.4.6 & LuaJIT 2.1, `20/20` `[BUG-01]`–`[BUG-20]` fixed).
- [x] Complete 25-document engineering suite.

## Phase 2 — Live Validation & Performance Optimization (`v0.2.0`) — **NEXT**

- [ ] Execute `docs/LIVE_VALIDATION_CHECKLIST.md` inside live WoW Midnight `12.1.7` and `12.2.0 PTR` clients; promote verified APIs from `pending_live_validation` to `verified`.
- [ ] Resolve `[PERF-01]`: eliminate remaining LuaJIT trace-abort boundaries in `group_state.lua`, `health_analysis.lua`, and `mistweaver.lua` `read_roster_members()` so default LuaJIT passes `<0.5 / <1.0 / <2.0 ms` p95 targets.
- [ ] Populate verified boss `spell_id` and `instance_id` tables for S2 and S3 raids/dungeons as live logs confirm them.
- [ ] Tune Mistweaver heuristics using real Warcraft Logs exports and replay comparisons (`coeffOverrides` reconciliation for Enveloping Mist & Resplendent Mist).

## Phase 3 — Additional Healer Specializations (`v0.3.0`)

- [ ] Add **Restoration Shaman** (`specs/shaman/`) using Healing Contract v3 without modifying core/engine.
- [ ] Add **Holy Paladin** (`specs/paladin/`) using Healing Contract v3 without modifying core/engine.
- [ ] Promote confirmed Season 3 (`12.2.0`) definitions to default active when Blizzard launches Season 3 live.

## Phase 4 — Extended Ecosystem (`v1.0.0`)

- [ ] Remaining healer specializations (Restoration Druid, Discipline/Holy Priest, Preservation Evoker).
- [ ] Richer encounter replay diff viewer & Warcraft Logs import converter.
