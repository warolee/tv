# Known Issues & Documented Limitations

1. **Live Client Gameplay Validation Pending**:
   - All 48 automated tests, SimC APL checks, replay determinism checks, `jq` JSON checks, and 10,000-tick benchmarks were executed offline in `Lua 5.4.6` and `LuaJIT 2.1` using `tests/mock_adapter.lua` and mocked `core`/`LibStub` stubs. Live injection inside Project Sylvanas against a running World of Warcraft Midnight `12.1.7` client has **not** been executed in this Linux devbox environment.
2. **Theoretical SimulationCraft Variables in Live Play**:
   - SimC APL expressions such as `raid_event.adds.in`, `raid_event.adds.remains`, `fight_remains` (on infinite-HP training dummies), and `invoke_external_buff,name=power_infusion` cannot be known natively from the WoW client without external encounter timers.
   - `APLEngine` bridges `raid_event.adds.in` to `EncounterEngine` when an `add_spawn` timer is present. When unavailable, `APLEngine` applies Kleene three-valued taint propagation so unsupported expressions cannot satisfy conditions via zero-substitution, and logs every unsupported token in `rec.unsupported_expressions`.
3. **Curated Assassination APL Subset (`data/apl_rogue_assassination.lua`)**:
   - The bundled APL file contains a curated 30-line combat subset adapted from the 49-action upstream `simulationcraft/simc` (`midnight`) `ActionPriorityLists/default/rogue_assassination.simc`. Precombat consumables/flasks, potions, and item-sync variables are omitted from the embedded APL (on-use trinkets and racials are managed directly by `CooldownMgr`).
4. **Unimplemented Midnight Sub-Mechanics**:
   - Tier-set bonus detection and `Caustic Spatter` (`421976`) target-priority routing are not yet implemented in `specs/rogue/assassination.lua` (talent/debuff IDs are defined in `talents_rogue.lua`/`spells_rogue.lua` only).
5. **No Combat Log Event Stream (`COMBAT_LOG_EVENT_UNFILTERED`)**:
   - Project Sylvanas does not expose `COMBAT_LOG_EVENT_UNFILTERED` to sandboxed plugins. Player casts are observed via `core.register_on_spell_cast_callback` and optional `core.register_on_legit_spell_cast_callback`, while aura states are polled per tick by `CombatState`.
6. **Improved Garrote Snapshot Multiplier (`dot.garrote.pmultiplier`)**:
   - WoW's aura API does not expose a numeric `pmultiplier` field on `buff` objects. `CombatState` infers empowered Garrote state via `on_spell_cast` correlation with `Improved Garrote` / `Stealth` / `Subterfuge` / `Vanish`, resetting automatically to `1.0` when the Garrote debuff expires (`remains <= 0`) or exceeds the 45-second TTL.
7. **Build-Skewed Optional Sylvanas APIs**:
   - `core.read_data_file` / `core.write_data_file` / `core.create_data_folder` / `core.create_data_file` and `core.register_on_unload_callback` are verified from repository plugins (`MythicMechanicsSuite`, `ScienceAHBot`) rather than `bluesilvi/project-sylvanas` `legacy/_api/core.lua` stubs. All calls are feature-checked; if file I/O is absent, `write_data_file` now returns `false` and export buttons warn instead of claiming success.
   - `common/modules/buff_manager` and `common/utility/dungeons_helper` are probed in `APIAdapter:capabilities()` for diagnostics visibility but are not yet actively invoked on hot paths.
8. **Empty Persistence Schema Migrations (`v1`)**:
   - `core/persistence.lua` enforces `CURRENT_VERSION = 1` and schema type validation on load, with an empty `MIGRATIONS` table until a `v2` schema is introduced.
9. **Phase 7 Spec Expansion**:
   - Outlaw Rogue, Subtlety Rogue, and Healer specializations are not yet registered in `specs/` (Assassination Rogue is the validated `v1.0.x` reference implementation).
