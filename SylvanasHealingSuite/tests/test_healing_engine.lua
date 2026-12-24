--[[ SylvanasHealingSuite — tests/test_healing_engine.lua
     Comprehensive tests for all 8 engine/* layers:
     CombatState, GroupState, EncounterState, HealthAnalysis, ManaModel,
     CooldownAnalysis, PredictionEngine, and RecommendationEngine.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local T = require("tests/test_framework")
local MockAdapter = require("tests/mock_adapter")
local Config = require("core/config")
local CombatState = require("engine/combat_state")
local GroupState = require("engine/group_state")
local EncounterState = require("engine/encounter_state")
local HealthAnalysis = require("engine/health_analysis")
local ManaModel = require("engine/mana_model")
local CooldownAnalysis = require("engine/cooldown_analysis")
local PredictionEngine = require("engine/prediction_engine")
local RecommendationEngine = require("engine/recommendation_engine")

local M = {}

local function count_keys(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

function M.run()
  T.describe("Healing Engine Layers (8 modules)", function()
    -- CombatState (1-4)
    T.it("combat_state: normalizes ms and sec aura expiration times and preserves empty buffs", function()
      local me = MockAdapter.make_unit({
        name = "Healer",
        pos = { x = 0, y = 0, z = 0 },
        buffs = {
          { spell_id = 101, name = "MsAura", expire_time = 115000, duration = 20000 },
          { spell_id = 102, name = "SecAura", expire_time = 112.0, duration = 15.0 },
        },
        debuffs = {},
        auras = {
          { spell_id = 999, name = "ShouldNotLeak", is_debuff = true, remaining = 10 },
        },
      })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = { me } })
      local cs = CombatState.new(adapter)
      local st = cs:capture(Config.default_config(), adapter)
      T.assert_near(st.buffs[101].remaining, 15.0, 0.05, "ms expire_time normalized")
      T.assert_near(st.buffs[101].duration, 20.0, 0.05, "ms duration normalized")
      T.assert_near(st.buffs[102].remaining, 12.0, 0.05, "sec expire_time preserved")
      T.assert_nil(st.debuffs[999], "empty get_debuffs must NOT fall back to get_auras")
    end)

    T.it("combat_state: talent cache preserves false, honors TTL, caps at 16, resets on backward clock", function()
      local adapter = MockAdapter.new({ now = 50.0 })
      local cs = CombatState.new(adapter)
      cs:set_talent_cache("t_false", false, 5.0, 50.0)
      local v, hit = cs:get_talent_cache("t_false", 51.0)
      T.assert_true(hit, "false must be a cache hit")
      T.assert_false(v, "false value preserved")
      local _, hit_exp = cs:get_talent_cache("t_false", 56.0)
      T.assert_false(hit_exp, "expired after TTL")

      cs:set_talent_cache("t_back", true, 10.0, 50.0)
      local _, hit_back = cs:get_talent_cache("t_back", 40.0)
      T.assert_false(hit_back, "backward clock invalidates entry")

      for i = 1, 30 do
        cs:set_talent_cache("k" .. tostring(i), i, 60.0, 50.0)
      end
      T.assert_eq(cs:talent_cache_count(), 16, "hard cap <= 16")
      T.assert_eq(count_keys(cs._talent_cache), 16)
    end)

    T.it("combat_state: cast callbacks delegate to spec hooks and isolate hook errors", function()
      local me = MockAdapter.make_unit({ name = "Me", in_combat = true })
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = { me } })
      local cs = CombatState.new(adapter)
      cs:capture(Config.default_config(), adapter)
      local seen = nil
      cs:set_spec_hooks({
        on_spell_cast = function(sid, caster, target)
          seen = { sid, caster, target }
          error("hook crash")
        end,
      })
      local ok, err = cs:on_spell_cast(115151, me, me)
      T.assert_false(ok)
      T.assert_not_nil(err)
      T.assert_eq(seen[1], 115151)
      T.assert_eq(cs:get_state().last_cast.spell_id, 115151)
    end)

    T.it("combat_state: combat transitions reset pull uptime and invalidate equipped item cache on OOC", function()
      local me = MockAdapter.make_unit({ name = "Me", in_combat = true, trinket1 = 1001 })
      local boss = MockAdapter.make_unit({ name = "Boss", hostile = true, in_combat = true, pos = { x = 3, y = 0, z = 0 } })
      me._target = boss
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = { me, boss } })
      local cs = CombatState.new(adapter)
      cs:capture(Config.default_config(), adapter, { boss })
      adapter:set_time(12.0)
      local st = cs:capture(Config.default_config(), adapter, { boss })
      T.assert_true(st.in_melee_range)
      T.assert_near(st.combat_elapsed_sec, 2.0, 0.01)
      T.assert_near(st.melee_uptime, 1.0, 0.01)
      T.assert_eq(st.equipped_items[13], 1001)

      -- Leave combat and change trinket -> cache invalidated
      me._in_combat = false
      me._trinket1 = 2002
      adapter:set_time(13.0)
      local st_ooc = cs:capture(Config.default_config(), adapter, {})
      T.assert_eq(st_ooc.equipped_items[13], 2002, "equipped cache invalidated on OOC")
      T.assert_near(st_ooc.last_pull_melee_uptime, 1.0, 0.01)
    end)

    -- GroupState (5-10)
    T.it("group_state: scans 5p, 20p, and 40p rosters with virtual subgroup_source when absent", function()
      for _, sz in ipairs({ 5, 20, 40 }) do
        local members, me = MockAdapter.make_group(sz, { in_combat = true, hp_pct = 85 })
        local adapter = MockAdapter.new({ now = 10.0, player = me, objects = members })
        local gs = GroupState.new(adapter)
        local r = gs:scan(Config.default_config(), nil, adapter)
        T.assert_eq(r.size, sz)
        T.assert_eq(r.alive_count, sz)
        T.assert_eq(r.subgroup_source, "virtual_index")
        T.assert_false(r.has_native_subgroups)
        T.assert_eq(r.connection_source, "inferred_from_visibility")
        T.assert_false(r.has_native_connection)
        T.assert_false(r.has_incoming_heals)
        T.assert_false(r.has_heal_absorbs)
      end
    end)

    T.it("group_state: uses native subgroup_source and native is_connected when unit methods exist", function()
      local members, me = MockAdapter.make_group(10, {
        in_combat = true,
        native_subgroups = true,
        native_connected = true,
      })
      members[2]._subgroup = 7
      members[3]._connected = false
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = members })
      local gs = GroupState.new(adapter)
      local r = gs:scan(Config.default_config(), nil, adapter)
      T.assert_eq(r.subgroup_source, "native")
      T.assert_true(r.has_native_subgroups)
      T.assert_eq(r.connection_source, "native")
      T.assert_true(r.has_native_connection)
      T.assert_eq(r.disconnected_count, 1)
      T.assert_eq(#r.subgroups[7], 1)
    end)

    T.it("group_state: infers disconnect only after disconnectGraceSec elapses", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      members[2]._visible = false
      local cfg = Config.default_config()
      cfg.runtime.disconnectGraceSec = 10.0
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local gs = GroupState.new(adapter)
      local r1 = gs:scan(cfg, nil, adapter)
      T.assert_eq(r1.disconnected_count, 0, "within grace period")
      adapter:set_time(109.9)
      T.assert_eq(gs:scan(cfg, nil, adapter).disconnected_count, 0)
      adapter:set_time(110.5)
      local r3 = gs:scan(cfg, nil, adapter)
      T.assert_eq(r3.disconnected_count, 1, "marked disconnected after grace period")
    end)

    T.it("group_state: handles dead, ghost, feign death, OOR, and OOS/LOS correctly", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      members[2]._dead = true; members[2]._hp = 0
      members[3]._ghost = true; members[3]._hp = 0
      members[4]._feigning = true
      members[5]._pos = { x = 55, y = 0, z = 0 } -- OOR (>40y)
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = members, los = false })
      local gs = GroupState.new(adapter)
      local r = gs:scan(Config.default_config(), nil, adapter)
      T.assert_eq(r.dead_count, 2, "dead + ghost")
      T.assert_eq(r.alive_count, 3, "self + feign + OOR")
      T.assert_true(r.members[4].feigning)
      T.assert_false(r.members[5].in_range)
      T.assert_eq(r.out_of_range_count, 1)
      T.assert_false(r.members[4].in_los, "LOS false propagated for in-range non-self")
      T.assert_true(r.members[1].in_los, "self is always in LOS")
    end)

    T.it("group_state: deduplicates duplicate names and detects membership hash churn", function()
      local m1 = MockAdapter.make_unit({ name = "Self", role = "healer" })
      local m2 = MockAdapter.make_unit({ name = "Dup", role = "dps" })
      local m3 = MockAdapter.make_unit({ name = "Dup", role = "tank" })
      local adapter = MockAdapter.new({ now = 10.0, player = m1, objects = { m1, m2, m3 } })
      local gs = GroupState.new(adapter)
      local r1 = gs:scan(Config.default_config(), nil, adapter)
      T.assert_eq(r1.size, 3)
      T.assert_true(count_keys(r1.by_key) == 3, "duplicate names get unique keys")
      T.assert_false(r1.membership_changed, "first scan has no previous hash")

      local r2 = gs:scan(Config.default_config(), nil, adapter)
      T.assert_false(r2.membership_changed, "stable roster unchanged")

      m3._name = "Renamed"
      local r3 = gs:scan(Config.default_config(), nil, adapter)
      T.assert_true(r3.membership_changed, "name change churns hash")
    end)

    T.it("group_state: caps _missing_since cache <= 64 under sustained churn", function()
      local adapter = MockAdapter.new({ now = 1.0 })
      local gs = GroupState.new(adapter)
      local me = MockAdapter.make_unit({ name = "Me", role = "healer" })
      adapter:set_player(me)
      for i = 1, 100 do
        adapter:set_time(i)
        local u = MockAdapter.make_unit({ name = "Ghost_" .. tostring(i), visible = false })
        adapter:set_objects({ me, u })
        gs:scan(Config.default_config(), nil, adapter)
        T.assert_true(count_keys(gs._missing_since) <= 64, "_missing_since must remain <= 64")
      end
    end)

    -- EncounterState (11-14)
    T.it("encounter_state: ingests BigWigs/DBM timers, cancels, messages, and classifies plain keywords", function()
      local adapter = MockAdapter.new({ now = 100.0, caps = { dbm = true, bigwigs = true } })
      local es = EncounterState.new(adapter)
      es:bind_adapter(adapter)
      adapter:emit_bw_bar("455001", "Void Nova", 12.0)
      adapter:emit_dbm_start("slam_1", "Tank Slam", 6.0, 455002)
      adapter:emit_bw_message("0", "Phase 2 Begins")
      local st = es:update(Config.default_config(), adapter, { x = 0, y = 0, z = 0 }, {})
      T.assert_eq(st.phase, 2)
      T.assert_eq(st.timer_count, 2)
      T.assert_true(st.has_timeline_data)
      T.assert_eq(st.next_tank_buster.name, "Tank Slam")
      T.assert_eq(st.next_raid_damage.name, "Void Nova")

      adapter:emit_bw_stop("Void Nova")
      local st2 = es:update(Config.default_config(), adapter, { x = 0, y = 0, z = 0 }, {})
      T.assert_eq(st2.timer_count, 1)
      T.assert_nil(st2.next_raid_damage)
    end)

    T.it("encounter_state: plain keyword classification avoids regex alternation traps", function()
      local c1, s1 = EncounterState.classify_text("Enrage Timer")
      T.assert_eq(c1, "enrage"); T.assert_eq(s1, "critical")
      local c2 = EncounterState.classify_text("Tank|Fake") -- literal pipe treated safely
      T.assert_eq(c2, "tank_buster")
      local c3, s3 = EncounterState.classify_text("Magic Dispel Wave")
      -- contains "wave" (raid_damage) checked before dispel
      T.assert_eq(c3, "raid_damage"); T.assert_eq(s3, "high")
      local c4 = EncounterState.classify_text("Poison Cleanse")
      T.assert_eq(c4, "dispel")
      local c5 = EncounterState.classify_text("Unrecognized Ability")
      T.assert_eq(c5, "unknown")
    end)

    T.it("encounter_state: expires stale timers, handles backward clock jumps, emits ZERO fabricated events", function()
      local adapter = MockAdapter.new({ now = 100.0 })
      local es = EncounterState.new(adapter)
      local empty = es:update(Config.default_config(), adapter, { x = 0, y = 0, z = 0 }, {})
      T.assert_false(empty.has_timeline_data)
      T.assert_eq(#empty.damage_timeline, 0)
      T.assert_nil(empty.next_raid_damage)
      T.assert_nil(empty.next_tank_buster)

      es:on_timer_start("BigWigs", "short", 1, 5.0, "Raid Pulse")
      adapter:set_time(106.0)
      local after = es:update(Config.default_config(), adapter, nil, {})
      T.assert_eq(after.timer_count, 0, "stale timer expired")
      T.assert_false(after.has_timeline_data)

      -- Small backward jitter preserves remaining ETA; large jump (>60s) purges
      es:on_timer_start("BigWigs", "jit", 2, 10.0, "Tank Crush")
      adapter:set_time(101.0) -- -5s jitter
      local st_j = es:update(Config.default_config(), adapter, nil, {})
      T.assert_eq(st_j.timer_count, 1)
      T.assert_near(st_j.timers[1].eta_sec, 10.0, 0.05)
      adapter:set_time(10.0) -- >60s jump
      local st_p = es:update(Config.default_config(), adapter, nil, {})
      T.assert_eq(st_p.timer_count, 0, "large backward jump purges timers")
    end)

    T.it("encounter_state: [BUG-03] register_encounter should support multiple encounters without overwriting", function()
      local adapter = MockAdapter.new({ now = 10.0 })
      local es = EncounterState.new(adapter)
      es:register_encounter({ encounter_id = "enc_a", name = "Boss A", spell_categories = { [100] = { category = "raid_damage", severity = "critical" } } })
      es:register_encounter({ encounter_id = "enc_b", name = "Boss B", spell_categories = {} })
      es:on_timer_start("BigWigs", "t1", 100, 10.0, "Unnamed Ability")
      local st = es:update(Config.default_config(), adapter, nil, {})
      T.assert_eq(st.timers[1].category, "raid_damage", "encounter_state:register_encounter overwrites single _encounter_def")
    end)

    -- HealthAnalysis (15-17)
    T.it("health_analysis: computes EHP, role-weighted deficit, median, and subgroup summaries", function()
      local members, me = MockAdapter.make_group(10, { in_combat = true })
      members[2]._hp = 500000; members[2]._shield = 200000 -- tank 50% HP, 70% EHP
      members[3]._hp = 200000 -- 20%
      members[4]._hp = 1000000
      for i = 5, 10 do members[i]._hp = 800000 end
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = members })
      adapter:set_incoming_damage(members[2], 100000, 60000, 40000)
      local gs = GroupState.new(adapter)
      local roster = gs:scan(Config.default_config(), nil, adapter)
      local ha = HealthAnalysis.new()
      local h = ha:analyze(roster, nil, nil, Config.default_config())
      T.assert_eq(h.alive_count, 10)
      T.assert_eq(h.min_hp_pct, 20)
      T.assert_near(h.median_hp_pct, 80, 0.01)
      T.assert_true(h.weighted_deficit > 0)
      T.assert_eq(h.tank_survivability.has_tank, true)
      T.assert_near(h.tank_survivability.effective_hp, 600000, 1, "500k + 200k shield - 100k inc = 600k")
      T.assert_eq(h.incoming_damage.data_source, "health_prediction")
      T.assert_eq(h.healing_efficiency.measurement_mode, "observed_delta_estimated")
      T.assert_false(h.healing_efficiency.exact_combat_log)
    end)

    T.it("health_analysis: ranks dispel queue prioritizing tank + magic + low HP + in-range", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      members[2]._hp = 400000 -- tank 40%
      members[2]._debuffs = { { spell_id = 11, name = "TankMagic", type = "MAGIC", remaining = 3.0 } }
      members[3]._hp = 900000 -- dps 90%
      members[3]._debuffs = { { spell_id = 12, name = "DpsPoison", type = "POISON", remaining = 10.0 } }
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = members })
      local spec = { id = "disp", dispel_capabilities = { magic = true, poison = true } }
      local gs = GroupState.new(adapter)
      local roster = gs:scan(Config.default_config(), spec, adapter)
      local ha = HealthAnalysis.new()
      local h = ha:analyze(roster, nil, nil, Config.default_config())
      T.assert_eq(#h.dispel_queue, 2)
      T.assert_eq(h.dispel_queue[1].spell_id, 11, "tank magic expiring low HP first")
      T.assert_true(h.dispel_queue[1].priority > h.dispel_queue[2].priority)
    end)

    T.it("health_analysis: bounds _hp_trends <= 64 and tracks observed-delta efficiency", function()
      local ha = HealthAnalysis.new()
      local members, me = MockAdapter.make_group(2, { in_combat = true })
      for i = 1, 100 do
        members[2]._name = "Churn_" .. tostring(i)
        local adapter = MockAdapter.new({ now = i * 0.5, player = me, objects = members })
        local roster = GroupState.new(adapter):scan(Config.default_config(), nil, adapter)
        ha:analyze(roster, { now = i * 0.5 }, nil, Config.default_config())
        T.assert_true(ha:trend_count() <= 64)
        T.assert_true(count_keys(ha._hp_trends) <= 64)
      end
      -- Observed delta after recent cast
      local m, p = MockAdapter.make_group(2, { in_combat = true })
      m[2]._hp = 500000
      local a = MockAdapter.new({ now = 200.0, player = p, objects = m })
      local gs = GroupState.new(a)
      ha:analyze(gs:scan(Config.default_config(), nil, a), { now = 200.0, last_cast = { at = 199.5, target = m[2] } }, nil, Config.default_config())
      m[2]._hp = 700000
      a:set_time(201.0)
      local h2 = ha:analyze(gs:scan(Config.default_config(), nil, a), { now = 201.0, last_cast = { at = 200.5, target = m[2] } }, nil, Config.default_config())
      T.assert_true(h2.healing_efficiency.observed_effective_hp >= 200000)
    end)

    -- ManaModel (18-20)
    T.it("mana_model: reports unknown sustainability when samples insufficient, then computes burn & OOM ETA", function()
      local mm = ManaModel.new()
      local cfg = Config.default_config()
      local r0 = mm:update({ now = 1.0, mana = 100000, max_mana = 100000, in_combat = true }, cfg, nil, nil, 60)
      T.assert_eq(r0.sustainable, "unknown")
      T.assert_nil(r0.time_to_oom_sec)
      T.assert_true(r0.mana_burn_uncertainty >= 0.90)

      -- Burn 2000 mana/sec across 5s
      for i = 1, 5 do
        mm:update({ now = 1.0 + i, mana = 100000 - i * 2000, max_mana = 100000, in_combat = true }, cfg, nil, nil, 60)
      end
      local r = mm:update({ now = 7.0, mana = 88000, max_mana = 100000, in_combat = true }, cfg, nil, nil, 60)
      T.assert_near(r.net_mana_per_sec, 2000, 1.0)
      T.assert_near(r.time_to_oom_sec, 44.0, 0.1)
      T.assert_eq(r.sustainable, false, "will hit 0 before 60s ends")
      T.assert_true(r.projections[30].projected_mana < r.projections[10].projected_mana)
    end)

    T.it("mana_model: applies spec regen_potential hook, cost_discount, and resets on combat entry", function()
      local mm = ManaModel.new()
      local spec = {
        mana_model_hooks = {
          regen_potential = function() return { mana = 20000, label = "TestTea" } end,
          cost_discount_pct = function() return 0.5 end,
        },
      }
      local cfg = Config.default_config()
      for i = 0, 4 do
        mm:update({ now = 10 + i, mana = 80000 - i * 2000, max_mana = 100000, in_combat = true }, cfg, spec, nil, 60)
      end
      local r = mm:update({ now = 15, mana = 70000, max_mana = 100000, in_combat = true }, cfg, spec, nil, 60)
      T.assert_near(r.regen_potential_mana, 20000, 1)
      T.assert_near(r.net_mana_per_sec, 1000, 1, "50% cost discount halves 2000/s burn")
      T.assert_near(r.time_to_oom_sec, 90.0, 0.2, "(70k + 20k) / 1k = 90s")
      -- Combat re-entry resets samples
      mm:on_combat_change(false, 20)
      local r2 = mm:update({ now = 25, mana = 100000, max_mana = 100000, in_combat = true }, cfg, spec, nil, 60)
      T.assert_eq(r2.sample_count, 1)
      T.assert_eq(r2.sustainable, "unknown")
    end)

    T.it("mana_model: [BUG-04] rolling 20s window holds full 20s of 50ms ticks (MAX_SAMPLES >= 400)", function()
      local mm = ManaModel.new()
      local cfg = Config.default_config()
      cfg.prediction.manaWindowSec = 20.0
      local t = 0
      for i = 1, 420 do
        t = i * 0.05 -- 20Hz / 50ms analysisIntervalMs
        mm:update({ now = t, mana = math.max(1000, 100000 - i * 100), max_mana = 100000, in_combat = true }, cfg, nil, nil, 120)
      end
      local r = mm:update({ now = t + 0.05, mana = 50000, max_mana = 100000, in_combat = true }, cfg, nil, nil, 120)
      T.assert_true(r.window_span_sec >= 19.0,
        string.format("mana_model MAX_SAMPLES=120 only covers %.1fs of 20.0s window at 50ms ticks", r.window_span_sec))
    end)

    -- CooldownAnalysis (21-22)
    T.it("cooldown_analysis: tracks readiness, charges, usage, drift, and timeline alignment", function()
      local adapter = MockAdapter.new({ now = 10.0, learned = { [115310] = true, [115151] = true } })
      adapter:set_cooldown(115310, 0)
      adapter:set_charges(115151, 2, 2)
      local spec = {
        id = "cd_test",
        watched_cooldowns = {
          { id = 115310, name = "Revival", category = "raid" },
          { id = 115151, name = "Renewing Mist", category = "healing" },
        },
      }
      local enc = { damage_timeline = { { name = "Raid Nova", category = "raid_damage", severity = "high", eta_sec = 5.0 } } }
      local ca = CooldownAnalysis.new()
      local r1 = ca:evaluate({ now = 10.0, in_combat = true }, enc, spec, Config.default_config(), adapter)
      T.assert_eq(r1.available_count, 2)
      T.assert_true(r1.by_id[115310].should_hold, "hold ready raid CD for 5s event")
      T.assert_true(r1.by_id[115310].ready_before_event)

      adapter:set_cooldown(115310, 170)
      adapter:set_charges(115151, 1, 2)
      local r2 = ca:evaluate({ now = 16.0, in_combat = true }, enc, spec, Config.default_config(), adapter)
      T.assert_eq(r2.by_id[115310].times_used, 1)
      T.assert_eq(r2.by_id[115151].times_used, 1)
      T.assert_true(r2.by_id[115310].utilization_pct > 0)
      T.assert_false(r2.by_id[115310].ready_before_event)
    end)

    T.it("cooldown_analysis: resets caches on spec swap and backward clock jump", function()
      local adapter = MockAdapter.new({ now = 20.0, learned = { [100] = true } })
      local ca = CooldownAnalysis.new()
      local s1 = { id = "s1", watched_cooldowns = { { id = 100, name = "A", category = "raid" } } }
      local s2 = { id = "s2", watched_cooldowns = { { id = 200, name = "B", category = "raid" } } }
      T.assert_eq(ca:evaluate({ now = 20.0, in_combat = true }, nil, s1, Config.default_config(), adapter).learned_count, 1)
      local r2 = ca:evaluate({ now = 10.0, in_combat = true }, nil, s2, Config.default_config(), adapter)
      T.assert_eq(r2.learned_count, 0)
      T.assert_not_nil(r2.by_id[200])
      T.assert_nil(r2.by_id[100])
    end)

    -- PredictionEngine (23-25)
    T.it("prediction_engine: uncertainty increases monotonically across 1/3/5/10/30s horizons", function()
      local pe = PredictionEngine.new()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 75 })
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = members })
      local roster = GroupState.new(adapter):scan(Config.default_config(), nil, adapter)
      local health = HealthAnalysis.new():analyze(roster, nil, nil, Config.default_config())
      local pred = pe:predict(roster, health, nil, nil, Config.default_config())
      local hs = { 1, 3, 5, 10, 30 }
      for i = 2, #hs do
        local prev = pred.by_horizon[hs[i - 1]]
        local cur = pred.by_horizon[hs[i]]
        T.assert_true(cur.uncertainty > prev.uncertainty,
          string.format("uncertainty(%ds)=%s must exceed (%ds)=%s", hs[i], cur.uncertainty, hs[i - 1], prev.uncertainty))
        T.assert_true(cur.confidence <= prev.confidence)
      end
    end)

    T.it("prediction_engine: reports honest unknown_factors and never claims high confidence with missing data", function()
      local pe = PredictionEngine.new()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 80 })
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = members })
      adapter:degrade("health_prediction")
      local roster = GroupState.new(adapter):scan(Config.default_config(), nil, adapter)
      local health = HealthAnalysis.new():analyze(roster, nil, nil, Config.default_config())
      local pred = pe:predict(roster, health, nil, nil, Config.default_config())
      local seen = {}
      for i = 1, #pred.unknown_factors do seen[pred.unknown_factors[i]] = true end
      T.assert_true(seen["missing_other_healer_incoming_heals"])
      T.assert_true(seen["heal_absorbs_unavailable"])
      T.assert_true(seen["health_prediction_unavailable"])
      T.assert_true(seen["insufficient_trend_samples"])
      T.assert_true(seen["no_encounter_timers"])
      T.assert_true(seen["insufficient_mana_samples"])
      T.assert_true(seen["long_horizon_extrapolation"])
      T.assert_true(pred.primary.confidence < 0.60, "low confidence when data missing")
      T.assert_true(pred.primary.low_confidence_warning or pred.by_horizon[30].low_confidence_warning)
    end)

    T.it("prediction_engine: avoids double-counting trend + incoming damage and computes lowest_member_survival_sec", function()
      local pe = PredictionEngine.new()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      members[2]._hp = 500000; members[2]._max_hp = 1000000
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = members })
      adapter:set_incoming_damage(members[2], 300000, 300000, 0) -- 100k/s -> 5s survival
      local roster = GroupState.new(adapter):scan(Config.default_config(), nil, adapter)
      local health = HealthAnalysis.new():analyze(roster, nil, nil, Config.default_config())
      health.trends[roster.members[2].key].hp_per_sec = -100000
      health.trends[roster.members[2].key].pct_per_sec = -10
      health.group_pct_per_sec = -5
      local pred = pe:predict(roster, health, nil, nil, Config.default_config())
      local p3 = pred.by_horizon[3]
      T.assert_near(p3.lowest_member_survival_sec, 5.0, 0.1)
      T.assert_true(p3.has_survival_estimate)
      -- Should take min(-15%, -6%) = -15%, NOT -21%
      T.assert_true(p3.projected_group_hp_pct >= health.mean_hp_pct - 15.5, "must not double-count trend and incoming damage")
    end)

    -- RecommendationEngine (26-28)
    T.it("recommendation_engine: hard-enforces manual_control=true and blocks dead player / empty roster / no spec", function()
      local re = RecommendationEngine.new()
      local no_spec = re:synthesize({ combat = { dead = false }, group = { size = 1, alive_count = 1 } })
      T.assert_eq(no_spec.reason_code, "NO_ACTIVE_SPEC")
      T.assert_true(no_spec.manual_control)

      local spec = {
        recommend = function()
          return { action_id = "bad", spell_id = 1, manual_control = false, confidence = 0.99 }
        end,
      }
      local dead = re:synthesize({ active_spec = spec, combat = { dead = true }, group = { size = 1, alive_count = 1 } })
      T.assert_eq(dead.reason_code, "PLAYER_DEAD")
      T.assert_true(dead.manual_control)

      local empty = re:synthesize({ active_spec = spec, combat = { dead = false }, group = { size = 0, alive_count = 0 } })
      T.assert_eq(empty.reason_code, "NO_VALID_TARGET")
      T.assert_true(empty.manual_control)

      local ok_rec = re:synthesize({ active_spec = spec, combat = { dead = false }, group = { size = 1, alive_count = 1 } })
      T.assert_true(ok_rec.manual_control, "engine must override spec manual_control=false")
      T.assert_true(ok_rec.ranked[1].manual_control)
    end)

    T.it("recommendation_engine: isolates spec errors and surfaces encounter override notes", function()
      local re = RecommendationEngine.new()
      local throwing_spec = { recommend = function() error("spec boom") end }
      local r_err = re:synthesize({ active_spec = throwing_spec, combat = { dead = false }, group = { size = 1, alive_count = 1 } })
      T.assert_eq(r_err.reason_code, "SPEC_ERROR")
      T.assert_true(r_err.manual_control)

      local spec = {
        recommend = function()
          return {
            { action_id = "raid_heal", spell_id = 10, category = "raid", score = 50 },
            { action_id = "filler", spell_id = 20, category = "healing", score = 60 },
          }
        end,
      }
      local enc = { next_raid_damage = { name = "Nova", eta_sec = 2.0 } }
      local r_ov = re:synthesize({ active_spec = spec, encounter = enc, combat = { dead = false }, group = { size = 5, alive_count = 5 } })
      T.assert_eq(r_ov.action_id, "raid_heal", "+25 imminent raid boost lifts 50 -> 75 over 60")
      T.assert_eq(r_ov.encounter_overrides[1], "raid_damage_imminent:Nova")
    end)

    T.it("recommendation_engine: deterministic tie-breaking and filters dead/disconnected/OOR targets", function()
      local re = RecommendationEngine.new()
      local dead_m = { unit = {}, key = "D", name = "Dead", dead = true, connected = true, in_range = true, dist = 5 }
      local dc_m = { unit = {}, key = "C", name = "DC", dead = false, connected = false, in_range = true, dist = 5 }
      local oor_m = { unit = {}, key = "O", name = "OOR", dead = false, connected = true, in_range = false, dist = 55 }
      local ok_a = { unit = {}, key = "A", name = "A", dead = false, connected = true, in_range = true, dist = 5 }
      local ok_b = { unit = {}, key = "B", name = "B", dead = false, connected = true, in_range = true, dist = 5 }
      local group = { size = 5, alive_count = 4, members = { dead_m, dc_m, oor_m, ok_b, ok_a }, by_key = { D = dead_m, C = dc_m, O = oor_m, A = ok_a, B = ok_b } }

      local spec = {
        recommend = function()
          return {
            { action_id = "heal", spell_id = 1, target = dead_m.unit, score = 100 },
            { action_id = "heal", spell_id = 1, target = dc_m.unit, score = 99 },
            { action_id = "heal", spell_id = 1, target = oor_m.unit, score = 98 },
            { action_id = "heal", spell_id = 1, target = ok_b.unit, score = 50 },
            { action_id = "heal", spell_id = 1, target = ok_a.unit, score = 50 },
          }
        end,
      }
      local r = re:synthesize({ active_spec = spec, combat = { dead = false }, group = group })
      T.assert_eq(r.target_key, "A", "alphabetical tie-breaker selects A over B")
      T.assert_true(#r.alternatives_rejected >= 4)

      -- If only OOR candidate exists, returns OUT_OF_RANGE honestly
      local oor_only = { recommend = function() return { action_id = "heal", spell_id = 1, target = oor_m.unit, score = 80 } end }
      local r_oor = re:synthesize({ active_spec = oor_only, combat = { dead = false }, group = group })
      T.assert_eq(r_oor.reason_code, "OUT_OF_RANGE")
    end)
  end)
end

return M
