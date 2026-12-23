# Known Issues & Documented Limitations

1. **Theoretical SimulationCraft Variables in Live Play**:
   - SimC APL expressions such as `raid_event.adds.in`, `raid_event.adds.remains`, `fight_remains` (on infinite-HP training dummies), and `invoke_external_buff,name=power_infusion` cannot be known natively from the WoW client without external encounter timers.
   - `APLEngine` bridges `raid_event.*` and `fight_remains` to `EncounterEngine` / `TargetEval` estimates when available and records any unmapped tokens in `unsupported_expressions` so nothing is silently ignored.
2. **No Combat Log Event Stream (`COMBAT_LOG_EVENT_UNFILTERED`)**:
   - Project Sylvanas does not expose `COMBAT_LOG_EVENT_UNFILTERED` to sandboxed plugins. Actual player casts are observed via `core.register_on_spell_cast_callback` and `core.register_on_legit_spell_cast_callback`, while dot ticks/auras are observed via `CombatState` aura polling.
3. **Improved Garrote Snapshot Multiplier (`dot.garrote.pmultiplier`)**:
   - WoW's aura API does not directly expose a numeric `pmultiplier` field on `buff` objects. `CombatState` infers empowered Garrote state by tracking player `Improved Garrote` (`392401`/`392403`) / `Stealth` / `Subterfuge` / `Vanish` buffs at cast time via `on_spell_cast` correlation, falling back to `refreshable` checks if the cast event was missed.
4. **Live Client Gameplay Validation**:
   - All subsystems, SimC APL parity, replay determinism, and performance benchmarks are validated in the offline Lua 5.4 deterministic harness (`tests/run_tests.lua`). Live in-game injection against a running WoW Midnight 12.x client has not been executed inside this Linux devbox environment.
5. **Phase 7 Spec Expansion**:
   - Outlaw Rogue, Subtlety Rogue, and Healer specializations are not yet registered in `specs/` (per roadmap, Assassination Rogue is the validated v1.0.0 reference implementation).
