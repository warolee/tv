# Architecture Decision Records (ADRs)

## ADR-001: Strict `APIAdapter` Boundary Over Direct `core.*` / `izi.*` Calls
- **Context**: Existing plugins (`MythicMechanicsSuite`, `MidnightFallsDirge`, `ScienceAHBot`) experienced runtime breakages when Sylvanas builds differed or when unverified APIs were called inline across modules. Furthermore, offline simulation and automated testing are impossible if decision modules read `core.*` globals directly.
- **Decision**: All platform reads and writes flow through `core/api_adapter.lua`. Every subsystem accepts an `adapter` instance (either `APIAdapter.create_live()` in-game or `MockAdapter.new()` in tests/replay).
- **Consequences**: Zero hidden platform coupling; full offline deterministic testing in Lua 5.4; build-skew fallbacks isolated to one file.

## ADR-002: Contextual Decision Engine Augmented by Executable SimC APL Evaluator
- **Context**: Purely translating SimC APL lines into static `if/else` Lua blocks hides why decisions happen, silently skips unsupported SimC conditions (like `raid_event.adds.in`), and cannot easily incorporate live Encounter Engine lookaheads.
- **Decision**: Combine a structured contextual spec module (`specs/rogue/assassination.lua`) with an executable SimC APL parser/evaluator (`engine/apl_engine.lua`) and `PredictiveEngine`. The contextual engine emits machine-readable `reason_code`, `reason`, `alternatives_rejected`, and `encounter_overrides`; `APLEngine` runs in parallel (for Diagnostics parity comparison and optional APL-driven evaluation) and explicitly logs any unsupported SimC tokens.
- **Consequences**: Every recommendation is explainable, encounter-aware, and verifiable against `simulationcraft/simc` without blindly mimicking theoretical-only SimC variables.

## ADR-003: Single-Tick State Caching to Minimize Unlocker API Calls
- **Context**: Calling `core.object_manager.get_all_objects()`, `get_auras()`, and `core.spell_book.*` repeatedly inside nested priority checks wastes frame budget and risks transient mid-frame nil inconsistencies.
- **Decision**: `CombatState` and `TargetEval` snapshot player vitals, resources, auras, cooldowns, and nearby units once per tick into reusable tables, which all downstream engines (`ResourcePred`, `CooldownMgr`, `PredictiveEngine`, `RotationEngine`, `Specs`) read.
- **Consequences**: Predictable O(units + auras) per-tick cost and sub-millisecond evaluation latency.

## ADR-004: Recommend-First Safety With Optional Player-Controlled Assist
- **Context**: Users need both pure rotation recommendation/analysis (zero automated input) and optional Sylvanas combat assist toggled via keybind/control panel.
- **Decision**: `RotationEngine` always computes and exposes a pure `Recommendation` object first. `RuntimeManager` only invokes `APIAdapter:cast_spell` / `use_item` when `config.runtime.executionMode == "assist"` AND the rotation keybind toggle is active.
- **Consequences**: Safe by default for analysis/coaching, deterministic in offline replay, and immediately usable as a full rotation assist when enabled by the user.

## ADR-005: Sandboxed `scripts_data/` Persistence + Bundled `astro_custom_ui`
- **Context**: Project Sylvanas blocks writes outside `scripts_data/` and resolves `require()` relative to the plugin directory.
- **Decision**: Persist settings to `scripts_data/SylvanasDPSSuite/user_settings.lua` using a debounced deterministic serializer (`Util.serialize_lua`) paired with a pure-Lua data-only parser (`Util.parse_lua_data`, zero `load`/`loadstring` execution) and strict schema validation (`Config.validate_and_merge`), bundle `astro_custom_ui/` inside the plugin folder with `theme = "rogue"`, and provide native `core.menu` fallback.
- **Consequences**: Zero code execution or string-metatable DoS risk on load/import across Lua 5.1, LuaJIT, and Lua 5.4, automatic persistence across `/reload`, and consistent UX with the rest of `warolee/tv`.
