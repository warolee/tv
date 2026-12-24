--[[ SylvanasDPSSuite — specs/rogue/spells_rogue.lua
     Verified Midnight 12.x (12.0.5 / 12.1.7) Rogue spell & aura IDs.
     Cross-checked against simulationcraft/simc (midnight SpellDataDump/rogue.txt),
     TwintopInsanityBar Mainline RogueClasses.lua, and Sylvanas buff_db.lua.
     Candidate arrays handle Midnight spec-variant spell ID overrides cleanly. ]]

local M = {}

M.SPELLS = {
  -- Stealth & Openers
  STEALTH          = { 1784, 115191 },
  VANISH           = { 1856 },
  AMBUSH           = { 8676 },
  GARROTE          = { 703 },
  CHEAP_SHOT       = { 1833 },

  -- Assassination Builders & DoTs
  MUTILATE         = { 1329, 1752 },
  FAN_OF_KNIVES    = { 51723 },
  CRIMSON_TEMPEST  = { 1247227, 121411 },
  RUPTURE          = { 1943 },
  SHIV             = { 5938 },

  -- Assassination Finishers & Cooldowns
  ENVENOM          = { 32645, 196819 },
  SLICE_AND_DICE   = { 315496 },
  DEATHMARK        = { 360194 },
  KINGSBANE        = { 385627 },
  THISTLE_TEA      = { 381623, 1298826 },
  MARK_FOR_DEATH   = { 1293340 },

  -- Poisons
  DEADLY_POISON     = { 2823 },
  INSTANT_POISON    = { 315584 },
  AMPLIFYING_POISON = { 381664 },
  ATROPHIC_POISON   = { 381637 },
  CRIPPLING_POISON  = { 3408 },
  NUMBING_POISON    = { 5761 },

  -- Utility & Defensives
  KICK                = { 1766 },
  KIDNEY_SHOT         = { 408 },
  FEINT               = { 1966 },
  CLOAK_OF_SHADOWS    = { 31224 },
  EVASION             = { 5277 },
  CRIMSON_VIAL        = { 185311 },
  TRICKS_OF_THE_TRADE = { 57934, 1224098 },
}

M.BUFFS = {
  STEALTH                = { 1784, 115191 },
  VANISH                 = { 11327, 1856 },
  SUBTERFUGE             = { 115192 },
  SLICE_AND_DICE         = { 315496 },
  ENVENOM                = { 32645 },
  IMPROVED_GARROTE       = { 392401, 392403 },
  BLINDSIDE              = { 121153 },
  INDISCRIMINATE_CARNAGE = { 385747, 385754 },
  SCENT_OF_BLOOD         = { 394080 },
  DARKEST_NIGHT          = { 457280 },
  LINGERING_DARKNESS     = { 457273 },
  THISTLE_TEA            = { 381623 },
  DEADLY_POISON_WEAPON   = { 2823 },
  INSTANT_POISON_WEAPON  = { 315584 },
  AMPLIFYING_POISON_WPN  = { 381664 },
  ATROPHIC_POISON_WPN    = { 381637 },
  CRIPPLING_POISON_WPN   = { 3408 },
  NUMBING_POISON_WPN     = { 5761 },
}

M.DEBUFFS = {
  GARROTE           = { 703 },
  RUPTURE           = { 1943 },
  CRIMSON_TEMPEST   = { 1247227, 121411 },
  DEATHMARK         = { 360194 },
  KINGSBANE         = { 385627, 394095 }, -- 385627 DoT; 394095 stacking lethal-poison damage buff
  SHIV              = { 319504, 400789 },
  DEADLY_POISON     = { 2818 },
  AMPLIFYING_POISON = { 383414 },
  ATROPHIC_POISON   = { 392388 },
  CAUSTIC_SPATTER   = { 421976 }, -- Talent 421975; applied by Envenom & Kingsbane (limit 1, 20% Nature splash up to 5 targets)
  DEATHSTALKERS_MARK = { 457129 },
}

-- Verified Midnight 12.0 / 12.1 Class Set passive bonus IDs (simulationcraft/simc midnight)
M.TIER_SETS = {
  MID1_2PC = 1264856, -- Rogue Assassination 12.0 Class Set 2pc: Garrote +30% direct/periodic dmg and applies weapon poisons
  MID1_4PC = 1264857, -- Rogue Assassination 12.0 Class Set 4pc: Garrote Energy cost -10 (45 -> 35); Mutilate/Ambush/FoK +25% vs poisoned targets
  MID2_2PC = 1296590, -- Rogue Assassination 12.1 Class Set 2pc: Envenom +10% dmg and +3% all dmg during Envenom
  MID2_4PC = 1296591, -- Rogue Assassination 12.1 Class Set 4pc: Deadly Poison +10% bleed dmg; Amplifying Poison +3%/stack auto-attack dmg; Wound Poison hits twice
}

M.NAMES = {
  [1784]    = "Stealth",
  [1856]    = "Vanish",
  [8676]    = "Ambush",
  [703]     = "Garrote",
  [1329]    = "Mutilate",
  [1752]    = "Mutilate",
  [51723]   = "Fan of Knives",
  [1247227] = "Crimson Tempest",
  [121411]  = "Crimson Tempest",
  [1943]    = "Rupture",
  [5938]    = "Shiv",
  [32645]   = "Envenom",
  [196819]  = "Envenom",
  [315496]  = "Slice and Dice",
  [360194]  = "Deathmark",
  [385627]  = "Kingsbane",
  [381623]  = "Thistle Tea",
  [1298826] = "Thistle Tea",
  [1293340] = "Mark for Death",
  [2823]    = "Deadly Poison",
  [315584]  = "Instant Poison",
  [381664]  = "Amplifying Poison",
  [381637]  = "Atrophic Poison",
  [3408]    = "Crippling Poison",
  [5761]    = "Numbing Poison",
  [1766]    = "Kick",
  [1966]    = "Feint",
  [31224]   = "Cloak of Shadows",
  [5277]    = "Evasion",
  [185311]  = "Crimson Vial",
  [57934]   = "Tricks of the Trade",
  [1224098] = "Tricks of the Trade",
}

return M
