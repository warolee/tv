# Implementation Roadmap — SylvanasDPSSuite

## Phase 0 — Discovery & Architecture Validation (Complete)
- Audit existing `warolee/tv` codebase, Sylvanas `_api` stubs, IZI SDK examples, and `simulationcraft/simc` (`midnight`) Rogue data.
- Install `lua5.4` / `luac5.4` for deterministic offline testing and benchmarking alongside `LuaJIT 2.1`.

## Phase 1 — Core Foundation, Brain Engines & Assassination v1.0.0–v1.0.1 (Complete)
- Implemented `core/`, `engine/`, `specs/rogue/`, `data/`, `telemetry/`, and `ui/`.
- Completed adversarial engineering audit (`v1.0.1`, commit `09c9f45`, docs `a71e959`, tag `sylvanas-dps-v1.0.1-baseline`): 24 defects remediated, `48/48` tests passing on both `Lua 5.4.6` and `LuaJIT 2.1`.

## Phase 2 — Multi-Spec Contracts, Assassination Completion, Performance & Independent QA (`v1.1.0`, Complete)
- Functional commit `bcfb9a8`, release tag `sylvanas-dps-v1.1.0`.
- **Wave 1 (Architecture & API Resilience)**: `ClassRegistry.CONTRACT_VERSION = 2`, `specs/init.lua`, unregistered `specs/_template/spec_template.lua`, `docs/SPEC_EXTENSION_GUIDE.md`, generalized `defensive_kit.entries` & `interrupt_kit.stops`, `ResourcePred` `primary_resource`/`bonus_energy_regen_per_sec`, `Util.safe_num`/`safe_method`/`safe_method1` (single-`pcall`), sanitized/cached `APIAdapter` (`get_spell_resource_cost`, `get_equipped_item_ids`, 5s `capabilities()`, cached `degraded_capabilities()`), `MockAdapter` parity, updated `API_CAPABILITIES.md`, and `LIVE_VALIDATION_CHECKLIST.md`.
- **Wave 2 (Assassination Rogue & Performance/Telemetry)**: Midnight tier-set IDs (`1264856`, `1264857`, `1296590`, `1296591`) & 4-tier detection + Garrote 35/45 gating + `mid2_2pc` chain awareness; Caustic Spatter (`421975`/`421976`) AoE routing & Kingsbane routing; `APLEngine` `target_if=max/min/first` & `cycle_targets=1` & `ev:reset()`; `Assassination.build_descriptor(adapter)`; batched fast-path `CombatState`/`TargetEval` (`LuaJIT 2.1` ST `-31.7%`, AoE `-32.8%`); bounded caches (`_hp_history <= 256`, `_empowered_dots <= 128`, talent `<= 16`, racial 10s TTL); dynamic HTML aura cards, `diagnostic_summary()`, disabled-telemetry alloc skip, pure-data `Replay.deserialize_recording` + `replay_recorded_snapshots`, and Cleave/Churn benchmark suite.
- **Wave 3 (UI & Diagnostics)**: `cb_apl_diag`, `cb_assa_caustic`, `combo_tier_override` bidirectional sync; upgraded Dashboard (confidence bar, tier set, degraded banners, dynamic uptimes), Diagnostics (buffer fills, prediction comparisons), Profiles (verified Export/Import), HUD (`SWAP ->`, confidence %, amber/red status), and ControlPanel health badges.
- **Wave 4–5 (Independent QA & Release)**: `tests/test_phase2_integration.lua` (`P2-QA-01`..`P2-QA-12`), DFS cycle check & static scan, remediation of all 5 confirmed defects + Low cleanups, `60/60` tests passing on both `Lua 5.4.6` and `LuaJIT 2.1`, and `jq` JSON verification.

## Phase 3 — Live Client Validation & Patch Hardening (`v1.1.x`, Planned)
- Execute all 13 sections of [LIVE_VALIDATION_CHECKLIST.md](LIVE_VALIDATION_CHECKLIST.md) inside Project Sylvanas on live WoW Midnight `12.1.7` (starting with Section 1: `core.time()` seconds vs ms).
- Confirm live `core.spell_book.get_spell_costs(703)` return shape and hidden tier-set passive visibility; record live `eval_time_us` frame timings and layout checks.
- Resolve Low backlog items: Thistle Tea AoE `targets.global_ttd < 10`, `engine/movement.lua` `compute_facing` NaN guard, weapon-subclass dagger check for `fan_of_knives`, and `core/persistence.lua` profile file helper extraction.

## Phase 4 — Multi-Specialization Expansion (`v1.2.0+`, Planned)
- Implement `specs/rogue/outlaw.lua` and `specs/rogue/subtlety.lua` using `specs/_template/spec_template.lua` and Contract v2.
- Implement first Healer archetype (`role = "healer"`) leveraging `TargetEval.allies`, `ResourcePred` Mana horizons, `DefensiveEngine` triage, and dynamic HTML aura uptime cards.
- Add Warcraft Logs CSV/JSON import into `telemetry/replay.lua` for automated post-raid rotation diffing.
