# API Capabilities Matrix — SylvanasHealingSuite `v0.2.0`

**Source of Truth:** `core/api_capabilities.lua` (`113` total cataloged entries, read-only Panel 9 diagnostics via `Panels.render_api_diagnostics`)  
**Authoritative Reference:** `bluesilvi/project-sylvanas` `legacy/_api` stubs (`core_api.lua`, `go_api.lua`, helper modules), `SylvanasDPSSuite` live usage, and inspected `ExBoss` runtime sources.  
**Verification Date:** `2026-12-26` (`ExBoss` + `ExwindTools` optional addon bridge integration)

> **Honesty Rule:** Offline mock tests **never** promote an entry to `verified_live`. Currently **`verified_live = 0`**.

## 1. Seven-Status Breakdown (`113` Entries)

| Status | Count | Meaning |
| --- | ---: | --- |
| `documented` | **`78`** | Present in checked Project Sylvanas `_api` documentation stubs |
| `verified_offline` | **`5`** | Contract verified offline against stubs & deterministic tests (NOT live client) |
| `verified_live` | **`0`** | Live Midnight healing client check has **NOT** been executed yet |
| `optional` | **`9`** | Optional modules/APIs (`core.play_sound_by_id`, `DBM`, `BigWigs`, `AceEvent-3.0`, `ExBoss`, `ExwindTools`, etc.) |
| `inferred` | **`2`** | Inferred from existing plugin usage; not explicitly typed in stubs |
| `unavailable` | **`13`** | Confirmed absent or intentionally disabled (`policy_disabled`) |
| `pending_live_validation` | **`6`** | Probed safely; exact live behavior/units require live-client check |
| **Total** | **`113`** | Immutable defensive copies returned by `APICapabilities.get()` / `all()` |

## 2. Six `pending_live_validation` Entries

- `core.time` — stub comment says ms, live plugins diff in seconds (`pending_live_validation`).
- `core.get_instance_type` — absent from scratch `core_api.lua`; falls back to `instance_id`/`difficulty_id`/`keystone_level`.
- `core.read_data_file` — probed safely; returns `nil` if absent.
- `core.write_data_file` — probed safely; returns strict `false` if absent/unwritable.
- `core.create_data_folder` — probed safely before writes.
- `core.create_data_file` — probed safely before writes.

## 3. Notable Unavailable / Policy-Disabled APIs & Honest Degradations

| Capability Gap | Degradation Strategy |
| --- | --- |
| `core.input.cast_target_spell` (`policy_disabled`) | **Intentionally disabled** (`manualControlOnly = true`). Never called; metadata entry only. |
| `get_all_players` / `get_all_enemies` | Filtered from `get_ally_list_around` / `get_enemy_list_around` + cached `get_all_objects()` supplement (250 ms TTL) with `can_attack` separation. |
| `get_aura_by_id` | Direct aura list indexing via `CombatState.index_aura_list` (integer-cleared, weak-tagged) + O(1) fast path in `find_aura`. |
| `register_on_combat_log_callback` | Observed-delta healing/overhealing estimation (`measurement_mode = "observed_delta_estimated"`). |
| `core.game_ui.get_instance_info` | Falls back to `get_instance_id`/`name`/`difficulty_id`/`keystone_level`. |
| `spell_helper:get_spell_cost` | Static percentage table in spec `resource_model` + `core.spell_book.get_spell_costs` probe. |
| Native raid subgroup index | Deterministic 5-player grouping tagged `subgroup_source = "virtual_index"`. |
| Native `is_connected` | Visibility/position grace timer tagged `connection_source = "inferred_from_visibility"`. |
| Incoming heals from other healers | Flagged `missing_other_healer_incoming_heals` in `prediction.unknown_factors`. |
| Numeric heal absorbs | Flagged `heal_absorbs_unavailable` in `prediction.unknown_factors`. |
| Native `polygon_3d` / `arc_3d` / `cone_3d` | Synthesized in `drawing/geometry.lua` + `drawing/primitives.lua` with `w2s` 2D fallback. |
| `common/enums.buff_type` integers | Resolved strictly at runtime via `adapter:buff_types()`; returns `{}` / `"unknown"` when absent (zero guesses). |
| `core.play_sound_by_id` (`optional`) | Silent degradation when absent. |

## 4. Runtime Capability Diagnostics & Caching

- `APIAdapter:capabilities()` caches probed flags for `5.0 s` and invalidates on backward clock jumps.
- Panel 9 (`Panels.render_api_diagnostics`) displays read-only 7-status counts and live adapter availability directly in-game without modifying runtime state.
- `APICapabilities.summary_counts()` is verified in `test_phase2_audit.lua` (`[P2-BUG-11]`) and `test_phase2_scenarios.lua` (`api 64`).
