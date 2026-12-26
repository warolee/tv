--[[ SylvanasHealingSuite — specs/_template/healer_spec_template.lua
     UNREGISTERED Healing Contract v3 specialization template.
     Demonstrates how future healer modules (e.g. Restoration Shaman,
     Holy Paladin) plug into specs/init.lua with ZERO changes to engine layers.

     HOW TO ADD A NEW HEALER SPEC LATER:
       1. Copy this directory layout under specs/<class>/ (e.g. specs/shaman/).
       2. Replace placeholder IDs (0) with SimC-verified spell/aura/talent IDs:
            - Shaman Restoration: class_id = 7, spec_id = 3 (Sylvanas 1-based index)
            - Paladin Holy:       class_id = 2, spec_id = 1 (Sylvanas 1-based index)
       3. Implement analyze(ctx) and recommend(ctx) keeping manual_control = true.
       4. Require and register the module inside specs/init.lua via
          registry:register(YourSpec.build_descriptor(adapter)).
       5. DO NOT register this template file itself.

     Strictly informational / manual-control only.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local M = {}

M.SPEC_KEY = "template_healer_unregistered"
M.SPEC_NAME = "Template Healer (Unregistered)"
M.CLASS_ID = 0        -- Placeholder only; do not register
M.SPEC_ID = 0         -- Placeholder only; do not register
M.ROLE = "healer"
M.CONTRACT_VERSION = 3

-- Optional spell & talent registries (tables or functions returning tables).
M.spell_registry = {
  SPELLS = {},
  BUFFS = {},
  DEBUFFS = {},
  TALENTS = {},
  NAMES = {},
  DEFAULT_COEFFICIENTS = {},
}

M.talent_registry = {
  detect = function(_adapter, _combat_state, _cfg)
    return {
      talents = {},
      hero_tree = "none",
      tier_set = { active_label = "none", source = "none" },
    }
  end,
}

-- HoT and external/absorb aura ID arrays tracked by group & health analysis.
M.hot_aura_ids = {}
M.external_absorb_ids = {}

-- Dispel capabilities declared for the specialization.
M.dispel_capabilities = {
  spell_id = 0,
  magic = false,
  poison = false,
  disease = false,
  curse = false,
  enrage = false,
}

-- Cooldown definitions tracked for timeline & efficiency analysis.
M.watched_cooldowns = {}

-- Aura IDs sampled in telemetry snapshots.
M.telemetry_auras = {}

-- Hooks consumed by combat state normalization.
M.combat_state_hooks = {
  hot_aura_ids = M.hot_aura_ids,
  external_absorb_ids = M.external_absorb_ids,
  tracked_buff_ids = {},
  dispel_spell_id = 0,
  on_spell_cast = nil,
}

-- Hooks consumed by mana efficiency & regeneration modeling.
M.mana_model_hooks = {
  estimate_spell_mana_cost = function(_spell_id, _max_mana, _state, _cfg)
    return 0
  end,
}

-- Primary & secondary resource definitions.
M.resource_model = {
  primary = "mana",
  secondary = nil,
  special_pools = {},
  mana_pct_costs = {},
}

-- Optional dual-season overlay module (return untouched copy when inactive).
M.season_overlay = {
  is_active = function(_cfg) return false end,
  apply_coefficients = function(base, _cfg) return base end,
}

-- Default spec configuration keys & validator.
M.config_defaults = {
  enabled = false,
  tierSetOverride = "auto",
  coeffOverrides = {},
}

function M.validate_config(spec_cfg)
  if type(spec_cfg) ~= "table" then
    return false, "spec config must be a table"
  end
  if spec_cfg.enabled ~= nil and type(spec_cfg.enabled) ~= "boolean" then
    return false, "enabled must be a boolean"
  end
  return true, nil
end

--- Optional spec-specific diagnostic analysis hook.
function M.analyze(_ctx)
  return {
    spec_id = M.SPEC_KEY,
    hero_tree = "none",
    season_mode = "season2_live",
    season3_active = false,
    note = "Unregistered template placeholder — replace with real spec logic.",
  }
end

--- Required recommendation hook. MUST always emit manual_control = true.
function M.recommend(_ctx)
  return {
    action_id = "template_noop",
    spell_id = 0,
    spell_name = "No Action (Template)",
    category = "idle",
    target = nil,
    target_name = nil,
    reason_code = "TEMPLATE_UNREGISTERED",
    reason = "Template healer module is unregistered placeholder code.",
    confidence = 0.0,
    manual_control = true,
    alternatives_rejected = {},
    -- Optional v0.3.0 execution metadata consumed by execution/execution_engine.lua
    execution_meta = {
      cast_type = "target",
      off_gcd = false,
      is_channel = false,
      protected_channel = false,
      emergency_cancellable = true,
      cast_while_moving = true,
      range_yd = 40.0,
      mana_cost_pct = 0.0,
      emergency = false,
      allows_instant_during_channel = false,
      channel_spell_rules = {},
    },
  }
end

--- Construct a Healing Contract v3 descriptor passing SpecRegistry.validate_spec().
function M.build_descriptor(_adapter)
  return {
    id = M.SPEC_KEY,
    key = M.SPEC_KEY,
    class_id = M.CLASS_ID,
    spec_id = M.SPEC_ID,
    spec_name = M.SPEC_NAME,
    role = M.ROLE,
    contract_version = M.CONTRACT_VERSION,
    spell_registry = M.spell_registry,
    talent_registry = M.talent_registry,
    hot_aura_ids = M.hot_aura_ids,
    external_absorb_ids = M.external_absorb_ids,
    dispel_capabilities = M.dispel_capabilities,
    watched_cooldowns = M.watched_cooldowns,
    mana_model_hooks = M.mana_model_hooks,
    resource_model = M.resource_model,
    season_overlay = M.season_overlay,
    telemetry_auras = M.telemetry_auras,
    combat_state_hooks = M.combat_state_hooks,
    config_defaults = M.config_defaults,
    validate_config = M.validate_config,
    analyze = M.analyze,
    recommend = M.recommend,
  }
end

return M
