--[[ SylvanasHealingSuite — data/encounters_midnight_s2.lua
     Midnight Season 2 (12.1.7 Live) encounter advisory definitions:
       - The Venomous Abyss (8 raid bosses)
       - The Unbinding of Kith'ix (1-boss raid, 12.1.5)
       - Tidebound Grotto (Nymrissa Wavecaller lair)
       - All 8 Season 2 Mythic+ dungeons
     HONESTY NOTICE: Exact Blizzard numeric spell IDs and instance IDs were not
     verified in local SimC dumps; all entries use `spell_id = nil`,
     `instance_id = nil`, plain lowercase DBM/BigWigs keywords, and screen-space
     advisories only (zero fabricated world coordinates).
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local SRC = "season2_guide_notes_2026_12"
local VER = "12.1.x"

local function screen_mech(name, keywords, desc, kind, role, duration, severity, confidence, timing_kind)
  return {
    spell_id = nil,
    name = name,
    keywords = keywords,
    description = desc,
    timing = { kind = timing_kind or "timer_only", notes = "Matched via DBM/BigWigs plain text timer." },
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
    experimental = false,
  }
end

return {
  -- =========================================================================
  -- The Venomous Abyss (8-boss Raid — Midnight Season 2 Live)
  -- =========================================================================
  {
    encounter_id = "s2_va_nekzali",
    instance_id = nil,
    instance_type = "raid",
    season = "season2",
    instance_name = "The Venomous Abyss",
    name = "Nek'zali the Soulcoiler",
    phases = { "Phase 1: Coiling Assault", "Phase 2: Soul Harvest" },
    mechanics = {
      screen_mech(
        "Soulcoil Ramp",
        { "soulcoil", "soul coil", "coiling", "soul harvest" },
        "Sustained raid rot window; pre-spread HoTs and plan a healer cooldown.",
        "heal_check", "warning", 12, "high", 0.72, "raid_wide"
      ),
      screen_mech(
        "Venom Dispel",
        { "soul venom", "venomous coil", "soul dispel" },
        "Coordinated poison/magic dispel check; avoid overlapping clears if debuff splashes.",
        "dispel_alert", "dispel", 6, "high", 0.68, "dispel"
      ),
    },
  },
  {
    encounter_id = "s2_va_entombed_sentinels",
    instance_id = nil,
    instance_type = "raid",
    season = "season2",
    instance_name = "The Venomous Abyss",
    name = "Entombed Sentinels",
    phases = { "Phase 1: Awakened Wardens", "Phase 2: Overcharge" },
    mechanics = {
      screen_mech(
        "Sentinel Tank Hit",
        { "entombed", "sentinel strike", "stone slam", "warden" },
        "Heavy tank spike damage; monitor active mitigation and external availability.",
        "screen_banner", "danger", 4, "high", 0.68, "tank_buster"
      ),
      screen_mech(
        "Vault Pulse",
        { "overcharge", "tomb pulse", "seismic", "quake" },
        "Group-wide pulsing damage requiring staged healing coverage.",
        "heal_check", "warning", 8, "high", 0.66, "raid_wide"
      ),
    },
  },
  {
    encounter_id = "s2_va_lost_explorers",
    instance_id = nil,
    instance_type = "raid",
    season = "season2",
    instance_name = "The Venomous Abyss",
    name = "The Lost Explorers",
    phases = { "Council Phase", "Enraged Survivor" },
    mechanics = {
      screen_mech(
        "Explorer Crossfire",
        { "explorer", "crossfire", "flare", "volleys" },
        "Multi-target spot damage across ranged/melee camps.",
        "heal_check", "warning", 7, "medium", 0.66, "periodic"
      ),
      screen_mech(
        "Expedition Curse / Toxin",
        { "relic toxin", "expedition", "plague", "poison" },
        "Prioritize dispels on low-HP targets before raid pulse overlap.",
        "dispel_alert", "dispel", 5, "high", 0.65, "dispel"
      ),
    },
  },
  {
    encounter_id = "s2_va_vashnik",
    instance_id = nil,
    instance_type = "raid",
    season = "season2",
    instance_name = "The Venomous Abyss",
    name = "Vashnik the Malignant",
    phases = { "Phase 1: Malignancy", "Phase 2: Spread Rot" },
    mechanics = {
      screen_mech(
        "Malignant Outbreak",
        { "vashnik", "malignant", "outbreak", "blight" },
        "Heavy DoT spreading across the raid; top lowest targets and prepare revival/burst.",
        "heal_check", "danger", 10, "critical", 0.72, "raid_wide"
      ),
      screen_mech(
        "Bile Spread",
        { "bile", "malignant spread", "rupture" },
        "Spread-driven burst event; stabilize affected players as debuffs expire.",
        "screen_banner", "spread", 6, "high", 0.68, "timer_only"
      ),
    },
  },
  {
    encounter_id = "s2_va_sszorak",
    instance_id = nil,
    instance_type = "raid",
    season = "season2",
    instance_name = "The Venomous Abyss",
    name = "Sszorak",
    phases = { "Phase 1: Venom Fang", "Phase 2: Submerge" },
    mechanics = {
      screen_mech(
        "Sszorak Breath / Ramp",
        { "sszorak", "acid wave", "venom surge", "submerge" },
        "Frontal/room-wide damage spike; track timer on 30s timeline.",
        "timeline", "danger", 6, "high", 0.67, "raid_wide"
      ),
      screen_mech(
        "Poison Soak Advisory",
        { "acid soak", "venom pool", "soak" },
        "Post-soak healing check on assigned soak players.",
        "heal_check", "soak", 5, "high", 0.65, "timer_only"
      ),
    },
  },
  {
    encounter_id = "s2_va_twin_fangs",
    instance_id = nil,
    instance_type = "raid",
    season = "season2",
    instance_name = "The Venomous Abyss",
    name = "The Twin Fangs",
    phases = { "Dual Fangs", "Synchronized Strike" },
    mechanics = {
      screen_mech(
        "Twin Fang Sync",
        { "twin fangs", "synchronized", "dual strike", "fang lash" },
        "Paired tank and raid burst; watch both tanks simultaneously.",
        "heal_check", "danger", 8, "critical", 0.70, "raid_wide"
      ),
      screen_mech(
        "Venomous Bite Dispel",
        { "fang bite", "neurotoxin", "paralytic" },
        "Remove dispellable venom stacks before next synchronized strike.",
        "dispel_alert", "dispel", 5, "high", 0.66, "dispel"
      ),
    },
  },
  {
    encounter_id = "s2_va_coiled_altar",
    instance_id = nil,
    instance_type = "raid",
    season = "season2",
    instance_name = "The Venomous Abyss",
    name = "The Coiled Altar",
    phases = { "Ritual Waves", "Altar Overdrive" },
    mechanics = {
      screen_mech(
        "Altar Ritual Wave",
        { "coiled altar", "ritual", "altar pulse", "offering" },
        "Escalating raid damage wave; preserve major healing cooldowns for late stacks.",
        "heal_check", "warning", 10, "high", 0.70, "raid_wide"
      ),
      screen_mech(
        "Altar Stack Check",
        { "altar stack", "constrict", "convergence" },
        "Group stack damage followed by spot healing pressure.",
        "screen_banner", "stack", 5, "high", 0.66, "timer_only"
      ),
    },
  },
  {
    encounter_id = "s2_va_ulatek",
    instance_id = nil,
    instance_type = "raid",
    season = "season2",
    instance_name = "The Venomous Abyss",
    name = "Ula'tek",
    phases = { "Phase 1: Coil of the Deep", "Intermission: Venom Tide", "Phase 3: Final Ascension" },
    mechanics = {
      screen_mech(
        "Ula'tek Venom Tide",
        { "ula'tek", "ulatek", "venom tide", "abyssal coil" },
        "End-boss raid healing check; coordinate full raid ramp and externals.",
        "heal_check", "danger", 12, "critical", 0.75, "intermission"
      ),
      screen_mech(
        "Serpent's Curse",
        { "serpent", "ascension", "soul rot", "abyssal venom" },
        "High-priority dispels and emergency single-target stabilization.",
        "dispel_alert", "dispel", 6, "critical", 0.70, "dispel"
      ),
    },
  },

  -- =========================================================================
  -- The Unbinding of Kith'ix (1-boss Raid — 12.1.5)
  -- =========================================================================
  {
    encounter_id = "s2_kithix",
    instance_id = nil,
    instance_type = "raid",
    season = "season2",
    instance_name = "The Unbinding of Kith'ix",
    name = "Kith'ix",
    phases = { "Phase 1: Shackles", "Phase 2: Unbound" },
    mechanics = {
      screen_mech(
        "Unbinding Burst",
        { "kith'ix", "kithix", "unbinding", "void shatter" },
        "Heavy raid burst on shackle breaks; pre-blanket HoTs before timer hits 0.",
        "heal_check", "danger", 8, "critical", 0.72, "phase"
      ),
      screen_mech(
        "Whispering Affliction",
        { "whisper", "shackle", "shadow bind" },
        "Spot-heal and dispel afflicted players during transition.",
        "dispel_alert", "dispel", 5, "high", 0.68, "dispel"
      ),
    },
  },

  -- =========================================================================
  -- Tidebound Grotto (Lair — Nymrissa Wavecaller)
  -- =========================================================================
  {
    encounter_id = "s2_lair_nymrissa",
    instance_id = nil,
    instance_type = "lair",
    season = "season2",
    instance_name = "Tidebound Grotto",
    name = "Nymrissa Wavecaller",
    phases = { "Tidal Surge", "Riptide Phase" },
    mechanics = {
      screen_mech(
        "Wavecaller Surge",
        { "nymrissa", "wavecaller", "tidal surge", "riptide" },
        "Lair-wide tidal damage ramp; watch ranged positioning and HoT uptime.",
        "heal_check", "warning", 8, "high", 0.68, "raid_wide"
      ),
      screen_mech(
        "Brine Dispel",
        { "brine", "crushing tide", "undertow" },
        "Clear priority debuffs before knockback/tidal wave overlap.",
        "dispel_alert", "dispel", 5, "high", 0.65, "dispel"
      ),
    },
  },

  -- =========================================================================
  -- Season 2 Mythic+ Dungeons (8 Dungeons)
  -- =========================================================================
  {
    encounter_id = "s2_mp_altar_of_fangs",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season2",
    instance_name = "Altar of Fangs",
    name = "Altar of Fangs",
    phases = { "Rav'i", "Writhing Coil", "Zul'jan" },
    mechanics = {
      screen_mech(
        "Heavy Poison Dispel",
        { "rav'i", "ravi", "poison", "venom", "toxic", "neuro" },
        "Altar of Fangs heavy poison dispel check; hold dispel for high-stack/lethal ticks.",
        "dispel_alert", "dispel", 6, "critical", 0.75, "dispel"
      ),
      screen_mech(
        "Writhing Coil Rot",
        { "writhing coil", "coil", "constricting", "constriction" },
        "Sustained party rot on Writhing Coil; rotate spot-heals and group throughput.",
        "heal_check", "danger", 8, "high", 0.73, "periodic"
      ),
      screen_mech(
        "Zul'jan Ritual Burst",
        { "zul'jan", "zuljan", "fang ritual", "blood venom" },
        "Heavy burst + dispel overlap on Zul'jan; save a major cooldown for overlap windows.",
        "heal_check", "danger", 10, "critical", 0.74, "raid_wide"
      ),
    },
  },
  {
    encounter_id = "s2_mp_murder_row",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season2",
    instance_name = "Murder Row",
    name = "Murder Row",
    phases = { "Street Ambush", "Boss Encounters" },
    mechanics = {
      screen_mech(
        "Ambush Bleed / Poison",
        { "murder row", "bleed", "blade", "garrote", "shadow step" },
        "Spiky party damage and bleeds; prioritize injured DPS and tank stabilization.",
        "heal_check", "warning", 6, "high", 0.67, "periodic"
      ),
      screen_mech(
        "Black-Alley Dispel",
        { "dosed", "sludge", "curse", "toxin" },
        "Dispellable debuffs requiring rapid triage during tight pulls.",
        "dispel_alert", "dispel", 5, "high", 0.66, "dispel"
      ),
    },
  },
  {
    encounter_id = "s2_mp_den_of_nalorakk",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season2",
    instance_name = "Den of Nalorakk",
    name = "Den of Nalorakk",
    phases = { "Bear Aspect", "Guardian Gauntlet" },
    mechanics = {
      screen_mech(
        "Nalorakk Brutal Roar",
        { "nalorakk", "roar", "maul", "savage", "smash" },
        "Tank slam and party-wide roar damage; pre-shield/external on high tyrannical keys.",
        "heal_check", "danger", 6, "high", 0.68, "raid_wide"
      ),
      screen_mech(
        "Spirit Affliction",
        { "spirit", "hex", "ward", "frenzy" },
        "Quick triage advisory for debuffs/enrage spikes in Den of Nalorakk.",
        "dispel_alert", "dispel", 5, "medium", 0.65, "dispel"
      ),
    },
  },
  {
    encounter_id = "s2_mp_blinding_vale",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season2",
    instance_name = "The Blinding Vale",
    name = "The Blinding Vale",
    phases = { "Radiant Glade", "Sanctum Finale" },
    mechanics = {
      screen_mech(
        "Solar Flare Burst",
        { "blinding vale", "blinding", "solar", "radiant", "glare" },
        "Sharp party-wide magic damage; check line-of-sight and top group before recast.",
        "heal_check", "warning", 6, "high", 0.67, "raid_wide"
      ),
      screen_mech(
        "Searing Magic Dispel",
        { "searing", "scorch", "lightburn", "dazzle" },
        "High-value magic dispel during overlapping AoE damage.",
        "dispel_alert", "dispel", 5, "high", 0.65, "dispel"
      ),
    },
  },
  {
    encounter_id = "s2_mp_voidscar_arena",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season2",
    instance_name = "Voidscar Arena",
    name = "Voidscar Arena",
    phases = { "Arena Waves", "Champion Duel" },
    mechanics = {
      screen_mech(
        "Voidscar Execute Window",
        { "voidscar", "arena", "void burst", "void lash", "rift" },
        "High burst damage windows on duel champions; hold emergency externals.",
        "heal_check", "danger", 6, "high", 0.67, "tank_buster"
      ),
      screen_mech(
        "Arena Debuff Clear",
        { "void mark", "shadowbrand", "scarred", "entropy" },
        "Dispel or spot-heal marked arena targets promptly.",
        "dispel_alert", "dispel", 5, "high", 0.65, "dispel"
      ),
    },
  },
  {
    encounter_id = "s2_mp_kings_rest",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season2",
    instance_name = "Kings' Rest",
    name = "Kings' Rest",
    phases = { "Serpent / Mchimba", "Council of Tribes", "Dazar" },
    mechanics = {
      screen_mech(
        "Gold / Poison Spit Triage",
        { "kings' rest", "spit gold", "mchimba", "entomb", "severing" },
        "Spot-healing pressure on isolated debuff targets (Spit Gold / Severing Axe).",
        "heal_check", "warning", 7, "high", 0.72, "periodic"
      ),
      screen_mech(
        "Kings' Rest Dispel",
        { "shadow of zul", "poison nova", "seductive", "purify" },
        "Priority dispel / magic / poison cleanup during Council and trash pulls.",
        "dispel_alert", "dispel", 5, "high", 0.70, "dispel"
      ),
    },
  },
  {
    encounter_id = "s2_mp_temple_of_sethraliss",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season2",
    instance_name = "Temple of Sethraliss",
    name = "Temple of Sethraliss",
    phases = { "Adderis & Aspix", "Merektha", "Galvazzt", "Avatar of Sethraliss" },
    mechanics = {
      screen_mech(
        "Avatar Healing Phase",
        { "avatar of sethraliss", "sethraliss", "heart of", "healer check", "pulse" },
        "Final-boss healing phase: pump maximum single-target healing into the Avatar while clearing hex/poison.",
        "heal_check", "danger", 15, "critical", 0.75, "heal_check"
      ),
      screen_mech(
        "Plague / Static Dispel",
        { "galvazzt", "merektha", "plague", "neuro", "conduct", "static" },
        "Clear lethal magic/poison debuffs and stabilize party during high rot.",
        "dispel_alert", "dispel", 6, "high", 0.72, "dispel"
      ),
    },
  },
  {
    encounter_id = "s2_mp_ruby_life_pools",
    instance_id = nil,
    instance_type = "dungeon",
    season = "season2",
    instance_name = "Ruby Life Pools",
    name = "Ruby Life Pools",
    phases = { "Melidrussa", "Kokia Blazehoof", "Kyrakka & Erkhart" },
    mechanics = {
      screen_mech(
        "Ruby Storm / Hailstorm",
        { "ruby life", "hailstorm", "inferno", "cinder", "storm" },
        "High AoE burst (Hailstorm / Inferno / Interrupting Cloudburst); ramp HoTs ahead of timer.",
        "heal_check", "danger", 8, "critical", 0.73, "raid_wide"
      ),
      screen_mech(
        "Ember / Frostbite Dispel",
        { "melidrussa", "kokia", "kyrakka", "chill", "frostbite", "sear" },
        "Dispel magic/debuff stacks quickly during overlapping storm damage.",
        "dispel_alert", "dispel", 5, "high", 0.70, "dispel"
      ),
    },
  },
}
