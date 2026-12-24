--[[ SylvanasHealingSuite — core/group_model.lua
     Canonical normalized group member and roster structures shared across
     GroupState, HealthAnalysis, PredictionEngine, Drawing, UI, and Telemetry.
     Explicitly separates known values from unavailable Sylvanas fields. ]]

local M = {}

M.MAX_RAID_SIZE = 40
M.SUBGROUP_SIZE = 5

M.ROLES = {
  TANK = "tank",
  HEALER = "healer",
  DPS = "dps",
  UNKNOWN = "unknown",
}

--- Construct a normalized empty group member record with explicit uncertainty tags.
function M.empty_member()
  return {
    unit = nil,
    key = "",
    name = "",
    class_id = 0,
    spec_id = 0,
    role = M.ROLES.UNKNOWN,
    is_player = false,
    is_self = false,
    hp = 0,
    max_hp = 0,
    hp_pct = 100,
    shield = 0,
    effective_hp = 0,
    effective_hp_pct = 100,
    incoming_damage = 0,
    incoming_damage_known = false,
    incoming_heals = nil,
    incoming_heals_known = false,
    heal_absorbs = nil,
    heal_absorbs_known = false,
    dist = 0,
    in_range = true,
    in_los = true,
    pos = nil,
    dead = false,
    ghost = false,
    feigning = false,
    connected = true,
    connection_source = "inferred_from_visibility_and_position",
    subgroup = 1,
    subgroup_source = "virtual_index",
    buffs = {},
    debuffs = {},
    hots = {},
    dispellable_debuffs = {},
    last_seen = 0,
  }
end

--- Construct a normalized empty roster record for 1..40 group members.
function M.empty_roster()
  return {
    members = {},
    by_key = {},
    tanks = {},
    healers = {},
    dps = {},
    subgroups = {},
    size = 0,
    alive_count = 0,
    dead_count = 0,
    disconnected_count = 0,
    in_range_count = 0,
    in_los_count = 0,
    injured_count = 0,
    avg_hp_pct = 100,
    lowest_hp_pct = 100,
    lowest_member = nil,
    has_native_subgroups = false,
    has_native_connection = false,
    has_incoming_heals = false,
    has_heal_absorbs = false,
    truncated = false,
    max_group_size = M.MAX_RAID_SIZE,
    updated_at = 0,
  }
end

return M
