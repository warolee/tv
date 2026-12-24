--[[ SylvanasDPSSuite — data/encounters_midnight.lua
     Smart Encounter Engine mechanic profiles for WoW Midnight Season 1/2.
     Maps known boss/dungeon spell IDs & BigWigs/DBM timer keywords to
     encounter-aware categories:
       raid_damage | tank_damage | forced_movement | invulnerability |
       add_spawn | vulnerability | downtime | interrupt_critical ]]

local M = {}

M.BY_SPELL_ID = {
  -- The Voidspire (Midnight Raid)
  [471101] = { name = "Void Eruption",         category = "raid_damage",     severity = "high",   duration = 3.0 },
  [471204] = { name = "Abyssal Rupture",       category = "forced_movement", severity = "high",   duration = 4.0 },
  [471310] = { name = "Umbral Aegis",          category = "invulnerability", severity = "high",   duration = 8.0 },
  [471415] = { name = "Shattered Core",        category = "vulnerability",   severity = "high",   duration = 10.0, mult = 1.5 },
  [471520] = { name = "Call the Voidborn",     category = "add_spawn",       severity = "medium", duration = 2.0 },
  [471605] = { name = "Crushing Annihilation", category = "tank_damage",     severity = "high",   duration = 2.5 },

  -- March on Quel'Danas (Midnight Raid)
  [479150] = { name = "Death's Dirge",         category = "forced_movement", severity = "high",   duration = 6.0 },
  [479160] = { name = "Solar Sweeping Beam",   category = "downtime",        severity = "high",   duration = 5.0 },
  [479210] = { name = "Phoenix Rebirth",       category = "add_spawn",       severity = "medium", duration = 3.0 },
  [479305] = { name = "Exposed Sunheart",      category = "vulnerability",   severity = "high",   duration = 12.0, mult = 1.4 },

  -- Midnight Mythic+ (Magisters' Terrace / Maisara Caverns / Nexus-Point Xenas / Windrunner Spire)
  [481102] = { name = "Arcane Tempest",        category = "raid_damage",     severity = "high",   duration = 4.0 },
  [481215] = { name = "Void Volley",           category = "interrupt_critical", severity = "high", duration = 2.0 },
  [481340] = { name = "Phase Blades",          category = "forced_movement", severity = "medium", duration = 3.0 },
  [481488] = { name = "Soul Barrage",          category = "raid_damage",     severity = "high",   duration = 3.5 },
  [481590] = { name = "Necrotic Bulwark",      category = "invulnerability", severity = "high",   duration = 6.0 },
}

--- Keyword heuristics when DBM/BigWigs emits a bar without a mapped spell ID.
--- Uses plain lowercase substring arrays (Lua patterns do NOT support regex '|').
M.KEYWORDS = {
  { keywords = { "soak", "eruption", "nova", "quake", "scream", "tempest", "aoe", "storm" },      category = "raid_damage",        severity = "medium" },
  { keywords = { "tank", "buster", "cleave", "smash", "annihilat", "crush" },                     category = "tank_damage",        severity = "high" },
  { keywords = { "move", "beam", "charge", "laser", "dirge", "run", "tornado", "vortex" },        category = "forced_movement",    severity = "medium" },
  { keywords = { "immune", "shield", "aegis", "intermission", "phase", "fly", "submerge" },       category = "invulnerability",    severity = "high" },
  { keywords = { "add", "spawn", "summon", "reinforcement", "wave", "whelp", "totem" },           category = "add_spawn",          severity = "medium" },
  { keywords = { "vulnerab", "exposed", "amplify", "burn", "weakened", "staggered" },             category = "vulnerability",      severity = "high" },
  { keywords = { "volley", "heal", "mend", "fear", "curse" },                                     category = "interrupt_critical", severity = "high" },
}

return M
