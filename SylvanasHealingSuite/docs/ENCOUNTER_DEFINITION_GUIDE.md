# Encounter Definition Guide — SylvanasHealingSuite `v0.2.0`

**Schema & Compiler:** `drawing/encounter_schema.lua`  
**Bridge:** `drawing/encounter_bridge.lua` (`EncounterBridge.build_default_library({ include_s3 = true|false })`)  
**Bundled Data:**
- `data/encounters_midnight_s2.lua` (**18 Season 2 Live encounters**, `37` mechanics — default active)
- `data/encounters_midnight_s3_ptr.lua` (**17 Season 3 PTR encounters**, `17` mechanics — all tagged `season = "season3", experimental = true`)

## 1. Required Encounter Fields

Every encounter table validated by `EncounterSchema.compile_library(defs)` specifies:

- `encounter_id` (unique string; duplicates rejected)
- `instance_id` (integer or `nil` when unverified — never fabricated!)
- `instance_type` (`"raid"`, `"lair"`, or `"dungeon"`)
- `season` (`"season2"` or `"season3"`)
- `experimental` (`true` for PTR / unverified encounter entries; enforced by both `RuntimeManager` and `EncounterBridge`)
- `instance_name` (human-readable name matching BigWigs/DBM/Sylvanas)
- `name` (boss or dungeon name)
- `phases` (ordered phase labels or `{ hp_pct, phase, npc_id }` threshold tables; string labels such as `"intermission"` supported in `v0.2.0`)
- `mechanics` (array of mechanic definitions — see below)

## 2. Mechanic Definition Fields

- `id` / `spell_id` (`nil` when unverified — never guess boss spell IDs!)
- `keywords` (lowercase plain literal substrings only — regex pipe `|` and uppercase letters are rejected by `encounter_schema.lua`)
- `description`, `category`, `severity` (`"low"`, `"medium"`, `"high"`, `"critical"`)
- `duration`, `timing_note`
- `confidence` (`[0.0, 1.0]`; S3 PTR entries stay strictly in `[0.50, 0.60]`)
- `data_source` (`"season2_guide_notes_2026_12"`, `"ptr_12_2_notes_2026_12"`, etc.)
- `visual` (`shape`, `radius`, `space`, `role`, `position_known`)
  - **Strict Position Rule:** Unpositioned world visuals (`position_known ~= true`) are automatically downgraded by `EncounterBridge` to `space = "screen"`, `shape = "screen_banner"`, `pos = nil`.
- `experimental` (`true` for PTR mechanics; hidden unless `drawing.showExperimental = true`)
- `version_compat` (e.g., `"12.1.x"`, `"12.2.0-ptr"`)

## 3. Bundled Coverage (`35` Encounters, `54` Mechanics, `0` World Coords)

- **Season 2 Live (18 encounters, 37 mechanics, 0 schema errors):** *The Venomous Abyss* (8 bosses), *The Unbinding of Kith'ix*, *Tidebound Grotto* lair, and 8 S2 M+ dungeons (*Altar of Fangs*, *Murder Row*, *Den of Nalorakk*, *The Blinding Vale*, *Voidscar Arena*, *Kings' Rest*, *Temple of Sethraliss*, *Ruby Life Pools*).
- **Season 3 PTR (17 encounters, 17 mechanics, 0 schema errors, all `experimental = true`):** *The Worldcore* (8 bosses), *The Gearhold* lair, and 8 S3 M+ dungeons (*Thraegar's Stand*, *Magisters' Terrace*, *Maisara Caverns*, *The Underrot*, *Iron Docks*, *Sanguine Depths*, *The Stonecore*, *Uldaman: Legacy of Tyr*).

## 4. Multi-Encounter Registration & Dynamic Selection (`[P2-BUG-07]`, `[P2-BUG-12]`)

- `EncounterState:register_encounter(def)` stores definitions keyed by `encounter_id`/`id`/`name` and merges `spell_categories` without clobbering prior entries (`[BUG-03]`).
- Active encounter state uses `_active_encounter_def` independently from the registered map so dynamic switching and string phase labels (`set_phase("intermission")`) never mutate or drop registered definitions (`[P2-BUG-07]`).
- `EncounterBridge.build_default_library({ include_s3 = false })` compiles strictly the `18` S2 definitions (`{ include_s3 = true }` compiles all `35`, `[P2-BUG-12]`).
- Toggling Season 3 PTR off invokes `clear_encounters()` and re-registers only Season 2 definitions (`[BUG-17]`). See `docs/ENCOUNTER_AUDIT_REPORT.md` for the full 35-entry audit table.
