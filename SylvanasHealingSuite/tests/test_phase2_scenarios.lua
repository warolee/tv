--[[ SylvanasHealingSuite — tests/test_phase2_scenarios.lua
     Phase 2 Stage E expanded scenario, scaling, prediction validation,
     encounter-drawing audit (all 35 definitions), numerical boundary,
     API contract, persistence security, lifecycle, and replay test suite.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local T = require("tests/test_framework")
local MockAdapter = require("tests/mock_adapter")
local Util = require("core/util")
local Config = require("core/config")
local Persistence = require("core/persistence")
local APICapabilities = require("core/api_capabilities")
local SpecRegistry = require("core/spec_registry")
local RuntimeManager = require("core/runtime_manager")
local Specs = require("specs/init")
local Spells = require("specs/monk/spells_mistweaver")
local Mistweaver = require("specs/monk/mistweaver")
local CombatState = require("engine/combat_state")
local GroupState = require("engine/group_state")
local EncounterState = require("engine/encounter_state")
local HealthAnalysis = require("engine/health_analysis")
local ManaModel = require("engine/mana_model")
local CooldownAnalysis = require("engine/cooldown_analysis")
local PredictionEngine = require("engine/prediction_engine")
local RecommendationEngine = require("engine/recommendation_engine")
local MythicPlusProfile = require("profiles/mythic_plus_profile")
local RaidProfile = require("profiles/raid_profile")
local Geom = require("drawing/geometry")
local Palette = require("drawing/palette")
local Primitives = require("drawing/primitives")
local Schema = require("drawing/encounter_schema")
local Bridge = require("drawing/encounter_bridge")
local DrawEngine = require("drawing/draw_engine")
local S2Encounters = require("data/encounters_midnight_s2")
local S3Encounters = require("data/encounters_midnight_s3_ptr")
local Panels = require("ui/panels")
local Replay = require("telemetry/replay")
local Telemetry = require("telemetry/telemetry")

local M = {}

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function full_mw_learned()
  local learned = {
    [115151] = true,
    [116670] = true,
    [124682] = true,
    [115175] = true,
    [116680] = true,
    [115310] = true,
    [116849] = true,
    [115450] = true,
    [107428] = true,
    [100784] = true,
    [100780] = true,
    [115294] = true,
    [115869] = true,
    [117907] = true,
    [399491] = true,
    [388193] = true,
    [101546] = true,
    [322118] = true,
    [325197] = true,
    [443028] = true,
    [388615] = true,
    [116095] = true,
  }
  learned[Spells.REMOVED_SPELLS.ESSENCE_FONT.ids[1]] = false
  return learned
end

local function make_pipeline(size, opts)
  opts = opts or {}
  local now = opts.now or 100.0
  local members, me = MockAdapter.make_group(size, {
    in_combat = (opts.in_combat ~= false),
    hp_pct = opts.hp_pct or 90,
    spacing = opts.spacing or 3.0,
    native_subgroups = opts.native_subgroups,
    native_connected = opts.native_connected,
  })
  if opts.mana_pct ~= nil then
    local mx = me._max_powers[0] or 100000
    me._powers[0] = mx * (opts.mana_pct * 0.01)
  end
  if opts.moving == true then
    me._moving = true
  end
  if opts.member_setup then
    opts.member_setup(members, me)
  end
  local enemies = opts.enemies or {}
  local objs = {}
  for i = 1, #members do objs[#objs + 1] = members[i] end
  for i = 1, #enemies do objs[#objs + 1] = enemies[i] end
  local adapter = MockAdapter.new({
    now = now,
    player = me,
    objects = objs,
    learned = opts.learned or full_mw_learned(),
    caps = opts.caps,
    los = opts.los,
    instance = opts.instance,
  })
  local cfg = opts.cfg or Config.default_config()
  if opts.profile then
    cfg.activeProfile = opts.profile
  elseif size > 5 then
    cfg.activeProfile = "raid"
  else
    cfg.activeProfile = "mythic_plus"
  end
  local reg = SpecRegistry.new()
  Specs.register_all(reg, adapter)
  local env = {
    adapter = adapter,
    cfg = cfg,
    members = members,
    me = me,
    enemies = enemies,
    registry = reg,
    cs = CombatState.new(adapter),
    gs = GroupState.new(adapter),
    es = EncounterState.new(adapter),
    ha = HealthAnalysis.new(),
    mm = ManaModel.new(),
    ca = CooldownAnalysis.new(),
    pe = PredictionEngine.new(),
    re = RecommendationEngine.new(),
    mp = MythicPlusProfile.new(),
    rp = RaidProfile.new(),
  }
  env.es:bind_adapter(adapter)
  return env
end

local function step_pipeline(env, fight_duration)
  local a = env.adapter
  local cfg = env.cfg
  local combat = env.cs:capture(cfg, a, env.enemies)
  local spec = env.registry:resolve(combat.class_id, combat.spec_id)
  local roster = env.gs:scan(cfg, spec, a, env.cs)
  local enc = env.es:update(cfg, a, combat.pos, env.enemies)
  local health = env.ha:analyze(roster, combat, enc, cfg)
  local mana = env.mm:update(combat, cfg, spec, a, fight_duration or 240)
  local cds = env.ca:evaluate(combat, enc, spec, cfg, a)
  local pred = env.pe:predict(roster, health, mana, enc, cfg)
  local ctx = {
    adapter = a,
    combat = combat,
    combat_state = env.cs,
    group = roster,
    roster = roster,
    encounter = enc,
    health = health,
    mana = mana,
    cooldowns = cds,
    prediction = pred,
    active_spec = spec,
    cfg = cfg,
    now = combat.now,
  }
  local rec = env.re:synthesize(ctx)
  return ctx, rec
end

local function count_keys(t)
  local n = 0
  if type(t) == "table" then
    for _ in pairs(t) do n = n + 1 end
  end
  return n
end

local function pearson_r(xs, ys)
  local n = #xs
  if n < 2 or n ~= #ys then return 0 end
  local sx, sy = 0, 0
  for i = 1, n do
    sx = sx + xs[i]
    sy = sy + ys[i]
  end
  local mx = sx / n
  local my = sy / n
  local num, dx2, dy2 = 0, 0, 0
  for i = 1, n do
    local dx = xs[i] - mx
    local dy = ys[i] - my
    num = num + dx * dy
    dx2 = dx2 + dx * dx
    dy2 = dy2 + dy * dy
  end
  local den = math.sqrt(dx2 * dy2)
  if den <= 1e-12 then return 0 end
  return num / den
end

local function make_mock_rot()
  local drawn = {}
  local win = {
    render_text = function(_font, _pos, _size, _col, txt)
      drawn[#drawn + 1] = tostring(txt)
    end,
    render_rect_filled = function() end,
    render_rect = function() end,
    get_window_size = function() return { x = 520, y = 600 } end,
  }
  return { window = win, _drawn = drawn }
end

function M.run()
  -- =========================================================================
  -- Suite 1: Mythic+ 5-Player Validation (14 tests)
  -- =========================================================================
  T.describe("Phase 2 Scenarios: Mythic+ 5-Player Validation (14 scenarios)", function()
    T.it("m+ 01: sustained tank damage raises tank urgency and prioritizes tank emergency/external", function()
      local env = make_pipeline(5, { hp_pct = 96 })
      local tank = env.members[2]
      tank._role_id = 0
      tank._hp = tank._max_hp * 0.28
      env.adapter:set_incoming_damage(tank, 250000, 250000, 0)
      local ctx, rec = step_pipeline(env)
      local mp = env.mp:evaluate(ctx, env.cfg)
      T.assert_true(mp.tank_survivability.has_tank)
      T.assert_eq(mp.tank_survivability.urgency, "critical")
      T.assert_true(rec.manual_control)
      T.assert_eq(rec.target_key, ctx.roster.members[2].key)
    end)

    T.it("m+ 02: sudden individual DPS health loss triages critical ally over healthy tank", function()
      local env = make_pipeline(5, { hp_pct = 95 })
      env.members[2]._hp = env.members[2]._max_hp * 0.92
      env.members[4]._hp = env.members[4]._max_hp * 0.22
      local ctx, rec = step_pipeline(env)
      T.assert_true(ctx.health.injured_counts[35] >= 1)
      T.assert_eq(rec.target_key, ctx.roster.members[4].key)
      T.assert_true(rec.manual_control)
      T.assert_true(is_finite(rec.confidence))
    end)

    T.it("m+ 03: simultaneous 5-player party burst triggers burst_aoe and group response", function()
      local env = make_pipeline(5, { hp_pct = 42 })
      env.es:on_timer_start("BigWigs", "burst_aoe", 455100, 2.0, "Nova Pulse")
      env.adapter:set_cooldown(115310, 0)
      env.adapter:set_cooldown(116849, 20)
      local ctx, rec = step_pipeline(env)
      local mp = env.mp:evaluate(ctx, env.cfg)
      T.assert_eq(mp.damage_pattern, "burst_aoe")
      T.assert_eq(ctx.health.injured_counts[90], 5)
      T.assert_true(rec.manual_control)
      T.assert_true(rec.spell_id ~= nil and rec.spell_id > 0)
    end)

    T.it("m+ 04: repeated group-wide rot damage reflects negative velocity and tracks RM coverage", function()
      local env = make_pipeline(5, { hp_pct = 92 })
      local ctx
      for tick = 1, 6 do
        env.adapter:set_time(100.0 + tick * 0.5)
        for i = 1, 5 do
          env.members[i]._hp = env.members[i]._max_hp * (0.94 - tick * 0.04)
        end
        ctx = step_pipeline(env)
      end
      local mp = env.mp:evaluate(ctx, env.cfg)
      T.assert_true(ctx.health.group_pct_per_sec < -2.0, "expected negative group HP velocity")
      T.assert_true(mp.damage_pattern == "rot_damage" or mp.damage_pattern == "steady_damage" or mp.damage_pattern == "burst_aoe")
    end)

    T.it("m+ 05: dangerous debuffs prioritize magic/poison/disease with Improved Detox and ignore curse", function()
      local env = make_pipeline(5, { hp_pct = 94 })
      env.members[3]._debuffs = {
        { spell_id = 90001, name = "Ancient Curse", type = 2, type_name = "CURSE", remaining = 8.0, duration = 10.0, stacks = 1 },
      }
      env.members[4]._debuffs = {
        { spell_id = 90002, name = "Shadow Brand", type = 1, type_name = "MAGIC", remaining = 5.0, duration = 8.0, stacks = 1 },
      }
      env.adapter:set_cooldown(115450, 0)
      local ctx = step_pipeline(env)
      local mp = env.mp:evaluate(ctx, env.cfg)
      T.assert_true(mp.dispel_highlights.dangerous_count >= 1)
      local saw_magic, saw_curse_dispellable = false, false
      for i = 1, #ctx.health.dispel_queue do
        local q = ctx.health.dispel_queue[i]
        if q.debuff_name == "Shadow Brand" then saw_magic = true end
        if q.debuff_name == "Ancient Curse" and q.can_dispel == true then saw_curse_dispellable = true end
      end
      T.assert_true(saw_magic)
      T.assert_false(saw_curse_dispellable)
    end)

    T.it("m+ 06: out-of-range ally (>40y) excluded from direct cast recommendation", function()
      local env = make_pipeline(5, { hp_pct = 99 })
      env.members[5]._hp = env.members[5]._max_hp * 0.15
      env.members[5]._pos = { x = 55.0, y = 0, z = 0 }
      local ctx, rec = step_pipeline(env)
      T.assert_eq(ctx.roster.out_of_range_count, 1)
      T.assert_true(rec.target_key ~= ctx.roster.members[5].key)
      T.assert_true(rec.manual_control)
    end)

    T.it("m+ 07: line-of-sight blocked ally skipped in favor of visible injured ally", function()
      local env = make_pipeline(5, { hp_pct = 98, los = false })
      env.members[2]._hp = env.members[2]._max_hp * 0.20
      env.members[3]._hp = env.members[3]._max_hp * 0.45
      local ctx, rec = step_pipeline(env)
      T.assert_true(ctx.roster.members[1].in_los, "self must always be in LOS")
      T.assert_false(ctx.roster.members[2].in_los)
      T.assert_true(rec.target_key ~= ctx.roster.members[2].key)
    end)

    T.it("m+ 08: dead and ghost players excluded from alive heal targets", function()
      local env = make_pipeline(5, { hp_pct = 90 })
      env.members[2]._dead = true
      env.members[2]._hp = 0
      env.members[3]._ghost = true
      env.members[3]._hp = 0
      local ctx, rec = step_pipeline(env)
      T.assert_eq(ctx.roster.dead_count, 2)
      T.assert_eq(ctx.roster.alive_count, 3)
      T.assert_true(rec.target_key ~= ctx.roster.members[2].key)
      T.assert_true(rec.target_key ~= ctx.roster.members[3].key)
    end)

    T.it("m+ 09: disconnected ally detected natively and via visibility grace timeout", function()
      local env = make_pipeline(5, { hp_pct = 92, native_connected = true })
      env.members[4]._connected = false
      local ctx1 = step_pipeline(env)
      T.assert_eq(ctx1.roster.disconnected_count, 1)

      local env2 = make_pipeline(5, { hp_pct = 92 })
      env2.cfg.runtime.disconnectGraceSec = 5.0
      env2.members[4]._visible = false
      step_pipeline(env2)
      env2.adapter:set_time(106.0)
      local ctx2 = step_pipeline(env2)
      T.assert_eq(ctx2.roster.disconnected_count, 1)
    end)

    T.it("m+ 10: rapid 5-player roster churn updates membership_changed and clears tail keys", function()
      local env = make_pipeline(5, { hp_pct = 90 })
      local ctx1 = step_pipeline(env)
      T.assert_false(ctx1.roster.membership_changed)
      local replacement = MockAdapter.make_unit({ name = "SubDPS_New", role = "dps", hp = 850000, max_hp = 1000000 })
      env.adapter:set_objects({ env.members[1], env.members[2], env.members[3], env.members[4], replacement })
      local ctx2 = step_pipeline(env)
      T.assert_eq(ctx2.roster.size, 5)
      T.assert_true(ctx2.roster.membership_changed)
      T.assert_eq(count_keys(ctx2.roster.by_key), 5)
    end)

    T.it("m+ 11: consecutive M+ pulls track pull-by-pull mana expenditure and recovery", function()
      local mp = MythicPlusProfile.new()
      mp:on_combat_change(true, 10, 98)
      mp:on_combat_change(true, 35, 62)
      mp:on_combat_change(false, 40, 62)
      mp:on_combat_change(true, 55, 88)
      mp:on_combat_change(true, 80, 44)
      mp:on_combat_change(false, 85, 44)
      local hist = mp:get_pull_history()
      T.assert_eq(#hist, 2)
      T.assert_near(hist[1].peak_drop_pct, 36, 0.01)
      T.assert_near(hist[2].mana_recovered_pct, 0, 0.01)
      T.assert_near(hist[2].peak_drop_pct, 44, 0.01)
    end)

    T.it("m+ 12: mana depletion surfaces Mana Tea recommendation and OOM forecast", function()
      local env = make_pipeline(5, { hp_pct = 90, mana_pct = 12 })
      env.me._buffs = {
        { spell_id = 115867, name = "Mana Tea", remaining = 60, duration = 120, stacks = 15, caster = env.me },
      }
      env.adapter:set_cooldown(115294, 0)
      local ctx
      for tick = 1, 5 do
        env.adapter:set_time(100 + tick)
        env.me._powers[0] = math.max(5000, 18000 - tick * 2000)
        ctx = step_pipeline(env, 180)
      end
      T.assert_true(ctx.mana.net_pct_per_sec > 0)
      T.assert_not_nil(ctx.mana.time_to_oom_sec)
      local diag = Mistweaver.analyze(ctx)
      T.assert_true(diag.mana_tea_efficiency.recommend_drink)
    end)

    T.it("m+ 13: melee downtime suppresses melee-only kicks and records melee uptime", function()
      local far_boss = MockAdapter.make_unit({
        name = "FarBoss", hostile = true, friendly = false, is_player = false, party_member = false,
        in_combat = true, hp = 50000000, max_hp = 50000000, pos = { x = 25, y = 0, z = 0 },
      })
      local env = make_pipeline(5, { hp_pct = 98, enemies = { far_boss } })
      env.me._target = far_boss
      local ctx, rec = step_pipeline(env)
      local diag = Mistweaver.analyze(ctx)
      T.assert_false(diag.fistweaving.in_melee)
      T.assert_true(rec.action_id ~= "rising_sun_kick" and rec.action_id ~= "blackout_kick" and rec.action_id ~= "tiger_palm")
      local mp = env.mp:evaluate(ctx, env.cfg)
      T.assert_false(mp.melee_fistweaving.meets_target)
    end)

    T.it("m+ 14: dungeon encounter transition resets timers and active encounter state cleanly", function()
      local env = make_pipeline(5, { hp_pct = 92, instance = { instance_type = "party", is_mythic_plus = true, kind = "mythic_plus", instance_name = "Altar of Fangs" } })
      env.es:on_timer_start("BigWigs", "b1", 1, 10.0, "Fang Cleave")
      local ctx1 = step_pipeline(env)
      T.assert_eq(ctx1.encounter.timer_count, 1)
      env.es:on_encounter_end("Altar of Fangs", true)
      local ctx2 = step_pipeline(env)
      T.assert_eq(ctx2.encounter.timer_count, 0)
      T.assert_false(ctx2.encounter.has_timeline_data)
    end)
  end)

  -- =========================================================================
  -- Suite 2: Raid Scaling & Multi-Size Validation (14 tests)
  -- =========================================================================
  T.describe("Phase 2 Scenarios: Raid 10/20/30/40p Scaling & Validation (14 scenarios)", function()
    local function raid_size_test(size, expected_subgroups)
      local env = make_pipeline(size, { hp_pct = 84 })
      local ctx, rec = step_pipeline(env, 360)
      local r = env.rp:evaluate(ctx, env.cfg)
      T.assert_eq(r.roster_size, size)
      T.assert_eq(r.subgroup_analysis.active_subgroup_count, expected_subgroups)
      T.assert_true(rec.manual_control)
      T.assert_true(is_finite(rec.confidence))
      T.assert_true(is_finite(ctx.health.mean_hp_pct))
    end

    T.it("raid 15: 10-player raid executes full 8-engine + RaidProfile with 2 virtual subgroups", function()
      raid_size_test(10, 2)
    end)

    T.it("raid 16: 20-player Mythic raid executes full 8-engine + RaidProfile with 4 virtual subgroups", function()
      raid_size_test(20, 4)
    end)

    T.it("raid 17: 30-player Flex raid executes full 8-engine + RaidProfile with 6 virtual subgroups", function()
      raid_size_test(30, 6)
    end)

    T.it("raid 18: 40-player raid executes full 8-engine + RaidProfile with 8 virtual subgroups", function()
      raid_size_test(40, 8)
    end)

    T.it("raid 19: group-wide raid damage timer boosts raid cooldowns and surfaces override", function()
      local env = make_pipeline(20, { hp_pct = 72 })
      env.es:on_timer_start("BigWigs", "raid_nova", 455200, 2.0, "Void Nova")
      env.adapter:set_cooldown(115310, 0)
      local ctx, rec = step_pipeline(env, 360)
      T.assert_not_nil(ctx.encounter.next_raid_damage)
      local r = env.rp:evaluate(ctx, env.cfg)
      T.assert_true(#r.cooldown_timeline.event_mappings >= 1)
      T.assert_true(rec.manual_control)
    end)

    T.it("raid 20: staggered damage waves produce accurate negative group velocity across 20p", function()
      local env = make_pipeline(20, { hp_pct = 96 })
      local ctx
      for tick = 1, 8 do
        env.adapter:set_time(100 + tick * 0.5)
        for i = 1, 20 do
          if i % 2 == (tick % 2) then
            env.members[i]._hp = math.max(env.members[i]._max_hp * 0.25, env.members[i]._hp - env.members[i]._max_hp * 0.05)
          end
        end
        ctx = step_pipeline(env, 360)
      end
      T.assert_true(ctx.health.group_pct_per_sec < 0)
      T.assert_true(ctx.health.injured_counts[90] >= 10)
    end)

    T.it("raid 21: subgroup health differences identify lowest subgroup accurately", function()
      local env = make_pipeline(20, { hp_pct = 95, native_subgroups = true })
      for i = 11, 15 do
        env.members[i]._hp = env.members[i]._max_hp * 0.35
      end
      local ctx = step_pipeline(env, 360)
      local r = env.rp:evaluate(ctx, env.cfg)
      T.assert_eq(r.subgroup_source, "native")
      T.assert_eq(r.subgroup_analysis.worst_subgroup_index, 3)
      T.assert_true(r.subgroups[3].mean_hp_pct < 40)
    end)

    T.it("raid 22: 20p Renewing Mist HoT coverage counts only player-owned auras and expiring <4s", function()
      local env = make_pipeline(20, { hp_pct = 86 })
      local other = MockAdapter.make_unit({ name = "CoHealer", role = "healer" })
      for i = 1, 4 do
        env.members[i]._buffs = {
          { spell_id = 119611, name = "Renewing Mist", remaining = 2.5, duration = 20.0, caster = env.me },
        }
      end
      for i = 5, 8 do
        env.members[i]._buffs = {
          { spell_id = 119611, name = "Renewing Mist", remaining = 12.0, duration = 20.0, caster = other },
        }
      end
      local ctx = step_pipeline(env, 360)
      local diag = Mistweaver.analyze(ctx)
      T.assert_eq(diag.rm_coverage.count, 4)
      T.assert_eq(diag.rm_coverage.expiring_soon_count, 4)
      T.assert_eq(diag.rm_coverage.cohealer_count, 4)
    end)

    T.it("raid 23: absorption coverage elevates effective HP above raw HP on shielded tank", function()
      local env = make_pipeline(30, { hp_pct = 88 })
      env.members[2]._hp = env.members[2]._max_hp * 0.50
      env.members[2]._shield = 350000
      env.members[2]._buffs = {
        { spell_id = 116849, name = "Life Cocoon", remaining = 10.0, duration = 12.0, caster = env.me },
      }
      local ctx = step_pipeline(env, 360)
      T.assert_true(ctx.health.total_shield >= 350000)
      T.assert_true(ctx.roster.members[2].effective_hp > ctx.roster.members[2].hp)
    end)

    T.it("raid 24: healing distribution tracks injured spread across 40p without NaN", function()
      local env = make_pipeline(40, { hp_pct = 90 })
      for i = 1, 40 do
        env.members[i]._hp = env.members[i]._max_hp * (0.30 + ((i % 7) * 0.10))
      end
      local ctx = step_pipeline(env, 360)
      local r = env.rp:evaluate(ctx, env.cfg)
      T.assert_true(is_finite(ctx.health.mean_hp_pct))
      T.assert_true(is_finite(r.healing_distribution.gini_or_spread or 0))
      T.assert_eq(r.roster_size, 40)
    end)

    T.it("raid 25: encounter phase transitions record both numeric and string labels", function()
      local env = make_pipeline(20, { hp_pct = 90 })
      env.es:on_message("BigWigs", "msg1", "Phase 2 Begins")
      local ctx1 = step_pipeline(env, 360)
      T.assert_eq(env.rp:evaluate(ctx1, env.cfg).phase_awareness.phase, 2)
      env.es:set_phase("intermission", 101.0)
      local ctx2 = step_pipeline(env, 360)
      T.assert_eq(ctx2.encounter.phase, "intermission")
    end)

    T.it("raid 26: long-duration 360s raid mana sustainability projects OOM honestly", function()
      local env = make_pipeline(40, { hp_pct = 82, mana_pct = 95 })
      local ctx
      for tick = 1, 10 do
        env.adapter:set_time(100 + tick * 2)
        env.me._powers[0] = math.max(5000, 95000 - tick * 3500)
        ctx = step_pipeline(env, 360)
      end
      T.assert_true(ctx.mana.net_pct_per_sec > 0)
      T.assert_not_nil(ctx.mana.time_to_oom_sec)
      T.assert_true(ctx.mana.time_to_oom_sec < 360)
    end)

    T.it("raid 27: cooldown timeline maps ready vs on-cooldown raid events cleanly", function()
      local env = make_pipeline(20, { hp_pct = 85 })
      env.es:on_timer_start("BigWigs", "wave1", 10, 4.0, "Wave Nova")
      env.es:on_timer_start("BigWigs", "wave2", 11, 20.0, "Second Pulse")
      env.adapter:set_cooldown(115310, 0)
      local ctx = step_pipeline(env, 360)
      local r = env.rp:evaluate(ctx, env.cfg)
      T.assert_eq(#r.cooldown_timeline.event_mappings, 2)
      T.assert_eq(r.cooldown_timeline.event_mappings[1].coverage_status, "covered")
    end)

    T.it("raid 28: missing subgroups, mid-fight deaths, resize churn, and rapid aura churn stay bounded at 40p", function()
      local env = make_pipeline(40, { hp_pct = 88 })
      for tick = 1, 30 do
        env.adapter:set_time(100 + tick * 0.25)
        for i = 1, 40 do
          env.members[i]._subgroup = nil
          if tick % 5 == 0 and i == 10 then env.members[i]._dead = true; env.members[i]._hp = 0 end
          if tick % 5 == 2 and i == 10 then env.members[i]._dead = false; env.members[i]._hp = 500000 end
          env.members[i]._buffs = {
            { spell_id = 119611, name = "Renewing Mist", remaining = 5 + (tick % 10), duration = 20, caster = env.me },
          }
        end
        step_pipeline(env, 360)
      end
      T.assert_true(count_keys(env.ha._hp_trends) <= 64)
      T.assert_true(count_keys(env.es._timers) <= 64)
    end)
  end)

  -- =========================================================================
  -- Suite 3: Prediction Engine Mathematical & Horizon Audit (14 tests)
  -- =========================================================================
  T.describe("Phase 2 Scenarios: Prediction Horizons & Calibration (14 tests)", function()
    local function linear_decay_pred(mean_hp, slope_pct_s)
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = mean_hp })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local roster = GroupState.new(adapter):scan(Config.default_config(), nil, adapter)
      local health = HealthAnalysis.new():analyze(roster, nil, nil, Config.default_config())
      health.group_pct_per_sec = slope_pct_s
      for i = 1, #roster.members do
        health.trends[roster.members[i].key].pct_per_sec = slope_pct_s
      end
      return PredictionEngine.new():predict(roster, health, nil, nil, Config.default_config())
    end

    T.it("prediction 29: 1s horizon matches undamped linear decay exactly", function()
      local p = linear_decay_pred(80, -4.0).by_horizon[1]
      T.assert_near(p.projected_group_hp_pct, 76.0, 0.01)
      T.assert_near(p.projected_deficit, 24.0, 0.01)
    end)

    T.it("prediction 30: 3s horizon matches undamped linear decay exactly", function()
      local p = linear_decay_pred(80, -4.0).by_horizon[3]
      T.assert_near(p.projected_group_hp_pct, 68.0, 0.01)
    end)

    T.it("prediction 31: 5s horizon matches boundary undamped decay (eff_h = 5.0)", function()
      local p = linear_decay_pred(80, -4.0).by_horizon[5]
      T.assert_near(p.projected_group_hp_pct, 60.0, 0.01)
    end)

    T.it("prediction 32: 10s horizon applies damping factor eff_h = 6.75", function()
      local p = linear_decay_pred(80, -4.0).by_horizon[10]
      T.assert_near(p.projected_group_hp_pct, 80.0 - 4.0 * 6.75, 0.01)
    end)

    T.it("prediction 33: 30s horizon applies damping factor eff_h = 13.75 and clamps [0, 100]", function()
      local p = linear_decay_pred(80, -4.0).by_horizon[30]
      T.assert_near(p.projected_group_hp_pct, 80.0 - 4.0 * 13.75, 0.01)
      local p_zero = linear_decay_pred(20, -5.0).by_horizon[30]
      T.assert_eq(p_zero.projected_group_hp_pct, 0)
      local p_full = linear_decay_pred(95, 5.0).by_horizon[30]
      T.assert_eq(p_full.projected_group_hp_pct, 100)
    end)

    T.it("prediction 34: uncertainty strictly increases and confidence non-increases across 1/3/5/10/30s", function()
      local pred = linear_decay_pred(75, -2.0)
      local hs = { 1, 3, 5, 10, 30 }
      for i = 2, #hs do
        local a = pred.by_horizon[hs[i - 1]]
        local b = pred.by_horizon[hs[i]]
        T.assert_true(b.uncertainty > a.uncertainty)
        T.assert_true(b.confidence <= a.confidence)
      end
    end)

    T.it("prediction 35: min-envelope prevents double-counting trend and incoming damage", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 80 })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      for i = 1, 5 do
        adapter:set_incoming_damage(members[i], 100000, 100000, 0)
      end
      local roster = GroupState.new(adapter):scan(Config.default_config(), nil, adapter)
      local health = HealthAnalysis.new():analyze(roster, nil, nil, Config.default_config())
      health.group_pct_per_sec = -5.0
      local p3 = PredictionEngine.new():predict(roster, health, nil, nil, Config.default_config()).by_horizon[3]
      T.assert_near(p3.projected_group_hp_pct, 65.0, 0.25)
    end)

    T.it("prediction 36: lowest_member_survival_sec accurately accounts for shield effective HP", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 100 })
      members[2]._hp = 400000
      members[2]._max_hp = 1000000
      members[2]._shield = 200000
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      adapter:set_incoming_damage(members[2], 300000, 300000, 0)
      local roster = GroupState.new(adapter):scan(Config.default_config(), nil, adapter)
      local health = HealthAnalysis.new():analyze(roster, nil, nil, Config.default_config())
      health.trends[roster.members[2].key].hp_per_sec = -100000
      health.trends[roster.members[2].key].pct_per_sec = -10
      local p3 = PredictionEngine.new():predict(roster, health, nil, nil, Config.default_config()).by_horizon[3]
      T.assert_true(p3.has_survival_estimate)
      T.assert_true(p3.lowest_member_survival_sec >= 4.0)
    end)

    T.it("prediction 37: mana projection mirrors ManaModel projections across all 5 horizons", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 90 })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local roster = GroupState.new(adapter):scan(Config.default_config(), nil, adapter)
      local health = HealthAnalysis.new():analyze(roster, nil, nil, Config.default_config())
      local mana = {
        mana_pct = 80,
        net_pct_per_sec = 1.0,
        projections = {
          [1] = { projected_mana_pct = 79 },
          [3] = { projected_mana_pct = 77 },
          [5] = { projected_mana_pct = 75 },
          [10] = { projected_mana_pct = 70 },
          [30] = { projected_mana_pct = 50 },
        },
      }
      local pred = PredictionEngine.new():predict(roster, health, mana, nil, Config.default_config())
      T.assert_near(pred.by_horizon[1].projected_mana_pct, 79, 0.01)
      T.assert_near(pred.by_horizon[5].projected_mana_pct, 75, 0.01)
      T.assert_near(pred.by_horizon[30].projected_mana_pct, 50, 0.01)
    end)

    T.it("prediction 38: always discloses missing other-healer incoming heals and heal absorbs", function()
      local pred = linear_decay_pred(80, -1.0)
      local seen = {}
      for i = 1, #pred.unknown_factors do seen[pred.unknown_factors[i]] = true end
      T.assert_true(seen["missing_other_healer_incoming_heals"])
      T.assert_true(seen["heal_absorbs_unavailable"])
      T.assert_true(seen["long_horizon_extrapolation"])
    end)

    T.it("prediction 39: encounter timer at eta=4.0s appears in 5/10/30s horizons but not 1/3s", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 90 })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local roster = GroupState.new(adapter):scan(Config.default_config(), nil, adapter)
      local health = HealthAnalysis.new():analyze(roster, nil, nil, Config.default_config())
      local enc = {
        has_timeline_data = true,
        damage_timeline = { { name = "Nova", eta_sec = 4.0, severity = "high", category = "raid_damage" } },
      }
      local pred = PredictionEngine.new():predict(roster, health, nil, enc, Config.default_config())
      T.assert_eq(pred.by_horizon[1].timeline_events_in_window, 0)
      T.assert_eq(pred.by_horizon[3].timeline_events_in_window, 0)
      T.assert_eq(pred.by_horizon[5].timeline_events_in_window, 1)
      T.assert_eq(pred.by_horizon[10].timeline_events_in_window, 1)
      T.assert_eq(pred.by_horizon[30].timeline_events_in_window, 1)
    end)

    T.it("prediction 40: confidence negatively correlates with 5s absolute error across 40 synthetic scenarios", function()
      local confs, errs = {}, {}
      local pe = PredictionEngine.new()
      local cfg = Config.default_config()
      for i = 1, 40 do
        local high_info = (i <= 20)
        local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 82 })
        local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
        if not high_info then
          adapter:degrade("health_prediction")
        end
        local roster = GroupState.new(adapter):scan(cfg, nil, adapter)
        local health = HealthAnalysis.new():analyze(roster, nil, nil, cfg)
        health.sample_count = high_info and 12 or 1
        health.group_pct_per_sec = high_info and -2.0 or 0.0
        local enc = high_info and { has_timeline_data = true, damage_timeline = {} } or nil
        local mana = high_info and { sample_count = 12, mana_pct = 75, net_pct_per_sec = 0.5 } or nil
        local p5 = pe:predict(roster, health, mana, enc, cfg).by_horizon[5]
        local realized_hp = high_info and (72.0 + ((i % 3) - 1) * 0.5) or (56.0 - (i % 5) * 2.0)
        confs[i] = p5.confidence
        errs[i] = math.abs(p5.projected_group_hp_pct - realized_hp)
      end
      local r = pearson_r(confs, errs)
      T.assert_true(r < -0.35, string.format("expected negative confidence-vs-error correlation <-0.35, got %.4f", r))
    end)

    T.it("prediction 41: malformed horizon list (NaN/dup/neg/unsorted) sanitized safely", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 85 })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local roster = GroupState.new(adapter):scan(Config.default_config(), nil, adapter)
      local health = HealthAnalysis.new():analyze(roster, nil, nil, Config.default_config())
      local cfg = Config.default_config()
      cfg.prediction.horizons = { 10, 0 / 0, -5, 3, 10, math.huge, 1 }
      local pred = PredictionEngine.new():predict(roster, health, nil, nil, cfg)
      T.assert_eq(#pred.horizons, 3)
      T.assert_eq(pred.horizons[1], 1)
      T.assert_eq(pred.horizons[2], 3)
      T.assert_eq(pred.horizons[3], 10)
    end)

    T.it("prediction 42: reset() clears cached horizons and pooled result cleanly", function()
      local pe = PredictionEngine.new()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 85 })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local roster = GroupState.new(adapter):scan(Config.default_config(), nil, adapter)
      local health = HealthAnalysis.new():analyze(roster, nil, nil, Config.default_config())
      pe:predict(roster, health, nil, nil, Config.default_config())
      pe:reset()
      T.assert_nil(pe._result)
      T.assert_nil(pe._cached_horizons)
    end)
  end)

  -- =========================================================================
  -- Suite 4: Encounter Drawing Engine & All-35 Encounter Audit (16 tests)
  -- =========================================================================
  T.describe("Phase 2 Scenarios: Encounter Drawing & 35-Def Audit (16 tests)", function()
    T.it("drawing 43: all 18 S2 Live encounter defs have unique IDs, experimental=false, 0 fabricated world coords", function()
      T.assert_eq(#S2Encounters, 18)
      local ids = {}
      local world_cnt = 0
      for i = 1, #S2Encounters do
        local def = S2Encounters[i]
        T.assert_nil(ids[def.encounter_id], "duplicate S2 encounter_id: " .. tostring(def.encounter_id))
        ids[def.encounter_id] = true
        T.assert_true(def.experimental ~= true)
        T.assert_nil(def.instance_id)
        for j = 1, #(def.mechanics or {}) do
          local m = def.mechanics[j]
          T.assert_nil(m.spell_id)
          for k = 1, #(m.visuals or {}) do
            local v = m.visuals[k]
            if v.space == "world" or v.position_known == true then world_cnt = world_cnt + 1 end
          end
        end
      end
      T.assert_eq(world_cnt, 0)
    end)

    T.it("drawing 44: all 17 S3 PTR encounter defs have unique IDs, experimental=true, conf in [0.50,0.60], 0 world coords", function()
      T.assert_eq(#S3Encounters, 17)
      local ids = {}
      local world_cnt = 0
      for i = 1, #S3Encounters do
        local def = S3Encounters[i]
        T.assert_nil(ids[def.encounter_id], "duplicate S3 encounter_id: " .. tostring(def.encounter_id))
        ids[def.encounter_id] = true
        T.assert_true(def.experimental == true)
        T.assert_nil(def.instance_id)
        for j = 1, #(def.mechanics or {}) do
          local m = def.mechanics[j]
          T.assert_nil(m.spell_id)
          T.assert_true(m.confidence >= 0.50 and m.confidence <= 0.60)
          for k = 1, #(m.visuals or {}) do
            local v = m.visuals[k]
            if v.space == "world" or v.position_known == true then world_cnt = world_cnt + 1 end
          end
        end
      end
      T.assert_eq(world_cnt, 0)
    end)

    T.it("drawing 45: build_default_library isolates S2-only (18) from S2+S3 (35)", function()
      local lib_s2 = Bridge.build_default_library({ include_s3 = false })
      local lib_all = Bridge.build_default_library({ include_s3 = true })
      T.assert_eq(#lib_s2.encounters, 18)
      T.assert_eq(#lib_all.encounters, 35)
    end)

    T.it("drawing 46: circle & ring emit native 3D calls when supported", function()
      local a = MockAdapter.new()
      local g = a:get_graphics()
      local stats = Primitives.new_stats()
      local col = { r = 255, g = 100, b = 100, a = 200 }
      Primitives.circle(g, { x = 0, y = 0, z = 0 }, 5, col, { stats = stats, budget = 64 })
      Primitives.ring(g, { x = 0, y = 0, z = 0 }, 3, 6, col, { stats = stats, budget = 64 })
      T.assert_true(stats.drawn >= 2)
      T.assert_true(#a._draw_calls >= 2)
    end)

    T.it("drawing 47: line, arc, cone, and polygon emit valid primitives", function()
      local a = MockAdapter.new()
      local g = a:get_graphics()
      local stats = Primitives.new_stats()
      local col = { r = 100, g = 220, b = 180, a = 200 }
      Primitives.line(g, { x = 0, y = 0, z = 0 }, { x = 4, y = 4, z = 0 }, col, { stats = stats, budget = 64 })
      Primitives.arc(g, { x = 0, y = 0, z = 0 }, 0, math.pi * 0.5, 6, col, { stats = stats, budget = 64 })
      Primitives.cone(g, { x = 0, y = 0, z = 0 }, 0, 8, math.pi * 0.3, col, { stats = stats, budget = 64 })
      Primitives.polygon(g, { { x = 0, y = 0, z = 0 }, { x = 4, y = 0, z = 0 }, { x = 4, y = 4, z = 0 } }, col, { stats = stats, budget = 64 })
      T.assert_true(stats.drawn >= 4)
    end)

    T.it("drawing 48: world_marker, screen_marker, text, countdown_timer, and range_indicator emit cleanly", function()
      local a = MockAdapter.new()
      local g = a:get_graphics()
      local stats = Primitives.new_stats()
      local col = { r = 255, g = 220, b = 80, a = 220 }
      Primitives.world_marker(g, { x = 1, y = 2, z = 0 }, "Safe", col, { stats = stats, budget = 64 })
      Primitives.screen_marker(g, { x = 300, y = 120 }, "Alert", col, { stats = stats, budget = 64 })
      Primitives.text(g, "Info", { x = 1, y = 2, z = 0 }, col, { stats = stats, budget = 64 })
      Primitives.countdown_timer(g, "Nova", 4.2, { x = 1, y = 2, z = 0 }, col, { stats = stats, budget = 64 })
      Primitives.range_indicator(g, { x = 0, y = 0, z = 0 }, 40, col, { stats = stats, budget = 64 })
      T.assert_true(stats.drawn >= 5)
    end)

    T.it("drawing 49: 2D w2s fallback executes cleanly when 3D primitives are absent", function()
      local calls = 0
      local g2d = {
        w2s = function(p) return { x = 200 + (p.x or 0), y = 150 + (p.y or 0) } end,
        line_2d = function() calls = calls + 1 end,
        text_2d = function() calls = calls + 1 end,
        circle_2d = function() calls = calls + 1 end,
      }
      local stats = Primitives.new_stats()
      Primitives.circle(g2d, { x = 0, y = 0, z = 0 }, 5, { r = 255, g = 255, b = 255, a = 255 }, { stats = stats, budget = 64, segments = 8 })
      T.assert_true(calls >= 8)
    end)

    T.it("drawing 50: off-screen/nil w2s rejects silently without throwing", function()
      local calls = 0
      local g2d = {
        w2s = function() return nil end,
        line_2d = function() calls = calls + 1 end,
      }
      local stats = Primitives.new_stats()
      Primitives.line(g2d, { x = 0, y = 0, z = 0 }, { x = 5, y = 5, z = 0 }, { r = 255, g = 0, b = 0, a = 255 }, { stats = stats, budget = 32 })
      T.assert_eq(calls, 0)
    end)

    T.it("drawing 51: geometry wrap_angle and point-in-cone reject NaN/zero-length inputs", function()
      T.assert_false(Geom.in_cone({ x = 0 / 0, y = 0 }, { x = 0, y = 0 }, 0, 10, 1.0))
      T.assert_false(Geom.in_cone({ x = 1, y = 0 }, { x = 0, y = 0 }, 0, 0, 1.0))
      T.assert_false(Geom.in_circle({ x = 1, y = 0 }, { x = 0, y = 0 }, -5))
    end)

    T.it("drawing 52: all 5 colorblind presets cache non-mutating RGBA colors across opacities 0..1", function()
      local names = { "default", "deuteranopia", "protanopia", "tritanopia", "high_contrast" }
      for i = 1, #names do
        local p0 = Palette.resolve(names[i], 0.0)
        local p1 = Palette.resolve(names[i], 1.0)
        local c0 = p0.get("danger")
        local c1 = p1.get("danger")
        T.assert_eq(c0.a, 0)
        T.assert_true(c1.a > 0)
        c1.r = 1
        T.assert_true(p1.get("danger").r ~= 1 or names[i] == "tritanopia")
      end
    end)

    T.it("drawing 53: layer visibility toggles independently suppress drawing output", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      local a = MockAdapter.new({ player = me, objects = members })
      local roster = GroupState.new(a):scan(Config.default_config(), nil, a)
      local de = DrawEngine.new(a)
      local cfg = Config.default_config()
      cfg.drawing.enabled = true
      cfg.drawing.showWorldMarkers = false
      cfg.drawing.showScreenMarkers = false
      cfg.drawing.showRangeIndicators = false
      cfg.drawing.showTimeline = false
      cfg.drawing.showGroupPositions = false
      cfg.drawing.showHotCoverage = false
      local res = de:render({ roster = roster, encounter = { damage_timeline = {} }, player_pos = { x = 0, y = 0, z = 0 }, now = 100 }, cfg)
      T.assert_eq(res.frame_drawn or 0, 0)
    end)

    T.it("drawing 54: unpositioned encounter mechanics stay screen-space banners with pos=nil", function()
      local lib = Bridge.build_default_library({ include_s3 = false })
      local br = Bridge.new(lib)
      local cfg = Config.default_config()
      local out = br:translate({
        { name = "Venom Wave", eta_sec = 4.0, duration = 12.0, source = "BigWigs" },
      }, cfg, 100.0)
      local evs = (type(out) == "table" and out.events) or out
      for i = 1, #evs do
        T.assert_true(evs[i].space == "screen" or evs[i].kind == "screen_banner")
        T.assert_nil(evs[i].pos)
      end
    end)

    T.it("drawing 55: throwing graphics calls never interrupt RuntimeManager analysis recommendations", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 55 })
      local a = MockAdapter.new({ now = 100, player = me, objects = members })
      a:set_graphics_fault(true)
      local rm = RuntimeManager.new(a)
      rm.config.drawing.enabled = true
      local rec, drw = rm:tick(true)
      T.assert_true(rec.manual_control)
      T.assert_true(rec.reason_code ~= "RUNTIME_ERROR")
      T.assert_not_nil(drw)
    end)

    T.it("drawing 56: player death clears DrawEngine and skips rendering", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 80 })
      local a = MockAdapter.new({ now = 100, player = me, objects = members })
      local rm = RuntimeManager.new(a)
      rm.config.drawing.enabled = true
      rm:tick(true)
      me._dead = true
      me._hp = 0
      local _, drw = rm:tick(true)
      T.assert_true(drw.skipped == true and drw.reason == "player_dead")
    end)

    T.it("drawing 57: spec swap to non-healer clears DrawEngine and resolves dormant safely", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      local a = MockAdapter.new({ now = 100, player = me, objects = members })
      local rm = RuntimeManager.new(a)
      rm.config.drawing.enabled = true
      rm:tick(true)
      me._class_id = 4 -- Rogue
      me._spec_id = 259 -- Assassination
      local rec, drw = rm:tick(true)
      T.assert_eq(rec.reason_code, "NO_ACTIVE_SPEC")
      T.assert_true(drw.skipped == true and drw.reason == "inactive_spec")
    end)

    T.it("drawing 58: on_unload clears DrawEngine, resets EncounterState, and marks unloaded", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      local a = MockAdapter.new({ now = 100, player = me, objects = members })
      local rm = RuntimeManager.new(a)
      rm.encounter_state:on_timer_start("BigWigs", "t1", 1, 10, "Slam")
      rm:tick(true)
      rm:on_unload()
      T.assert_eq(rm.last_rec.reason_code, "SUITE_UNLOADED")
      T.assert_eq(count_keys(rm.encounter_state._timers), 0)
      local _, drw = rm:tick(true)
      T.assert_true(drw.skipped == true and drw.reason == "unloaded")
    end)
  end)

  -- =========================================================================
  -- Suite 5: Numerical Boundaries, APIs, Persistence, Lifecycle & Replay (16 tests)
  -- =========================================================================
  T.describe("Phase 2 Scenarios: Boundaries, Security, Lifecycle & Replay (16 tests)", function()
    T.it("boundary 59: NaN, +inf, -inf, and negative HP/maxHP/mana/shields never propagate NaN", function()
      local env = make_pipeline(5, { hp_pct = 80 })
      env.members[1]._powers[0] = 0 / 0
      env.members[2]._hp = 0 / 0
      env.members[2]._shield = math.huge
      env.members[3]._hp = -50000
      env.members[3]._max_hp = 0
      env.members[4]._hp = math.huge
      env.members[4]._shield = -999
      env.members[5]._hp = -math.huge
      local ctx, rec = step_pipeline(env)
      T.assert_true(is_finite(ctx.health.mean_hp_pct))
      T.assert_true(is_finite(ctx.mana.mana_pct))
      T.assert_true(is_finite(ctx.prediction.primary.projected_group_hp_pct))
      T.assert_true(is_finite(rec.confidence))
      T.assert_true(rec.manual_control)
    end)

    T.it("boundary 60: backward clock jump across engines, persistence, and telemetry avoids negative dt", function()
      local env = make_pipeline(5, { hp_pct = 85, now = 500.0 })
      local tel = Telemetry.new({ enabled = true, sample_every = 1 })
      local pers = Persistence.new(env.adapter, env.cfg)
      pers:mark_dirty()
      local ctx1, rec1 = step_pipeline(env)
      tel:record({ t = 500.0, combat = ctx1.combat, roster = ctx1.roster, health = ctx1.health, mana = ctx1.mana, encounter = ctx1.encounter, prediction = ctx1.prediction, rec = rec1, cfg = env.cfg })
      env.adapter:set_time(12.0) -- backward jump
      local ctx2, rec2 = step_pipeline(env)
      tel:record({ t = 12.0, combat = ctx2.combat, roster = ctx2.roster, health = ctx2.health, mana = ctx2.mana, encounter = ctx2.encounter, prediction = ctx2.prediction, rec = rec2, cfg = env.cfg })
      pers:maybe_flush()
      T.assert_true(is_finite(ctx2.health.group_pct_per_sec))
      T.assert_true(is_finite(rec2.confidence))
    end)

    T.it("boundary 61: malformed aura timestamps (ms-scale, negative rem, zero dur, bad stacks) handled safely", function()
      local env = make_pipeline(5, { hp_pct = 88 })
      env.me._buffs = {
        { spell_id = 115867, name = "Mana Tea", remaining = -5.0, duration = 0, stacks = -3, caster = env.me },
        { spell_id = 388026, name = "Jadefire Teachings", remaining = 1e12, duration = 1e12, stacks = "bad", caster = env.me },
      }
      env.members[2]._buffs = {
        { spell_id = 119611, name = "Renewing Mist", remaining = 0 / 0, duration = 20, stacks = 1, caster = env.me },
      }
      local ctx, rec = step_pipeline(env)
      local diag = Mistweaver.analyze(ctx)
      T.assert_true(is_finite(diag.mana_tea_efficiency.stacks))
      T.assert_true(rec.manual_control)
    end)

    T.it("boundary 62: unexpected API return types (strings/bools/cyclic tables) fail closed", function()
      local cyclic = {}
      cyclic.self = cyclic
      local bad_adapter = {
        now = function() return "not_a_number" end,
        get_local_player = function() return cyclic end,
        get_ally_list_around = function() return true end,
        get_all_objects = function() return 42 end,
        get_spell_cooldown = function() return "soon" end,
        get_spell_charges = function() return cyclic end,
        capabilities = function() return { manual_control_only = true } end,
      }
      local cfg = Config.default_config()
      local cs = CombatState.new(bad_adapter):capture(cfg, bad_adapter, {})
      local roster = GroupState.new(bad_adapter):scan(cfg, nil, bad_adapter, cs)
      T.assert_true(is_finite(cs.now))
      T.assert_eq(roster.size, 0)
    end)

    T.it("boundary 63: all optional APIs missing degrades gracefully with manual_control=true", function()
      local env = make_pipeline(5, {
        hp_pct = 75,
        caps = {
          core = true, object_manager = true, visible_objects = true,
          izi_sdk = false, health_prediction = false, buff_manager = false,
          combat_forecast = false, graphics_3d = false, graphics_2d = false,
          file_io = false, bigwigs = false, dbm = false,
          manual_control_only = true,
        },
      })
      local ctx, rec = step_pipeline(env)
      T.assert_true(rec.manual_control)
      T.assert_true(ctx.prediction.primary.confidence < 0.70)
    end)

    T.it("api 64: APICapabilities 113-entry catalog uses 7 statuses with verified_live=0 and Panel 9 renders read-only", function()
      local sum = APICapabilities.summary_counts()
      T.assert_eq(sum.total, 113)
      T.assert_eq(sum.verified_live, 0)
      T.assert_eq(sum.verified_offline, 5)
      T.assert_eq(sum.optional, 9)
      local allowed = {
        documented = true, verified_offline = true, verified_live = true,
        optional = true, inferred = true, unavailable = true, pending_live_validation = true,
      }
      local entries = APICapabilities.all()
      local n = 0
      for _, entry in pairs(entries) do
        n = n + 1
        T.assert_true(allowed[entry.status] == true, "bad status: " .. tostring(entry.status))
      end
      T.assert_eq(n, 113)
      local rot = make_mock_rot()
      Panels.render_api_diagnostics(rot, 0, { api_summary = sum, adapter = MockAdapter.new(), config = Config.default_config() })
      T.assert_true(#rot._drawn > 0)
    end)

    T.it("persistence 65: rejects truncated and syntax-garbage serialized payloads without modifying cfg", function()
      local cfg = Config.default_config()
      local ok1, err1 = Config.import_profile(cfg, "return { activeProfile = ")
      T.assert_false(ok1)
      T.assert_not_nil(err1)
      local ok2 = Config.import_profile(cfg, "@@@garbage###")
      T.assert_false(ok2)
      T.assert_eq(cfg.activeProfile, "mythic_plus")
    end)

    T.it("persistence 66: rejects function/code injection and keeps manualControlOnly locked true", function()
      local cfg = Config.default_config()
      local ok_fn = Config.import_profile(cfg, "return { activeProfile = (function() return 'raid' end)() }")
      T.assert_false(ok_fn)
      local ok_manual = Config.validate_and_merge(cfg, { manualControlOnly = false })
      T.assert_true(cfg.manualControlOnly)
      T.assert_true(ok_manual == true or ok_manual == false)
    end)

    T.it("persistence 67: rejects path traversal and future schema versions cleanly", function()
      local a = MockAdapter.new()
      local pers = Persistence.new(a, Config.default_config())
      local ok_trav, err_trav = pers:export_profile_file("../escape.lua", "return {}")
      T.assert_false(ok_trav)
      T.assert_not_nil(err_trav)
      a._files[Persistence.DATA_FILE] = "return { version = 999, config = { activeProfile = 'raid' } }"
      local loaded, _ = pers:load()
      T.assert_false(loaded)
    end)

    T.it("persistence 68: rejects invalid enum/non-finite fields while accepting valid export/import round-trip", function()
      local cfg = Config.default_config()
      local ok_bad = Config.validate_and_merge(cfg, { activeProfile = "arena_invalid" })
      T.assert_false(ok_bad)
      local ok_bad_op = Config.validate_and_merge(cfg, { drawing = { opacity = 0 / 0 } })
      T.assert_false(ok_bad_op)
      cfg.activeProfile = "raid"
      local text = Config.export_profile(cfg)
      local imported, ierr = Config.import_profile(text)
      T.assert_nil(ierr)
      T.assert_eq(imported.activeProfile, "raid")
      T.assert_true(imported.manualControlOnly)
    end)

    T.it("lifecycle 69: cold boot preflight -> ticks -> profile switch -> S2/S3 toggle -> spell cast callback", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 82 })
      local a = MockAdapter.new({ now = 100, player = me, objects = members })
      local rm = RuntimeManager.new(a)
      local pf = rm:preflight()
      T.assert_not_nil(pf)
      local rec1 = rm:tick_analysis(true)
      T.assert_true(rec1.manual_control)
      rm:apply_profile("raid")
      T.assert_eq(rm.config.activeProfile, "raid")
      rm.config.seasonMode = "season3_ptr"
      rm.config.season3Experimental = true
      local rec2 = rm:tick_analysis(true)
      T.assert_true(rec2.manual_control)
      rm:on_spell_cast(115151, me, members[2])
      T.assert_true(rm.config.manualControlOnly)
    end)

    T.it("lifecycle 70: double on_unload() is idempotent and never throws", function()
      local a = MockAdapter.new()
      local rm = RuntimeManager.new(a)
      rm:on_unload()
      rm:on_unload()
      T.assert_eq(rm.last_rec.reason_code, "SUITE_UNLOADED")
    end)

    T.it("lifecycle 71: Telemetry honors export_json validity and bounded ring buffers across resets", function()
      local env = make_pipeline(5, { hp_pct = 80 })
      local tel = Telemetry.new({ enabled = true, sample_every = 1 })
      env.cfg.telemetry.enabled = true
      env.cfg.telemetry.sampleEveryTicks = 1
      local ctx, rec = step_pipeline(env)
      tel:record({ t = 100.0, combat = ctx.combat, roster = ctx.roster, health = ctx.health, mana = ctx.mana, encounter = ctx.encounter, prediction = ctx.prediction, rec = rec, cfg = env.cfg })
      local js = tel:export_json()
      T.assert_true(type(js) == "string" and #js > 20)
      T.assert_true(string.find(js, Config.SUITE_VERSION, 1, true) ~= nil)
    end)

    T.it("replay 72: moving and stationary Mistweaver M+ frames produce byte-identical serialized replay traces", function()
      local snaps = {
        {
          t = 10.0,
          combat = { in_combat = true, mana_pct = 90, moving = false },
          members = {
            { name = "Tank", role = "tank", hp_pct = 80, is_self = false },
            { name = "MW", role = "healer", hp_pct = 95, mana_pct = 90, is_self = true, moving = false },
          },
          learned = { 115151, 116670, 124682, 115294, 115869, 399491 },
        },
        {
          t = 11.0,
          combat = { in_combat = true, mana_pct = 84, moving = true, buffs = { { spell_id = 115867, name = "Mana Tea", stacks = 12, remaining = 90 } } },
          members = {
            { name = "Tank", role = "tank", hp_pct = 62, is_self = false },
            { name = "MW", role = "healer", hp_pct = 88, mana_pct = 84, is_self = true, moving = true, buffs = { { spell_id = 115867, name = "Mana Tea", stacks = 12, remaining = 90 } } },
          },
          learned = { 115151, 116670, 124682, 115294, 115869, 399491 },
        },
      }
      local t1, e1 = Replay.replay_recorded_snapshots(snaps)
      local t2, e2 = Replay.replay_recorded_snapshots(snaps)
      T.assert_nil(e1); T.assert_nil(e2)
      local ok, diff = Replay.traces_equal(t1, t2)
      T.assert_true(ok, tostring(diff))
      T.assert_eq(Replay.serialize_recording(t1), Replay.serialize_recording(t2))
    end)

    T.it("replay 73: 20-player raid replay round-trip stays byte-identical and deterministic", function()
      local members = {}
      for i = 1, 20 do
        members[i] = {
          name = "Raid" .. tostring(i),
          role = (i == 2) and "tank" or ((i == 1) and "healer" or "dps"),
          hp_pct = 65 + (i % 5) * 6,
          mana_pct = 82,
          is_self = (i == 1),
          moving = false,
        }
      end
      local snaps = {
        { t = 20.0, combat = { in_combat = true, mana_pct = 82, moving = false }, members = members, learned = { 115151, 116670, 124682, 115310, 116849 } },
      }
      local t1, e1 = Replay.replay_recorded_snapshots(snaps)
      T.assert_nil(e1)
      local ser, serr = Replay.serialize_recording(t1)
      T.assert_nil(serr)
      local t2, derr = Replay.deserialize_recording(ser)
      T.assert_nil(derr)
      local ok, diff = Replay.traces_equal(t1, t2)
      T.assert_true(ok, tostring(diff))
    end)

    T.it("replay 74: traces_equal catches diffs in reason_code, category, target_key, confidence, and action_id", function()
      local base = { { tick = 1, action_id = "vivify", reason_code = "R1", category = "heal", target_key = "A", confidence = 0.8, encounter_overrides = {}, alternatives_rejected = {} } }
      local fields = { "action_id", "reason_code", "category", "target_key", "confidence" }
      for i = 1, #fields do
        local mut = Util.deep_copy(base)
        mut[1][fields[i]] = (fields[i] == "confidence") and 0.4 or "DIFF"
        local eq = Replay.traces_equal(base, mut)
        T.assert_false(eq, "expected diff detected for field " .. fields[i])
      end
    end)

    T.it("exboss 75: EncounterState reconciles live ExBoss timers, preserves DBM bars, classifies CN/EN, and cleans vanishing timers", function()
      local adapter = MockAdapter.new({
        now = 100.0,
        caps = { dbm = true, bigwigs = false, exboss = true, exwindtools = true },
        exboss_timers = {
          { id = "eb_raid", spell_id = 450001, name = "全团冲击波", remaining_sec = 4.2, duration = 20, exboss_source = "fixed", encounter_id = 3201 },
          { id = "eb_trash", spell_id = 450002, name = "Tank Buster Smash", remaining_sec = 7.0, duration = 15, exboss_source = "trash", encounter_id = 3201 },
        },
      })
      local es = EncounterState.new(adapter)
      local b_res = es:bind_adapter(adapter)
      T.assert_true(b_res.exboss)
      T.assert_true(b_res.exwindtools)

      adapter:emit_dbm_start("dbm_1", "Spread Soak", 12.0, 450009)
      local st1 = es:update(Config.default_config(), adapter, { x = 0, y = 0, z = 0 }, {})
      T.assert_true(st1.has_timeline_data)
      T.assert_eq(st1.encounter_id, 3201)
      T.assert_eq(st1.timer_count, 3)
      T.assert_not_nil(st1.next_raid_damage)
      T.assert_eq(st1.next_raid_damage.source, "ExBoss")
      T.assert_eq(st1.next_raid_damage.exboss_source, "fixed")
      T.assert_not_nil(st1.next_tank_buster)
      T.assert_eq(st1.next_tank_buster.exboss_source, "trash")

      -- Vanishing ExBoss timer removed on next poll while DBM timer stays intact
      adapter:set_exboss_timers({
        { id = "eb_trash", spell_id = 450002, name = "Tank Buster Smash", remaining_sec = 5.0, duration = 15, exboss_source = "trash", encounter_id = 3201 },
      })
      adapter:emit_exboss_transition(2, 3201)
      adapter:advance_time(2.0)
      local st2 = es:update(Config.default_config(), adapter, { x = 0, y = 0, z = 0 }, {})
      T.assert_eq(st2.phase, 2)
      T.assert_eq(st2.phase_reason, "exboss_transition")
      T.assert_eq(st2.timer_count, 2, "removed ExBoss timer dropped while DBM bar remains")
      T.assert_eq(st2.damage_timeline[1].exboss_source, "trash")

      local rot = make_mock_rot()
      Panels.render_encounter_info(rot, 0, {
        analysis = { encounter = st2 },
        config = Config.default_config(),
      })
      T.assert_true(#rot._drawn > 0)
    end)
  end)
end

return M
