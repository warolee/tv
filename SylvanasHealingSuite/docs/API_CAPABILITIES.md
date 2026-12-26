# API Capabilities Matrix — SylvanasHealingSuite `v0.3.0`

**Read-Only Catalog:** `core/api_capabilities.lua` (`113` cataloged entries, read-only Panel 9 diagnostics via `Panels.render_api_diagnostics`)  
**Execution Catalog:** `execution/execution_api.lua` (`22` cataloged entries — see `docs/EXECUTION_API_CAPABILITIES.md`)  
**Combined Total:** **`135`** cataloged entries (`113 + 22`)  
**Authoritative Reference:** `bluesilvi/project-sylvanas` `legacy/_api` stubs (`core_api.lua`, `go_api.lua`, helper modules), `SylvanasDPSSuite` live usage, and inspected `ExBoss` runtime sources.  
**Verification Date:** `2026-12-26` (`v0.3.0` Execution API catalog + `ExBoss` / `ExwindTools` optional addon bridge)

> **Honesty Rule:** Offline mock tests **never** promote an entry to `verified_live`. Currently **`verified_live = 0`** across all `135` cataloged entries (`113` read-only + `22` execution).

## 1. Seven-Status Breakdown — Combined Suite (`135` Entries)

| Status | Read-Only (`core/`) | Execution (`execution/`) | Combined | Meaning |
| --- | ---: | ---: | ---: | --- |
| `documented` | **`78`** | **`9`** | **`87`** | Present in checked Project Sylvanas `_api` documentation stubs |
| `verified_offline` | **`5`** | **`0`** | **`5`** | Contract verified offline against stubs & deterministic tests (NOT live client) |
| `verified_live` | **`0`** | **`0`** | **`0`** | Live Midnight healing client check has **NOT** been executed yet |
| `optional` | **`9`** | **`4`** | **`13`** | Optional modules/APIs (`core.play_sound_by_id`, `DBM`, `BigWigs`, `ExBoss`, `ExwindTools`, `izi_sdk`, `issecretvalue`, etc.) |
| `inferred` | **`2`** | **`0`** | **`2`** | Inferred from existing plugin usage; not explicitly typed in stubs |
| `unavailable` | **`13`** | **`2`** | **`15`** | Confirmed absent or restricted (`core.input.cast_self_spell`, `WoW.Protected.CastSpellByID`) |
| `pending_live_validation` | **`6`** | **`7`** | **`13`** | Probed safely; exact live behavior/units require live-client check |
| **Total** | **`113`** | **`22`** | **`135`** | Immutable defensive copies returned by `APICapabilities` / `ExecutionAPI` |

## 2. Historical Reconciliation (`111` vs `113` vs `135`)

- `v0.1.0-rc1` and `v0.2.0`: **`111`** read-only entries in `core/api_capabilities.lua`.
- `v0.2.1-dev` (`ca39e10`): added **`ExBoss`** and **`ExwindTools`** as `"optional"` addon bridges (`optional`: `7 -> 9`, total: `111 -> 113`).
- `v0.3.0` (`b1ec656`): added **`execution/execution_api.lua`** with **`22`** execution-related entries (`113 + 22 = 135` total; `verified_live = 0`).

## 3. Six Read-Only `pending_live_validation` Entries

- `core.time` — stub comment says ms, live plugins diff in seconds (`pending_live_validation`).
- `core.get_instance_type` — absent from scratch `core_api.lua`; falls back to `instance_id`/`difficulty_id`/`keystone_level`.
- `core.read_data_file` — probed safely; returns `nil` if absent.
- `core.write_data_file` — probed safely; returns strict `false` if absent/unwritable.
- `core.create_data_folder` — probed safely before writes.
- `core.create_data_file` — probed safely before writes.

For the `7` execution `pending_live_validation` entries (`cast_target_spell`, `cast_position_spell`, `cancel_spells`, `set_target`, `queue_spell_target`, `queue_spell_position`, etc.), see `docs/EXECUTION_API_CAPABILITIES.md`.

## 4. Notable Unavailable / Restricted APIs & Honest Degradations

| Capability Gap | Degradation Strategy |
| --- | --- |
| `core.input.cast_target_spell` (read-only adapter) | **Absent from `APIAdapter`**; isolated exclusively inside opt-in `execution/` (`enabled = false`, `mode = "manual"` by default). |
| `WoW.Protected.CastSpellByID` & Blizzard protected casts | **NEVER** invoked or bypassed anywhere in production code (enforced by static test scan). |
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

## 5. Runtime Capability Diagnostics & Caching

- `APIAdapter:capabilities()` caches probed flags for `5.0 s` and invalidates on backward clock jumps.
- Panel 9 (`Panels.render_api_diagnostics`) displays read-only 7-status counts (`113` read-only entries) and live adapter availability directly in-game without modifying runtime state.
- `APICapabilities.summary_counts()` is verified in `test_phase2_audit.lua` (`[P2-BUG-11]`) and `test_phase2_scenarios.lua` (`api 64`); `ExecutionAPI.summary_counts()` is verified in `test_v030_execution.lua`.
