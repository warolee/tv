# Known Issues & Documented Limitations (`v1.1.0`)

1. **Live Client Gameplay Validation Pending (0 / 13 Sections Executed)**:
   - All 60 automated tests, SimC APL checks, replay determinism checks, `jq` JSON checks, and ST/Cleave/AoE/Churn benchmarks were executed offline in `Lua 5.4.6` and `LuaJIT 2.1` using `tests/mock_adapter.lua` and mocked `core`/`LibStub` stubs. Live injection inside Project Sylvanas against a running World of Warcraft Midnight `12.1.7` client has **not** been executed in this Linux VM environment. Track live checks in [LIVE_VALIDATION_CHECKLIST.md](LIVE_VALIDATION_CHECKLIST.md).
2. **`core.time()` Clock-Unit Discrepancy (API Stub vs Live Plugins)**:
   - `bluesilvi/project-sylvanas` `legacy/_api/core.lua` comments state `core.time()` returns milliseconds, whereas existing live plugins (`fire_mage_example/main.lua`, `MythicMechanicsSuite/Persistence.lua`) compare `core.time()` diffs in seconds (`< 0.20`), while `core.game_time()` returns milliseconds. Must be verified first in live-client validation (Checklist Section 1).
3. **Hidden Midnight Tier-Set Passives & Live `get_spell_costs(703)` Shape**:
   - `specs/rogue/talents_rogue.lua` detects Midnight tier sets in strict priority order: `tierSetOverride` → passive/buff spell check (`1264856`, `1264857`, `1296590`, `1296591`) → Garrote Energy cost inference (`<= 35` via `core.spell_book.get_spell_costs(703)`). Whether Project Sylvanas exposes hidden class-set passive spells via `has_spell`/`is_spell_learned` or returns the expected table shape from `get_spell_costs` has **not** been verified live. Use `tierSetOverride` in the Rotation tab as a manual override if needed.
4. **Theoretical SimulationCraft Variables in Live Play**:
   - SimC APL expressions such as `raid_event.adds.in`, `raid_event.adds.remains`, `fight_remains` (on infinite-HP training dummies), and `invoke_external_buff,name=power_infusion` cannot be known natively from the WoW client without external encounter timers.
   - `APLEngine` bridges `raid_event.adds.in` to `EncounterEngine` when an `add_spawn` timer is present. When unavailable, Kleene three-valued taint propagation prevents zero-substitution false positives and logs every unsupported token in `rec.unsupported_expressions`.
5. **Curated Assassination APL Subset & Weapon-Type Helper**:
   - `data/apl_rogue_assassination.lua` implements a curated combat subset adapted from upstream `simulationcraft/simc` (`midnight`) `rogue_assassination.simc` (with `cycle_targets=1`, `crimson_tempest,target_if=max:dot.rupture.remains`, and header-documented omissions for precombat consumables, potions, and named trinkets).
   - `main_hand.dagger` and `off_hand.dagger` currently evaluate optimistically to `1` in `specs/rogue/assassination.lua` pending a verified weapon-subclass inspection API, so the non-dagger `fan_of_knives` fallback parses cleanly but does not trigger automatically yet.
6. **No Combat Log Event Stream (`COMBAT_LOG_EVENT_UNFILTERED`)**:
   - Project Sylvanas does not expose `COMBAT_LOG_EVENT_UNFILTERED` to sandboxed plugins. Player casts are observed via `core.register_on_spell_cast_callback` and optional `core.register_on_legit_spell_cast_callback`, while aura states are polled per tick by `CombatState`.
7. **Improved Garrote Snapshot Multiplier (`dot.garrote.pmultiplier`)**:
   - WoW's aura API does not expose a numeric `pmultiplier` field on `buff` objects. `CombatState` infers empowered Garrote state via `on_spell_cast` correlation with configured `combat_state_hooks.dot_snapshots`, resetting automatically to `1.0` when Garrote expires (`remains <= 0`) or exceeds the 45-second TTL.
8. **Build-Skewed Optional Sylvanas APIs**:
   - `core.read_data_file` / `core.write_data_file` / `core.create_data_folder` / `core.create_data_file` and `core.register_on_unload_callback` are verified from repository plugins rather than `legacy/_api/core.lua` stubs. Missing file I/O returns `false` and surfaces honest failure banners in the Profiles panel.
   - `spell_helper:get_spell_cost()` does not exist in documented stubs and is never called; `core.spell_book.get_spell_costs()` is used instead.
9. **Minor Backlog Items (Low / Info, Non-Blocking from Wave 4 QA)**:
   - `specs/rogue/assassination.lua:784`: Thistle Tea fight-end dump triggers on `target.ttd < 10` even in AoE when `targets.global_ttd` is still high. Consider gating on `targets.global_ttd < 10` in AoE in `v1.1.x`.
   - `engine/movement.lua:14-29`: `compute_facing()` (untouched in Phase 2) does not explicitly guard `NaN`/`±inf` positions/direction vectors (`NaN >= 0` evaluates `false`).
   - `tests/mock_adapter.lua`: labels missing `dbm`/`bigwigs` as `severity = "degraded"` whereas live `core/api_adapter.lua` labels them `"optional"` (UI handles both cleanly).
   - `ui/panels.lua`: reads private `adapter._logs` for diagnostic warnings (harmless `nil` on live adapter); `combo_tier_override` is exposed inside `astro_custom_ui` only (native `combobox:render` overload unverified live); `control_panel.lua` places health badges on the Assist toggle only.
   - `core/persistence.lua`: `MIGRATIONS` table remains empty at `CURRENT_VERSION = 1` until a `v2` schema is introduced.
10. **Future Specializations Not Yet Implemented**:
    - Outlaw Rogue, Subtlety Rogue, and Healer specializations are intentionally **not** registered yet in `specs/init.lua` per the Phase 2 gate. Use `specs/_template/spec_template.lua` and [SPEC_EXTENSION_GUIDE.md](SPEC_EXTENSION_GUIDE.md) for `v1.2.0+`.
