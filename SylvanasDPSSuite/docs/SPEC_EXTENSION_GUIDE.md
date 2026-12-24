# Specialization Extension Guide — SylvanasDPSSuite (Contract v2)

This guide explains how to implement, register, and offline-test a new specialization module under SylvanasDPSSuite's **ClassRegistry Contract v2** without modifying `core/` or hardcoding spec logic inside `engine/`.

---

## 1. Layer Boundaries & Platform API Prohibition

All specialization modules (`specs/*`) and shared decision engines (`engine/*`) operate inside the deterministic offline **Brain** layer.

### Mandatory Prohibition
- **`specs/*` and `engine/*` must NEVER call platform APIs directly:**
  - Do NOT reference global `core.*` (e.g., `core.time`, `core.object_manager`, `core.spell_book`).
  - Do NOT reference `_G.DBM`, `_G.BigWigs`, or `LibStub`.
  - Do NOT `require("common/izi_sdk")` or any Sylvanas runtime module directly.
- **`core/*` must NEVER directly `require("specs/rogue/*")` (or any concrete spec).**
  - All spec discovery and registration flows exclusively through `specs/init.lua`.
- **Lua 5.1 / LuaJIT 2.1 AND Lua 5.4 compatibility:**
  - No bare `table.unpack` (use explicit indexing or a local compat helper).
  - No `\000` inside Lua string patterns.
  - No `ok and v or fallback` boolean traps (use explicit `if ok then ... else ... end`).
  - No `//` integer division and no `goto` labels.
- **Safety boundary:**
  - Recommend-Only mode is the default. `RuntimeManager:execute_recommendation` fires only when `config.runtime.executionMode == "assist"` **AND** `runtime.assist_active == true`. Specs only return recommendation tables; they never cast spells directly.

---

## 2. ClassRegistry Contract v2 (`core/class_registry.lua`)

Current contract version: `ClassRegistry.CONTRACT_VERSION = 2` (also returned by `ClassRegistry.contract_version()` and `registry:contract_version()`).

### Registry API
| Method | Signature | Description |
|---|---|---|
| `M.CONTRACT_VERSION` | `2` | Integer contract version constant |
| `M.contract_version()` / `reg:contract_version()` | `-> number` | Returns active contract version |
| `M.validate_spec(spec)` / `reg:validate_spec(spec)` | `-> boolean, string[]` | Validates descriptor schema and returns `(ok, errors)` |
| `reg:register(spec)` | `-> spec` | Validates and registers descriptor (cleans stale pair index on overwrite) |
| `reg:unregister(key)` or `reg:unregister(class_id, spec_id)` | `-> boolean` | Removes spec and clears active selection if matched |
| `reg:resolve(class_id, spec_id)` | `-> spec\|nil, key\|nil` | Resolves active spec for current player class/spec |
| `reg:get(key)` | `-> spec\|nil` | Lookup registered descriptor by key |
| `reg:active()` | `-> spec\|nil` | Returns most recently resolved descriptor |
| `reg:list()` | `-> table[]` | Sorted summary list (`key`, `class_id`, `spec_id`, `spec_name`, `role`, `contract_version`) |

### Descriptor Fields

#### Required Fields (v1 & v2 Compatible)
| Field | Type | Notes |
|---|---|---|
| `key` (or `id`) | non-empty `string` | Unique spec identifier (e.g., `"rogue_assassination"`). If both `id` and `key` are set, they must match. |
| `class_id` | finite `number` | WoW class ID resolved via `adapter:class_ids()` |
| `spec_id` | finite `number` | WoW spec index resolved via `adapter:spec_enum()` when available |
| `recommend` | `function(ctx) -> rec, spec_diag` | Core deterministic decision function |

`role` defaults to `"dps"` when omitted (for backward compatibility with minimal v1 test specs). When provided, `role` must be one of `"dps"`, `"healer"`, or `"tank"`.

#### Optional v2 Fields & Hooks (Type-Validated When Present)
| Field | Valid Types | Engine Consumer & Behavior |
|---|---|---|
| `spec_name` | non-empty `string` | Display name stamped onto `rec.spec_name` and UI panels |
| `contract_version` | integer `1..CONTRACT_VERSION` | Audited by `RuntimeManager:preflight()` |
| `spell_registry` | `table` or `function` | Spec spell/buff/debuff ID map (prefer candidate ID arrays for Midnight patch variants) |
| `talent_registry` | `table` or `function` | Talent, Hero Tree, and Tier Set detection metadata |
| `watched_cooldowns` | `table` or `function -> table` | `{ alias = spell_id }` passed to `CooldownMgr:evaluate` |
| `cooldown_sync_pairs` | `table` or `function -> table[]` | Burst sync rules consumed by `PredictiveEngine:evaluate` |
| `defensive_kit` | `table` or `function -> table` | Generalized `{ entries = { ... } }` array or legacy flat map (`FEINT`, `CLOAK_OF_SHADOWS`, `EVASION`, `CRIMSON_VIAL`) |
| `interrupt_kit` | `table` or `function -> table` | Generalized `{ stops = { ... } }` array or legacy flat fields (`kick_id`, `kick_name`, `kick_range`, `cheap_shot_id`, `kidney_shot_id`) |
| `resource_model` | `function(snap, targets, combat_state, cfg) -> opts` or `table` | Supplies `primary_resource`, `energy_regen_per_sec`, `bonus_energy_regen_per_sec`, `mana_regen_per_sec`, `active_bleeds`, `has_venomous_wounds` to `ResourcePred:predict` |
| `combat_state_hooks` | `table` | Passed to `combat_state:set_spec_hooks(hooks)` on spec switch (guarded if absent) |
| `telemetry_auras` | `table` or `function -> table` | `{ player_buffs = { ... }, target_debuffs = { ... } }` for uptime tracking |
| `count_active_bleeds` | `function(snap, targets, combat_state) -> number` | Fallback bleed counter for `ResourcePred` when `resource_model` does not set `active_bleeds` |
| `config_defaults` | `table` | Spec-owned default settings table |
| `validate_config` | `function(spec_cfg) -> boolean, string?` | Validates user config overrides for the spec |
| `has_venomous_wounds` | `boolean` | Optional legacy Venomous Wounds flag for `ResourcePred` |

---

## 3. Generalized Engine Kits

### Defensive Kit (`kit.entries`)
`engine/defensive_engine.lua` accepts either legacy flat maps or a generalized `kit.entries` array evaluated in order. Each entry supports:
- `action_id`, `spell_id` (or `id`, number or candidate ID array), `spell_name` (or `name`), `category` (default `"defensive"`), `off_gcd`, `confidence`.
- `damage_type`: `"magic"`, `"physical"`, `"raid"`, `"heal"`, or `"any"`.
- Thresholds: `threshold_key` / `default_threshold` / `incoming_threshold` / `threshold` (incoming damage % HP) and `hp_threshold_key` / `default_hp_threshold` / `hp_threshold` (player HP%).
- `allow_hp_fallback`: triggers via HP% threshold when `health_prediction` is degraded/unavailable.
- `skip_if_buff`: buff ID or array preventing recast while active.
- `resource_type` (`"energy"` or `"mana"`) and `resource_cost`.
- `condition(eval_ctx) -> triggered, reason_code, reason, confidence`: optional custom predicate.

`de:is_defensive_spell(spell_id, kit)` checks both `kit.entries` and legacy flat keys so manual casts engage lockout correctly. `DefensiveEngine.convert_legacy_kit(flat)` converts legacy maps if needed.

### Interrupt Kit (`kit.stops`)
`engine/interrupt_engine.lua` accepts either legacy flat fields or a generalized `kit.stops` array evaluated in descending `priority` order. Each stop supports:
- `action_id`, `spell_id` (or `id`, number or candidate ID array), `spell_name` (or `name`), `category` (`"kick"`, `"stun"`, `"disorient"`, `"silence"`, `"knockback"`, etc.), `range`, `priority`, `off_gcd`, `confidence`, `reason_code`.
- Gates: `require_stun_backup` (default `true` for non-kick stops), `requires_not_boss` (default `true` for non-kick stops), `requires_stealth`, `min_energy`, `min_cp`, `min_mana`.
- Optional `condition(snap, target, cfg, combat_state, stop) -> boolean`.
- Optional `kit.priority_casts` (merged with `InterruptEngine.PRIORITY_CASTS`) and `kit.scan_range`.

All emitted interrupt recommendations keep `category = "interrupt"` and include `stop_category` so orchestration and telemetry stay consistent.

### Resource Model (`engine/resource_pred.lua`)
`resource_model(snap, targets, combat_state, cfg)` (or static table) feeds options into `ResourcePred:predict`:
- `primary_resource`: `"energy"` or `"mana"` (auto-detected from `max_energy` / `max_mana` when omitted). When `"mana"`, `starvation` triggers below 20% Mana and `overcap_risk` triggers at/above 95% Mana.
- `bonus_energy_regen_per_sec`: additive Energy/s from spec passives, haste, or tier bonuses (clamped non-negative, NaN-guarded).
- `energy_regen_per_sec`, `mana_regen_per_sec`, `active_bleeds`, `has_venomous_wounds`: preserved identically for backward compatibility.

---

## 4. `recommend(ctx)` Input & Output Contract

### Context Passed to `recommend(ctx)`
`RotationEngine:evaluate` provides:
- `adapter` — `APIAdapter` (or `MockAdapter` in tests). Use only documented adapter methods; never bypass it.
- `config` — live config table (`ctx.config.specs[<spec_key>]`).
- `snap` — per-tick `CombatState` snapshot.
- `combat_state` — cached aura/talent/pandemic helpers.
- `targets`, `res_pred`, `cooldowns`, `movement`, `encounter`, `prediction`, `interrupt_conflict`, `telemetry_auras`.

### Recommendation & Diagnostics Returned
Return `rec, spec_diag`:
- `rec`:
  - `action_id` (`string`), `spell_id` (`number`, `0` for wait/pool/item), `spell_name` (`string`)
  - `category` (`"wait" | "pool" | "utility" | "dot" | "builder" | "finisher" | "cooldown" | "item" | "defensive" | "interrupt"`)
  - `target` (unit handle or `nil`), `target_name` (optional; engine fills it automatically when missing)
  - `reason_code` (`string`, machine-readable, e.g., `"ASSA_CD_DEATHMARK_SYNC"`)
  - `reason` (`string`, human-readable explanation)
  - `confidence` (`number` in `[0, 1]`)
  - `off_gcd` (`boolean`, optional)
- `spec_diag` (optional table):
  - `hero_tree` (`string`), `tier_set` (`table|string`, e.g. `{ mid1_2pc, mid1_4pc, mid2_2pc, mid2_4pc, source }` or `"none"`), `rejected` (`table[]`), `apl_parity` (`table|nil`), `unsupported_expressions` (`table[]`).

`RotationEngine` automatically attaches these engine-level fields without mutating determinism:
- `rec.target_name` (resolved from `targets.primary` or unit `get_name()` if nil)
- `rec.tier_set` (from `spec_diag.tier_set` when provided)
- `rec.prediction_comparisons` (from `prediction.comparisons` when provided)
- `rec.degraded_capabilities` (from `adapter:degraded_capabilities()` when available)

Note: `telemetry/replay.lua` performs deterministic structural comparison via `Replay.traces_equal` (excluding wall-clock `eval_time_us`). Keep all recommendation fields strictly deterministic (never embed timestamps from `os.clock()` or unsorted `pairs()` iteration order).

---

## 5. Step-by-Step: Adding a New Specialization

1. **Copy the template**
   ```bash
   cp specs/_template/spec_template.lua specs/<class>/<spec>.lua
   ```
   Do **not** modify or register `specs/_template/spec_template.lua` directly; it intentionally remains unregistered.

2. **Populate verified IDs and logic**
   - Verify all spell, buff, debuff, talent, hero-tree, and tier-set IDs against SimulationCraft (`midnight` branch) and Sylvanas API docs. Never fabricate spell IDs.
   - Use candidate ID arrays for spells that have patch/spec overrides so `combat_state:resolve_spell_id(...)` resolves cleanly.
   - Implement `build_descriptor(adapter)` returning a full Contract v2 descriptor table.
   - Implement `config_defaults`, `validate_config`, `combat_state_hooks`, `resource_model`, `defensive_kit` (`entries`), `interrupt_kit` (`stops`), `watched_cooldowns`, `cooldown_sync_pairs`, `telemetry_auras`, and `recommend(ctx)`.

3. **Wire into `specs/init.lua`**
   ```lua
   local MySpec = require("specs/<class>/<spec>")
   -- Inside M.active_modules(): add "class_spec"
   -- Inside M.register_all(registry, adapter):
   local my_desc = MySpec.build_descriptor(adapter)
   registry:register(my_desc)
   registered[#registered + 1] = my_desc.key
   ```
   Never require the new spec from `core/` or `engine/`.

4. **Check preflight & validation**
   - `RuntimeManager:preflight()` automatically reports `Spec contract version: v2`, runs `registry:validate_spec()` across every registered spec, and reports any degraded adapter capabilities.

---

## 6. Writing an Offline Spec Test Suite

Create `tests/test_<spec>.lua` using `tests/test_framework.lua` and `tests/mock_adapter.lua`, then cover:

1. **Contract v2 validation**:
   ```lua
   local ClassReg = require("core/class_registry")
   local MySpec   = require("specs/<class>/<spec>")
   local ok, errs = ClassReg.validate_spec(MySpec.build_descriptor(nil))
   T.ok(ok, table.concat(errs, "; "))
   ```
2. **Core rotation scenarios**: single-target opener/burst, sustained AoE, short-TTD skipping, priority target swaps, resource starvation & overcap prevention, cooldown desync holds, encounter movement/invuln holds, target loss recovery, and patch spell-ID variants.
3. **Generalized kits**: test `defensive_kit.entries` (including `health_prediction` degraded HP% fallback and `is_defensive_spell` lockout) and `interrupt_kit.stops` (kick priority, channel conflict warning, non-boss CC backup).
4. **Replay determinism**: run two identical `Replay.replay_frames` passes and assert `Replay.traces_equal(r1.trace, r2.trace)`.
5. **Layer boundary scan**: verify your new files under `specs/` contain no `core.*`, `_G.DBM`, or `common/izi_sdk` references outside comments.
6. **Syntax checks across both Lua runtimes**:
   ```bash
   luac5.4 -p specs/<class>/<spec>.lua specs/init.lua
   luajit -bl specs/<class>/<spec>.lua >/dev/null
   luajit -bl specs/init.lua >/dev/null
   lua5.4 tests/run_tests.lua
   luajit tests/run_tests.lua
   ```
