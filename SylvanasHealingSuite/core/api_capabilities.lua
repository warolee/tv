--[[ SylvanasHealingSuite — core/api_capabilities.lua
     Authoritative machine-readable catalog classifying every Project Sylvanas
     API dependency used, optionally probed, or intentionally avoided by the
     Healing Suite. No runtime API calls live in this module. ]]

local Util = require("core/util")

local M = {}

M.STATUSES = {
  "documented",
  "verified_offline",
  "verified_live",
  "optional",
  "inferred",
  "unavailable",
  "pending_live_validation",
}

local VALID_STATUS = {}
for i = 1, #M.STATUSES do
  VALID_STATUS[M.STATUSES[i]] = true
end

local CATALOG = {
  -- Time & profiling
  ["core.time"] = {
    status = "pending_live_validation",
    category = "time",
    source = "core_api.lua vs live plugins",
    notes = "Stub comment states milliseconds since injection, while live Sylvanas plugins typically consume seconds; adapter guards elapsed math and marks units pending live confirmation.",
  },
  ["core.game_time"] = {
    status = "documented",
    category = "time",
    source = "core_api.lua",
    notes = "Returns game time in milliseconds.",
  },
  ["core.cpu_ticks"] = {
    status = "optional",
    category = "profiling",
    source = "core_api.lua",
    notes = "Paired with core.cpu_ticks_per_second for microsecond profiling; falls back to os.clock() when absent.",
  },
  ["core.get_ping"] = {
    status = "documented",
    category = "network",
    source = "core_api.lua",
    notes = "Returns client ping in milliseconds; clamped to [0, 5000].",
  },
  ["core.delta_time"] = {
    status = "documented",
    category = "time",
    source = "core_api.lua",
    notes = "Returns seconds since last frame.",
  },

  -- Logging & callbacks
  ["core.log"] = {
    status = "documented",
    category = "logging",
    source = "core_api.lua",
    notes = "Console info logging.",
  },
  ["core.log_warning"] = {
    status = "documented",
    category = "logging",
    source = "core_api.lua",
    notes = "Console warning logging.",
  },
  ["core.log_error"] = {
    status = "documented",
    category = "logging",
    source = "core_api.lua",
    notes = "Console error logging.",
  },
  ["core.register_on_spell_cast_callback"] = {
    status = "documented",
    category = "callbacks",
    source = "core_api.lua",
    notes = "Fires when game registers a spell cast.",
  },
  ["core.register_on_legit_spell_cast_callback"] = {
    status = "documented",
    category = "callbacks",
    source = "core_api.lua",
    notes = "Fires when game registers a legit player cast attempt.",
  },
  ["core.register_on_unload_callback"] = {
    status = "optional",
    category = "callbacks",
    source = "absent from scratch core_api.lua",
    notes = "Probed safely; not present in checked core_api.lua stub snapshot.",
  },

  -- Object Manager
  ["core.object_manager.get_local_player"] = {
    status = "documented",
    category = "object_manager",
    source = "core_api.lua",
    notes = "Returns local player game_object.",
  },
  ["core.object_manager.get_all_objects"] = {
    status = "documented",
    category = "object_manager",
    source = "core_api.lua",
    notes = "Returns all loaded game_objects; used instead of absent get_all_players/get_all_enemies.",
  },
  ["core.object_manager.get_visible_objects"] = {
    status = "documented",
    category = "object_manager",
    source = "core_api.lua",
    notes = "Returns visible game_objects; fallback to get_all_objects().",
  },

  -- Game Object methods
  ["game_object.get_health"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_max_health"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_total_shield"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_power"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_max_power"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_buffs"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_debuffs"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_auras"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_group_role"] = {
    status = "documented",
    category = "game_object",
    source = "go_api.lua",
    notes = "NONE=-1, TANK=0, HEALER=1, DAMAGER=2.",
  },
  ["game_object.is_party_member"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.is_dead"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.is_ghost"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.is_feign_death"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.is_player"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.is_unit"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.is_boss"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_position"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_rotation"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_direction"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_target"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.is_casting_spell"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.is_channelling_spell"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_active_spell_id"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_active_channel_spell_id"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_equipped_items"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_item_at_inventory_slot"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_loss_of_control_info"] = { status = "documented", category = "game_object", source = "go_api.lua" },
  ["game_object.get_threat_situation"] = { status = "documented", category = "game_object", source = "go_api.lua" },

  -- Spell Book
  ["core.spell_book.has_spell"] = { status = "documented", category = "spell_book", source = "core_api.lua" },
  ["core.spell_book.is_spell_learned"] = { status = "documented", category = "spell_book", source = "core_api.lua" },
  ["core.spell_book.get_spell_cooldown"] = { status = "documented", category = "spell_book", source = "core_api.lua" },
  ["core.spell_book.get_spell_charge"] = { status = "documented", category = "spell_book", source = "core_api.lua" },
  ["core.spell_book.get_spell_charge_max"] = { status = "documented", category = "spell_book", source = "core_api.lua" },
  ["core.spell_book.get_spell_costs"] = { status = "documented", category = "spell_book", source = "core_api.lua" },
  ["core.spell_book.get_spell_name"] = { status = "documented", category = "spell_book", source = "core_api.lua" },
  ["core.spell_book.get_global_cooldown"] = { status = "documented", category = "spell_book", source = "core_api.lua" },
  ["core.spell_book.get_specialization_id"] = { status = "documented", category = "spell_book", source = "core_api.lua" },
  ["core.spell_book.get_talent_spell_id"] = { status = "documented", category = "spell_book", source = "core_api.lua" },
  ["core.spell_book.get_spell_max_range"] = { status = "documented", category = "spell_book", source = "core_api.lua" },

  -- Graphics & Geometry
  ["core.graphics.text_2d"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.text_3d"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.line_2d"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.line_3d"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.rect_2d"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.rect_2d_filled"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.rect_3d"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.rect_3d_filled"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.circle_2d"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.circle_2d_filled"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.circle_3d"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.circle_3d_filled"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.circle_3d_percentage"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.triangle_2d_filled"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.triangle_3d_filled"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.w2s"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.get_screen_size"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.is_line_of_sight"] = { status = "documented", category = "graphics", source = "core_api.lua" },
  ["core.graphics.trace_line"] = { status = "documented", category = "graphics", source = "core_api.lua" },

  -- Instance / Map metadata
  ["core.get_map_id"] = { status = "documented", category = "instance", source = "core_api.lua" },
  ["core.get_map_name"] = { status = "documented", category = "instance", source = "core_api.lua" },
  ["core.get_instance_id"] = { status = "documented", category = "instance", source = "core_api.lua" },
  ["core.get_instance_name"] = { status = "documented", category = "instance", source = "core_api.lua" },
  ["core.get_difficulty_id"] = { status = "documented", category = "instance", source = "core_api.lua" },
  ["core.get_difficulty_name"] = { status = "documented", category = "instance", source = "core_api.lua" },
  ["core.get_keystone_level"] = { status = "documented", category = "instance", source = "core_api.lua" },
  ["core.get_instance_type"] = {
    status = "pending_live_validation",
    category = "instance",
    source = "absent from scratch core_api.lua",
    notes = "Not present in checked core_api.lua stub; probed safely and falls back to instance_id/difficulty_id/keystone_level classification.",
  },

  -- File I/O (sandboxed scripts_data)
  ["core.read_data_file"] = {
    status = "pending_live_validation",
    category = "file_io",
    source = "SylvanasDPSSuite live usage (absent from scratch core_api.lua)",
    notes = "Probed safely; returns nil when absent or unreadable.",
  },
  ["core.write_data_file"] = {
    status = "pending_live_validation",
    category = "file_io",
    source = "SylvanasDPSSuite live usage (absent from scratch core_api.lua)",
    notes = "Probed safely; returns strict false when absent or unwritable.",
  },
  ["core.create_data_folder"] = {
    status = "pending_live_validation",
    category = "file_io",
    source = "SylvanasDPSSuite live usage (absent from scratch core_api.lua)",
    notes = "Probed safely before writing files.",
  },
  ["core.create_data_file"] = {
    status = "pending_live_validation",
    category = "file_io",
    source = "SylvanasDPSSuite live usage (absent from scratch core_api.lua)",
    notes = "Probed safely before writing files.",
  },
  ["core.play_sound_by_id"] = {
    status = "optional",
    category = "audio",
    source = "optional sound playback (absent from scratch core_api.lua)",
    notes = "Optional WoW SoundKit alert; absent degrades silently without error.",
  },

  -- Optional Common Modules & Utility Helpers
  ["common/enums"] = {
    status = "verified_offline",
    category = "module",
    source = "syl_enums.lua",
    notes = "Authoritative class_id, power_type, group_role, and buff_type tables verified offline against full stub source; live values still rely on runtime common/enums.",
  },
  ["common/modules/health_prediction"] = {
    status = "documented",
    category = "module",
    source = "hp.lua",
    notes = "Optional runtime module for incoming damage and physical/magical breakdown.",
  },
  ["common/modules/buff_manager"] = {
    status = "documented",
    category = "module",
    source = "bm.lua",
    notes = "Optional runtime module for cached aura/buff/debuff queries.",
  },
  ["common/modules/combat_forecast"] = {
    status = "verified_offline",
    category = "module",
    source = "syl_combat_forecast.lua",
    notes = "Optional runtime module for fight length forecasting; contract verified offline against full module source.",
  },
  ["common/utility/unit_helper"] = {
    status = "verified_offline",
    category = "module",
    source = "uh.lua",
    notes = "Optional runtime module for role checks and cached ally/enemy proximity lists; contract verified offline against full module source.",
  },
  ["common/utility/dungeons_helper"] = {
    status = "verified_offline",
    category = "module",
    source = "syl_dungeons_helper.lua",
    notes = "Optional runtime module for mythic/heroic/keystone flags and mythic scaling; contract verified offline against full module source.",
  },
  ["common/utility/cooldown_tracker"] = {
    status = "verified_offline",
    category = "module",
    source = "syl_cooldown_tracker.lua",
    notes = "Optional runtime module for defensive/kick/spell readiness checks; contract verified offline against full module source.",
  },
  ["common/izi_sdk"] = {
    status = "optional",
    category = "module",
    source = "izi_api.lua (empty stub)",
    notes = "Optional SDK wrapper; Core API fallbacks remain primary.",
  },

  -- Addon Bridges
  ["DBM"] = {
    status = "optional",
    category = "addon_bridge",
    source = "global DBM.RegisterCallback",
    notes = "Optional boss timer bridge via DBM_TimerStart/DBM_TimerStop/DBM_Announce.",
  },
  ["BigWigs"] = {
    status = "optional",
    category = "addon_bridge",
    source = "LibStub AceEvent-3.0",
    notes = "Optional boss timer bridge for BigWigs/LittleWigs via BigWigs_StartBar/StopBar/StopBars/Message.",
  },
  ["AceEvent-3.0"] = {
    status = "optional",
    category = "addon_bridge",
    source = "LibStub",
    notes = "Handles both function and callable-table LibStub conventions.",
  },
  ["ExBoss"] = {
    status = "optional",
    category = "addon_bridge",
    source = "global ExBoss.Timeline.Scheduler",
    notes = "Optional boss and Mythic+ trash timer bridge via ExBoss.Timeline.Scheduler:GetActiveTimers() (fixed, fixed_ai, trash, blizzard; secret-safe and GetTime-normalized).",
  },
  ["ExwindTools"] = {
    status = "optional",
    category = "addon_bridge",
    source = "global ExwindTools event bus",
    notes = "Optional ExBoss event bridge for EXBOSS_BOSS_TRANSITION, EXBOSS_FIXED_AI_EVENT_SCHEDULED/FINISHED, EXBOSS_TIMER_FIVE_SEC_REMAINING, EXBOSS_TIMELINE_HINT, and ENCOUNTER_START/END.",
  },

  -- Inferred runtime behaviors
  ["inferred_connection_state"] = {
    status = "inferred",
    category = "group_state",
    source = "visibility + position + disconnectGraceSec",
    notes = "No native is_connected API verified; inferred state is tagged connection_source = 'inferred_from_visibility_and_position'.",
  },
  ["inferred_raid_subgroup"] = {
    status = "inferred",
    category = "group_state",
    source = "virtual_index (ceil(i / 5))",
    notes = "No native raid subgroup index verified; tagged subgroup_source = 'virtual_index'.",
  },

  -- Explicitly unavailable APIs (NEVER called)
  ["get_all_players"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent from core_api.lua",
    notes = "Use core.object_manager.get_all_objects() or unit_helper:get_ally_list_around().",
  },
  ["get_all_enemies"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent from core_api.lua",
    notes = "Use core.object_manager.get_all_objects() or unit_helper:get_enemy_list_around().",
  },
  ["get_aura_by_id"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent from go_api.lua",
    notes = "Scan unit:get_buffs() / unit:get_debuffs() / unit:get_auras() instead.",
  },
  ["register_on_combat_log_callback"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent from core_api.lua",
    notes = "Combat log events are unavailable; rely on polled aura/HP deltas and spell_cast callbacks.",
  },
  ["core.game_ui.get_instance_info"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent from core_api.lua",
    notes = "Use core.get_instance_id/name, core.get_difficulty_id/name, core.get_keystone_level, core.get_map_id/name.",
  },
  ["spell_helper:get_spell_cost"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent",
    notes = "Use core.spell_book.get_spell_costs(spell_id) instead.",
  },
  ["native_raid_subgroup_index"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent from go_api.lua",
    notes = "Probed optionally on units; otherwise GroupState falls back to virtual_index.",
  },
  ["native_is_connected"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent from go_api.lua",
    notes = "Probed optionally on units; otherwise GroupState infers connectivity with grace period.",
  },
  ["native_incoming_heals"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent from go_api.lua and hp.lua",
    notes = "Marked incoming_heals = nil and incoming_heals_known = false in GroupModel.",
  },
  ["native_heal_absorbs"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent from go_api.lua and hp.lua",
    notes = "Marked heal_absorbs = nil in GroupModel.",
  },
  ["core.graphics.polygon_3d"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent from core_api.lua",
    notes = "Synthesize polygons from line_3d / triangle_3d_filled primitives.",
  },
  ["core.graphics.arc_3d"] = {
    status = "unavailable",
    category = "absent_api",
    source = "verified absent from core_api.lua",
    notes = "Synthesize arcs from line_3d segments or circle_3d_percentage.",
  },
  ["core.input.cast_target_spell"] = {
    status = "unavailable",
    category = "policy_disabled",
    policy = "manual_control_only",
    disabled_reason = "intentionally_disabled_manual_control",
    source = "ADR-002 manual-control boundary",
    notes = "intentionally_disabled_manual_control: Phase 1 is strictly informational / manual control; cast APIs are never invoked or probed.",
  },
}

local function copy_entry(key, entry)
  local c = Util.shallow_copy(entry)
  c.key = key
  return c
end

--- Return a fresh copy of the full capability catalog keyed by API name.
function M.all()
  local out = {}
  for k, v in pairs(CATALOG) do
    out[k] = copy_entry(k, v)
  end
  return out
end

--- Look up a single capability entry by exact key (returns copy or nil).
function M.get(key)
  local entry = CATALOG[key]
  if not entry then
    return nil
  end
  return copy_entry(key, entry)
end

--- Return a sorted array of capability entries matching `status`.
function M.by_status(status)
  local out = {}
  if not VALID_STATUS[status] then
    return out
  end
  local keys = Util.table_keys_sorted(CATALOG)
  for i = 1, #keys do
    local k = keys[i]
    local entry = CATALOG[k]
    if entry.status == status then
      out[#out + 1] = copy_entry(k, entry)
    end
  end
  return out
end

--- Return counts for every canonical status plus total.
function M.summary_counts()
  local counts = { total = 0 }
  for i = 1, #M.STATUSES do
    counts[M.STATUSES[i]] = 0
  end
  for _, entry in pairs(CATALOG) do
    counts.total = counts.total + 1
    if counts[entry.status] ~= nil then
      counts[entry.status] = counts[entry.status] + 1
    end
  end
  return counts
end

return M
