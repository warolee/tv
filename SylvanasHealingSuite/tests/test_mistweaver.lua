--[[ SylvanasHealingSuite — tests/test_mistweaver.lua
     Dual-season Mistweaver Monk tests:
     Season 2 Live (12.1.7 default), Season 3 PTR (12.2.0 feature-flagged),
     Essence Font removal, Hero Trees, Apex modes, Vital Expenditure, Detox
     gating, Life Cocoon, Revival/Restoral, Sheilun's Gift, TFT, Renewing Mist,
     Vivify, Enveloping Mist, Fistweaving, coeffOverrides, ctx.spec_diag reuse,
     and healer_spec_template validation.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local T = require("tests/test_framework")
local MockAdapter = require("tests/mock_adapter")
local Config = require("core/config")
local SpecRegistry = require("core/spec_registry")
local Specs = require("specs/init")
local Spells = require("specs/monk/spells_mistweaver")
local Season3 = require("specs/monk/season3_compat")
local Talents = require("specs/monk/talents_mistweaver")
local Mistweaver = require("specs/monk/mistweaver")
local Template = require("specs/_template/healer_spec_template")
local CombatState = require("engine/combat_state")
local GroupState = require("engine/group_state")
local ManaModel = require("engine/mana_model")

local M = {}

local function base_learned()
  local l = {}
  local function add(tbl)
    for _, list in pairs(tbl) do
      if type(list) == "table" then
        for i = 1, #list do l[list[i]] = true end
      end
    end
  end
  add(Spells.SPELLS)
  l[Spells.REMOVED_SPELLS.ESSENCE_FONT.ids[1]] = false
  -- Do not pre-learn Hero Tree active abilities so Hero Tree & priority tests stay isolated
  l[Spells.SPELLS.CELESTIAL_CONDUIT[1]] = false
  l[Spells.SPELLS.UNITY_WITHIN[1]] = false
  l[Spells.SPELLS.UNITY_WITHIN[2]] = false
  l[Spells.SPELLS.INVOKE_YULON[1]] = false
  l[Spells.SPELLS.INVOKE_CHIJI[1]] = false
  return l
end

local function make_mw_ctx(opts)
  opts = opts or {}
  local cfg = opts.cfg or Config.default_config()
  local members, me = MockAdapter.make_group(opts.group_size or 5, {
    in_combat = true,
    hp_pct = opts.hp_pct or 100,
    spacing = 3.0,
  })
  local learned = opts.learned or base_learned()
  local objs = {}
  for i = 1, #members do objs[#objs + 1] = members[i] end
  if opts.enemies then
    for i = 1, #opts.enemies do objs[#objs + 1] = opts.enemies[i] end
  end
  local adapter = MockAdapter.new({
    now = opts.now or 100.0,
    player = me,
    objects = objs,
    learned = learned,
  })
  if opts.buffs then me._buffs = opts.buffs end
  if opts.mana then me._powers[0] = opts.mana end
  if opts.max_mana then me._max_powers[0] = opts.max_mana end
  local cs = CombatState.new(adapter)
  local cstate = cs:capture(cfg, adapter, opts.enemies)
  local roster = GroupState.new(adapter):scan(cfg, Mistweaver.build_descriptor(adapter), adapter, cstate)
  return {
    adapter = adapter,
    combat_state = cs,
    combat = cstate,
    roster = roster,
    cfg = cfg,
    enemies = opts.enemies,
    now = opts.now or 100.0,
  }, members, me
end

function M.run()
  T.describe("Mistweaver Monk (Season 2 Live + Season 3 PTR)", function()
    -- 1-5: Dual-season isolation & tier sets
    T.it("mistweaver: defaults to Season 2 Live with zero S3 PTR leakage", function()
      local cfg = Config.default_config()
      T.assert_false(Season3.is_active(cfg))
      local c, src, meta = Mistweaver.resolve_effective_coefficients(cfg)
      T.assert_eq(src, "season2_live")
      T.assert_false(meta.season3_active)
      T.assert_near(c.pve_healing_aura_mult, 1.0, 1e-9)
      T.assert_near(c.refreshment_mana_tea_stacks, 5, 1e-9)
      T.assert_near(c.mana_tea_tick_sec, 0.50, 1e-9)
      T.assert_near(c.aspect_of_harmony_vitality_cap_pct, 1.0, 1e-9)
      T.assert_near(c.mid3_2pc_void_cocoon_sp_coeff, 0.0, 1e-9)
      local vc = Season3.model_void_cocoon({ mid3_2pc_ptr = true, mid3_4pc_ptr = true }, c, cfg, 2, 5)
      T.assert_false(vc.active)
      T.assert_false(vc.enabled_in_season)
      T.assert_eq(vc.reason, "season2_live")
    end)

    T.it("mistweaver: rejects MID3 tier-set overrides and passive IDs when Season 3 disabled", function()
      local cfg = Config.default_config()
      cfg.specs.monk_mistweaver.tierSetOverride = "mid3_4pc_ptr"
      local learned = base_learned()
      learned[Spells.TIER_SETS.MID3_2PC_PTR] = true
      learned[Spells.TIER_SETS.MID3_4PC_PTR] = true
      local ctx, _, me = make_mw_ctx({ cfg = cfg, learned = learned, buffs = { { spell_id = 1325195, remaining = 10 } } })
      local det = Talents.detect(ctx.adapter, ctx.combat_state, cfg, { force_refresh = true })
      T.assert_false(det.tier_set.mid3_2pc_ptr)
      T.assert_false(det.tier_set.mid3_4pc_ptr)
      T.assert_eq(det.tier_set.source, "override_rejected_s2_live")
      T.assert_eq(det.tier_set.ignored_override, "mid3_4pc_ptr")
      T.assert_not_nil(det.tier_set.warning)

      -- Auto mode ignores MID3 passive/proc in S2
      cfg.specs.monk_mistweaver.tierSetOverride = "auto"
      local det2 = Talents.detect(ctx.adapter, ctx.combat_state, cfg, { force_refresh = true })
      T.assert_false(det2.tier_set.mid3_2pc_ptr)
      T.assert_false(det2.tier_set.mid3_4pc_ptr)
      T.assert_eq(det2.tier_set.active_label, "none")
      T.assert_not_nil(me)
    end)

    T.it("mistweaver: detects MID1 and MID2 tier sets and recommends free RSK/RWK on MID2_4PC_PROC 1296687", function()
      local learned = base_learned()
      learned[Spells.TIER_SETS.MID1_4PC] = true
      local ctx1 = make_mw_ctx({ learned = learned })
      local det1 = Talents.detect(ctx1.adapter, ctx1.combat_state, ctx1.cfg, { force_refresh = true })
      T.assert_true(det1.tier_set.mid1_2pc and det1.tier_set.mid1_4pc)
      T.assert_eq(det1.tier_set.active_label, "mid1_4pc")

      learned[Spells.TIER_SETS.MID2_2PC] = true
      learned[Spells.TIER_SETS.MID2_4PC] = true
      learned[Spells.TALENTS.RUSHING_WIND_KICK[1]] = true
      local boss = MockAdapter.make_unit({ name = "Boss", hostile = true, in_combat = true, pos = { x = 8, y = 0, z = 0 } })
      local ctx2 = make_mw_ctx({
        learned = learned,
        enemies = { boss },
        buffs = { { spell_id = 1296687, name = "Free Kick", remaining = 15 } },
      })
      local diag = Mistweaver.analyze(ctx2)
      T.assert_true(diag.tier_set.mid2_4pc)
      T.assert_true(diag.fistweaving.mid2_4pc_proc_active)
      local rec = Mistweaver.recommend(ctx2)
      T.assert_eq(rec.reason_code, "MW_MID2_4PC_FREE_RWK")
      T.assert_eq(rec.spell_id, 467307)
      T.assert_eq(Mistweaver.mana_model_hooks.estimate_spell_mana_cost(467307, 100000, { mid2_4pc_proc_active = true }, ctx2.cfg), 0)
    end)

    T.it("mistweaver: [BUG-05] MID2_4PC free RSK should not recommend melee RSK when enemy is out of melee range", function()
      local learned = base_learned()
      learned[Spells.TIER_SETS.MID2_4PC] = true
      learned[Spells.TALENTS.RUSHING_WIND_KICK[1]] = false
      local far_boss = MockAdapter.make_unit({ name = "FarBoss", hostile = true, in_combat = true, pos = { x = 25, y = 0, z = 0 } })
      local ctx = make_mw_ctx({
        learned = learned,
        enemies = { far_boss },
        buffs = { { spell_id = 1296687, name = "Free Kick", remaining = 15 } },
      })
      ctx.adapter:set_charges(115151, 0, 2)
      local rec = Mistweaver.recommend(ctx)
      T.assert_true(rec.reason_code ~= "MW_MID2_4PC_FREE_RSK",
        "mistweaver.lua:1555 recommends melee Rising Sun Kick at 25y because of `or diag.enemy_unit ~= nil`")
    end)

    T.it("mistweaver: Season 3 PTR activates MID3 2pc/4pc, Void Cocoon 1325195, and all 10 PTR flags", function()
      local cfg = Config.default_config()
      cfg.seasonMode = "season3_ptr"
      cfg.season3Experimental = true
      local c, src, meta = Mistweaver.resolve_effective_coefficients(cfg)
      T.assert_eq(src, "season3_ptr")
      T.assert_true(meta.season3_active)
      T.assert_eq(#meta.applied_flags, 10)
      T.assert_near(c.pve_healing_aura_mult, 0.85, 1e-6)
      T.assert_near(c.way_of_the_crane_transfer, 2.40, 1e-6)
      T.assert_near(c.refreshment_mana_tea_stacks, 3, 1e-9)
      T.assert_near(c.mana_tea_tick_sec, 0.40, 1e-6)
      T.assert_near(c.energizing_brew_speed_pct, 0.40, 1e-6)
      T.assert_near(c.aspect_of_harmony_vitality_cap_pct, 3.0, 1e-6)
      T.assert_near(c.purified_spirit_tft_expel_pct, 0.20, 1e-6)
      T.assert_near(c.spiritfont_jumps_on_full_hp, 0.0, 1e-6)
      T.assert_near(c.mid3_2pc_void_cocoon_sp_coeff, 40.0, 1e-6)
      T.assert_near(c.mid3_4pc_tft_cdr_sec, 5.0, 1e-6)

      local learned = base_learned()
      learned[Spells.TIER_SETS.MID3_2PC_PTR] = true
      learned[Spells.TIER_SETS.MID3_4PC_PTR] = true
      learned[Spells.TALENTS.ZEN_PULSE[1]] = true
      local ctx, members = make_mw_ctx({ cfg = cfg, learned = learned, hp_pct = 80 })
      members[2]._buffs = { { spell_id = 1325195, name = "Void Cocoon", remaining = 12 } }
      ctx.roster = GroupState.new(ctx.adapter):scan(cfg, Mistweaver.build_descriptor(ctx.adapter), ctx.adapter, ctx.combat)
      local diag = Mistweaver.analyze(ctx)
      T.assert_true(diag.season3_active)
      T.assert_true(diag.tier_set.mid3_4pc_ptr)
      T.assert_true(diag.void_cocoon.active)
      T.assert_eq(diag.void_cocoon.active_on_roster_count, 1)
      T.assert_eq(diag.void_cocoon.effective_burst_targets, 5)
      T.assert_true(diag.tft_empowerments.mid3_void_cocoon_synergy)
      local rec = Mistweaver.recommend(ctx)
      T.assert_true(string.find(rec.reason, "Void Cocoon", 1, true) ~= nil, "TFT rec notes Void Cocoon synergy")
    end)

    -- 6: Resplendent Mist Live vs PTR + S3 tierSetOverride
    T.it("mistweaver: Resplendent Mist uses expected proc in S2 and missing-HP scaling in S3 PTR", function()
      local cfg_s2 = Config.default_config()
      local c2 = Mistweaver.resolve_effective_coefficients(cfg_s2)
      T.assert_near(Season3.resplendent_mist_multiplier(100, c2, true), 1.30, 1e-6)
      T.assert_near(Season3.resplendent_mist_multiplier(20, c2, true), 1.30, 1e-6)
      local cfg_s3 = Config.default_config(); cfg_s3.seasonMode = "season3_ptr"
      local c3 = Mistweaver.resolve_effective_coefficients(cfg_s3)
      T.assert_near(Season3.resplendent_mist_multiplier(100, c3, true), 1.00, 1e-6)
      T.assert_near(Season3.resplendent_mist_multiplier(50, c3, true), 1.50, 1e-6)
      T.assert_near(Season3.resplendent_mist_multiplier(0, c3, true), 2.00, 1e-6)
      T.assert_near(Season3.resplendent_mist_multiplier(50, c3, false), 1.00, 1e-6)

      -- S3 tierSetOverride works with warning
      cfg_s3.specs.monk_mistweaver.tierSetOverride = "mid3_2pc_ptr"
      local ctx = make_mw_ctx({ cfg = cfg_s3 })
      local det = Talents.detect(ctx.adapter, ctx.combat_state, cfg_s3, { force_refresh = true })
      T.assert_true(det.tier_set.mid3_2pc_ptr)
      T.assert_false(det.tier_set.mid3_4pc_ptr)
      T.assert_not_nil(det.tier_set.warning)
    end)

    -- 7: Essence Font non-applicability
    T.it("mistweaver: Essence Font 353937 is explicitly marked applicable=false and removed_in='11.0.0'", function()
      T.assert_false(Spells.REMOVED_SPELLS.ESSENCE_FONT.applicable)
      T.assert_eq(Spells.REMOVED_SPELLS.ESSENCE_FONT.removed_in, "11.0.0")
      T.assert_eq(Spells.REMOVED_SPELLS.ESSENCE_FONT.ids[1], 353937)
      T.assert_false(Spells.SPELL_META[353937].applicable)
      local ctx = make_mw_ctx()
      local diag = Mistweaver.analyze(ctx)
      T.assert_false(diag.essence_font.applicable)
      T.assert_eq(diag.essence_font.removed_in, "11.0.0")
      T.assert_eq(Mistweaver.mana_model_hooks.estimate_spell_mana_cost(353937, 100000, {}, ctx.cfg), 0)
    end)

    -- 8-9: Hero Trees & Apex
    T.it("mistweaver: detects both Hero Trees (Conduit of the Celestials & Master of Harmony)", function()
      local l_c = base_learned()
      l_c[Spells.TALENTS.CELESTIAL_CONDUIT[1]] = true
      l_c[Spells.TALENTS.UNITY_WITHIN[1]] = true
      local ctx_c = make_mw_ctx({ learned = l_c })
      T.assert_eq(Talents.detect(ctx_c.adapter, ctx_c.combat_state, ctx_c.cfg, { force_refresh = true }).hero_tree, "conduit_of_the_celestials")

      local l_m = base_learned()
      l_m[Spells.TALENTS.ASPECT_OF_HARMONY[1]] = true
      l_m[Spells.TALENTS.PURIFIED_SPIRIT[1]] = true
      local ctx_m = make_mw_ctx({ learned = l_m })
      T.assert_eq(Talents.detect(ctx_m.adapter, ctx_m.combat_state, ctx_m.cfg, { force_refresh = true }).hero_tree, "master_of_harmony")
    end)

    T.it("mistweaver: distinguishes Spiritfont vs Apexless and advises on M+ preference", function()
      local l_sf = base_learned()
      l_sf[Spells.TALENTS.SPIRITFONT[1]] = true
      local ctx_sf = make_mw_ctx({ learned = l_sf })
      local d_sf = Mistweaver.analyze(ctx_sf)
      T.assert_eq(d_sf.apex_mode, "spiritfont")
      T.assert_not_nil(d_sf.apex_advice)

      local ctx_ap = make_mw_ctx({ learned = base_learned() })
      local d_ap = Mistweaver.analyze(ctx_ap)
      T.assert_eq(d_ap.apex_mode, "apexless")
      T.assert_nil(d_ap.apex_advice)
    end)

    -- 10: Vital Expenditure
    T.it("mistweaver: Vital Expenditure triggers 3x mana cost alert when channeling Soothing Mist", function()
      local l = base_learned()
      l[Spells.TALENTS.VITAL_EXPENDITURE[1]] = true
      local ctx, _, me = make_mw_ctx({ learned = l })
      me._channel_id = 115175
      me._channeling = true
      local d = Mistweaver.analyze(ctx)
      T.assert_true(d.soothing_mist_state.vital_expenditure_active)
      T.assert_near(d.soothing_mist_state.mana_cost_mult, 3.0, 1e-6)
      T.assert_not_nil(d.soothing_mist_state.warning)
      local cost_base = Mistweaver.mana_model_hooks.estimate_spell_mana_cost(115175, 100000, { vital_expenditure = false }, ctx.cfg)
      local cost_ve = Mistweaver.mana_model_hooks.estimate_spell_mana_cost(115175, 100000, { vital_expenditure = true }, ctx.cfg)
      T.assert_near(cost_ve, cost_base * 3.0, 1e-6)
    end)

    -- 11-12: Dispel gating
    T.it("mistweaver: Detox dispels Magic baseline, Poison/Disease only w/ Improved Detox, NEVER Curse", function()
      local base_caps = Spells.get_dispel_capabilities(false)
      T.assert_true(base_caps.magic)
      T.assert_false(base_caps.poison)
      T.assert_false(base_caps.disease)
      T.assert_false(base_caps.curse)
      local imp_caps = Spells.get_dispel_capabilities(true)
      T.assert_true(imp_caps.magic and imp_caps.poison and imp_caps.disease)
      T.assert_false(imp_caps.curse)

      -- Without Improved Detox: Curse and Poison ignored
      local ctx, members = make_mw_ctx()
      members[2]._debuffs = {
        { spell_id = 201, name = "BadCurse", type = "CURSE", remaining = 8 },
        { spell_id = 202, name = "BadPoison", type = "POISON", remaining = 8 },
      }
      ctx.roster = GroupState.new(ctx.adapter):scan(ctx.cfg, Mistweaver.build_descriptor(ctx.adapter), ctx.adapter, ctx.combat)
      local d1 = Mistweaver.analyze(ctx)
      T.assert_eq(#d1.dispel_candidates, 0)

      -- With Improved Detox: Poison picked, Curse still ignored
      ctx.adapter._learned[Spells.TALENTS.IMPROVED_DETOX[1]] = true
      Talents.detect(ctx.adapter, ctx.combat_state, ctx.cfg, { force_refresh = true })
      local d2 = Mistweaver.analyze(ctx)
      T.assert_eq(#d2.dispel_candidates, 1)
      T.assert_eq(d2.dispel_candidates[1].debuff_type, "poison")
    end)

    T.it("mistweaver: [BUG-06] descriptor dispel_capabilities should expose Improved Detox poison/disease to GroupState", function()
      local l = base_learned()
      l[Spells.TALENTS.IMPROVED_DETOX[1]] = true
      local ctx, members = make_mw_ctx({ learned = l })
      members[2]._debuffs = { { spell_id = 301, name = "FatalPoison", type = "POISON", remaining = 5 } }
      local desc = Mistweaver.build_descriptor(ctx.adapter)
      local roster = GroupState.new(ctx.adapter):scan(ctx.cfg, desc, ctx.adapter, ctx.combat)
      T.assert_eq(#roster.members[2].dispellable_debuffs, 1,
        "mistweaver.lua:37 exports static dispel_capabilities {poison=false,disease=false} so GroupState/HealthAnalysis misses Improved Detox")
    end)

    -- 13-14: Emergency CDs
    T.it("mistweaver: recommends Life Cocoon at priority 1 on critical ally", function()
      local ctx, members = make_mw_ctx({ hp_pct = 90 })
      members[2]._hp = 200000 -- 20%
      ctx.roster = GroupState.new(ctx.adapter):scan(ctx.cfg, Mistweaver.build_descriptor(ctx.adapter), ctx.adapter, ctx.combat)
      local rec = Mistweaver.recommend(ctx)
      T.assert_eq(rec.reason_code, "MW_EMERGENCY_LIFE_COCOON")
      T.assert_eq(rec.spell_id, 116849)
      T.assert_eq(rec.priority_tier, 1)
      T.assert_true(rec.manual_control)
    end)

    T.it("mistweaver: recommends Revival for group emergency and Restoral for Poison/Disease-only mass dispel", function()
      local ctx, members = make_mw_ctx({ group_size = 5, hp_pct = 55 })
      ctx.adapter:set_cooldown(116849, 60)
      local rec = Mistweaver.recommend(ctx)
      T.assert_eq(rec.reason_code, "MW_EMERGENCY_REVIVAL")
      T.assert_eq(rec.spell_id, 115310)

      local l = base_learned()
      l[Spells.TALENTS.RESTORAL[1]] = true
      local ctx2, m2 = make_mw_ctx({ group_size = 5, hp_pct = 55, learned = l })
      ctx2.adapter:set_cooldown(116849, 60)
      m2[2]._debuffs = { { spell_id = 401, name = "Toxin", type = "POISON", remaining = 5 } }
      ctx2.roster = GroupState.new(ctx2.adapter):scan(ctx2.cfg, Mistweaver.build_descriptor(ctx2.adapter), ctx2.adapter, ctx2.combat)
      local rec2 = Mistweaver.recommend(ctx2)
      T.assert_eq(rec2.reason_code, "MW_EMERGENCY_RESTORAL")
      T.assert_eq(rec2.spell_id, 388615)
    end)

    -- 15-17: Sheilun's, TFT, RM
    T.it("mistweaver: recommends Sheilun's Gift burst when clouds >= threshold and >=2 injured", function()
      local l = base_learned()
      l[Spells.TALENTS.SHEILUNS_GIFT[1]] = true
      local ctx = make_mw_ctx({ learned = l, hp_pct = 82 })
      ctx.adapter:set_cooldown(116849, 60)
      ctx.adapter:set_cooldown(115310, 120)
      ctx.adapter:set_charges(399491, 5, 10)
      local rec = Mistweaver.recommend(ctx)
      T.assert_eq(rec.reason_code, "MW_SHEILUNS_GIFT_BURST")
      T.assert_eq(rec.spell_id, 399491)
    end)

    T.it("mistweaver: recommends Thunder Focus Tea empowerment with appropriate target option", function()
      local ctx, members = make_mw_ctx({ hp_pct = 90 })
      members[2]._hp = 500000 -- 50% <= tankHpPct 55
      ctx.roster = GroupState.new(ctx.adapter):scan(ctx.cfg, Mistweaver.build_descriptor(ctx.adapter), ctx.adapter, ctx.combat)
      ctx.adapter:set_cooldown(116849, 60)
      ctx.adapter:set_cooldown(115310, 120)
      local d = Mistweaver.analyze(ctx)
      T.assert_eq(d.tft_empowerments.recommended_option, "enveloping_mist")
      local rec = Mistweaver.recommend(ctx)
      T.assert_eq(rec.reason_code, "MW_THUNDER_FOCUS_TEA")
      T.assert_eq(rec.spell_id, 116680)
    end)

    T.it("mistweaver: Renewing Mist detects charge capping and prioritizes missing/expiring targets", function()
      local ctx, members, me = make_mw_ctx({ hp_pct = 95 })
      ctx.adapter:set_cooldown(116849, 60)
      ctx.adapter:set_cooldown(115310, 120)
      ctx.adapter:set_cooldown(116680, 20)
      ctx.adapter:set_charges(115151, 2, 2)
      members[2]._buffs = { { spell_id = 119611, name = "RM", remaining = 2.5, caster = me } }
      ctx.roster = GroupState.new(ctx.adapter):scan(ctx.cfg, Mistweaver.build_descriptor(ctx.adapter), ctx.adapter, ctx.combat)
      local d = Mistweaver.analyze(ctx)
      T.assert_true(d.rm_coverage.capping_charges)
      T.assert_eq(d.rm_coverage.expiring_soon_count, 1)
      local rec = Mistweaver.recommend(ctx)
      T.assert_eq(rec.reason_code, "MW_RENEWING_MIST")
      T.assert_eq(rec.spell_id, 115151)
    end)

    -- 18-19: Vivify & Enveloping Mist
    T.it("mistweaver: Vivify cleave detects Vivacious Vivification instant proc and RM targets", function()
      local ctx, members, me = make_mw_ctx({ hp_pct = 86, buffs = { { spell_id = 392883, name = "Vivacious", remaining = 10 } } })
      ctx.adapter:set_cooldown(116849, 60)
      ctx.adapter:set_cooldown(115310, 120)
      ctx.adapter:set_cooldown(116680, 20)
      ctx.adapter:set_charges(115151, 0, 2)
      for i = 1, 3 do
        members[i]._buffs = { { spell_id = 119611, name = "RM", remaining = 12, caster = me } }
      end
      ctx.roster = GroupState.new(ctx.adapter):scan(ctx.cfg, Mistweaver.build_descriptor(ctx.adapter), ctx.adapter, ctx.combat)
      local d = Mistweaver.analyze(ctx)
      T.assert_true(d.vivify_cleave_value.vivacious_ready)
      T.assert_eq(d.vivify_cleave_value.rm_targets_injured, 3)
      local rec = Mistweaver.recommend(ctx)
      T.assert_eq(rec.reason_code, "MW_VIVIFY_VIVACIOUS_INSTANT")
      T.assert_eq(rec.spell_id, 116670)
    end)

    T.it("mistweaver: Enveloping Mist honors coeffOverrides and Mist Wrap amp bonus", function()
      local cfg = Config.default_config()
      cfg.specs.monk_mistweaver.coeffOverrides = { enveloping_mist_amp_base = 0.25 }
      local l = base_learned()
      l[Spells.TALENTS.MIST_WRAP[1]] = true
      local ctx, members = make_mw_ctx({ cfg = cfg, learned = l, hp_pct = 95 })
      members[2]._hp = 500000 -- tank at 50%
      ctx.adapter:set_cooldown(116849, 60)
      ctx.adapter:set_cooldown(115310, 120)
      ctx.adapter:set_cooldown(116680, 20)
      ctx.roster = GroupState.new(ctx.adapter):scan(cfg, Mistweaver.build_descriptor(ctx.adapter), ctx.adapter, ctx.combat)
      local d = Mistweaver.analyze(ctx)
      T.assert_eq(d.coeff_source, "season2_live+overrides")
      T.assert_near(d.enveloping_mist_state.amp_pct, 35.0, 1e-6, "25% override + 10% Mist Wrap")
      local rec = Mistweaver.recommend(ctx)
      T.assert_eq(rec.reason_code, "MW_ENVELOPING_MIST")
      T.assert_eq(rec.spell_id, 124682)
    end)

    -- 20-21: Fistweaving & Mana Tea
    T.it("mistweaver: fistweaving respects melee/RWK range and SimC RWK replaces RSK (JFS -> RWK/RSK -> BoK -> TP)", function()
      local enemy = MockAdapter.make_unit({ name = "Dummy", hostile = true, in_combat = true, pos = { x = 4, y = 0, z = 0 } })

      -- Build 1: Rushing Wind Kick talented (SimC 12.1.7/12.2.0: 467307 replaces 107428)
      local l = base_learned()
      l[Spells.TALENTS.JADEFIRE_STOMP[1]] = true
      l[Spells.TALENTS.JADEFIRE_TEACHINGS[1]] = true
      l[Spells.TALENTS.RUSHING_WIND_KICK[1]] = true
      local ctx, members, me = make_mw_ctx({ learned = l, hp_pct = 100, enemies = { enemy } })
      ctx.adapter:set_cooldown(116680, 20)
      ctx.adapter:set_charges(115151, 0, 2)
      local r1 = Mistweaver.recommend(ctx)
      T.assert_eq(r1.reason_code, "MW_FW_JADEFIRE_STOMP")

      me._buffs = { { spell_id = 388026, name = "JFT", remaining = 12 } }
      ctx.combat.buffs = { [388026] = { spell_id = 388026, remaining = 12 } }
      local r2 = Mistweaver.recommend(ctx)
      T.assert_eq(r2.reason_code, "MW_FW_RUSHING_WIND_KICK")

      -- With RWK on CD, replaced RSK must NOT be recommended; falls through to BoK (TotM=3) -> TP
      ctx.adapter:set_cooldown(467307, 8)
      ctx.combat.buffs[202090] = { spell_id = 202090, stacks = 3, remaining = 12 }
      local r3 = Mistweaver.recommend(ctx)
      T.assert_eq(r3.reason_code, "MW_FW_BLACKOUT_KICK_TOTM", "RWK on CD must skip replaced RSK")

      ctx.adapter:set_cooldown(100784, 3)
      local r4 = Mistweaver.recommend(ctx)
      T.assert_eq(r4.reason_code, "MW_FW_TIGER_PALM")

      -- Build 2: Rushing Wind Kick untalented -> Rising Sun Kick (107428) -> BoK -> TP
      local l2 = base_learned()
      l2[Spells.TALENTS.RUSHING_WIND_KICK[1]] = false
      l2[Spells.TALENTS.JADEFIRE_TEACHINGS[1]] = true
      local ctx2, _, me2 = make_mw_ctx({ learned = l2, hp_pct = 100, enemies = { enemy } })
      ctx2.adapter:set_cooldown(116680, 20)
      ctx2.adapter:set_charges(115151, 0, 2)
      me2._buffs = { { spell_id = 388026, name = "JFT", remaining = 12 } }
      ctx2.combat.buffs = { [388026] = { spell_id = 388026, remaining = 12 } }
      local r5 = Mistweaver.recommend(ctx2)
      T.assert_eq(r5.reason_code, "MW_FW_RISING_SUN_KICK")

      ctx2.adapter:set_cooldown(107428, 8)
      ctx2.combat.buffs[202090] = { spell_id = 202090, stacks = 3, remaining = 12 }
      local r6 = Mistweaver.recommend(ctx2)
      T.assert_eq(r6.reason_code, "MW_FW_BLACKOUT_KICK_TOTM")

      ctx2.adapter:set_cooldown(100784, 3)
      local r7 = Mistweaver.recommend(ctx2)
      T.assert_eq(r7.reason_code, "MW_FW_TIGER_PALM")
      T.assert_not_nil(members)
    end)

    T.it("mistweaver: Mana Tea efficiency models Energizing Brew & Tranquil Tea in S2 vs S3 PTR", function()
      local cfg_s2 = Config.default_config()
      local s2 = Mistweaver.mana_model_hooks.estimate_mana_tea_return(
        { mana_tea_stacks = 10, max_mana = 100000, energizing_brew = true, tranquil_tea = true }, cfg_s2)
      T.assert_near(s2.tick_sec, 0.25, 1e-6, "0.5s * (1-0.5)")
      T.assert_near(s2.channel_sec, 2.5, 1e-6)
      T.assert_near(s2.total_mana, 36000, 1.0)
      T.assert_eq(s2.tranquil_tea_clouds, 10)
      T.assert_eq(s2.refreshment_stacks, 5)

      local cfg_s3 = Config.default_config(); cfg_s3.seasonMode = "season3_ptr"
      local s3 = Mistweaver.mana_model_hooks.estimate_mana_tea_return(
        { mana_tea_stacks = 10, max_mana = 100000, energizing_brew = true, tranquil_tea = true }, cfg_s3)
      T.assert_near(s3.tick_sec, 0.24, 1e-6, "0.4s * (1-0.4)")
      T.assert_eq(s3.refreshment_stacks, 3)
    end)

    -- 22-24: Hook contracts & regressions
    T.it("mistweaver: [BUG-07] mana_model_hooks exposes regen_potential consumable by engine/mana_model", function()
      local ctx = make_mw_ctx({
        mana = 50000, max_mana = 100000,
        buffs = { { spell_id = 115867, name = "Mana Tea", stacks = 12, remaining = 90 } },
      })
      local mm = ManaModel.new()
      local desc = Mistweaver.build_descriptor(ctx.adapter)
      local res = mm:update(ctx.combat, ctx.cfg, desc, ctx.adapter, 120)
      T.assert_true(res.regen_potential_mana > 0,
        "mistweaver.mana_model_hooks lacks regen_potential so engine/mana_model always reports regen_potential_mana=0")
    end)

    T.it("mistweaver: [BUG-08] descriptor external_absorb_ids includes S3 Void Cocoon 1325195 when S3 enabled", function()
      local cfg = Config.default_config(); cfg.seasonMode = "season3_ptr"
      local ctx, members = make_mw_ctx({ cfg = cfg })
      members[2]._buffs = { { spell_id = 1325195, name = "Void Cocoon", remaining = 12 } }
      local desc = Mistweaver.build_descriptor(ctx.adapter)
      local roster = GroupState.new(ctx.adapter):scan(cfg, desc, ctx.adapter, ctx.combat)
      T.assert_true(roster.members[2].absorb_buff_count >= 1,
        "mistweaver.build_descriptor exports static S2 external_absorb_ids instead of get_external_absorb_ids(cfg)")
    end)

    T.it("mistweaver: [BUG-09] numeric debuff type respects adapter:buff_types() instead of hardcoded BUFF_TYPE_NAMES", function()
      local ctx, members = make_mw_ctx()
      -- Simulate a custom live enum mapping where 7 = MAGIC and 1 = CURSE
      ctx.adapter.buff_types = function() return { CURSE = 1, MAGIC = 7 } end
      members[2]._debuffs = { { spell_id = 901, name = "CustomCurse", type = 1, remaining = 5 } }
      ctx.roster = GroupState.new(ctx.adapter):scan(ctx.cfg, Mistweaver.build_descriptor(ctx.adapter), ctx.adapter, ctx.combat)
      local d = Mistweaver.analyze(ctx)
      T.assert_eq(#d.dispel_candidates, 0,
        "mistweaver.lua:82 hardcodes [1]='magic' ignoring adapter:buff_types() where 1='CURSE'")
    end)

    -- 25-28: ctx.spec_diag reuse, validate_config, specs/init, template
    T.it("mistweaver: M.recommend reuses ctx.spec_diag without re-running M.analyze", function()
      local ctx = make_mw_ctx({ hp_pct = 90 })
      local diag = Mistweaver.analyze(ctx)
      ctx.spec_diag = diag
      local orig_analyze = Mistweaver.analyze
      local calls = 0
      Mistweaver.analyze = function(...) calls = calls + 1; return orig_analyze(...) end
      local ok, err = pcall(function()
        local rec = Mistweaver.recommend(ctx)
        T.assert_true(rec.manual_control)
      end)
      Mistweaver.analyze = orig_analyze
      if not ok then error(err, 0) end
      T.assert_eq(calls, 0, "M.recommend must reuse ctx.spec_diag")
    end)

    T.it("mistweaver: validate_config accepts valid defaults and rejects bad overrides/bounds", function()
      local ok1 = Mistweaver.validate_config(Mistweaver.config_defaults)
      T.assert_true(ok1)
      T.assert_false(Mistweaver.validate_config({ renewingMistTargetMPlus = 6 }))
      T.assert_false(Mistweaver.validate_config({ manaTeaStackThreshold = 0 }))
      T.assert_false(Mistweaver.validate_config({ tierSetOverride = "mid9_4pc" }))
      T.assert_false(Mistweaver.validate_config({ coeffOverrides = { bad = 0 / 0 } }))
      T.assert_false(Mistweaver.validate_config({ coeffOverrides = { [123] = 1.0 } }))
    end)

    T.it("specs/init: registers only Mistweaver (keeps template unregistered)", function()
      local reg = SpecRegistry.new()
      local adapter = MockAdapter.new()
      local list = Specs.register_all(reg, adapter)
      T.assert_eq(#list, 1)
      T.assert_eq(list[1].id, "monk_mistweaver")
      T.assert_nil(reg:get(Template.SPEC_KEY))
      local ok_m, em = SpecRegistry.validate_spec(list[1])
      T.assert_true(ok_m); T.assert_eq(#em, 0)
    end)

    T.it("template: healer_spec_template passes Contract v3 validation and emits manual_control=true", function()
      local desc = Template.build_descriptor(MockAdapter.new())
      local ok, errs = SpecRegistry.validate_spec(desc)
      T.assert_true(ok); T.assert_eq(#errs, 0)
      local diag = desc.analyze({})
      T.assert_eq(diag.spec_id, Template.SPEC_KEY)
      local rec = desc.recommend({})
      T.assert_true(rec.manual_control)
      T.assert_eq(rec.reason_code, "TEMPLATE_UNREGISTERED")
    end)
  end)
end

return M
