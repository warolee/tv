# Architecture — SylvanasDPSSuite

## 1. Initial Workspace Audit (`warolee/tv`)

Before designing `SylvanasDPSSuite`, every existing plugin and shared library in the repository was audited:

| Workspace Component | Purpose | API Layer Used | Notable Strengths | Identified Weaknesses & Technical Debt |
|---|---|---|---|---|
| `astro_custom_ui/rotation_settings_ui.lua` | Reusable ImGui-like custom window (`core.menu.window`, tabs, grids, sliders, combos, keybinds, `custom_panel`) | `core.menu`, `core.graphics`, `common/color`, `common/enums`, `common/geometry/vector_2` | Mature theme system (including `rogue` theme), ghost-element persistence, accessibility scaling (`85–200%`), `custom_panel` escape hatch. | No built-in button widget (callers draw rects + `is_rect_clicked` manually); duplicated across plugin folders (`ScienceAHBot/astro_custom_ui`, `MythicMechanicsSuite/astro_custom_ui`). |
| `MythicMechanicsSuite/` | World-space PvE mechanic drawing HUD + BigWigs/DBM bridge | Legacy Core (`core.object_manager`, `core.graphics`, `core.play_sound_by_id`), `_G.DBM` / `LibStub("AceEvent-3.0")`, `astro_custom_ui` | Strong fault-boundary discipline (`Util.try`), clean `Persistence.lua` with `scripts_data/` sandboxing and schema migration, real-API `World.lua` fixes, `BWDBMBridge.lua` multi-build `_G`/`get_global_env` probing, `Preflight.lua` upfront diagnostics. | Polling-only tracker (`Tracker.lua` 50ms poll) lacks combat-log precision; `Config` + `Runtime` state live on one root table; zero automated offline test suite. |
| `MidnightFallsDirge/` | Standalone boss memory-game tracker (`Death's Dirge`) | `core.register_on_spell_cast_callback`, `core.object_manager`, `core.graphics`, `core.play_sound_by_id` | Demonstrates real `register_on_spell_cast_callback` usage (`{ spell_id, caster, target }`) and native `core.menu` fallback. | Tightly coupled single-encounter logic; global state tables inside `DirgeTracker.lua`; no unit tests. |
| `ScienceAHBot/` | Auction House automation plugin | `common/izi_sdk` (`IZI.AH`), `TSM_API`, `astro_custom_ui` | Clean `Preflight.lua`, `Runtime.lua` snapshot pattern, debounced `Persistence.lua`, CSV logging (`ScanLog.lua`) with rotation. | Couples UI state and engine logic on `root`; `AHBridge.lua` has to guess/try multiple IZI method aliases due to build skew; no automated Lua test runner. |

### Key Architectural Takeaways Applied to `SylvanasDPSSuite`

1. **Require path rule**: Project Sylvanas resolves `require("Module")` relative to the plugin's own directory (`SylvanasDPSSuite/`). Subdirectories must use `require("core/util")`, `require("engine/combat_state")`, etc., and `astro_custom_ui/` is bundled locally so `require("astro_custom_ui/rotation_settings_ui")` resolves reliably.
2. **No fabricated Sylvanas APIs**: Earlier repo commits (`cab6a8b`, `f7325c7`, `84d4748`) fixed crashes caused by assuming `core.object_manager.get_all_players()`, `get_aura_by_id()`, `core.register_on_combat_log_callback()`, and `core.game_ui.get_instance_info()`. Every Sylvanas call in this suite goes through `core/api_adapter.lua` and is strictly verified against `bluesilvi/project-sylvanas` (`legacy/_api`) and `docs.project-sylvanas.net/dev/`.
3. **Strict Decoupling**: Data acquisition (`APIAdapter`), runtime caching (`CombatState`), decision-making (`RotationEngine`, `PredictiveEngine`, `EncounterEngine`), presentation (`ui/*`), configuration (`Config`, `Persistence`), and spec logic (`specs/*`) are strictly separated so the entire decision brain runs deterministically offline in pure Lua 5.4 for unit, APL, replay, and benchmark testing.
4. **Target WoW Version**: World of Warcraft **Midnight (12.x — 12.0.5 / 12.1.7)**, referencing `simulationcraft/simc` (`midnight` branch) `SpellDataDump/rogue.txt` and `ActionPriorityLists/default/rogue_assassination.simc`.

---

## 2. Proposed Multi-Layer Architecture

```
+-------------------------------------------------------------------+
|                        PRESENTATION LAYER                         |
|   ui/astro_ui.lua  |  ui/panels.lua  |  ui/hud.lua  | control_panel|
+-------------------------------------------------------------------+
                                  ^
                                  | reads Decision + State + Telemetry
+-------------------------------------------------------------------+
|                      ORCHESTRATION & TELEMETRY                    |
|  core/runtime_manager.lua  |  telemetry/telemetry.lua  | replay   |
+-------------------------------------------------------------------+
          |                                         ^
          v                                         | emits Decision
+-------------------------------------------------------------------+
|                       CORE DECISION "BRAIN"                       |
|  engine/rotation_engine.lua       engine/predictive_engine.lua    |
|  engine/encounter_engine.lua      engine/apl_engine.lua           |
|  engine/resource_pred.lua         engine/cooldown_mgr.lua         |
|  engine/target_eval.lua           engine/defensive_engine.lua     |
|  engine/interrupt_engine.lua      engine/movement.lua             |
|  engine/combat_state.lua                                          |
+-------------------------------------------------------------------+
          ^                                         ^
          | registers spec rules                    | reads config
+---------------------------------+   +-----------------------------+
|     SPECIALIZATION MODULES      |   |    CONFIGURATION LAYER      |
|  core/class_registry.lua        |   |  core/config.lua            |
|  specs/rogue/assassination.lua  |   |  core/persistence.lua       |
|  specs/rogue/spells_rogue.lua   |   +-----------------------------+
|  specs/rogue/talents_rogue.lua  |
|  (Future: Outlaw, Sub, Healers) |
+---------------------------------+
          ^
          | strictly mediated via interface contract
+-------------------------------------------------------------------+
|                        API ADAPTER LAYER                          |
|  core/api_adapter.lua (Sylvanas Live Adapter | Offline MockAdapter)|
|  core/util.lua                                                    |
+-------------------------------------------------------------------+
```

### Layer Separation Rules

- **Specialization modules (`specs/*`)** NEVER call `core.*`, `_G.DBM`, `_G.BigWigs`, or `izi.*` directly. They receive a normalized `CombatContext` (`state`, `targets`, `resources`, `cooldowns`, `encounter`, `prediction`, `config`) and return candidate actions with machine-readable `reason_code`, `reason`, and scoring/constraints, OR call the spec's `SpellRegistry` / `APLEngine`.
- **Engine modules (`engine/*`)** NEVER reach outside `APIAdapter` for game state. This guarantees 100% deterministic offline execution under `lua5.4` using `MockAdapter` and recorded combat replays.
- **UI modules (`ui/*`)** NEVER compute rotation priorities or mutate combat state. They render read-only snapshots from `RuntimeManager`, `Telemetry`, and `Config`.

---

## 3. Directory Structure

```text
SylvanasDPSSuite/
├── header.lua                        # Sylvanas plugin metadata (entry guard)
├── main.lua                          # Sylvanas bootstrap & callback registration
├── README.md                         # Suite guide, quickstart, and architecture overview
├── astro_custom_ui/                  # Bundled Astro Custom UI library
│   └── rotation_settings_ui.lua
├── core/
│   ├── util.lua                      # Fault boundaries, throttling, math, ring buffer
│   ├── api_adapter.lua               # Sylvanas Live / Mock API boundary
│   ├── config.lua                    # Schema, profiles (Raid/M+/Dummy/World), import/export
│   ├── persistence.lua               # Sandboxed scripts_data/ persistence + migrations
│   ├── class_registry.lua            # Multi-spec DPS & Healer registration + auto-bind
│   └── runtime_manager.lua           # Tick orchestration, caching, cast dispatch, preflight
├── engine/
│   ├── combat_state.lua              # Per-tick cached state, auras, pandemic, resources
│   ├── target_eval.lua               # Target scoring, AoE clusters, TTD, ally triage
│   ├── resource_pred.lua             # 1s–30s Energy/CP/Mana & overcap forecasting
│   ├── cooldown_mgr.lua              # Cooldown/charge tracking, sync & TTD gating
│   ├── movement.lua                  # Movement, range, facing, LoS, standing duration
│   ├── encounter_engine.lua          # BW/DBM bridge + encounter profiles + overrides
│   ├── defensive_engine.lua          # Incoming damage prediction -> defensive recs
│   ├── interrupt_engine.lua          # Priority cast scanner & kick/stop recs
│   ├── apl_engine.lua                # SimC APL parser, evaluator & unsupported tracker
│   ├── predictive_engine.lua         # Multi-horizon (1/3/5/10/15/30s) trade-off solver
│   └── rotation_engine.lua           # Final decision synthesis + reason/rejected trace
├── specs/
│   ├── init.lua                      # Centralized spec bootstrap (decouples core/ from specs/rogue/*)
│   ├── _template/
│   │   └── spec_template.lua         # Unregistered Contract v2 template (placeholder ID 0)
│   └── rogue/
│       ├── spells_rogue.lua          # Verified Midnight 12.x Rogue spell, buff & tier-set IDs
│       ├── talents_rogue.lua         # Cached talent, Hero (Deathstalker/Fatebound) & tier detection
│       └── assassination.lua         # Assassination Rogue reference module (Contract v2 + Caustic Spatter)
├── data/
│   ├── encounters_midnight.lua       # Midnight Season 1/2 mechanic profiles
│   └── apl_rogue_assassination.lua   # Curated SimC Assassination APL combat subset (cycle_targets/target_if)
├── telemetry/
│   ├── telemetry.lua                 # Dynamic HTML/JSON/CSV exports, diagnostic_summary(), disable-skip
│   └── replay.lua                    # Pure-data deserialize_recording + deterministic replay harness
├── ui/
│   ├── control_panel.lua             # Sylvanas quick toggles + [ERR]/[CRIT]/[DEG] health badges
│   ├── hud.lua                       # 2D HUD pill (confidence %, swap target, degraded/error states)
│   ├── panels.lua                    # Dashboard/Diagnostics/Profiles + verified Export/Import Profile
│   └── astro_ui.lua                  # Astro window + bidirectional sync (incl. cb_apl_diag, cb_assa_caustic, combo_tier_override)
├── docs/
│   ├── ARCHITECTURE.md
│   ├── API_CAPABILITIES.md
│   ├── SPEC_EXTENSION_GUIDE.md
│   ├── LIVE_VALIDATION_CHECKLIST.md
│   ├── ORCHESTRATION_PLAN.md
│   ├── TASK_REGISTER.md
│   ├── PERFORMANCE_REPORT.md
│   ├── INTEGRATION_REPORT.md
│   ├── AUDIT_REPORT.md
│   ├── FIX_REGISTER.md
│   ├── ROADMAP.md
│   ├── DECISIONS.md
│   ├── RISK_REGISTER.md
│   ├── TESTING_STRATEGY.md
│   ├── TEST_REPORT.md
│   ├── CHANGELOG.md
│   └── KNOWN_ISSUES.md
└── tests/
    ├── mock_adapter.lua              # Deterministic Sylvanas/WoW mock environment (v1.1.0 parity)
    ├── test_framework.lua            # Lightweight zero-dependency Lua 5.4 / LuaJIT runner
    ├── test_core_and_engines.lua     # Unit tests for all Brain subsystems
    ├── test_assassination.lua        # 12-scenario regression tests + SimC APL parity
    ├── test_replay_and_telemetry.lua # Replay determinism + JSON/CSV/HTML export tests
    ├── test_audit_regressions.lua    # 22 adversarial audit regression tests
    ├── test_phase2_integration.lua   # 12 Phase 2 QA & adversarial integration tests (P2-QA-01..12)
    ├── benchmark.lua                 # ST/Cleave/AoE/Churn + isolated subsystem benchmark harness
    └── run_tests.lua                 # Unified 60-test + benchmark entrypoint
```

---

## 4. Dependency Graph (`v1.1.0` — DFS Verified Acyclic)

```mermaid
flowchart TD
    Main["main.lua"] --> Runtime["core/runtime_manager.lua"]
    Main --> UI["ui/astro_ui.lua"]
    Runtime --> Adapter["core/api_adapter.lua"]
    Runtime --> Config["core/config.lua"]
    Runtime --> Persist["core/persistence.lua"]
    Runtime --> Registry["core/class_registry.lua (Contract v2)"]
    Runtime --> SpecsInit["specs/init.lua"]
    Runtime --> CombatState["engine/combat_state.lua"]
    Runtime --> TargetEval["engine/target_eval.lua"]
    Runtime --> ResPred["engine/resource_pred.lua"]
    Runtime --> CooldownMgr["engine/cooldown_mgr.lua"]
    Runtime --> Movement["engine/movement.lua"]
    Runtime --> Encounter["engine/encounter_engine.lua"]
    Runtime --> Defensive["engine/defensive_engine.lua"]
    Runtime --> Interrupt["engine/interrupt_engine.lua"]
    Runtime --> Predictive["engine/predictive_engine.lua"]
    Runtime --> Rotation["engine/rotation_engine.lua"]
    Runtime --> Telemetry["telemetry/telemetry.lua"]

    Telemetry --> Config
    Rotation --> Predictive
    Rotation --> Encounter
    Rotation --> Defensive
    Rotation --> Interrupt
    Rotation --> Registry

    Predictive --> ResPred
    Predictive --> CooldownMgr
    Predictive --> Encounter
    Predictive --> TargetEval

    SpecsInit --> Assa["specs/rogue/assassination.lua"]
    Assa --> Spells["specs/rogue/spells_rogue.lua"]
    Assa --> Talents["specs/rogue/talents_rogue.lua"]
    Assa --> APLEngine["engine/apl_engine.lua"]

    UI --> Panels["ui/panels.lua"]
    UI --> HUD["ui/hud.lua"]
    UI --> ControlPanel["ui/control_panel.lua"]
    UI --> Runtime
    UI --> Telemetry
    UI --> Config
```

### Phase 2 (`v1.1.0`) Contract v2 Additions

- **`ClassRegistry.CONTRACT_VERSION = 2`** ([SPEC_EXTENSION_GUIDE.md](SPEC_EXTENSION_GUIDE.md)): validates optional v2 hooks (`combat_state_hooks`, `resource_model`, `defensive_kit.entries`, `interrupt_kit.stops`, `watched_cooldowns`, `cooldown_sync_pairs`, `telemetry_auras`, `config_defaults`, `validate_config`).
- **Zero Spec Bleed-Through**: `RotationEngine` calls `combat_state:set_spec_hooks(active_spec.combat_state_hooks)` on spec switches and resets to `nil` (neutral empty defaults) on `UNSUPPORTED_SPEC`.
- **Single-pcall & Batched Fast Paths**: `Util.safe_method` / `safe_method1` use a single `pcall` with a private `NO_METHOD` sentinel; `CombatState` and `TargetEval` use batched zero-closure fast-path `pcall`s with per-field fault-isolated slow paths.
- **Generalized Kits & Telemetry**: `DefensiveEngine` evaluates `kit.entries` arrays; `InterruptEngine` evaluates priority-sorted `kit.stops` arrays; `ResourcePred` accepts `primary_resource` (`"energy"` / `"mana"`) and `bonus_energy_regen_per_sec`; `Telemetry` dynamically renders sorted, HTML-escaped aura uptime cards from `aura_uptimes_pct`.
- **SimC `target_if` / `cycle_targets`**: `APLEngine` supports `target_if=max/min/first:<expr>` (ignoring non-finite `NaN`/`±inf` candidates) and `cycle_targets=1` with guaranteed `_eval_target` restoration on error.
- **Pure-Data Replay**: `Replay.deserialize_recording(text)` parses saved snapshots via `Util.parse_lua_data` (zero `load`/`loadstring`), and `Replay.traces_equal` includes `tier_set`.
