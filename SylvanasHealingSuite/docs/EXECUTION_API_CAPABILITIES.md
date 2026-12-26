# Execution API Capabilities Catalog (`v0.3.0`)

`execution/execution_api.lua` catalogs **`22`** execution-related APIs separately from the **`113`** read-only `core/api_capabilities.lua` entries (**`135` total cataloged entries** across the suite).

> **Honesty Rule:** Offline mock tests **never** promote entries to `verified_live`. **`verified_live = 0`** across all `22` execution entries and all `113` read-only entries until verified inside a live WoW Midnight client.

## Status Summary (`22` Entries)

| Status | Count |
|---|---:|
| `documented` | 9 |
| `pending_live_validation` | 7 |
| `optional` | 4 |
| `unavailable` | 2 |
| `verified_offline` | 0 |
| `verified_live` | 0 |
| `inferred` | 0 |
| **Total** | **22** |

## Complete Catalog

| Key | Status | Category | Reference Source | Signature / Notes |
|---|---|---|---|---|
| `core.input.cast_target_spell` | `pending_live_validation` | `direct_cast` | `core_api.lua:194` | `core.input.cast_target_spell(spell_id: integer, target: game_object) -> boolean` — fallback behind `spell_queue` and `izi_sdk`. |
| `core.input.cast_position_spell` | `pending_live_validation` | `direct_cast` | `core_api.lua:202` | `core.input.cast_position_spell(spell_id: integer, position: vec3) -> boolean` — ground-targeted fallback. |
| `core.input.cancel_spells` | `pending_live_validation` | `cast_control` | `core_api.lua:327` | `core.input.cancel_spells() -> nil` — emergency channel preemption only. |
| `core.input.set_target` | `pending_live_validation` | `targeting` | `core_api.lua:230` | `core.input.set_target(unit: game_object) -> boolean` — not auto-invoked during advisory flow. |
| `core.input.set_focus` | `documented` | `targeting` | `core_api.lua:237` | `core.input.set_focus(unit: game_object) -> boolean`. |
| `core.input.get_focus` | `documented` | `targeting` | `core_api.lua:243` | `core.input.get_focus() -> game_object\|nil`. |
| `core.input.is_key_pressed` | `documented` | `input_control` | `core_api.lua:250` | `core.input.is_key_pressed(vk: integer) -> boolean` — polls optional `pauseKeyVk`. |
| `core.input.use_item` | `optional` | `item_use` | `core_api.lua:209` | `core.input.use_item(item_id: integer) -> boolean` — cataloged; unused by default ladder. |
| `core.input.use_item_target` | `optional` | `item_use` | `core_api.lua:216` | `core.input.use_item_target(item_id: integer, target: game_object) -> boolean`. |
| `core.input.use_item_position` | `optional` | `item_use` | `core_api.lua:223` | `core.input.use_item_position(item_id: integer, position: vec3) -> boolean`. |
| `core.spell_book.is_spell_position_cast` | `documented` | `spell_meta` | `core_api.lua:513` | `core.spell_book.is_spell_position_cast(spell_id: integer) -> boolean`. |
| `core.spell_book.cursor_has_spell` | `documented` | `spell_meta` | `core_api.lua:519` | `core.spell_book.cursor_has_spell() -> boolean`. |
| `common/modules/spell_queue:queue_spell_target` | `pending_live_validation` | `queued_cast` | `mage_leg.lua:109` | `spell_queue:queue_spell_target(spell_id, target, priority, message)` — preferred live target transport. |
| `common/modules/spell_queue:queue_spell_position` | `pending_live_validation` | `queued_cast` | `mage_leg.lua:212` | `spell_queue:queue_spell_position(spell_id, pos, priority, message)` — preferred live position transport. |
| `common/utility/spell_helper:is_spell_castable` | `documented` | `validation` | `sh.lua:42` | `spell_helper:is_spell_castable(spell_id, caster, target, skip_facing, skips_range) -> boolean`. |
| `common/utility/spell_helper:is_spell_castable_position` | `documented` | `validation` | `sh.lua:46` | `spell_helper:is_spell_castable_position(...) -> boolean`. |
| `common/utility/spell_helper:is_spell_queueable` | `documented` | `validation` | `sh.lua:50` | `spell_helper:is_spell_queueable(...) -> boolean`. |
| `common/utility/spell_helper:can_afford_spell` | `documented` | `validation` | `sh.lua:38` | `spell_helper:can_afford_spell(unit, spell_id, spell_costs) -> boolean`. |
| `common/izi_sdk.spell:cast_safe` | `optional` | `sdk_cast` | `dk_izi.lua:622` | `izi_spell:cast_safe(target, reason, opts) -> boolean` — secondary transport behind `spell_queue`. |
| `WoW.issecretvalue` | `optional` | `security_guard` | Midnight `12.0` taint API | `issecretvalue(val) -> boolean` — probed via `global_env`; secret values fail closed. |
| `core.input.cast_self_spell` | `unavailable` | `absent_api` | Absent from `core_api.lua` | Use `cast_target_spell(spell_id, local_player)` instead. |
| `WoW.Protected.CastSpellByID` | `unavailable` | `restricted_protected_wow_api` | Blizzard protected boundary | **NEVER** invoked or bypassed (same policy for `CastSpellByName`, `RunMacroText`, `UseAction`, `TargetUnit`). |

## Reconciliation Note (`111` vs `113` vs `135`)

- `v0.1.0-rc1` and `v0.2.0` had **`111`** read-only entries in `core/api_capabilities.lua`.
- `v0.2.1-dev` (`ca39e10`) added **`ExBoss`** and **`ExwindTools`** as `"optional"` addon bridges, bringing `core/api_capabilities.lua` to **`113`** entries.
- `v0.3.0` added `execution/execution_api.lua` with **`22`** entries (`113 + 22 = 135` total cataloged entries).
- Both catalogs enforce the same 7-status taxonomy and **`verified_live = 0`**.
