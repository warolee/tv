# Healing Engine Design — SylvanasHealingSuite

**Version:** `0.1.0-rc1`  
**Contract:** Healing Contract v3 (`core/spec_registry.lua`, `CONTRACT_VERSION = 3`)  
**Safety Boundary:** Strictly informational / manual-control only (`manualControlOnly = true`).

## 1. Ten-Layer Separation

`SylvanasHealingSuite` separates data acquisition, normalized state, analytical intelligence, specialization logic, predictions, recommendations, rendering, profiles, UI, and telemetry into strictly acyclic layers (verified by DFS cycle scan in `tests/test_adversarial_audit.lua`):

1. **API Data Acquisition** — `core/api_adapter.lua`, `core/api_capabilities.lua` (58 read-only methods, zero cast APIs, 111 cataloged entries).
2. **Normalized Combat State** — `engine/combat_state.lua` (player stats, buffs/debuffs with ms/sec expiration normalization, spell cast callbacks supporting both positional and payload-table forms, bounded 16-entry talent cache with 2.0 s TTL).
3. **Group State** — `engine/group_state.lua` (up to 40 pooled group members, deterministic virtual 5-player subgroups vs native `get_subgroup`, visibility-inferred disconnect grace vs native `is_connected`, line-of-sight & healing range gating, spec-agnostic HoT/absorb/dispel indexing via dynamic table-or-function hooks, bounded `_missing_since <= 64`).
4. **Encounter State** — `engine/encounter_state.lua` (multi-encounter registry with merged `spell_categories` and `clear_encounters()`, plain-keyword timer classification without regex alternation, BigWigs/LittleWigs/DBM bridges, boss cast scan with ms/sec normalization, stale timer expiry, backward clock jump handling, capped `_timers <= 64` and `_spell_name_cache <= 128`, zero fabricated events).
5. **Healing Analysis** — `engine/health_analysis.lua`, `engine/mana_model.lua`, `engine/cooldown_analysis.lua`:
   - `health_analysis.lua`: 3-pass member loop (low LuaJIT register pressure) producing effective HP, role-weighted deficit, median HP%, 8-subgroup summaries, incoming damage breakdown (never fabricated when `health_prediction` is absent), HoT/absorb coverage, bounded EWMA HP trends (`_hp_trends <= 64`), observed-delta healing/overhealing estimation (`measurement_mode = "observed_delta_estimated"`), and prioritized `dispel_queue`.
   - `mana_model.lua`: rolling `manaWindowSec = 20.0` burn tracker (`MAX_SAMPLES = 480`, covering 24.0 s at 50 ms / 20 Hz ticks), OOM ETA across horizons + encounter duration, pull-by-pull reset, and optional spec `mana_model_hooks` (`regen_potential`, `cost_discount_pct`, `effective_burn_multiplier`).
   - `cooldown_analysis.lua`: watched cooldown readiness, charges, usage, drift, timeline alignment, and TTL-cached metadata (`_watched_cache` 2 s, `_learned_cache` 5 s, `_name_cache` permanent per `spell_id`).
6. **Specialization Mechanics** — `specs/monk/*` (Phase 1 exclusive: Mistweaver Monk via Contract v3; zero Mistweaver spell IDs appear in `core/`, `engine/`, `drawing/`, `profiles/`, `ui/`, or `telemetry/`).
7. **Prediction Engine** — `engine/prediction_engine.lua` (forward projections over `{1, 3, 5, 10, 30}` s with flat precomputed scratch arrays, conservative trend vs incoming damage combination without double-counting, monotonic uncertainty, `confidence_band`, and explicit `unknown_factors`).
8. **Recommendation Synthesis** — `engine/recommendation_engine.lua` (hard-enforces `manual_control = true`, guards dead player / empty roster / missing spec, isolates `spec.recommend(ctx)` errors, filters dead/disconnected/`in_los == false`/`in_range == false` targets, applies encounter-aware score adjustments, preserves `alternatives_rejected`, `encounter_overrides`, `horizon_impact`, and deterministic tie-breaking).
9. **Rendering & Encounter Visualization** — `drawing/*` (decoupled `drawIntervalMs = 33`, top-level `pcall` fault isolation so graphics failures never clear or stall recommendations).
10. **Telemetry, Replay & UI** — `telemetry/*`, `profiles/*`, `ui/*` (bounded ring buffers, 10 s death lookback, pure-data replay with self-contained offline adapter shim, Astro Custom UI).

## 2. Missing-Data & Failure Guarantees

- **No Silent Fabrication:** Unavailable incoming heals from other healers, heal absorbs, `health_prediction`, or encounter timers remain explicitly `nil`/`false` and surface in `prediction.unknown_factors`.
- **No Stale Recommendations:** On `tick_analysis()` exception or `runtime.enabled == false`, `RuntimeManager` replaces `last_rec` with fail-safe `RUNTIME_ERROR` or `SUITE_DISABLED` and clears `last_analysis = nil`.
- **Clock Safety:** Backward clock jumps (`now < last_now`) reset interval gates, flush stale caches, and either shift small jitter (`<= 60 s`) or purge stale encounter timers (`> 60 s`).
