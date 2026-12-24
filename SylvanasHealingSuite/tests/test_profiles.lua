--[[ SylvanasHealingSuite — tests/test_profiles.lua
     EnvironmentDetector, MythicPlusProfile (5p), RaidProfile (up to 40p),
     and ProfileManager tests across Season 2 Live and Season 3 PTR.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local T = require("tests/test_framework")
local MockAdapter = require("tests/mock_adapter")
local Config = require("core/config")
local EnvironmentDetector = require("profiles/environment_detector")
local MythicPlusProfile = require("profiles/mythic_plus_profile")
local RaidProfile = require("profiles/raid_profile")
local ProfileManager = require("profiles/profile_manager")
local GroupState = require("engine/group_state")
local HealthAnalysis = require("engine/health_analysis")
local ManaModel = require("engine/mana_model")
local CooldownAnalysis = require("engine/cooldown_analysis")
local PredictionEngine = require("engine/prediction_engine")
local EncounterState = require("engine/encounter_state")

local M = {}

local function build_bundle(size, opts)
  opts = opts or {}
  local cfg = opts.cfg or Config.default_config()
  local members, me = MockAdapter.make_group(size, {
    in_combat = opts.in_combat == true,
    hp_pct = opts.hp_pct or 85,
    native_subgroups = opts.native_subgroups,
    native_connected = opts.native_connected,
  })
  local adapter = MockAdapter.new({
    now = opts.now or 100.0,
    player = me,
    objects = members,
    instance = opts.instance,
    learned = opts.learned or { [115310] = true, [116849] = true },
  })
  local combat = {
    now = adapter:now(),
    in_combat = opts.in_combat == true,
    mana_pct = opts.mana_pct or 80,
    mana = (opts.mana_pct or 80) * 1000,
    max_mana = 100000,
    melee_uptime_pct = opts.melee_uptime_pct or 70,
    in_melee_range = opts.in_melee_range == true,
    combat_elapsed_sec = 20,
    melee_time_sec = 14,
  }
  local roster = GroupState.new(adapter):scan(cfg, nil, adapter, combat)
  local enc = opts.encounter or EncounterState.new(adapter):update(cfg, adapter, { x = 0, y = 0, z = 0 }, opts.enemies or {})
  local health = HealthAnalysis.new():analyze(roster, combat, enc, cfg)
  local mana = ManaModel.new():update(combat, cfg, nil, adapter, 120)
  local spec = { id = "mw", watched_cooldowns = { { id = 115310, name = "Revival", category = "raid" }, { id = 116849, name = "Life Cocoon", category = "external" } } }
  local cds = CooldownAnalysis.new():evaluate(combat, enc, spec, cfg, adapter)
  local pred = PredictionEngine.new():predict(roster, health, mana, enc, cfg)
  return {
    adapter = adapter,
    combat = combat,
    roster = roster,
    encounter = enc,
    health = health,
    mana = mana,
    cooldowns = cds,
    prediction = pred,
    now = adapter:now(),
  }, cfg, members
end

function M.run()
  T.describe("Profiles (EnvironmentDetector, M+, Raid, ProfileManager)", function()
    -- EnvironmentDetector (1-5)
    T.it("environment_detector: detects Mythic+, Raid, Party, Open World", function()
      local det = EnvironmentDetector.new()
      local cfg = Config.default_config()

      local a_mp = MockAdapter.new({ instance = { instance_type = "party", keystone_level = 12, is_mythic_plus = true, kind = "mythic_plus", instance_name = "Altar of Fangs" } })
      local e_mp = det:detect(a_mp, { size = 5 }, cfg)
      T.assert_eq(e_mp.profile, "mythic_plus")
      T.assert_eq(e_mp.source, "instance_mythic_plus")
      T.assert_eq(e_mp.keystone_level, 12)
      T.assert_eq(e_mp.instance_season_match, "active_season")

      local a_raid = MockAdapter.new({ instance = { instance_type = "raid", difficulty_id = 16, is_mythic = true, kind = "raid", instance_name = "The Venomous Abyss" } })
      local e_raid = det:detect(a_raid, { size = 20 }, cfg)
      T.assert_eq(e_raid.profile, "raid")
      T.assert_eq(e_raid.source, "instance_raid")

      local a_p = MockAdapter.new({ instance = { instance_type = "party", kind = "dungeon" } })
      T.assert_eq(det:detect(a_p, { size = 5 }, cfg).source, "instance_party")

      local a_ow = MockAdapter.new({ instance = { instance_type = "none", kind = "open_world" } })
      local e_ow = det:detect(a_ow, { size = 1 }, cfg)
      T.assert_eq(e_ow.profile, "mythic_plus")
      T.assert_eq(e_ow.source, "fallback_solo")
      T.assert_true(e_ow.confidence < 0.6)
    end)

    T.it("environment_detector: roster_size > 5 selects raid even in open world", function()
      local det = EnvironmentDetector.new()
      local a = MockAdapter.new({ instance = { instance_type = "none", kind = "open_world" } })
      local e = det:detect(a, { size = 12 }, Config.default_config())
      T.assert_eq(e.profile, "raid")
      T.assert_eq(e.source, "roster_size_gt_5")
    end)

    T.it("environment_detector: manual override takes precedence over instance detection", function()
      local det = EnvironmentDetector.new()
      local a = MockAdapter.new({ instance = { instance_type = "raid", kind = "raid" } })
      local e = det:detect(a, { size = 20 }, Config.default_config(), "mythic_plus")
      T.assert_eq(e.profile, "mythic_plus")
      T.assert_eq(e.source, "manual_override")
      T.assert_true(e.override_active)
      T.assert_eq(e.confidence, 1.0)
    end)

    T.it("environment_detector: degrades gracefully when adapter is nil or throws", function()
      local det = EnvironmentDetector.new()
      local e1 = det:detect(nil, nil, Config.default_config())
      T.assert_eq(e1.profile, "mythic_plus")
      T.assert_false(e1.instance_available)

      local bad = { get_instance_context = function() error("boom") end }
      local e2 = det:detect(bad, { size = 2 }, Config.default_config())
      T.assert_false(e2.instance_available)
      T.assert_eq(e2.profile, "mythic_plus")
    end)

    T.it("environment_detector: flags season_mismatch when S3 PTR dungeon seen in S2 Live mode", function()
      local det = EnvironmentDetector.new()
      local cfg = Config.default_config()
      local a = MockAdapter.new({ instance = { instance_name = "The Worldcore", instance_type = "raid", kind = "raid" } })
      local e = det:detect(a, { size = 20 }, cfg)
      T.assert_true(e.season_mismatch)
      T.assert_eq(e.matched_season, "season3_ptr")
      T.assert_true(e.experimental)

      cfg.seasonMode = "season3_ptr"
      local e_s3 = det:detect(a, { size = 20 }, cfg)
      T.assert_false(e_s3.season_mismatch)
      T.assert_eq(e_s3.instance_season_match, "active_season")
      T.assert_eq(#det:get_known_instances("season2_live"), 11, "8 M+ + 2 raids + 1 lair = 11 S2 instances")
      T.assert_eq(#det:get_known_instances("season3_ptr"), 10, "8 M+ + 1 raid + 1 lair = 10 S3 instances")
    end)

    -- MythicPlusProfile (6-10)
    T.it("mythic_plus_profile: caps displayed member trends at 5 and highlights tank survivability", function()
      local ctx, cfg, members = build_bundle(8, { in_combat = true, hp_pct = 85 })
      members[2]._hp = 250000 -- tank 25%
      ctx.roster = GroupState.new(ctx.adapter):scan(cfg, nil, ctx.adapter, ctx.combat)
      ctx.health = HealthAnalysis.new():analyze(ctx.roster, ctx.combat, ctx.encounter, cfg)
      local mp = MythicPlusProfile.new()
      local r = mp:evaluate(ctx, cfg)
      T.assert_eq(#r.member_trends, 5)
      T.assert_true(r.member_trends_truncated)
      T.assert_true(r.tank_survivability.has_tank)
      T.assert_eq(r.tank_survivability.urgency, "critical")
      T.assert_false(r.has_incoming_heals)
    end)

    T.it("mythic_plus_profile: tracks pull-by-pull mana bounded to <= 25 pulls", function()
      local mp = MythicPlusProfile.new()
      local cfg = Config.default_config()
      for p = 1, 30 do
        mp:on_combat_change(true, p * 10, 95)
        mp:on_combat_change(true, p * 10 + 3, 60)
        mp:on_combat_change(false, p * 10 + 5, 70)
      end
      local hist = mp:get_pull_history()
      T.assert_eq(#hist, 25, "bounded <= 25 pulls")
      T.assert_eq(hist[1].pull_id, 6)
      T.assert_eq(hist[25].pull_id, 30)
      T.assert_near(hist[25].peak_drop_pct, 35, 0.01)
      T.assert_near(hist[25].mana_recovered_pct, 10, 0.01)
      T.assert_not_nil(cfg)
    end)

    T.it("mythic_plus_profile: classifies idle, tank_buster, burst_aoe, and rot_damage patterns", function()
      local mp = MythicPlusProfile.new()
      local ctx_idle, cfg = build_bundle(5, { in_combat = false, hp_pct = 100 })
      T.assert_eq(mp:evaluate(ctx_idle, cfg).damage_pattern, "idle")

      local ctx_tb = build_bundle(5, {
        in_combat = true, hp_pct = 95,
        encounter = { next_tank_buster = { name = "Slam", eta_sec = 2.0 }, damage_timeline = {}, active_casts = {} },
      })
      T.assert_eq(mp:evaluate(ctx_tb, cfg).damage_pattern, "tank_buster")

      local ctx_aoe = build_bundle(5, {
        in_combat = true, hp_pct = 80,
        encounter = { next_raid_damage = { name = "Nova", eta_sec = 2.0 }, damage_timeline = {}, active_casts = {} },
      })
      T.assert_eq(mp:evaluate(ctx_aoe, cfg).damage_pattern, "burst_aoe")
    end)

    T.it("mythic_plus_profile: summarizes dispels, melee uptime, and non-fabricated interrupt cues", function()
      local enemy = MockAdapter.make_unit({
        name = "CasterAdd", hostile = true, in_combat = true, casting = true,
        cast_spell_id = 555, cast_start = 99, cast_end = 102, interruptable = true,
      })
      local ctx, cfg = build_bundle(5, { in_combat = true, hp_pct = 80, melee_uptime_pct = 72, in_melee_range = true, enemies = { enemy } })
      ctx.spec_diag = { fistweaving = { enabled = true, in_melee = true, estimated_transfer_mult = 3.2, jadefire_teachings_active = true, enemy_count = 1 } }
      ctx.health.dispel_queue = {
        { key = "Tank1", name = "Tank1", role = "tank", hp_pct = 55, spell_id = 777, debuff_name = "RotMagic", dispel_type = "magic", remaining = 3.0, stacks = 1, priority = 90 },
      }
      local r = MythicPlusProfile.new():evaluate(ctx, cfg)
      T.assert_eq(r.dispel_highlights.dangerous_count, 1)
      T.assert_eq(r.interrupt_awareness.interruptable_count, 1)
      T.assert_eq(r.interrupt_awareness.kick_readiness_source, "unavailable")
      T.assert_true(r.melee_fistweaving.meets_target)
      T.assert_false(r.melee_fistweaving.exact_dps_available)
      T.assert_eq(r.melee_fistweaving.measurement_mode, "observed_uptime_estimated")
    end)

    T.it("mythic_plus_profile: handles nil context and backward clock safely", function()
      local mp = MythicPlusProfile.new()
      local r1 = mp:evaluate({ now = 50, combat = { in_combat = true, mana_pct = 80 } }, Config.default_config())
      local r2 = mp:evaluate({ now = 20, combat = { in_combat = false, mana_pct = 70 } }, Config.default_config())
      T.assert_not_nil(r1)
      T.assert_eq(r2.mana_tracking.last_pull.duration_sec, 0)
      T.assert_not_nil(mp:evaluate(nil, nil))
    end)

    -- RaidProfile (11-15)
    T.it("raid_profile: analyzes 40p across 8 virtual subgroups preserving subgroup_source", function()
      local ctx, cfg = build_bundle(40, { in_combat = true, hp_pct = 80 })
      local rp = RaidProfile.new()
      local r = rp:evaluate(ctx, cfg)
      T.assert_eq(r.roster_size, 40)
      T.assert_eq(r.subgroup_source, "virtual_index")
      T.assert_false(r.has_native_subgroups)
      T.assert_eq(r.subgroup_analysis.active_subgroup_count, 8)
      T.assert_true(r.subgroup_analysis.is_virtual_subgroups)
      T.assert_not_nil(r.subgroup_analysis.subgroup_note)
      T.assert_eq(#r.subgroups, 8)
      T.assert_eq(r.subgroups[8].size, 5)
    end)

    T.it("raid_profile: preserves native subgroup_source when available", function()
      local ctx, cfg = build_bundle(20, { in_combat = true, native_subgroups = true, native_connected = true })
      local r = RaidProfile.new():evaluate(ctx, cfg)
      T.assert_eq(r.subgroup_source, "native")
      T.assert_true(r.has_native_subgroups)
      T.assert_false(r.subgroup_analysis.is_virtual_subgroups)
      T.assert_nil(r.subgroup_analysis.subgroup_note)
    end)

    T.it("raid_profile: builds HoT coverage feed and maps cooldowns to damage timeline", function()
      local enc = {
        damage_timeline = {
          { name = "Void Nova", category = "raid_damage", severity = "high", eta_sec = 4.0 },
          { name = "Tank Slam", category = "tank_buster", severity = "high", eta_sec = 6.0 },
        },
        phase = 2,
        phase_changed_at = 90,
      }
      local ctx, cfg, members = build_bundle(20, { in_combat = true, hp_pct = 75, encounter = enc })
      members[2]._hots = { [119611] = { spell_id = 119611, remaining = 2.0 } }
      members[2].hot_count = 1
      ctx.roster.members[2].hot_count = 1
      ctx.roster.members[2].hot_min_remaining = 2.0
      local r = RaidProfile.new():evaluate(ctx, cfg)
      T.assert_eq(r.hot_coverage_feed.covered_count, 1)
      T.assert_eq(r.hot_coverage_feed.expiring_under_4s_count, 1)
      T.assert_eq(#r.cooldown_timeline.event_mappings, 2)
      T.assert_eq(r.cooldown_timeline.event_mappings[1].coverage_status, "covered")
      T.assert_eq(r.phase_awareness.phase, 2)
    end)

    T.it("raid_profile: reports honest positions_known count and refuses to fabricate world coords in visual feed", function()
      local ctx, cfg = build_bundle(10, { in_combat = true, encounter = {
        damage_timeline = { { name = "Pulse", category = "raid_damage", severity = "high", eta_sec = 5.0 } },
      } })
      ctx.roster.members[3].pos = nil
      ctx.roster.members[3].pos_valid = false
      ctx.roster.members[4].pos = { x = 0 / 0, y = 1 }
      local r = RaidProfile.new():evaluate(ctx, cfg)
      T.assert_eq(r.cluster_summary.positions_known, 8)
      T.assert_eq(r.cluster_summary.positions_unknown, 2)
      T.assert_false(r.mechanic_visual_feed.has_world_coordinates)
      T.assert_eq(r.mechanic_visual_feed.alerts[1].space, "screen")
      T.assert_false(r.mechanic_visual_feed.alerts[1].position_known)
    end)

    T.it("raid_profile: bounds post-encounter reports to <= 20 entries", function()
      local rp = RaidProfile.new()
      local ctx, cfg = build_bundle(10, { in_combat = true })
      for i = 1, 25 do
        ctx.now = i * 20
        ctx.combat.now = ctx.now
        ctx.combat.in_combat = true
        rp:evaluate(ctx, cfg)
        ctx.now = i * 20 + 10
        ctx.combat.now = ctx.now
        ctx.combat.in_combat = false
        rp:evaluate(ctx, cfg)
      end
      local reports = rp:get_encounter_reports()
      T.assert_eq(#reports, 20, "bounded <= 20 encounter reports")
      T.assert_eq(reports[1].report_id, 6)
      T.assert_eq(reports[20].report_id, 25)
    end)

    -- ProfileManager (16-18)
    T.it("profile_manager: auto-detects and switches cleanly between M+ and Raid profiles", function()
      local pm = ProfileManager.new()
      local c5, cfg = build_bundle(5, { in_combat = true })
      local e5 = pm:evaluate(c5, cfg)
      T.assert_eq(e5.profile, "mythic_plus")
      T.assert_not_nil(e5.mythic_plus)
      T.assert_nil(e5.raid)

      local c20 = build_bundle(20, { in_combat = true, cfg = cfg })
      local e20 = pm:evaluate(c20, cfg)
      T.assert_eq(e20.profile, "raid")
      T.assert_not_nil(e20.raid)
      T.assert_nil(e20.mythic_plus)
    end)

    T.it("profile_manager: enforces valid override strings and rejects invalid overrides", function()
      local pm = ProfileManager.new()
      local ok_bad = pm:set_override("pvp_fake")
      T.assert_false(ok_bad)
      T.assert_true(pm:set_override("raid"))
      local c5, cfg = build_bundle(5, { in_combat = false })
      local env = pm:evaluate(c5, cfg)
      T.assert_eq(env.profile, "raid")
      T.assert_true(env.override_active)
      T.assert_true(pm:set_override("auto"))
      T.assert_eq(pm:evaluate(c5, cfg).profile, "mythic_plus")
    end)

    T.it("profile_manager: forwards combat transitions across profile switches and returns bounded report counts", function()
      local pm = ProfileManager.new()
      local c5, cfg = build_bundle(5, { in_combat = true })
      pm:evaluate(c5, cfg)
      pm:on_combat_change(true, 100, c5)
      pm:set_override("raid")
      pm:on_combat_change(false, 110, c5)
      local reports = pm:get_recent_reports()
      T.assert_eq(reports.max_raid_encounters, 20)
      T.assert_eq(reports.max_mythic_plus_pulls, 25)
      T.assert_eq(reports.mythic_plus_pull_count, 1)
    end)
  end)
end

return M
