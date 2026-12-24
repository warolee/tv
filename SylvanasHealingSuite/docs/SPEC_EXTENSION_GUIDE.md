# Specialization Extension Guide — Healing Contract v3

**Registry:** `core/spec_registry.lua` (`CONTRACT_VERSION = 3`)  
**Starter Template:** `specs/_template/healer_spec_template.lua` (validates cleanly under Contract v3; intentionally **not** registered in `specs/init.lua`).

## 1. Zero Core Rewrites for Future Healers

All shared layers (`core/`, `engine/`, `drawing/`, `profiles/`, `ui/`, `telemetry/`) contain **zero** Mistweaver spell IDs (enforced by static QA scan in `tests/test_adversarial_audit.lua`). Adding **Restoration Shaman** or **Holy Paladin** in a future phase requires only adding `specs/<class>/<spec>.lua` and registering it in `specs/init.lua`.

## 2. Required & Optional Contract v3 Fields

| Field | Type | Requirement |
| --- | --- | --- |
| `id` / `key` | `string` | Unique spec key (e.g., `"shaman_restoration"`, `"paladin_holy"`) |
| `class_id`, `spec_id` | `number` | Numeric class ID & Sylvanas 1-based spec index |
| `spec_name` | `string` | Display name |
| `role` | `"healer"` | Enforced by `SpecRegistry.validate_spec` |
| `contract_version` | `3` | Integer `1..3` |
| `recommend(ctx)` | `function` | **Required.** Returns ranked candidate(s) with `manual_control = true` and machine-readable `reason_code` |
| `analyze(ctx)` | `function` | Optional diagnostic builder (reused by `recommend(ctx)` via `ctx.spec_diag`) |
| `spell_registry`, `talent_registry` | `table\|function` | Versioned spell/talent definitions |
| `hot_aura_ids` | `table\|function` | Tracked HoT buff IDs consumed by `GroupState` |
| `external_absorb_ids` | `table\|function` | Tracked absorb buff IDs (use `function(ctx)` for season-aware overlays like Mistweaver's `Void Cocoon`) |
| `dispel_capabilities` | `table\|function` | `{ magic, poison, disease, curse }` (use `function(ctx)` when talents unlock dispels, e.g. `Improved Detox`, `Purify Spirit`, `Cleanse`) |
| `watched_cooldowns` | `table\|function` | Cooldown definitions tracked by `CooldownAnalysis` |
| `mana_model_hooks` | `table\|function` | Optional `regen_potential`, `cost_discount_pct`, `effective_burn_multiplier` |
| `combat_state_hooks` | `table` | `hot_aura_ids`, `external_absorb_ids`, `tracked_buff_ids`, `on_spell_cast` |
| `resource_model`, `season_overlay`, `telemetry_auras` | `table\|function` | Secondary resources, S2/S3 overlays, aura uptime tracking |
| `config_defaults`, `validate_config` | `table`, `function` | Per-spec settings schema and validator |

## 3. Mapping Guide for Phase 2 Healers (Not Implemented in Phase 1)

- **Restoration Shaman (`class_id = 7`, `spec_id = 3`):**
  - `hot_aura_ids`: Riptide, Earthliving Weapon, Ancestral Vigor / Earth Shield.
  - `dispel_capabilities(ctx)`: Magic + Curse (with Improved Purify Spirit).
  - `mana_model_hooks.regen_potential`: Mana Tide / Resurgence estimates.
  - `watched_cooldowns`: Healing Tide Totem, Spirit Link Totem, Ascendance, Cloudburst Totem, Nature's Swiftness.
- **Holy Paladin (`class_id = 2`, `spec_id = 1`):**
  - `resource_model`: `primary = "mana"`, `secondary = "holy_power"`.
  - `hot_aura_ids`: Glimmer / Beacon / Eternal Flame.
  - `dispel_capabilities(ctx)`: Magic + Poison/Disease (with Improved Cleanse).
  - `watched_cooldowns`: Avenging Wrath, Aura Mastery, Lay on Hands, Blessing of Sacrifice, Blessing of Protection, Divine Toll.

## 4. Safety & Testing Checklist for New Specs

1. Return `manual_control = true` and **zero** `core.input.cast_*` calls.
2. Never hardcode numeric `buff_type` integers — rely on `adapter:buff_types()` or string names.
3. Gate melee abilities strictly on `in_melee`.
4. Reuse `ctx.spec_diag` inside `recommend(ctx)`.
5. Pass `SpecRegistry.validate_spec(desc)` with `nil` adapter and add unit + adversarial tests.
