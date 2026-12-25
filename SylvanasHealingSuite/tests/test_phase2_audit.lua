--[[ SylvanasHealingSuite — tests/test_phase2_audit.lua
     Phase 2 Stage C reproducible regression suite verifying [P2-BUG-01]
     through [P2-BUG-13] across GroupState, RecommendationEngine, Mistweaver
     SimC 12.1.7/12.2.0 mechanics, EncounterState, DrawEngine/RuntimeManager
     lifecycle cleanup, Replay parity, 7-status APICapabilities, and
     CombatState talent-cache delegation.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local T = require("tests/test_framework")
local MockAdapter = require("tests/mock_adapter")
local Config = require("core/config")
local APICapabilities = require("core/api_capabilities")
local APIAdapter = require("core/api_adapter")
local RuntimeManager = require("core/runtime_manager")
local CombatState = require("engine/combat_state")
local GroupState = require("engine/group_state")
local EncounterState = require("engine/encounter_state")
local RecommendationEngine = require("engine/recommendation_engine")
local EncounterBridge = require("drawing/encounter_bridge")
local DrawEngine = require("drawing/draw_engine")
local Replay = require("telemetry/replay")
local Panels = require("ui/panels")
local Spells = require("specs/monk/spells_mistweaver")
local Mistweaver = require("specs/monk/mistweaver")

local M = {}

local function base_mw_learned()
  return {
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
  }
end

local function make_mw_ctx(opts)
  opts = opts or {}
  local members, me = MockAdapter.make_group(opts.size or 5, {
    in_combat = true,
    hp_pct = opts.hp_pct or 100,
  })
  if opts.mana_pct ~= nil then
    local mx = me._max_powers[0] or 100000
    me._powers[0] = mx * (opts.mana_pct * 0.01)
  end
  if opts.moving == true then
    me._moving = true
    function me:is_moving() return self._moving == true end
  end
  if opts.buffs then
    me._buffs = opts.buffs
  end
  if opts.member_setup then
    opts.member_setup(members, me)
  end
  local objs = {}
  for i = 1, #members do objs[#objs + 1] = members[i] end
  if opts.enemies then
    for i = 1, #opts.enemies do objs[#objs + 1] = opts.enemies[i] end
  end
  local adapter = MockAdapter.new({
    now = opts.now or 100.0,
    player = me,
    objects = objs,
    learned = opts.learned or base_mw_learned(),
  })
  local cfg = Config.default_config()
  local cs = CombatState.new(adapter)
  local gs = GroupState.new(adapter)
  local desc = Mistweaver.build_descriptor(adapter)
  local combat = cs:capture(cfg, adapter, opts.enemies)
  local roster = gs:scan(cfg, desc, adapter, cs)
  return {
    adapter = adapter,
    combat_state = cs,
    combat = combat,
    roster = roster,
    group_state = gs,
    cfg = cfg,
    now = opts.now or 100.0,
  }, members, me
end

local function make_mock_rot()
  local drawn = {}
  local dummy_win = {
    render_text = function(_font, _pos, _size, _col, txt)
      drawn[#drawn + 1] = tostring(txt)
    end,
    render_rect_filled = function() end,
    render_rect = function() end,
    get_window_size = function() return { x = 520, y = 600 } end,
  }
  return { window = dummy_win, _drawn = drawn }
end

function M.run()
  T.describe("Phase 2 Adversarial Audit Regression Suite ([P2-BUG-01]..[P2-BUG-13])", function()
    T.it("[P2-BUG-01] group_state: shrinking 40p -> 5p clears _hash_parts tail and tracks real membership", function()
      local members40, me = MockAdapter.make_group(40, { in_combat = true })
      local adapter = MockAdapter.new({ now = 10, player = me, objects = members40 })
      local gs = GroupState.new(adapter)
      local cfg = Config.default_config()
      local r40 = gs:scan(cfg, nil, adapter)
      T.assert_eq(r40.size, 40)
      local h40 = r40.last_membership_hash

      -- Shrink to 5 players; ensure departed keys cannot sort into 1..5
      local members5 = { me, members40[2], members40[3], members40[4], members40[5] }
      adapter._objects = members5
      adapter._now = 11
      local r5 = gs:scan(cfg, nil, adapter)
      T.assert_eq(r5.size, 5)
      T.assert_true(r5.membership_changed, "40 -> 5 must mark membership_changed")
      T.assert_true(r5.last_membership_hash ~= h40, "40p and 5p hashes must differ")
      T.assert_eq(#gs._hash_parts, 5, "_hash_parts tail must be cleared down to count=5")

      -- Fresh GroupState on identical 5p roster must yield identical hash
      local gs_fresh = GroupState.new(adapter)
      local r5_fresh = gs_fresh:scan(cfg, nil, adapter)
      T.assert_eq(r5.last_membership_hash, r5_fresh.last_membership_hash, "shrunk hash must match fresh 5p hash")
    end)

    T.it("[P2-BUG-02] recommendation_engine: preserves spec alternatives_rejected, mistweaver_diag, priority_tier, and warnings", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 80 })
      local adapter = MockAdapter.new({ now = 20, player = me, objects = members, learned = base_mw_learned() })
      local rm = RuntimeManager.new(adapter)
      adapter:set_cooldown(116680, 20)
      local rec = rm:tick_analysis(true)
      T.assert_not_nil(rec)
      T.assert_true(rec.manual_control)
      T.assert_true(type(rec.alternatives_rejected) == "table" and #rec.alternatives_rejected > 0,
        "Mistweaver rejected higher-priority spells must survive RecommendationEngine")
      T.assert_not_nil(rec.mistweaver_diag, "mistweaver_diag must be preserved")
      T.assert_not_nil(rec.priority_tier, "priority_tier must be preserved")
      T.assert_eq(rec.season_mode, "season2_live")
    end)

    T.it("[P2-BUG-03] recommendation_engine: reactive 0s emergencies stay high confidence while forecast holds clamp to pred_conf", function()
      local re = RecommendationEngine.new()
      local tank = { unit = {}, key = "T", name = "Tank", dead = false, connected = true, in_range = true, in_los = true, dist = 5 }
      local group = { size = 1, alive_count = 1, degraded = false, members = { tank }, by_key = { T = tank } }
      local low_pred = {
        primary_horizon = 5,
        horizons = { 5 },
        primary = { horizon_sec = 5, confidence = 0.30, uncertainty = 0.70, confidence_band = "very_low", unknown_factors = { "no_timers" } },
        by_horizon = { [5] = { confidence = 0.30, projected_group_hp_pct = 80, members_at_risk = 0 } },
      }

      local emerg_spec = {
        recommend = function()
          return { action_id = "life_cocoon", spell_id = 116849, category = "emergency", target = tank.unit, confidence = 0.96 }
        end,
      }
      local r_emerg = re:synthesize({ active_spec = emerg_spec, combat = { dead = false }, group = group, prediction = low_pred })
      T.assert_true(r_emerg.confidence >= 0.75, "0s reactive emergency must remain high confidence, got " .. tostring(r_emerg.confidence))

      local hold_spec = {
        recommend = function()
          return { action_id = "hold_cd", spell_id = 115310, category = "proactive", target = tank.unit, confidence = 0.90 }
        end,
      }
      local r_hold = re:synthesize({ active_spec = hold_spec, combat = { dead = false }, group = group, prediction = low_pred })
      T.assert_near(r_hold.confidence, 0.30, 1e-6, "forecast-driven recommendation must clamp strictly to pred_conf")
    end)

    T.it("[P2-BUG-04] mistweaver: Rushing Wind Kick replaces Rising Sun Kick in tft_options and rsk_ready", function()
      local l = base_mw_learned()
      l[Spells.TALENTS.RUSHING_WIND_KICK[1]] = true
      local enemy = MockAdapter.make_unit({ name = "Boss", hostile = true, in_combat = true, pos = { x = 5, y = 0, z = 0 } })
      local ctx = make_mw_ctx({ learned = l, hp_pct = 100, enemies = { enemy } })
      ctx.adapter:set_cooldown(Spells.SPELLS.RUSHING_WIND_KICK[1], 6)
      ctx.adapter:set_cooldown(Spells.SPELLS.RISING_SUN_KICK[1], 0)
      local diag = Mistweaver.analyze(ctx)
      T.assert_false(diag.fistweaving.rsk_ready, "rsk_ready must be false when RWK is talented")
      local saw_rsk, saw_rwk = false, false
      for i = 1, #diag.tft_empowerments.options do
        local k = diag.tft_empowerments.options[i].key
        if k == "rising_sun_kick" then saw_rsk = true end
        if k == "rushing_wind_kick" then saw_rwk = true end
      end
      T.assert_false(saw_rsk, "TFT options must not list replaced rising_sun_kick")
      T.assert_true(saw_rwk, "TFT options must list rushing_wind_kick when talented")

      -- When RWK is ready and in melee, tft_rec_option should pick rushing_wind_kick
      ctx.adapter:set_cooldown(Spells.SPELLS.RUSHING_WIND_KICK[1], 0)
      local diag2 = Mistweaver.analyze(ctx)
      T.assert_eq(diag2.tft_empowerments.recommended_option, "rushing_wind_kick")
    end)

    T.it("[P2-BUG-05] mistweaver: moving suppresses Sheilun, Spiritfont/hard EM, non-Vivacious Vivify; allows instants & Mana Tea", function()
      local ctx, members, me = make_mw_ctx({
        moving = true,
        hp_pct = 75,
        mana_pct = 40,
        buffs = {
          { spell_id = 1260565, name = "Spiritfont Ready", remaining = 20 },
          { spell_id = 115867, name = "Mana Tea", stacks = 12, remaining = 90 },
          { spell_id = 399497, name = "Sheilun Cloud", stacks = 6, remaining = 50 },
        },
        member_setup = function(ms)
          -- Pre-cover all 5 with long Renewing Mist without overwriting player buffs on ms[1]
          for i = 1, #ms do
            local existing = ms[i]._buffs or {}
            existing[#existing + 1] = { spell_id = 119611, name = "Renewing Mist", remaining = 18, is_mine = true }
            ms[i]._buffs = existing
          end
        end,
      })
      ctx.adapter:set_cooldown(116680, 20) -- TFT on CD
      ctx.adapter:set_cooldown(322118, 60)
      ctx.adapter:set_cooldown(325197, 60)
      ctx.adapter:set_cooldown(443028, 60)
      ctx.adapter:set_charges(115151, 0, 2)
      local rec = Mistweaver.recommend(ctx)
      T.assert_eq(rec.reason_code, "MW_MANA_TEA_DRINK", "hard casts skipped while moving -> movable Mana Tea allowed")
      T.assert_true(string.find(rec.reason, "-40%% move speed", 1, false) ~= nil, "Mana Tea moving note missing")

      local saw_sg, saw_em, saw_viv = false, false, false
      for i = 1, #rec.alternatives_rejected do
        local r = rec.alternatives_rejected[i]
        if r.action_id == "sheiluns_gift" and r.reason == "player_moving_requires_instant" then saw_sg = true end
        if r.action_id == "enveloping_mist" and r.reason == "player_moving_requires_instant" then saw_em = true end
        if r.action_id == "vivify" and r.reason == "player_moving_requires_instant" then saw_viv = true end
      end
      T.assert_true(saw_sg, "Sheilun's Gift must be rejected while moving")
      T.assert_true(saw_em, "Spiritfont (-50% cast, NOT instant) EM must be rejected while moving")
      T.assert_true(saw_viv, "non-Vivacious Vivify must be rejected while moving")

      -- Chi-Ji move-cast aura 344035 enables instant EM while moving
      me._buffs = { { spell_id = 344035, name = "Chi-Ji Move Cast", remaining = 20 } }
      ctx.combat = ctx.combat_state:capture(ctx.cfg, ctx.adapter)
      local rec_cj = Mistweaver.recommend(ctx)
      T.assert_eq(rec_cj.reason_code, "MW_ENVELOPING_MIST")
      T.assert_not_nil(members)

      -- Vivacious Vivification enables instant Vivify while moving
      me._buffs = { { spell_id = 392883, name = "Vivacious", remaining = 10 } }
      ctx.combat = ctx.combat_state:capture(ctx.cfg, ctx.adapter)
      local rec_viv = Mistweaver.recommend(ctx)
      T.assert_eq(rec_viv.reason_code, "MW_VIVIFY_VIVACIOUS_INSTANT")
    end)

    T.it("[P2-BUG-06] multi-mistweaver: co-healer RM/EM (is_mine=false) excluded from local coverage", function()
      local ctx = make_mw_ctx({
        size = 10,
        hp_pct = 80,
        member_setup = function(ms, me)
          local other_mw = MockAdapter.make_unit({ name = "OtherMW" })
          ms[2]._buffs = {
            { spell_id = 119611, name = "Renewing Mist", remaining = 18, caster = other_mw },
            { spell_id = 124682, name = "Enveloping Mist", remaining = 5, caster = other_mw },
          }
          ms[3]._buffs = {
            { spell_id = 119611, name = "Renewing Mist", remaining = 14, caster = me },
          }
          ms[4]._buffs = {
            { spell_id = 119611, name = "Renewing Mist", remaining = 15 }, -- nil caster (mock compat)
          }
        end,
      })
      local diag = Mistweaver.analyze(ctx)
      T.assert_eq(diag.rm_coverage.count, 2, "own RM + unattributed RM counted; co-healer excluded")
      T.assert_eq(diag.rm_coverage.cohealer_count, 1, "co-healer RM tracked separately")
      T.assert_eq(diag.enveloping_mist_state.active_count, 0, "co-healer EM excluded from local active_count")
    end)

    T.it("[P2-BUG-07] encounter_state: multi-encounter dynamic selection and string phase labels", function()
      local boss = MockAdapter.make_unit({ name = "Nek'zali the Soulcoiler", hostile = true, is_boss = true, hp_pct = 60 })
      local adapter = MockAdapter.new({
        now = 50,
        objects = { boss },
        instance = { instance_name = "The Venomous Abyss", instance_type = "raid" },
      })
      local es = EncounterState.new(adapter)
      local s2 = require("data/encounters_midnight_s2")
      for i = 1, #s2 do es:register_encounter(s2[i]) end
      local st = es:update(Config.default_config(), adapter, { x = 0, y = 0, z = 0 }, { boss })
      T.assert_eq(st.encounter_id, "s2_va_nekzali")
      T.assert_eq(st.encounter_name, "Nek'zali the Soulcoiler")
      T.assert_eq(st.instance_name, "The Venomous Abyss")
      T.assert_not_nil(st.phase_labels)
      T.assert_eq(st.phase_label, "Phase 1: Coiling Assault")
      es:set_phase(2, "test", 51)
      local st2 = es:update(Config.default_config(), adapter, { x = 0, y = 0, z = 0 }, { boss })
      T.assert_eq(st2.phase_label, "Phase 2: Soul Harvest")

      -- With no matching boss/instance, active name must be empty (not stuck on Ruby Life Pools)
      adapter:set_instance_context({ instance_name = "Stormwind City", instance_type = "none" })
      local st3 = es:update(Config.default_config(), adapter, { x = 0, y = 0, z = 0 }, {})
      T.assert_eq(st3.encounter_name, "")
      T.assert_nil(st3.encounter_id)
    end)

    T.it("[P2-BUG-08] lifecycle: cleanup on encounter end, death, zoning, spec swap, and unload", function()
      local dbm_unreg = 0
      local bw_unreg = 0
      local fake_dbm = {
        RegisterCallback = function() end,
        UnregisterCallback = function() dbm_unreg = dbm_unreg + 1 end,
      }
      local fake_ace = {
        RegisterMessage = function() end,
        UnregisterAllMessages = function() bw_unreg = bw_unreg + 1 end,
      }
      local fake_ls = function(name)
        if name == "AceEvent-3.0" then return fake_ace end
        return nil
      end
      local prev_dbm, prev_ls, prev_core = rawget(_G, "DBM"), rawget(_G, "LibStub"), rawget(_G, "core")
      rawset(_G, "DBM", fake_dbm)
      rawset(_G, "LibStub", fake_ls)
      rawset(_G, "core", { time = function() return 100 end })
      local ok, err = pcall(function()
        local live_a = APIAdapter.create_live()
        live_a:register_addon_bridges({ on_timer_start = function() end })
        local ures = live_a:unregister_addon_bridges()
        T.assert_true(ures.dbm)
        T.assert_true(ures.bigwigs)
        T.assert_eq(dbm_unreg, 3)
        T.assert_eq(bw_unreg, 1)
      end)
      rawset(_G, "DBM", prev_dbm)
      rawset(_G, "LibStub", prev_ls)
      rawset(_G, "core", prev_core)
      if not ok then error(err, 0) end

      -- RuntimeManager: encounter end, zoning, death, spec swap, unload
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      local adapter = MockAdapter.new({
        now = 100,
        player = me,
        objects = members,
        learned = base_mw_learned(),
        instance = { instance_id = 1001, map_id = 1001, instance_name = "Test" },
      })
      local rm = RuntimeManager.new(adapter)
      rm:tick(true)
      rm.encounter_state:on_timer_start("BigWigs", "t1", 0, 15, "Raid Nova")
      T.assert_eq(rm.encounter_state._timer_count, 1)

      -- Combat/encounter end clears active timers
      for i = 1, #members do members[i]._in_combat = false end
      adapter._now = 101
      rm:tick_analysis(true)
      T.assert_eq(rm.encounter_state._timer_count, 0, "combat end must clear encounter timers")

      -- Zoning clears active timers
      rm.encounter_state:on_timer_start("BigWigs", "t2", 0, 15, "Raid Slam")
      adapter:set_instance_context({ instance_id = 2002, map_id = 2002, instance_name = "NewZone" })
      adapter._now = 102
      rm:tick_analysis(true)
      T.assert_eq(rm.encounter_state._timer_count, 0, "zoning must clear encounter timers")

      -- Death skips & clears draw
      me._dead = true
      adapter._now = 103
      rm:tick_analysis(true)
      local d_dead = rm:tick_draw(true)
      T.assert_true(d_dead.skipped and d_dead.reason == "player_dead")
      me._dead = false

      -- Spec swap to unsupported spec skips & clears draw
      me._spec_id = 3 -- Windwalker
      adapter._now = 104
      rm:tick_analysis(true)
      local d_spec = rm:tick_draw(true)
      T.assert_true(d_spec.skipped and d_spec.reason == "inactive_spec")
      me._spec_id = 2

      -- Unload halts analysis & draw permanently
      rm:on_unload()
      local r_unl = rm:tick_analysis(true)
      local d_unl = rm:tick_draw(true)
      T.assert_eq(r_unl.reason_code, "SUITE_UNLOADED")
      T.assert_true(d_unl.skipped and d_unl.reason == "unloaded")
    end)

    T.it("[P2-BUG-09] mistweaver: Pool of Mists 3 RM charges, Zen Pulse 446334 proc, Sheilun 399497, SHS unavailable", function()
      local l = base_mw_learned()
      l[Spells.TALENTS.POOL_OF_MISTS[1]] = true
      l[446326] = true
      local ctx = make_mw_ctx({
        learned = l,
        hp_pct = 85,
        buffs = {
          { spell_id = 446334, name = "Zen Pulse Proc", remaining = 10 },
          { spell_id = 399497, name = "Sheilun Clouds", stacks = 5, remaining = 40 },
        },
      })
      ctx.adapter:set_cooldown(116680, 20)
      ctx.adapter:set_cooldown(Spells.SPELLS.ZEN_PULSE[1], 25) -- active CD long, proc 446334 ready!
      ctx.adapter:set_charges(115151, 3, 3)
      local diag = Mistweaver.analyze(ctx)
      T.assert_eq(diag.rm_coverage.max_charges, 3)
      T.assert_true(diag.rm_coverage.capping_charges)
      T.assert_true(diag.vivify_cleave_value.zen_pulse_ready, "Zen Pulse proc 446334 should mark ready")
      T.assert_eq(diag.sheilun_clouds.stacks, 5, "Sheilun 399497 aura stacks must be detected")
      T.assert_false(Spells.SPELL_META[116705].mistweaver_available, "Spear Hand Strike flagged unavailable for MW")
      T.assert_near(Spells.SPELL_META[115294].simc_scaled_mana_pct, 2.88, 1e-6)
      T.assert_eq(Spells.SPELL_META[1260565].em_cast_time_mod_pct, -50)

      -- Dynamic (3/3) cap wording check
      local ctx_cap = make_mw_ctx({ learned = l, hp_pct = 100 })
      ctx_cap.adapter:set_cooldown(116680, 20)
      ctx_cap.adapter:set_charges(115151, 3, 3)
      local rec_cap = Mistweaver.recommend(ctx_cap)
      T.assert_eq(rec_cap.reason_code, "MW_RENEWING_MIST")
      T.assert_true(string.find(rec_cap.reason, "(3/3)", 1, true) ~= nil, "cap message must say (3/3), got: " .. rec_cap.reason)
    end)

    T.it("[P2-BUG-10] replay: default runner honors player moving flag and produces identical traces", function()
      local snaps = {
        {
          t = 1.0,
          in_combat = true,
          player = { name = "MW", class_id = 10, spec_id = 2, role = "healer", hp_pct = 100, mana_pct = 40, moving = true,
            buffs = {
              { spell_id = 115867, name = "Mana Tea", stacks = 12, remaining = 90 },
              { spell_id = 399497, name = "Sheilun", stacks = 6, remaining = 50 },
            },
          },
          members = {
            { name = "Tank", role = "tank", hp_pct = 75, is_self = false, buffs = { { spell_id = 119611, remaining = 18 } } },
            { name = "MW", role = "healer", hp_pct = 75, mana_pct = 40, is_self = true, moving = true,
              buffs = {
                { spell_id = 119611, remaining = 18 },
                { spell_id = 115867, name = "Mana Tea", stacks = 12, remaining = 90 },
                { spell_id = 399497, name = "Sheilun", stacks = 6, remaining = 50 },
              },
            },
          },
          learned = { 115151, 116670, 124682, 115294, 115869, 399491 },
          cooldowns = { [116680] = 20, [322118] = 60, [325197] = 60 },
          charges = { [115151] = { 0, 2 } },
        },
      }
      local tr1, e1 = Replay.replay_recorded_snapshots(snaps)
      local tr2, e2 = Replay.replay_recorded_snapshots(snaps)
      T.assert_nil(e1); T.assert_nil(e2)
      T.assert_eq(tr1[1].reason_code, "MW_MANA_TEA_DRINK", "default replay runner must honor moving flag")
      T.assert_true(#tr1[1].alternatives_rejected > 0, "replay trace must retain Mistweaver rejected alternatives")
      local eq, diff = Replay.traces_equal(tr1, tr2)
      T.assert_true(eq, tostring(diff))
    end)

    T.it("[P2-BUG-11] api_capabilities & Panel 9: 7 statuses rendered read-only with verified_live=0", function()
      local counts = APICapabilities.summary_counts()
      T.assert_eq(counts.verified_live, 0)
      T.assert_eq(counts.verified_offline, 5)
      T.assert_eq(#APICapabilities.by_status("verified_live"), 0)
      T.assert_eq(#APICapabilities.by_status("verified_offline"), 5)

      local rot = make_mock_rot()
      Panels.render_api_diagnostics(rot, 0, { config = Config.default_config() })
      local joined = table.concat(rot._drawn, "\n")
      T.assert_true(string.find(joined, "Ver.Offline: 5", 1, true) ~= nil, "Panel 9 missing Ver.Offline count")
      T.assert_true(string.find(joined, "Ver.Live: 0", 1, true) ~= nil, "Panel 9 missing Ver.Live count")
    end)

    T.it("[P2-BUG-12] encounter_bridge: build_default_library compiles all 35 encounters cleanly", function()
      local lib, errs = EncounterBridge.build_default_library({ include_s3 = true })
      T.assert_eq(#errs, 0)
      T.assert_not_nil(lib.by_id["s2_va_nekzali"])
      T.assert_not_nil(lib.by_id["s3_wc_xalatath"])
      local count = 0
      for _ in pairs(lib.by_id) do count = count + 1 end
      T.assert_eq(count, 35, "expected 18 S2 + 17 S3 PTR = 35 encounters")
    end)

    T.it("[P2-BUG-13] combat_state: captured snapshot delegates talent cache and prevents redundant spellbook probes", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      local adapter = MockAdapter.new({ now = 100, player = me, objects = members, learned = base_mw_learned() })
      local probes = 0
      local orig_has = adapter.has_spell
      adapter.has_spell = function(self, id)
        probes = probes + 1
        return orig_has(self, id)
      end
      local cs = CombatState.new(adapter)
      local cfg = Config.default_config()
      local snap1 = cs:capture(cfg, adapter)
      T.assert_true(type(snap1.get_talent_cache) == "function")
      T.assert_true(type(snap1.set_talent_cache) == "function")

      local ctx = { adapter = adapter, combat = snap1, combat_state = snap1, cfg = cfg, now = 100 }
      Mistweaver.analyze(ctx)
      local probes_first = probes
      T.assert_true(probes_first > 0, "first uncached call should probe spellbook")
      Mistweaver.analyze(ctx)
      T.assert_eq(probes, probes_first, "second call through captured cs snapshot must hit 2.0s talent cache")
    end)
  end)
end

return M
