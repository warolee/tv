--[[ SylvanasHealingSuite — data/encounters_midnight_s3_ptr.lua
     Midnight Season 3 (12.2.0 PTR — FEATURE-FLAGGED EXPERIMENTAL) encounter
     advisory definitions:
       - The Worldcore (8 raid bosses)
       - The Gearhold (Noctinaxx)
       - All 8 Season 3 Mythic+ dungeons
     HONESTY NOTICE: Every entry is strictly marked `season = "season3"`,
     `experimental = true`, `data_source = "ptr_12_2_notes_2026_12"`,
     `version_compat = "12.2.0-ptr"`, `confidence` in [0.50, 0.60],
     `spell_id = nil`, `instance_id = nil`, and `space = "screen"` (zero
     fabricated Blizzard IDs or world coordinates).
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local SRC = "ptr_12_2_notes_2026_12"
local VER = "12.2.0-ptr"

local function ptr_screen_mech(name, keywords, desc, kind, role, duration, severity, confidence, timing_kind)
  return {
    spell_id = nil,
    name = name,
    keywords = keywords,
    description = "[PTR 12.2 EXPERIMENTAL] " .. desc,
    timing = { kind = timing_kind or "timer_only", notes = "PTR advisory; verify against live 12.2 boss mods." },
    visuals = {
      {
        kind = kind,
        space = "screen",
        position_known = false,
        role = role,
        label = name,
      },
    },
    duration = duration,
    severity = severity,
    confidence = confidence,
    data_source = SRC,
    version_compat = VER,
    experimental = true,
  }
end

return {
  -- =========================================================================
  -- The Worldcore (8-boss Raid — 12.2.0 PTR)
  -- =========================================================================
  {
    encounter_id = "s3_wc_azhemoth",
    instance_id = nil,
    instance_type = "raid",
    season = "season3",
    experimental = true,
    instance_name = "The Worldcore",
    name = "Azhemoth",
    phases = { "PTR Phase 1", "PTR Phase 2" },
    mechanics = {
      ptr_screen_mech(
        "Azhemoth Core Quake",
        { "azhemoth", "core quake", "tectonic" },
        "Anticipated heavy tank + raid tremor event; placeholder PTR timing.",
        "heal_check", "experimental", 8, "high", 0.54, "raid_wide"
      ),
    },
  },
  {
    encounter_id = "s3_wc_kethrezar",
    instance_id = nil,
    instance_type = "raid",
    season = "season3",
    experimental = true,
    instance_name = "The Worldcore",
    name = "Keth'rezar, Oblivion's Grasp",
    phases = { "PTR Phase 1: Grasp", "PTR Phase 2: Oblivion" },
    mechanics = {
      ptr_screen_mech(
        "Oblivion Grasp Check",
        { "keth'rezar", "kethrezar", "oblivion", "grasp" },
        "Expected raid pull-in and sustained shadow rot window.",
        "heal_check", "experimental", 9, "critical", 0.55, "raid_wide"
      ),
    },
  },
  {
    encounter_id = "s3_wc_eccutus",
    instance_id = nil,
    instance_type = "raid",
    season = "season3",
    experimental = true,
    instance_name = "The Worldcore",
    name = "Forgewatcher Eccutus",
    phases = { "PTR Forge Cycle", "PTR Overheat" },
    mechanics = {
      ptr_screen_mech(
        "Forge Overheat Ramp",
        { "eccutus", "forgewatcher", "overheat", "molten" },
        "Placeholder heat-stack healing ramp advisory for PTR testing.",
        "timeline", "experimental", 8, "high", 0.52, "periodic"
      ),
    },
  },
  {
    encounter_id = "s3_wc_vixilath",
    instance_id = nil,
    instance_type = "raid",
    season = "season3",
    experimental = true,
    instance_name = "The Worldcore",
    name = "Vixilath",
    phases = { "PTR Phase 1", "PTR Phase 2" },
    mechanics = {
      ptr_screen_mech(
        "Vixilath Dispel / Rot",
        { "vixilath", "void rot", "corrupt" },
        "Provisional dispel/rot tracking pending live PTR tuning.",
        "dispel_alert", "experimental", 6, "high", 0.52, "dispel"
      ),
    },
  },
  {
    encounter_id = "s3_wc_gemellus_prime",
    instance_id = nil,
    instance_type = "raid",
    season = "season3",
    experimental = true,
    instance_name = "The Worldcore",
    name = "Gemellus Prime",
    phases = { "PTR Split Phase", "PTR Merge Phase" },
    mechanics = {
      ptr_screen_mech(
        "Gemellus Resonance",
        { "gemellus", "resonance", "twin pulse" },
        "Provisional raid burst window during twin synchronization.",
        "heal_check", "experimental", 8, "high", 0.53, "raid_wide"
      ),
    },
  },
  {
    encounter_id = "s3_wc_the_oracle",
    instance_id = nil,
    instance_type = "raid",
    season = "season3",
    experimental = true,
    instance_name = "The Worldcore",
    name = "The Oracle",
    phases = { "PTR Vision", "PTR Prophecy" },
    mechanics = {
      ptr_screen_mech(
        "Oracle Prophecy Burst",
        { "the oracle", "oracle", "prophecy", "vision" },
        "Expected raid-wide foresight burst and dispel triage.",
        "screen_banner", "experimental", 7, "high", 0.52, "phase"
      ),
    },
  },
  {
    encounter_id = "s3_wc_echo_of_archaedas",
    instance_id = nil,
    instance_type = "raid",
    season = "season3",
    experimental = true,
    instance_name = "The Worldcore",
    name = "Echo of Archaedas",
    phases = { "PTR Stone Phase", "PTR Construct Intermission" },
    mechanics = {
      ptr_screen_mech(
        "Archaedas Titan Slam",
        { "archaedas", "titan slam", "earthen", "stone burst" },
        "Provisional tank-buster and room tremor advisory.",
        "heal_check", "experimental", 6, "high", 0.54, "tank_buster"
      ),
    },
  },
  {
    encounter_id = "s3_wc_xalatath",
    instance_id = nil,
    instance_type = "raid",
    season = "season3",
    experimental = true,
    instance_name = "The Worldcore",
    name = "Xal'atath",
    phases = { "PTR Phase 1", "PTR Intermission", "PTR Finale" },
    mechanics = {
      ptr_screen_mech(
        "Xal'atath Void Finale",
        { "xal'atath", "xalatath", "dark heart", "harbinger" },
        "Expected end-boss multi-phase healing ramp; confirm mechanics on live PTR.",
        "heal_check", "experimental", 12, "critical", 0.56, "intermission"
      ),
    },
  },

  -- =========================================================================
  -- The Gearhold (Lair — Noctinaxx, 12.2.0 PTR)
  -- =========================================================================
  {
    encounter_id = "s3_gh_noctinaxx",
    instance_id = nil,
    instance_type = "lair",
    season = "season3",
    experimental = true,
    instance_name = "The Gearhold",
    name = "Noctinaxx",
    phases = { "PTR Gear Cycle", "PTR Overdrive" },
    mechanics = {
      ptr_screen_mech(
        "Noctinaxx Gear Surge",
        { "noctinaxx", "gearhold", "clockwork", "gear surge" },
        "Provisional lair burst window for Noctinaxx PTR testing.",
        "screen_banner", "experimental", 8, "high", 0.53, "raid_wide"
      ),
    },
  },

  -- =========================================================================
  -- Season 3 Mythic+ Dungeons (8 Dungeons — 12.2.0 PTR)
  -- =========================================================================
  {
    encounter_id = "s3_mp_thraegars_stand",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season3",
    experimental = true,
    instance_name = "Thraegar's Stand",
    name = "Thraegar's Stand",
    phases = { "PTR Dungeon Encounters" },
    mechanics = {
      ptr_screen_mech(
        "Thraegar's Stand Advisory",
        { "thraegar", "thraegar's stand", "stone shatter" },
        "Provisional dungeon healing check pending 12.2 PTR boss tuning.",
        "timeline", "experimental", 6, "medium", 0.50, "timer_only"
      ),
    },
  },
  {
    encounter_id = "s3_mp_magisters_terrace",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season3",
    experimental = true,
    instance_name = "Magisters' Terrace",
    name = "Magisters' Terrace",
    phases = { "PTR Dungeon Encounters" },
    mechanics = {
      ptr_screen_mech(
        "Magisters' Magic Dispel",
        { "magisters", "terrace", "kael", "arcane", "gravity" },
        "Provisional magic dispel & party burst advisory.",
        "dispel_alert", "experimental", 5, "high", 0.55, "dispel"
      ),
    },
  },
  {
    encounter_id = "s3_mp_maisara_caverns",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season3",
    experimental = true,
    instance_name = "Maisara Caverns",
    name = "Maisara Caverns",
    phases = { "PTR Dungeon Encounters" },
    mechanics = {
      ptr_screen_mech(
        "Maisara Cavern Check",
        { "maisara", "cavern", "spores", "tremor" },
        "Provisional dungeon rot/dispel note pending live PTR logs.",
        "heal_check", "experimental", 6, "medium", 0.50, "periodic"
      ),
    },
  },
  {
    encounter_id = "s3_mp_the_underrot",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season3",
    experimental = true,
    instance_name = "The Underrot",
    name = "The Underrot",
    phases = { "Leaxa", "Cragmaw", "Sporecaller Zancha", "Unbound Abomination" },
    mechanics = {
      ptr_screen_mech(
        "Underrot Disease / Rot",
        { "underrot", "leaxa", "cragmaw", "zancha", "tantrum", "decay" },
        "Heavy disease dispel and party tantrum healing advisory (12.2 tuning pending).",
        "dispel_alert", "experimental", 7, "high", 0.59, "dispel"
      ),
    },
  },
  {
    encounter_id = "s3_mp_iron_docks",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season3",
    experimental = true,
    instance_name = "Iron Docks",
    name = "Iron Docks",
    phases = { "Nok'gar", "Enforcers", "Oshir", "Skulloc" },
    mechanics = {
      ptr_screen_mech(
        "Iron Docks Burst Check",
        { "iron docks", "nok'gar", "oshir", "skulloc", "barrage" },
        "Provisional barrage/bleed healing check pending 12.2 tuning.",
        "heal_check", "experimental", 6, "high", 0.58, "periodic"
      ),
    },
  },
  {
    encounter_id = "s3_mp_sanguine_depths",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season3",
    experimental = true,
    instance_name = "Sanguine Depths",
    name = "Sanguine Depths",
    phases = { "Kryxis", "Executor Tarvold", "Beryllia", "General Kaal" },
    mechanics = {
      ptr_screen_mech(
        "Sanguine Depths Rite / Storm",
        { "sanguine", "kryxis", "tarvold", "beryllia", "kaal", "rite" },
        "Provisional high-damage ramp (Iron Spikes / Rite of Supremacy / Gloom Squall).",
        "heal_check", "experimental", 8, "critical", 0.60, "raid_wide"
      ),
    },
  },
  {
    encounter_id = "s3_mp_the_stonecore",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season3",
    experimental = true,
    instance_name = "The Stonecore",
    name = "The Stonecore",
    phases = { "Corborus", "Slabhide", "Ozruk", "High Priestess Azil" },
    mechanics = {
      ptr_screen_mech(
        "Stonecore Shatter / Tank",
        { "stonecore", "corborus", "slabhide", "ozruk", "azil", "shatter" },
        "Provisional shatter/crystal damage and tank-hit advisory.",
        "screen_banner", "experimental", 6, "high", 0.57, "tank_buster"
      ),
    },
  },
  {
    encounter_id = "s3_mp_uldaman_legacy_of_tyr",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season3",
    experimental = true,
    instance_name = "Uldaman: Legacy of Tyr",
    name = "Uldaman: Legacy of Tyr",
    phases = { "Lost Dwarves", "Bromach", "Sentinel Talondras", "Emberon", "Chrono-Lord Deios" },
    mechanics = {
      ptr_screen_mech(
        "Uldaman Wing / Quake Ramp",
        { "uldaman", "bromach", "talondras", "emberon", "deios", "wing buffet" },
        "Provisional bleed/quake/dispel advisory (12.2 tuning pending).",
        "heal_check", "experimental", 8, "high", 0.60, "raid_wide"
      ),
    },
  },
}
