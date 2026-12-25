--[[ SylvanasHealingSuite — specs/monk/spells_mistweaver.lua
     Verified WoW Midnight 12.1.7.71586 (Live) Mistweaver Monk spell, buff,
     HoT, debuff, talent, tier-set, and coefficient registry.
     PTR-only 12.2.0.71601 identifiers are flagged ptr_only = true and MUST
     only be activated via specs/monk/season3_compat.lua when Season 3 is enabled.
     Essence Font (353937) is explicitly marked applicable = false (removed 11.0.0).
     Strictly informational / manual-control only.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local M = {}

M.SPEC_KEY = "monk_mistweaver"
M.SPEC_NAME = "Mistweaver Monk"
M.CLASS_ID = 10      -- Monk (Sylvanas class_id)
M.SPEC_ID = 2        -- Sylvanas 1-based spec index: 1=Brewmaster, 2=Mistweaver, 3=Windwalker
M.WOW_SPEC_ID = 270  -- Retail WoW specialization ID for cross-reference

M.VERIFICATION_DATE = "2026-12-24"
M.VERIFIED_BUILD_LIVE = "12.1.7.71586 Live"
M.VERIFIED_BUILD_PTR = "12.2.0.71601 PTR"

--- Explicitly removed / non-applicable legacy spells kept only to prevent regression.
M.REMOVED_SPELLS = {
  ESSENCE_FONT = {
    ids = { 353937 },
    applicable = false,
    removed_in = "11.0.0",
    note = "Removed in The War Within 11.0; absent in Midnight 12.1.7 Live & 12.2.0 PTR",
  },
}

M.ESSENCE_FONT_STATUS = M.REMOVED_SPELLS.ESSENCE_FONT

--- Verified castable spell IDs (arrays support candidate fallback resolution).
M.SPELLS = {
  -- Core Healing & Utility (12.1.7.71586 Live)
  RENEWING_MIST = { 115151 },
  VIVIFY = { 116670 },
  ENVELOPING_MIST = { 124682 },
  SOOTHING_MIST = { 115175 },
  ESSENCE_FONT = { 353937 }, -- NON-APPLICABLE: removed in 11.0.0 (see M.REMOVED_SPELLS)
  SHEILUNS_GIFT = { 399491 },
  THUNDER_FOCUS_TEA = { 116680 },
  REVIVAL = { 115310 },
  RESTORAL = { 388615 },
  LIFE_COCOON = { 116849 },
  INVOKE_YULON = { 322118 },
  INVOKE_CHIJI = { 325197 },
  MANA_TEA = { 115294 },
  DETOX = { 115450 },
  EXPEL_HARM = { 322101 },
  CHI_BURST = { 123986 },
  SPEAR_HAND_STRIKE = { 116705 },
  LEG_SWEEP = { 119381 },
  PARALYSIS = { 115078 },
  RING_OF_PEACE = { 116844 },
  TIGERS_LUST = { 116841 },
  FORTIFYING_BREW = { 115203 },
  DIFFUSE_MAGIC = { 1243287 },
  TOUCH_OF_DEATH = { 322109 },
  CRACKLING_JADE_LIGHTNING = { 117952 },

  -- Fistweaving & Damage-to-Healing
  RISING_SUN_KICK = { 107428 },
  RUSHING_WIND_KICK = { 467307 },
  BLACKOUT_KICK = { 100784 },
  TIGER_PALM = { 100780 },
  SPINNING_CRANE_KICK = { 101546 },
  JADEFIRE_STOMP = { 388193 },
  ZEN_PULSE = { 124081, 388668 },

  -- Hero Tree Active Abilities
  CELESTIAL_CONDUIT = { 443028 },
  UNITY_WITHIN = { 443592, 443589 },
}

--- Buff & HoT aura IDs (player/ally/self).
M.BUFFS = {
  RENEWING_MIST = { 119611 },
  ENVELOPING_MIST = { 124682 },
  SOOTHING_MIST = { 115175 },
  LIFE_COCOON = { 116849 },
  THUNDER_FOCUS_TEA = { 116680 },
  INVOKE_YULON = { 322118 },
  INVOKE_CHIJI = { 325197 },
  MANA_TEA_CHANNEL = { 115294 },
  MANA_TEA_STACKS = { 115867 },
  MANA_TEA_PASSIVE = { 115869 },
  FORTIFYING_BREW = { 120954, 115203 },
  DIFFUSE_MAGIC = { 1243287 },

  -- Fistweaving / Spec Procs
  JADEFIRE_TEACHINGS = { 388026, 467293 },
  ANCIENT_TEACHINGS = { 388023, 347553 },
  TEACHINGS_OF_THE_MONASTERY = { 202090, 116645 },
  VIVACIOUS_VIVIFICATION = { 392883, 388812 },
  ZEN_PULSE_PROC = { 446334 },
  SHEILUN_CLOUDS = { 399497, 399510, 399491 },
  INVOKE_CHIJI_MOVE_CAST = { 344035 },
  SPIRITFONT_READY = { 1260565 },
  SPIRITFONT_ACTIVE = { 1260670 },
  CHI_HARMONY = { 423439, 457013 },
  ENVELOPING_BREATH = { 325209 },
  YULONS_GRACE = { 414143, 414131 },
  SECRET_INFUSION = { 287830 },

  -- Hero Tree Auras: Conduit of the Celestials
  CELESTIAL_CONDUIT = { 443028 },
  UNITY_WITHIN = { 443592, 443589 },
  HEART_OF_THE_JADE_SERPENT = { 443421, 443294 },
  FLIGHT_OF_THE_RED_CRANE = { 443611 },
  STRENGTH_OF_THE_BLACK_OX = { 443113, 443110 },
  JADE_SANCTUARY = { 448508, 443059 },

  -- Hero Tree Auras: Master of Harmony
  ASPECT_OF_HARMONY = { 450526, 450521, 450508 },
  PURIFIED_SPIRIT = { 450805, 450820 },
  COALESCENCE = { 1292919, 450529 },
  MANTRA_OF_PURITY = { 451253, 451452, 451036 },
  CLARITY_OF_PURPOSE = { 451181, 451017 },

  -- Tier-Set Procs
  MID2_4PC_FREE_KICK = { 1296687 },
  VOID_COCOON_PTR = { 1325195 }, -- PTR ONLY (12.2.0.71601)
}

--- Relevant debuffs applied/tracked by Mistweaver mechanics.
M.DEBUFFS = {
  PURIFIED_SPIRIT_ENEMY = { 450820 },
  COALESCENCE_TARGET = { 1292919 },
}

--- Talent passive / detection spell IDs.
M.TALENTS = {
  -- Utility / Spec Core
  IMPROVED_DETOX = { 388874 },
  SHEILUNS_GIFT = { 399491 },
  RESTORAL = { 388615 },
  INVOKE_YULON = { 322118 },
  INVOKE_CHIJI = { 325197 },
  DIFFUSE_MAGIC = { 1243287 },
  MIST_WRAP = { 197900 },

  -- Fistweaving & Spec Talents
  RUSHING_WIND_KICK = { 467307 },
  JADEFIRE_STOMP = { 388193 },
  JADEFIRE_TEACHINGS = { 388026, 467293 },
  ANCIENT_TEACHINGS = { 388023, 347553 },
  TEACHINGS_OF_THE_MONASTERY = { 116645, 202090 },
  MASTERY_GUST_OF_MISTS = { 117907 },
  SPIRITFONT = { 1260511, 1260677, 1260680, 1260565, 1260670 },
  VITAL_EXPENDITURE = { 1299572 },
  ZEN_PULSE = { 446326, 124081, 388668 },
  VIVACIOUS_VIVIFICATION = { 388812, 392883 },
  RISING_MIST = { 274909 },
  RAPID_DIFFUSION = { 388847 },
  POOL_OF_MISTS = { 173841 },
  FOCUSED_THUNDER = { 197895 },
  JADE_BOND = { 388031 },
  TEAR_OF_MORNING = { 387991 },
  CHI_HARMONY = { 423439, 457013 },
  ENVELOPING_BREATH = { 325209 },
  YULONS_GRACE = { 414131, 414143 },
  RESPLENDENT_MIST = { 388020 },
  WAY_OF_THE_CRANE = { 388779 },
  WAY_OF_THE_SERPENT = { 1243155 },
  EMPERORS_ELIXIR = { 1268807 },
  TRANQUIL_TEA = { 1270621 },
  ENERGIZING_BREW = { 422031 },
  REFRESHMENT = { 467270 },
  SECRET_INFUSION = { 287830 },
  DANCING_MISTS = { 388701 },
  BURST_OF_LIFE = { 399226 },
  CHRYSALIS = { 202424 },
  MISTS_OF_LIFE = { 388548 },

  -- Hero Tree: Conduit of the Celestials
  CELESTIAL_CONDUIT = { 443028 },
  UNITY_WITHIN = { 443589, 443592 },
  HEART_OF_THE_JADE_SERPENT = { 443294, 443421 },
  FLIGHT_OF_THE_RED_CRANE = { 443611 },
  STRENGTH_OF_THE_BLACK_OX = { 443110, 443113 },
  COURAGE_OF_THE_WHITE_TIGER = { 443087 },
  JADE_SANCTUARY = { 443059, 448508 },

  -- Hero Tree: Master of Harmony
  ASPECT_OF_HARMONY = { 450508, 450521, 450526 },
  PURIFIED_SPIRIT = { 450805, 450820 },
  COALESCENCE = { 450529, 1292919 },
  HARMONIC_SURGE = { 1270958 },
  OVERWHELMING_FORCE = { 451024 },
  ENDLESS_DRAUGHT = { 450892 },
  MANTRA_OF_PURITY = { 451036, 451253, 451452 },
  CLARITY_OF_PURPOSE = { 451017, 451181 },
}

--- Tier-set passive & proc spell IDs across Midnight Seasons 1, 2 (Live), and 3 (PTR).
M.TIER_SETS = {
  MID1_2PC = 1264840,             -- Renewing Mist healing +20%
  MID1_4PC = 1264841,             -- TFT applies Renewing Mist (20s)
  MID2_2PC = 1296619,             -- RSK +30% dmg, RWK +100% heal
  MID2_4PC = 1296620,             -- RSK/RWK chance for free/no-CD next cast
  MID2_4PC_PROC = 1296687,        -- Free/no-CD RSK/RWK buff (20s)
  MID3_2PC_PTR = 1322239,         -- PTR ONLY: Zen Pulse -> Void Cocoon
  MID3_4PC_PTR = 1322240,         -- PTR ONLY: Zen Pulse -5s TFT CD, Void Cocoon 5-target burst
  MID3_VOID_COCOON_PTR = 1325195, -- PTR ONLY: Void Cocoon absorb (15s, SP coeff 40)
  MID3_VOID_SHATTER_PTR = 1325225,-- PTR ONLY: Void Shatter burst heal (5 targets, SP coeff 12)
}

--- Verified spell metadata (base mana %, cooldowns, charges, durations, ranges).
M.SPELL_META = {
  [115151] = { name = "Renewing Mist", mana_pct = 1.8, charges = 2, charge_cd = 9.0, cooldown = 9.0, duration = 20.0, range = 40, hot_id = 119611 },
  [119611] = { name = "Renewing Mist (HoT)", duration = 20.0, sp_coeff_tick = 0.19665 },
  [116670] = { name = "Vivify", mana_pct = 3.0, cast_time = 1.5, range = 40, sp_coeff = 2.58 },
  [124682] = { name = "Enveloping Mist", mana_pct = 3.6, cast_time = 2.0, duration = 6.0, range = 40, sp_coeff_total = 8.6112, amp_bonus_simc = 0.10, amp_bonus_ref = 0.30 },
  [115175] = { name = "Soothing Mist", mana_pct = 0.0, per_tick_mana_pct = 0.4, duration = 8.0, range = 40, channel_movable = true, sp_coeff = 2.10 },
  [353937] = { name = "Essence Font", applicable = false, removed_in = "11.0.0", note = "Removed in The War Within 11.0; absent in Midnight 12.1.7 Live & 12.2.0 PTR" },
  [399491] = { name = "Sheilun's Gift", mana_pct = 3.0, cast_time = 2.0, range = 40, sp_coeff_per_cloud = 4.79504 },
  [116680] = { name = "Thunder Focus Tea", mana_pct = 0.0, cooldown = 30.0, charges = 1, charge_cd = 30.0, duration = 30.0, range = 0 },
  [115310] = { name = "Revival", mana_pct = 4.374, cooldown = 180.0, charges = 1, charge_cd = 180.0, range = 40, sp_coeff = 59.8828 },
  [388615] = { name = "Restoral", mana_pct = 4.374, cooldown = 180.0, charges = 1, charge_cd = 180.0, range = 40, sp_coeff = 59.8828 },
  [116849] = { name = "Life Cocoon", mana_pct = 2.4, cooldown = 120.0, charges = 1, charge_cd = 120.0, duration = 12.0, range = 40 },
  [322118] = { name = "Invoke Yu'lon, the Jade Serpent", mana_pct = 5.0, cooldown = 120.0, duration = 25.0, range = 40 },
  [325197] = { name = "Invoke Chi-Ji, the Red Crane", mana_pct = 5.0, cooldown = 120.0, duration = 25.0, range = 40 },
  [115294] = { name = "Mana Tea", mana_pct = 0.0, duration = 3.0, tick_sec = 0.5, range = 0, castable_while_moving = true, move_speed_mod_pct = -40, simc_scaled_mana_pct = 2.88 },
  [115867] = { name = "Mana Tea (Stacks)", duration = 120.0 },
  [115869] = { name = "Mana Tea (Passive)", mana_spend_per_stack_pct = 1.0 },
  [115450] = { name = "Detox", mana_pct = 1.3, cooldown = 8.0, charges = 1, charge_cd = 8.0, range = 40 },
  [322101] = { name = "Expel Harm", mana_pct = 1.4, cooldown = 15.0, range = 40 },
  [123986] = { name = "Chi Burst", mana_pct = 0.0, cast_time = 1.0, cooldown = 30.0, range = 40 },
  [116705] = { name = "Spear Hand Strike", mana_pct = 0.0, cooldown = 15.0, duration = 5.0, range = 5, mistweaver_available = false, note = "Brewmaster/Windwalker class-tree path only in Midnight 12.1.7/12.2.0" },
  [119381] = { name = "Leg Sweep", mana_pct = 0.0, cooldown = 60.0, duration = 3.0, range = 6 },
  [115078] = { name = "Paralysis", mana_pct = 0.0, cooldown = 45.0, duration = 60.0, range = 20 },
  [116844] = { name = "Ring of Peace", mana_pct = 0.0, cooldown = 45.0, duration = 5.0, range = 40 },
  [116841] = { name = "Tiger's Lust", mana_pct = 0.0, cooldown = 30.0, duration = 6.0, range = 20 },
  [115203] = { name = "Fortifying Brew", mana_pct = 0.0, cooldown = 360.0, duration = 15.0, range = 0 },
  [1243287] = { name = "Diffuse Magic", mana_pct = 0.0, passive = true, range = 0 },
  [322109] = { name = "Touch of Death", mana_pct = 0.0, cooldown = 180.0, range = 5 },
  [117952] = { name = "Crackling Jade Lightning", mana_pct = 0.0, duration = 4.0, range = 40 },
  [107428] = { name = "Rising Sun Kick", mana_pct = 2.5, cooldown = 10.0, charges = 1, charge_cd = 10.0, range = 5 },
  [467307] = { name = "Rushing Wind Kick", mana_pct = 1.25, cooldown = 10.0, charges = 1, charge_cd = 10.0, range = 12, replaces = 107428 },
  [100784] = { name = "Blackout Kick", mana_pct = 0.0, cooldown = 3.0, range = 5 },
  [100780] = { name = "Tiger Palm", mana_pct = 0.0, cooldown = 0.0, range = 5 },
  [101546] = { name = "Spinning Crane Kick", mana_pct = 1.0, duration = 1.5, range = 8 },
  [388193] = { name = "Jadefire Stomp", mana_pct = 4.0, cooldown = 30.0, charges = 1, charge_cd = 30.0, duration = 30.0, range = 30 },
  [124081] = { name = "Zen Pulse", mana_pct = 0.0, cooldown = 30.0, range = 40 },
  [388668] = { name = "Zen Pulse (alt)", mana_pct = 0.0, cooldown = 15.0, range = 40 },
  [443028] = { name = "Celestial Conduit", mana_pct = 5.0, cooldown = 90.0, duration = 4.0, range = 20, castable_while_moving = true },
  [1260565] = { name = "Spiritfont (Ready)", duration = 30.0, em_cast_time_mod_pct = -50, note = "Reduces next Enveloping Mist cast time by 50% (NOT instant)" },
  [1325195] = { name = "Void Cocoon (PTR)", duration = 15.0, range = 100, sp_coeff = 40.0, ptr_only = true },
  [1325225] = { name = "Void Shatter (PTR)", range = 100, sp_coeff = 12.0, ptr_only = true },
}

--- Season 2 Live (12.1.7.71586) default coefficients.
--- Any numeric entry may be overridden via cfg.specs.monk_mistweaver.coeffOverrides.
M.DEFAULT_COEFFICIENTS = {
  pve_healing_aura_mult = 1.0,             -- Baseline relative to Live 137024 (-5%); S3 PTR applies 0.85
  pve_absorb_mult = 1.0,                   -- Baseline absorb scalar; S3 PTR applies 0.85
  jadefire_teachings_transfer = 3.20,      -- 467293 Live: +320% dmg->heal
  ancient_teachings_base_transfer = 2.50,  -- 337172 base reference: 250%
  way_of_the_crane_transfer = 2.80,        -- 388779 Live: 280% SCK dmg->heal
  mastery_gust_base_pct = 249.48,          -- 117907 Live: 31.185 * 8 = 249.48%
  gust_sp_coeff = 0.31185,                 -- 117907 effect #3
  resplendent_mist_proc_chance = 0.30,     -- 388020 Live: 30% proc chance
  resplendent_mist_bonus = 1.00,           -- 388020 Live: +100% healing on proc
  resplendent_mist_missing_hp_scaling = 0.0, -- Live: proc-based (0); S3 PTR: missing-HP scaling
  resplendent_mist_max_missing_hp_bonus = 1.00, -- S3 PTR reference up to +100% (overrideable)
  renewing_mist_tick_sp_coeff = 0.19665,   -- 119611 Live
  vivify_sp_coeff = 2.58,                  -- 116670 Live
  enveloping_mist_sp_coeff = 8.6112,       -- 124682 total HoT Live
  enveloping_mist_amp_base = 0.10,         -- 124682#2 verified Live SimC: +10%
  mist_wrap_amp_bonus = 0.10,              -- 197900#1 verified Live SimC: +10%
  enveloping_mist_amp_ref_pct = 0.30,      -- Historical/effective EM amp benchmark reference
  soothing_mist_sp_coeff = 2.10,           -- 115175 Live
  sheilun_cloud_sp_coeff = 4.79504,        -- 399491 Live
  revival_sp_coeff = 59.8828,              -- 115310 / 388615 Live
  vital_expenditure_heal_bonus = 3.00,     -- 1299572 Live: +300% Soothing Mist heal
  vital_expenditure_mana_penalty = 2.00,   -- 1299572 Live: +200% mana cost (3.0x total)
  refreshment_mana_tea_stacks = 5,         -- 467270 Live: up to 5 stacks
  mana_tea_tick_sec = 0.50,                -- 115294 Live: 0.5s per stack
  mana_tea_channel_speed_mult = 1.00,      -- Live baseline (1.0x)
  energizing_brew_speed_pct = 0.50,        -- 422031 Live: -50% channel duration
  energizing_brew_mana_bonus = 0.20,       -- 422031 Live: +20% mana
  mana_tea_base_mana_restore_pct = 0.03,   -- Per-stack baseline estimate (overrideable)
  aspect_of_harmony_vitality_cap_pct = 1.00, -- 450508 Live: 100%
  purified_spirit_tft_expel_pct = 0.0,     -- Live expels at AoH end (0 on TFT)
  purified_spirit_tft_tick_sec = 2.0,
  purified_spirit_tft_duration_sec = 8.0,
  spiritfont_max_targets = 5,              -- 1260511 Live
  spiritfont_effectiveness = 0.20,         -- 1260511 Live: 20%
  spiritfont_jumps_on_full_hp = 1.0,       -- Live: 1.0 (jumps/splits); S3 PTR: 0.0 (no transfer)
  mid2_2pc_rsk_dmg_bonus = 0.30,           -- 1296619 Live
  mid2_2pc_rwk_heal_bonus = 1.00,          -- 1296619 Live
  mid2_4pc_proc_chance = 0.25,             -- 1296620 Live
  mid3_2pc_void_cocoon_sp_coeff = 0.0,     -- Inactive in Season 2 Live
  mid3_2pc_void_cocoon_dur_sec = 0.0,      -- Inactive in Season 2 Live
  mid3_4pc_tft_cdr_sec = 0.0,              -- Inactive in Season 2 Live
  mid3_4pc_burst_targets = 0,              -- Inactive in Season 2 Live
  mid3_4pc_burst_sp_coeff = 0.0,           -- Inactive in Season 2 Live
}

--- Season 2 Live HoT aura IDs tracked by the core healing engine.
M.HOT_AURA_IDS = {
  119611, -- Renewing Mist
  124682, -- Enveloping Mist
  115175, -- Soothing Mist
  325209, -- Enveloping Breath
  423439, -- Chi Harmony
  457013, -- Chi Harmony (alt)
  1260670, -- Spiritfont active channel
}

--- Season 2 Live external/absorb aura IDs (Void Cocoon 1325195 added by season3_compat when S3 active).
M.EXTERNAL_ABSORB_IDS = {
  116849, -- Life Cocoon
  414143, -- Yu'lon's Grace shield
}

--- Base dispel capability descriptor (Poison & Disease require Improved Detox 388874).
M.DISPEL_CAPABILITIES = {
  spell_id = 115450,
  improved_talent_id = 388874,
  magic = true,
  poison = false,
  disease = false,
  curse = false,
  enrage = false,
  poison_requires_talent = 388874,
  disease_requires_talent = 388874,
  mass_dispel_spell_id = 115310,  -- Revival (Magic, Poison, Disease)
  restoral_spell_id = 388615,     -- Restoral (Poison, Disease)
  cooldown = 8.0,
  mana_pct = 1.3,
}

--- Resolve effective dispel capabilities for the given Improved Detox talent state.
function M.get_dispel_capabilities(has_improved_detox)
  local imp = has_improved_detox == true
  return {
    spell_id = 115450,
    improved_talent_id = 388874,
    magic = true,
    poison = imp,
    disease = imp,
    curse = false,
    enrage = false,
    mass_dispel_spell_id = 115310,
    restoral_spell_id = 388615,
    cooldown = 8.0,
    mana_pct = 1.3,
  }
end

--- Watched cooldowns for cooldown_analysis & HUD tracking.
M.WATCHED_COOLDOWNS = {
  { id = 116849, key = "life_cocoon", name = "Life Cocoon", base_cd = 120.0, category = "external" },
  { id = 115310, key = "revival", name = "Revival", base_cd = 180.0, category = "raid_cd" },
  { id = 388615, key = "restoral", name = "Restoral", base_cd = 180.0, category = "raid_cd" },
  { id = 322118, key = "invoke_yulon", name = "Invoke Yu'lon", base_cd = 120.0, category = "major_cd" },
  { id = 325197, key = "invoke_chiji", name = "Invoke Chi-Ji", base_cd = 120.0, category = "major_cd" },
  { id = 443028, key = "celestial_conduit", name = "Celestial Conduit", base_cd = 90.0, category = "hero_cd" },
  { id = 116680, key = "thunder_focus_tea", name = "Thunder Focus Tea", base_cd = 30.0, category = "throughput" },
  { id = 115450, key = "detox", name = "Detox", base_cd = 8.0, category = "dispel" },
  { id = 388193, key = "jadefire_stomp", name = "Jadefire Stomp", base_cd = 30.0, category = "fistweaving" },
  { id = 107428, key = "rising_sun_kick", name = "Rising Sun Kick", base_cd = 10.0, category = "fistweaving" },
  { id = 467307, key = "rushing_wind_kick", name = "Rushing Wind Kick", base_cd = 10.0, category = "fistweaving" },
  { id = 124081, key = "zen_pulse", name = "Zen Pulse", base_cd = 30.0, category = "throughput" },
  { id = 115203, key = "fortifying_brew", name = "Fortifying Brew", base_cd = 360.0, category = "defensive" },
  { id = 116841, key = "tigers_lust", name = "Tiger's Lust", base_cd = 30.0, category = "utility" },
  { id = 119381, key = "leg_sweep", name = "Leg Sweep", base_cd = 60.0, category = "cc" },
  { id = 116705, key = "spear_hand_strike", name = "Spear Hand Strike", base_cd = 15.0, category = "interrupt" },
}

--- Auras recorded in telemetry snapshots for Mistweaver diagnostics.
M.TELEMETRY_AURAS = {
  119611, 124682, 115175, 116849, 116680, 322118, 325197,
  115294, 115867, 388026, 347553, 202090, 392883,
  1260565, 1260670, 423439, 325209, 414143,
  443028, 443421, 450526, 450805, 1296687,
}

--- Human-readable names keyed by spell/aura ID.
M.NAMES = {
  [115151] = "Renewing Mist",
  [119611] = "Renewing Mist",
  [116670] = "Vivify",
  [124682] = "Enveloping Mist",
  [115175] = "Soothing Mist",
  [353937] = "Essence Font (Removed 11.0)",
  [399491] = "Sheilun's Gift",
  [116680] = "Thunder Focus Tea",
  [115310] = "Revival",
  [388615] = "Restoral",
  [116849] = "Life Cocoon",
  [322118] = "Invoke Yu'lon, the Jade Serpent",
  [325197] = "Invoke Chi-Ji, the Red Crane",
  [115294] = "Mana Tea",
  [115867] = "Mana Tea",
  [115869] = "Mana Tea",
  [115450] = "Detox",
  [388874] = "Improved Detox",
  [322101] = "Expel Harm",
  [123986] = "Chi Burst",
  [116705] = "Spear Hand Strike",
  [119381] = "Leg Sweep",
  [115078] = "Paralysis",
  [116844] = "Ring of Peace",
  [116841] = "Tiger's Lust",
  [115203] = "Fortifying Brew",
  [120954] = "Fortifying Brew",
  [1243287] = "Diffuse Magic",
  [322109] = "Touch of Death",
  [117952] = "Crackling Jade Lightning",
  [107428] = "Rising Sun Kick",
  [467307] = "Rushing Wind Kick",
  [100784] = "Blackout Kick",
  [100780] = "Tiger Palm",
  [101546] = "Spinning Crane Kick",
  [388193] = "Jadefire Stomp",
  [388026] = "Jadefire Teachings",
  [467293] = "Jadefire Teachings",
  [347553] = "Ancient Teachings of the Monastery",
  [116645] = "Teachings of the Monastery",
  [202090] = "Teachings of the Monastery",
  [117907] = "Mastery: Gust of Mists",
  [1260511] = "Spiritfont",
  [1260565] = "Spiritfont",
  [1260670] = "Spiritfont",
  [1299572] = "Vital Expenditure",
  [124081] = "Zen Pulse",
  [388668] = "Zen Pulse",
  [388812] = "Vivacious Vivification",
  [392883] = "Vivacious Vivification",
  [274909] = "Rising Mist",
  [388847] = "Rapid Diffusion",
  [173841] = "Pool of Mists",
  [197895] = "Focused Thunder",
  [388031] = "Jade Bond",
  [387991] = "Tear of Morning",
  [423439] = "Chi Harmony",
  [457013] = "Chi Harmony",
  [325209] = "Enveloping Breath",
  [414131] = "Yu'lon's Grace",
  [414143] = "Yu'lon's Grace",
  [388020] = "Resplendent Mist",
  [388779] = "Way of the Crane",
  [1243155] = "Way of the Serpent",
  [1268807] = "Emperor's Elixir",
  [1270621] = "Tranquil Tea",
  [422031] = "Energizing Brew",
  [467270] = "Refreshment",
  [287830] = "Secret Infusion",
  [388701] = "Dancing Mists",
  [399226] = "Burst of Life",
  [202424] = "Chrysalis",
  [388548] = "Mists of Life",
  [197900] = "Mist Wrap",
  [443028] = "Celestial Conduit",
  [443589] = "Unity Within",
  [443592] = "Unity Within",
  [443294] = "Heart of the Jade Serpent",
  [443421] = "Heart of the Jade Serpent",
  [443611] = "Flight of the Red Crane",
  [443110] = "Strength of the Black Ox",
  [443113] = "Strength of the Black Ox",
  [443087] = "Courage of the White Tiger",
  [443059] = "Jade Sanctuary",
  [448508] = "Jade Sanctuary",
  [450508] = "Aspect of Harmony",
  [450521] = "Aspect of Harmony",
  [450526] = "Aspect of Harmony",
  [450805] = "Purified Spirit",
  [450820] = "Purified Spirit",
  [450529] = "Coalescence",
  [1292919] = "Coalescence",
  [1270958] = "Harmonic Surge",
  [451024] = "Overwhelming Force",
  [450892] = "Endless Draught",
  [451036] = "Mantra of Purity",
  [451253] = "Mantra of Purity",
  [451452] = "Mantra of Purity",
  [451017] = "Clarity of Purpose",
  [451181] = "Clarity of Purpose",
  [1264840] = "Mid1 2pc",
  [1264841] = "Mid1 4pc",
  [1296619] = "Mid2 2pc",
  [1296620] = "Mid2 4pc",
  [1296687] = "Free Rising Sun / Rushing Wind Kick",
  [1322239] = "Mid3 2pc (PTR)",
  [1322240] = "Mid3 4pc (PTR)",
  [1325195] = "Void Cocoon (PTR)",
  [1325225] = "Void Shatter (PTR)",
}

--- Return a shallow copy of M.DEFAULT_COEFFICIENTS.
function M.copy_default_coefficients()
  local out = {}
  for k, v in pairs(M.DEFAULT_COEFFICIENTS) do
    out[k] = v
  end
  return out
end

--- Apply finite numeric user overrides from cfg.specs.monk_mistweaver.coeffOverrides.
--- Returns `(coeffs, has_overrides)`.
function M.apply_coeff_overrides(base_coeffs, cfg)
  local coeffs = {}
  local src = type(base_coeffs) == "table" and base_coeffs or M.DEFAULT_COEFFICIENTS
  for k, v in pairs(src) do
    coeffs[k] = v
  end
  local has_override = false
  local overrides = nil
  if type(cfg) == "table" then
    if type(cfg.specs) == "table" and type(cfg.specs.monk_mistweaver) == "table" then
      overrides = cfg.specs.monk_mistweaver.coeffOverrides
    elseif type(cfg.coeffOverrides) == "table" then
      overrides = cfg.coeffOverrides
    end
  end
  if type(overrides) == "table" then
    for k, v in pairs(overrides) do
      if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
        coeffs[k] = v
        has_override = true
      end
    end
  end
  return coeffs, has_override
end

--- Resolve Season 2 Live coefficients with optional user overrides.
--- (Season 3 PTR overlay is layered separately by specs/monk/season3_compat.lua.)
function M.resolve_coefficients(cfg)
  local coeffs, has_override = M.apply_coeff_overrides(M.DEFAULT_COEFFICIENTS, cfg)
  local source = "season2_live"
  if has_override then
    source = "season2_live+overrides"
  end
  return coeffs, source
end

return M
