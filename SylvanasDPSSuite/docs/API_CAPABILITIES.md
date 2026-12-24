# Sylvanas API Capabilities Matrix

Every API surface below is audited strictly against:
- Official Project Sylvanas `_api` Lua stubs (`github.com/bluesilvi/project-sylvanas`, `legacy/_api/*`)
- Official Project Sylvanas Developer Docs (`https://docs.project-sylvanas.net/dev/`)
- Verified runtime behavior documented in existing `warolee/tv` plugins (`MythicMechanicsSuite`, `MidnightFallsDirge`, `ScienceAHBot`)

No undocumented or unverified APIs are assumed. All optional/build-skewed capabilities are feature-detected inside `core/api_adapter.lua` and surfaced in Diagnostics & Preflight.

## 1. Core Runtime & Callbacks (`core.*`)

| Capability | Exact API Signature | Status | Fallback / Notes |
|---|---|---|---|
| Update loop | `core.register_on_update_callback(fn)` | Verified | Primary tick driver |
| Render loop (2D/3D HUD) | `core.register_on_render_callback(fn)` | Verified | Drives Astro UI + HUD overlay |
| Native menu render | `core.register_on_render_menu_callback(fn)` | Verified | Native Sylvanas tree node |
| Control panel render | `core.register_on_render_control_panel_callback(fn)` | Verified | Quick toggle pills |
| Spell cast hook | `core.register_on_spell_cast_callback(fn)` | Verified | Receives `{ spell_id, caster, target, spell_cast_time }` |
| Legit cast attempt hook | `core.register_on_legit_spell_cast_callback(fn)` | Verified | Optional hook wired in `main.lua` to track manual casts |
| Unload hook | `core.register_on_unload_callback(fn)` | Build-skewed (plugin-guarded) | Absent from `legacy/_api/core.lua`; guarded with `if` + `pcall` in `main.lua` |
| Time & ping | `core.time()`, `core.game_time()` (ms), `core.delta_time()`, `core.get_ping()` | Verified (stub-unit discrepancy noted below) | `os.clock()` fallback offline; `game_time_ms()` returns `core.game_time()` directly; `get_ping_ms()` clamped to `[0, 5000]` |
| CPU profiling | `core.cpu_ticks()`, `core.cpu_ticks_per_second()` | Verified | Used for microsecond eval benchmarks; `os.clock()` fallback; guarded against zero/non-finite `cps` |
| Logging | `core.log(msg)`, `core.log_warning(msg)`, `core.log_error(msg)` | Verified | Silent no-op when `core` is absent; `MockAdapter` records into `_logs` |
| Instance metadata | `core.get_instance_id()`, `core.get_instance_name()`, `core.get_difficulty_id()`, `core.get_keystone_level()`, `core.get_map_id()`, `core.get_map_name()` | Verified | All read via zero-closure `pcall` + `Util.safe_num` inside `APIAdapter:get_instance_context()` |
| Sandboxed file I/O | `core.read_data_file(rel)`, `core.write_data_file(rel, data)`, `core.create_data_folder(rel)`, `core.create_data_file(rel)` | Build-skewed (repo plugins) | Restricted to loader `scripts_data/`; `write_data_file()` returns `false` when absent or folder/file creation throws |
| Sound alerts | `core.play_sound_by_id(fdid)` | Verified (docs/MMS) | Optional fallback to `core.play_sound` |

> **Clock-Unit Discrepancy (`core.time()` vs `core.game_time()`)**:
> In `bluesilvi/project-sylvanas` `legacy/_api/core.lua` (lines 59–63), the doc comment for `core.time()` states *"Get the current time in milliseconds since the injection time."*
> However, live workspace plugins compare `core.time()` deltas in **seconds**, whereas `core.game_time()` (`legacy/_api/core.lua` lines 77–81) returns **milliseconds** since game start.
> `APIAdapter:now()` therefore returns `core.time()` verbatim without rescaling, and `APIAdapter:game_time_ms()` returns `izi.now_game_time_ms()` or `core.game_time()` directly without multiplying by `1000`. Live verification of `core.time()` units is Check #1 in `docs/LIVE_VALIDATION_CHECKLIST.md`.

## 2. Object Manager & Game Object (`core.object_manager`, `game_object`)

| Capability | Exact API Signature | Status | Fallback / Notes |
|---|---|---|---|
| Local player | `core.object_manager.get_local_player()` | Verified | Returns nil on loading screen; guarded every tick via `Util.safe_method(lp, "is_valid", ...)` |
| World object scan | `core.object_manager.get_all_objects()`, `get_visible_objects()` | Verified | Filtered in `TargetEval` by `is_unit()`, `can_attack(me)`, `is_friend_with(me)` |
| Class / Spec | `unit:get_class()`, `unit:get_specialization_id()`, `core.spell_book.get_specialization_id()` | Verified | Used by `ClassRegistry` |
| Health & shield | `unit:get_health()`, `unit:get_max_health()`, `unit:get_total_shield()` | Verified | Never divides by zero |
| Resources | `unit:get_power(power_type)`, `unit:get_max_power(power_type)` | Verified | Uses `enums.power_type.ENERGY`, `COMBOPOINTS`, `MANA`, etc. |
| Auras / Buffs / Debuffs | `unit:get_auras()`, `unit:get_buffs()`, `unit:get_debuffs()` | Verified | Each `buff` exposes `.buff_id`, `.buff_name`, `.count`, `.expire_time`, `.duration`, `.caster` |
| Casts & channels | `unit:is_casting_spell()`, `unit:get_active_spell_id()`, `unit:get_active_spell_cast_start_time()`, `unit:get_active_spell_cast_end_time()`, `unit:is_active_spell_interruptable()`, `unit:is_channelling_spell()`, `unit:get_active_channel_spell_id()`, `unit:get_active_channel_cast_start_time()`, `unit:get_active_channel_cast_end_time()` | Verified | Powers `InterruptEngine` and ms/sec cast timestamp normalization in `TargetEval` |
| Position & motion | `unit:get_position()`, `unit:get_rotation()`, `unit:get_direction()`, `unit:is_moving()`, `unit:get_movement_speed()`, `unit:get_bounding_radius()` | Verified | Powers `Movement` facing, range, and melee distance checks |
| Equipment / trinkets | `unit:get_equipped_items()`, `unit:get_item_at_inventory_slot(slot)`, `item_obj:get_item_id()`, `unit:get_item_cooldown(item_id)` | Verified in `_api` stub (live pending) | Wrapped by `APIAdapter:get_equipped_item_ids(me)` returning `{ [slot_id] = item_id }`; returns `{}` if unavailable |
| Status flags | `unit:is_valid()`, `unit:is_dead()`, `unit:is_in_combat()`, `unit:is_mounted()`, `unit:is_boss()`, `unit:get_npc_id()`, `unit:get_target()`, `unit:get_loss_of_control_info()` | Verified | Core safety filters |

## 3. Spellbook, Input & Prediction Modules

| Capability | Exact API Signature | Status | Fallback / Notes |
|---|---|---|---|
| Spellbook queries | `core.spell_book.has_spell(id)`, `is_spell_learned(id)`, `get_spell_cooldown(id)`, `get_spell_charge(id)`, `get_spell_charge_max(id)`, `get_global_cooldown()`, `get_spell_name(id)`, `get_spell_costs(id)`, `get_spell_max_range(id)` | Verified in `_api` stub (live cost shape pending) | Cooldowns clamped `>= 0`; charges `cur >= 0, maxc >= 1`; GCD duration clamped `[0.5, 5.0]` (fallback `1.0`) |
| Resource cost lookup | `core.spell_book.get_spell_costs(spell_id)` -> `table<spell_costs>` (`cost`, `min_cost`, `cost_per_sec`, `cost_type`, `required_buff_id`) | Verified in `_api` stub (live pending) | Wrapped by `APIAdapter:get_spell_resource_cost(spell_id, power_type, fallback)`; returns `fallback` when absent/unmatched (no undocumented `spell_helper:get_spell_cost` call) |
| Line of Sight | `core.graphics.is_line_of_sight(caster, target)` | Verified | Enforced by `Movement` and `Assassination` (`ASSA_OUT_OF_LOS`); defaults `true` if absent |
| Spell casting (optional assist) | `izi.spell(...):cast_safe(target, msg, opts)` / `core.input.cast_target_spell(id, target)` / `core.input.use_item(id)` | Verified | Suite defaults to **Recommend-Only** or **Player-Controlled Assist** (keybind/toggle gated) |
| Health Prediction | `common/modules/health_prediction` (`get_incoming_damage`, `get_damage_types`) | Verified | Optional; `DefensiveEngine` degrades to HP% thresholds (`Evasion`, `Feint`, `Crimson Vial`) when absent; damage sums sanitized `>= 0` |
| Target Selector | `common/modules/target_selector` (`get_targets`) / `izi.get_ts_targets()` | Verified | Falls back to distance/health/boss-sorted `get_all_objects()` |
| Buff Manager | `common/modules/buff_manager` | Probed only | Probed in `capabilities()` for diagnostics; aura reads currently use direct `get_buffs()`/`get_debuffs()`/`get_auras()` |
| Unit / Spell / Plugin Helpers | `common/utility/unit_helper`, `common/utility/spell_helper`, `common/utility/plugin_helper`, `common/utility/control_panel_helper`, `common/utility/key_helper` (`dungeons_helper` probed only) | Verified | All probed via `pcall(require, ...)` |
| IZI SDK | `common/izi_sdk` (`izi.me()`, `izi.spell(...)`, `izi.get_ts_targets()`, `izi.get_time_to_die_global()`, `target:time_to_die()`, `izi.now_game_time_ms()`) | Verified (DK/Mage examples) | Optional; pure Core API fallbacks provided for offline/legacy compatibility |

## 4. `APIAdapter` Resilience & Phase 2 Methods (`core/api_adapter.lua`, `core/util.lua`)

| Method | Signature & Contract | Notes / Status |
|---|---|---|
| `capabilities` | `adapter:capabilities(force_refresh) -> table<string, boolean>` | Probes core/module/addon surfaces plus `spell_costs` and `equipped_items`. Cached for **5.0 seconds**; refreshes on `force_refresh == true`, TTL expiry, or backward clock jump (`age < 0`). |
| `degraded_capabilities` | `adapter:degraded_capabilities(force_refresh) -> json_array` | Returns `{ { capability, severity, reason, impact }, ... }` (`severity` in `"critical"`, `"degraded"`, `"optional"`) for every unavailable/missing capability in `capabilities(force_refresh)`. |
| `get_spell_resource_cost` | `adapter:get_spell_resource_cost(spell_id, power_type, fallback) -> number\|any` | Queries documented `core.spell_book.get_spell_costs(spell_id)` matching `cost_type == power_type` (or first valid entry when `power_type == nil`), accepting `cost >= 0` (fallback `min_cost >= 0`). Returns `fallback` (preserving `nil` or `0`) when missing/unmatched. Handles both `table<spell_costs>` arrays and flat single-struct returns. |
| `get_equipped_item_ids` | `adapter:get_equipped_item_ids(me) -> table<slot_id, item_id>` | Queries documented `me:get_equipped_items()`; if absent or empty, probes slots `1..19` via `me:get_item_at_inventory_slot(slot)`. Returns `{}` when unavailable or `me` is nil. |
| `get_izi_spell` | `adapter:get_izi_spell(id_or_list) -> izi_spell\|nil` | Cached wrapper over `izi.spell(...)` using cross-version `table.unpack or unpack` with negative caching (`false`). Zero closure allocation. |
| Hot-path helpers (`core/util.lua`) | `Util.safe_num(v, fallback)`, `Util.safe_method(obj, method_name, fallback)`, `Util.safe_method1(obj, method_name, arg1, fallback)` | Lua 5.1 / LuaJIT 2.1 / Lua 5.4 safe, zero closure allocation, guards `table`/`userdata`/`cdata` and throwing `__index`, preserves `false`/`nil` returns (no `ok and v or fallback` trap). `safe_num` rejects NaN/`±inf` and defaults `fallback` to `0` when omitted. |

## 5. Addon & External Integrations

| Integration | Access Method | Status | Limitations |
|---|---|---|---|
| BigWigs / LittleWigs | Callable-table or function `LibStub("AceEvent-3.0", true)` -> `BigWigs_StartBar`, `BigWigs_Message`, `BigWigs_StopBar` (matched by bar key or text) | Verified (MMS + Mock test) | Requires addon loaded & WoW `_G` / `core.game_ui.get_global_env()` exposed; degrades silently |
| Deadly Boss Mods | `_G.DBM:RegisterCallback("DBM_TimerStart" / "DBM_Announce" / "DBM_TimerStop")` | Verified (MMS) | Same build-skew guard via zero-closure `pcall` |
| SimulationCraft APL | Embedded curated subset `data/apl_rogue_assassination.lua` parsed by `engine/apl_engine.lua` | Verified (Lua 5.4 + LuaJIT 2.1) | SimC-only constructs (e.g., `raid_event.adds.in`, `raid_event.adds.remains`) taint conditions via Kleene 3-valued logic and surface in `unsupported_expressions` |

## 6. Explicitly Unsupported / Absent APIs (Never Called)

- `core.object_manager.get_all_players()` — **Does not exist** (use `get_all_objects()` + `is_player()`).
- `core.object_manager.get_all_enemies()` — **Does not exist** (use `get_all_objects()` + `is_unit()` + `can_attack(me)`).
- `unit:get_aura_by_id(id)` — **Does not exist** (iterate `get_auras()` / `get_buffs()` / `get_debuffs()` or `buff_manager` / `izi`).
- `core.register_on_combat_log_callback()` — **Does not exist** (`COMBAT_LOG_EVENT_UNFILTERED` is unavailable to sandboxed plugins; use `register_on_spell_cast_callback` + polled aura diffs).
- `core.game_ui.get_instance_info()` — **Does not exist** (use `core.get_instance_id()`, `core.get_difficulty_id()`, `core.get_keystone_level()`).
- `spell_helper:get_spell_cost()` — **Not documented** in `bluesilvi/project-sylvanas` `legacy/_api` stubs; `get_spell_resource_cost()` uses only documented `core.spell_book.get_spell_costs(spell_id)`.
- Direct arbitrary filesystem writes outside `scripts_data/` — **Blocked by Sylvanas sandbox**.

> **Offline Verification Notice**: All checks on `APIAdapter` Phase 2 methods have been verified offline via `Lua 5.4.6` / `LuaJIT 2.1` syntax checks and unit mocks only. **Live WoW Midnight `12.1.7` validation has NOT yet been executed.** See `docs/LIVE_VALIDATION_CHECKLIST.md`.
