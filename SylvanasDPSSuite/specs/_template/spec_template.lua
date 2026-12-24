--[[ SylvanasDPSSuite — specs/_template/spec_template.lua
     Contract v2 Specialization Template (UNREGISTERED reference scaffold).

     HOW TO USE:
       1. Copy this file to `specs/<class>/<spec>.lua`.
       2. Replace every `TEMPLATE_` identifier, placeholder ID (0), and comment
          with verified Midnight 12.x spell/aura/talent IDs from SimC / Sylvanas.
       3. Wire your module into `specs/init.lua` (never require it from `core/`).
       4. Write an offline deterministic test suite under `tests/` verifying
          `ClassRegistry.validate_spec()`, core rotation paths, degraded
          capability fallbacks, and Replay determinism.

     STRICT LAYER RULES:
       - NEVER reference global `core.*`, `_G.DBM`, `_G.BigWigs`, or require
         `common/izi_sdk` from `specs/` or `engine/`.
       - Maintain Lua 5.1 / LuaJIT 2.1 AND Lua 5.4 compatibility:
         no bare `table.unpack`, no `\000` in Lua patterns, no
         `ok and v or fallback` boolean traps, no `//`, no `goto`. ]]

local M = {}

-- REPLACE: Spec identity & metadata
M.SPEC_KEY = "template_spec"
M.SPEC_NAME = "Template Specialization"
M.ROLE = "dps" -- "dps" | "healer" | "tank"
M.CONTRACT_VERSION = 2

-- REPLACE: Spell, buff, and debuff candidate arrays (0 = placeholder only).
-- Use arrays so patch-specific spell-ID overrides resolve via combat_state:resolve_spell_id().
M.SPELLS = {
  PRIMARY_BUILDER   = { 0 },
  PRIMARY_FINISHER  = { 0 },
  MAJOR_COOLDOWN    = { 0 },
  MINOR_COOLDOWN    = { 0 },
  DEFENSIVE_MAGIC   = { 0 },
  DEFENSIVE_PHYS    = { 0 },
  DEFENSIVE_RAID    = { 0 },
  SELF_HEAL         = { 0 },
  INTERRUPT_KICK    = { 0 },
  INTERRUPT_STUN    = { 0 },
}

M.BUFFS = {
  STEALTH_OR_STANCE = {}, -- Populate with verified buff IDs if applicable
  MAJOR_BUFF        = {},
}

M.DEBUFFS = {
  PRIMARY_DOT       = {},
  SECONDARY_DOT     = {},
}

M.NAMES = {
  -- [spell_id] = "Display Name",
}

-- REPLACE: Talent / Hero Tree / Tier Set ID registry
M.TALENTS = {
  -- KEY_TALENT = 0,
}

M.spell_registry = {
  SPELLS = M.SPELLS,
  BUFFS = M.BUFFS,
  DEBUFFS = M.DEBUFFS,
  NAMES = M.NAMES,
}

M.talent_registry = {
  TALENT_IDS = M.TALENTS,
  detect = function(_combat_state, _snap)
    return {
      hero_tree = "unknown",
      tier_set = "none",
    }
  end,
}

-- Default per-spec configuration block (stored under cfg.specs[M.SPEC_KEY])
M.config_defaults = {
  enabled = true,
  minFinisherResource = 5,
  syncMajorCooldowns = true,
  useDefensiveKit = true,
  useInterruptKit = true,
}

--- Validate per-spec configuration overrides.
---@param spec_cfg table
---@return boolean ok
---@return string|nil err
function M.validate_config(spec_cfg)
  if type(spec_cfg) ~= "table" then
    return false, "spec config must be a table"
  end
  if spec_cfg.minFinisherResource ~= nil then
    if type(spec_cfg.minFinisherResource) ~= "number"
        or spec_cfg.minFinisherResource ~= spec_cfg.minFinisherResource
        or spec_cfg.minFinisherResource < 0 then
      return false, "minFinisherResource must be a non-negative finite number"
    end
  end
  if spec_cfg.enabled ~= nil and type(spec_cfg.enabled) ~= "boolean" then
    return false, "enabled must be a boolean"
  end
  if spec_cfg.syncMajorCooldowns ~= nil and type(spec_cfg.syncMajorCooldowns) ~= "boolean" then
    return false, "syncMajorCooldowns must be a boolean"
  end
  return true, nil
end

--- Optional CombatState hooks pushed on spec switch via `combat_state:set_spec_hooks(...)`.
--- Guarded cleanly when CombatState does not yet implement `set_spec_hooks`.
M.combat_state_hooks = {
  -- Buff IDs treated as stealth/empowered state (override or extend per spec)
  stealth_buff_ids = {},
  -- Optional empowered DoT snapshot declarations:
  -- dot_snapshots = {
  --   [spell_id] = { empowered_buff_ids = {}, multiplier = 1.5, ttl_sec = 45.0 },
  -- },
  dot_snapshots = {},
  -- Optional callback invoked inside CombatState:on_spell_cast(spell_id, caster, target)
  on_spell_cast = nil,
}

--- Cooldowns tracked by CooldownMgr across predictive horizons (1/3/5/10/15/30s).
function M.watched_cooldowns()
  return {
    major_cd = M.SPELLS.MAJOR_COOLDOWN[1],
    minor_cd = M.SPELLS.MINOR_COOLDOWN[1],
  }
end

--- Cooldown synchronization pairs consumed by PredictiveEngine.
function M.cooldown_sync_pairs()
  return {
    {
      primary = "major_cd",
      secondary = "minor_cd",
      sync_window_sec = 2.0,
      max_wait_sec = 5.0,
      min_ttd = 18,
      delay_reason_code = "TEMPLATE_PRED_SYNC_MAJOR_MINOR",
      synced_reason_code = "TEMPLATE_PRED_MAJOR_SYNCED",
    },
  }
end

--- Generalized defensive kit using Contract v2 `entries` array.
--- Evaluated in array order by engine/defensive_engine.lua.
function M.defensive_kit()
  return {
    entries = {
      {
        action_id = "template_magic_def",
        spell_id = M.SPELLS.DEFENSIVE_MAGIC,
        spell_name = "Template Magic Defensive",
        category = "defensive",
        damage_type = "magic",
        threshold_key = "cloakMagicPct",
        default_threshold = 15,
        hp_threshold_key = "cloakHpPct",
        default_hp_threshold = 60,
        allow_hp_fallback = false,
        reason_code = "TEMPLATE_DEF_MAGIC_SPIKE",
        confidence = 0.94,
        off_gcd = true,
      },
      {
        action_id = "template_phys_def",
        spell_id = M.SPELLS.DEFENSIVE_PHYS,
        spell_name = "Template Physical Defensive",
        category = "defensive",
        damage_type = "physical",
        threshold_key = "evasionPhysPct",
        default_threshold = 20,
        hp_threshold_key = "evasionHpPct",
        default_hp_threshold = 55,
        allow_hp_fallback = true,
        reason_code = "TEMPLATE_DEF_PHYS_SPIKE",
        fallback_reason_code = "TEMPLATE_DEF_PHYS_HP_FALLBACK",
        confidence = 0.90,
        off_gcd = true,
      },
      {
        action_id = "template_raid_def",
        spell_id = M.SPELLS.DEFENSIVE_RAID,
        spell_name = "Template Raid Mitigation",
        category = "defensive",
        damage_type = "raid",
        threshold_key = "feintIncomingPct",
        default_threshold = 20,
        hp_threshold_key = "feintHpPct",
        default_hp_threshold = 75,
        allow_hp_fallback = true,
        reason_code = "TEMPLATE_DEF_RAID_DMG",
        raid_reason_code = "TEMPLATE_DEF_ENCOUNTER_RAID_DMG",
        fallback_reason_code = "TEMPLATE_DEF_RAID_HP_FALLBACK",
        confidence = 0.92,
        off_gcd = true,
      },
      {
        action_id = "template_self_heal",
        spell_id = M.SPELLS.SELF_HEAL,
        spell_name = "Template Self Heal",
        category = "defensive",
        damage_type = "heal",
        hp_threshold_key = "crimsonVialHpPct",
        default_hp_threshold = 65,
        reason_code = "TEMPLATE_DEF_SELF_HEAL",
        confidence = 0.85,
        off_gcd = false,
      },
    },
  }
end

--- Generalized interrupt/stop kit using Contract v2 `stops` array.
--- Stops are evaluated in descending `priority` order by engine/interrupt_engine.lua.
function M.interrupt_kit()
  return {
    stops = {
      {
        action_id = "template_kick",
        spell_id = M.SPELLS.INTERRUPT_KICK,
        spell_name = "Template Kick",
        category = "kick",
        range = 6.5,
        priority = 100,
        off_gcd = true,
        confidence = 0.98,
        reason_code = "TEMPLATE_INT_KICK",
      },
      {
        action_id = "template_stun_stop",
        spell_id = M.SPELLS.INTERRUPT_STUN,
        spell_name = "Template Stun Stop",
        category = "stun",
        range = 6.5,
        priority = 50,
        off_gcd = false,
        requires_not_boss = true,
        require_stun_backup = true,
        confidence = 0.82,
        reason_code = "TEMPLATE_INT_STUN_STOP",
      },
    },
  }
end

--- Auras tracked for uptime percentages in Telemetry & Dashboard UI.
function M.telemetry_auras()
  return {
    player_buffs = {
      major_buff = M.BUFFS.MAJOR_BUFF,
    },
    target_debuffs = {
      primary_dot = M.DEBUFFS.PRIMARY_DOT,
    },
  }
end

--- Count active spec DoTs/bleeds across visible enemies (optional resource input).
function M.count_active_bleeds(_snap, _targets, _combat_state)
  return 0
end

--- Resource model hook consumed by RotationEngine -> ResourcePred:predict().
--- Return an opts table with any subset of:
---   primary_resource ("energy" | "mana"), energy_regen_per_sec,
---   bonus_energy_regen_per_sec, mana_regen_per_sec, active_bleeds,
---   has_venomous_wounds.
function M.resource_model(snap, targets, combat_state, _cfg)
  local active_bleeds = M.count_active_bleeds(snap, targets, combat_state)
  return {
    primary_resource = "energy",
    active_bleeds = active_bleeds,
    has_venomous_wounds = false,
    bonus_energy_regen_per_sec = 0,
    -- For caster/healer specs, switch primary_resource = "mana" and supply mana_regen_per_sec
    -- mana_regen_per_sec = 0,
  }
end

--- Primary recommendation entrypoint invoked once per evaluated tick.
--- Always return deterministic, explainable tables with machine-readable
--- `reason_code`, human-readable `reason`, and `confidence` in [0, 1].
---@param ctx table Normalized CombatContext assembled by RotationEngine
---@return table rec Recommendation
---@return table spec_diag Diagnostic metadata
function M.recommend(ctx)
  local tal = M.talent_registry.detect(ctx.combat_state, ctx.snap)
  local target = ctx.targets and ctx.targets.primary or nil
  local rejected = {}

  -- REPLACE: Implement out-of-combat prep, range/LoS gates, cooldowns, DoTs, spenders, builders.
  if not target then
    return {
      action_id = "wait",
      spell_id = 0,
      spell_name = "Wait",
      category = "wait",
      target = nil,
      reason_code = "TEMPLATE_NO_TARGET",
      reason = "Template spec idle: no valid target",
      confidence = 1.0,
    }, {
      hero_tree = tal.hero_tree,
      tier_set = tal.tier_set,
      rejected = rejected,
      apl_parity = nil,
      unsupported_expressions = {},
    }
  end

  return {
    action_id = "wait",
    spell_id = 0,
    spell_name = "Wait",
    category = "wait",
    target = target.unit,
    target_name = target.name,
    reason_code = "TEMPLATE_NOT_IMPLEMENTED",
    reason = "Template specialization placeholder (replace with verified rotation logic)",
    confidence = 1.0,
  }, {
    hero_tree = tal.hero_tree,
    tier_set = tal.tier_set,
    rejected = rejected,
    apl_parity = nil,
    unsupported_expressions = {},
  }
end

--- Build the ClassRegistry Contract v2 descriptor for this specialization.
--- Pass an APIAdapter (or nil for static schema validation via ClassRegistry.validate_spec).
---@param adapter? table
---@return table descriptor
function M.build_descriptor(adapter)
  -- REPLACE: Resolve class_id and spec_id via adapter:class_ids() and adapter:spec_enum()
  local class_id = 0
  local spec_id = 0
  if adapter and type(adapter.class_ids) == "function" then
    local cids = adapter:class_ids()
    if type(cids) == "table" and type(cids.TEMPLATE_CLASS) == "number" then
      class_id = cids.TEMPLATE_CLASS
    end
  end
  if adapter and type(adapter.spec_enum) == "function" then
    local se = adapter:spec_enum()
    if se and se.get_spec_id_from_enum and se.spec_enum and se.spec_enum.TEMPLATE_SPEC then
      local ok, id = pcall(se.get_spec_id_from_enum, se.spec_enum.TEMPLATE_SPEC)
      if ok and type(id) == "number" and id > 0 then
        spec_id = id
      end
    end
  end

  return {
    key = M.SPEC_KEY,
    id = M.SPEC_KEY,
    class_id = class_id,
    spec_id = spec_id,
    spec_name = M.SPEC_NAME,
    role = M.ROLE,
    contract_version = M.CONTRACT_VERSION,
    spell_registry = M.spell_registry,
    talent_registry = M.talent_registry,
    watched_cooldowns = M.watched_cooldowns,
    cooldown_sync_pairs = M.cooldown_sync_pairs,
    defensive_kit = M.defensive_kit,
    interrupt_kit = M.interrupt_kit,
    resource_model = M.resource_model,
    combat_state_hooks = M.combat_state_hooks,
    telemetry_auras = M.telemetry_auras,
    count_active_bleeds = M.count_active_bleeds,
    config_defaults = M.config_defaults,
    validate_config = M.validate_config,
    recommend = M.recommend,
  }
end

return M
