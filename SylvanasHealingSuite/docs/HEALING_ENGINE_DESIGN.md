# Healing Engine Design — SylvanasHealingSuite

**Version:** `0.3.0`  
**Contract:** Healing Contract v3 (`core/spec_registry.lua`, `CONTRACT_VERSION = 3`)  
**Execution Boundary:** Opt-in, decoupled `execution/` layer (`execution.enabled = false`, `execution.mode = "manual"` safe advisory default; legacy `manualControlOnly = true` validation retained).

## 1. Layered Separation

`SylvanasHealingSuite` separates data acquisition, normalized state, analytical intelligence, specialization logic, predictions, recommendations, opt-in execution, rendering, profiles, UI, and telemetry into strictly acyclic layers (verified by DFS cycle scan in `tests/test_adversarial_audit.lua` and transport/protected-API scans in `tests/test_v030_execution.lua`):

1. **API Data Acquisition** — `core/api_adapter.lua`, `core/api_capabilities.lua` (read-only adapter, zero cast APIs, `113` cataloged read-only entries; paired with `22` entries in `execution/execution_api.lua` = `135` total, `verified_live = 0`).
2. **Normalized Combat State** — `engine/combat_state.lua` (player stats, buffs/debuffs with ms/sec expiration normalization, spell cast callbacks supporting both positional and payload-table forms, bounded 16-entry talent cache with 2.0 s TTL).
3. **Group State** — `engine/group_state.lua` (up to 40 pooled group members, deterministic virtual 5-player subgroups vs native `get_subgroup`, visibility-inferred disconnect grace vs native `is_connected`, line-of-sight & healing range gating, spec-agnostic HoT/absorb/dispel indexing via dynamic table-or-function hooks, bounded `_missing_since <= 64`).
4. **Encounter State & Intelligence** — `engine/encounter_state.lua` (multi-encounter registry, plain-keyword EN/CN timer classification incl. `periodic_damage`, BigWigs/LittleWigs/DBM/ExBoss/ExwindTools bridges, boss cast scan, capped `_timers <= 64`) + `engine/encounter_intelligence.lua` (**Layer 4b**: cross-source reliability, `1.5s` deduplication/corroboration, confirmation status, reschedule/cancel tracking, M+ boss/trash separation, Raid prioritization, `30s` cooldown planner, bounded phase/encounter history).
5. **Healing Analysis** — `engine/health_analysis.lua`, `engine/mana_model.lua`, `engine/cooldown_analysis.lua`:
   - `health_analysis.lua`: 4 low-register passes (`ha_pass_hp`, `ha_pass_trends`, `ha_pass_dispels`, `ha_finalize`) producing effective HP, role-weighted deficit, median HP%, 8-subgroup summaries, incoming damage breakdown, HoT/absorb coverage, bounded EWMA HP trends (`_hp_trends <= 64`), observed-delta healing/overhealing estimation, and prioritized `dispel_queue`.
   - `mana_model.lua`: rolling `manaWindowSec = 20.0` burn tracker (`MAX_SAMPLES = 480`), OOM ETA across horizons + encounter duration, pull-by-pull reset, and optional spec `mana_model_hooks`.
   - `cooldown_analysis.lua`: watched cooldown readiness, charges, usage, drift, timeline alignment, and TTL-cached metadata (`_watched_cache` 2 s, `_learned_cache` 5 s, `_name_cache` permanent per `spell_id`).
6. **Specialization Mechanics** — `specs/monk/*` (exclusive implemented spec: Mistweaver Monk via Contract v3; passes execution rules via `rec.execution_meta`; zero Mistweaver spell IDs appear in `core/`, `engine/`, `execution/`, `drawing/`, `profiles/`, `ui/`, or `telemetry/`).
7. **Prediction Engine** — `engine/prediction_engine.lua` (forward projections over `{1, 3, 5, 10, 30}` s with flat precomputed scratch arrays, conservative trend vs incoming damage combination without double-counting, monotonic uncertainty, `confidence_band`, and explicit `unknown_factors`).
8. **Recommendation Synthesis** — `engine/recommendation_engine.lua` (guards dead player / empty roster / missing spec, isolates `spec.recommend(ctx)` errors, filters dead/disconnected/`in_los == false`/`in_range == false` targets, applies encounter-aware score adjustments, preserves `alternatives_rejected`, `encounter_overrides`, `horizon_impact`, `mistweaver_diag`, `execution_meta`, and deterministic tie-breaking).
9. **Opt-In Healing Execution (`execution/`)** — `execution_api.lua`, `execution_backend.lua` (`manual` / `simulated` / `live`), `execution_engine.lua` (12 safety gates, pause/keybind/`on_legit_spell_cast` override, Midnight `12.0` secret-value guards, bounded diagnostics). Never invokes Blizzard protected APIs.
10. **Adaptive Rendering & Visualization (`drawing/`)** — `geometry.lua` (16-entry FIFO trig cache), `palette.lua` (5 palettes, 25 roles, non-mutating `colorOverrides`), `presets.lua` (7 presets), `primitives.lua`, `encounter_bridge.lua` (anti-fabrication downgrade), `draw_engine.lua` (17 overlays + Developer overlay, immediate-mode anti-flicker **512-slot display-list cache**, Raid member prioritization, top-level `pcall` fault isolation).
11. **Telemetry, Replay & UI** — `telemetry/*` (bounded rings incl. `executions <= 300` & encounter history, 10 s death lookback, JSON/CSV/HTML, deterministic `replay_with_execution`), `profiles/*`, `ui/*` (Astro Custom UI with bidirectional execution & preset sync).

## 2. Missing-Data & Failure Guarantees

- **No Silent Fabrication:** Unavailable incoming heals from other healers, heal absorbs, `health_prediction`, or mechanic world coordinates remain explicitly `nil`/`false`, downgrade to screen space, and surface in `prediction.unknown_factors`.
- **No Stale Recommendations:** On `tick_analysis()` exception or `runtime.enabled == false`, `RuntimeManager` replaces `last_rec` with fail-safe `RUNTIME_ERROR` or `SUITE_DISABLED` and clears `last_analysis = nil`; `ExecutionEngine` rejects stale recommendations (`> 0.25s`).
- **Clock Safety:** Backward clock jumps (`now < last_now`) reset interval gates, flush stale caches, invalidate display lists, clear dedupe/override windows (`> 60 s`), and either shift small jitter (`<= 60 s`) or purge stale encounter timers (`> 60 s`).
