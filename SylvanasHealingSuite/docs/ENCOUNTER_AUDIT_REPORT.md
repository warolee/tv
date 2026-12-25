# Encounter Drawing & 35-Definition Audit Report — SylvanasHealingSuite `v0.2.0`

**Verification Date:** `2026-12-25`  
**Modules Audited:** `drawing/geometry.lua`, `drawing/palette.lua`, `drawing/primitives.lua`, `drawing/encounter_schema.lua`, `drawing/encounter_bridge.lua`, `drawing/draw_engine.lua`, `data/encounters_midnight_s2.lua`, `data/encounters_midnight_s3_ptr.lua`  
**Automated Tests:** `tests/test_drawing.lua` (`24` tests) + `tests/test_phase2_scenarios.lua` (`drawing 43–58`, `16` tests)

---

## 1. Summary of All 35 Bundled Encounter Definitions

| Dataset | Encounters | Mechanics | `instance_id` | `spell_id` | `experimental` | Confidence Range | Fabricated World Coords |
| --- | ---: | ---: | --- | --- | --- | --- | ---: |
| **Season 2 Live** (`encounters_midnight_s2.lua`) | **`18`** | `37` | `nil` (all 18) | `nil` (all 37) | `nil` / `false` | `0.65–0.75` | **`0`** |
| **Season 3 PTR** (`encounters_midnight_s3_ptr.lua`) | **`17`** | `17` | `nil` (all 17) | `nil` (all 17) | **`true`** (all 17) | `0.50–0.60` | **`0`** |
| **Combined (`build_default_library`)** | **`35`** | **`54`** | `nil` | `nil` | S3 strictly gated | `0.50–0.75` | **`0`** |

> **Honesty Verification:** Zero Blizzard numeric `instance_id`s, zero boss `spell_id`s, and zero world coordinates were fabricated. Every mechanic uses plain lowercase DBM/BigWigs keyword matching (`|` regex pipes and uppercase rejected by `encounter_schema.lua`) and `space = "screen"`, `position_known = false`, downgrading any unpositioned visual to `screen_banner` (`pos = nil`).

---

## 2. Season 2 Live Encounters (`18` Encounters, `37` Mechanics)

| # | `encounter_id` | Instance | Mechanics | `experimental` | Confidence | `instance_id` | World Coords |
| ---: | --- | --- | ---: | --- | --- | --- | ---: |
| 1 | `s2_va_nekzali` | The Venomous Abyss | 2 | `false`/`nil` | `0.68–0.72` | `nil` | `0` |
| 2 | `s2_va_entombed_sentinels` | The Venomous Abyss | 2 | `false`/`nil` | `0.66–0.68` | `nil` | `0` |
| 3 | `s2_va_lost_explorers` | The Venomous Abyss | 2 | `false`/`nil` | `0.65–0.66` | `nil` | `0` |
| 4 | `s2_va_vashnik` | The Venomous Abyss | 2 | `false`/`nil` | `0.68–0.72` | `nil` | `0` |
| 5 | `s2_va_sszorak` | The Venomous Abyss | 2 | `false`/`nil` | `0.65–0.67` | `nil` | `0` |
| 6 | `s2_va_twin_fangs` | The Venomous Abyss | 2 | `false`/`nil` | `0.66–0.70` | `nil` | `0` |
| 7 | `s2_va_coiled_altar` | The Venomous Abyss | 2 | `false`/`nil` | `0.66–0.70` | `nil` | `0` |
| 8 | `s2_va_ulatek` | The Venomous Abyss | 2 | `false`/`nil` | `0.70–0.75` | `nil` | `0` |
| 9 | `s2_kithix` | The Unbinding of Kith'ix | 2 | `false`/`nil` | `0.68–0.72` | `nil` | `0` |
| 10 | `s2_lair_nymrissa` | Tidebound Grotto | 2 | `false`/`nil` | `0.65–0.68` | `nil` | `0` |
| 11 | `s2_mp_altar_of_fangs` | Altar of Fangs | 3 | `false`/`nil` | `0.73–0.75` | `nil` | `0` |
| 12 | `s2_mp_murder_row` | Murder Row | 2 | `false`/`nil` | `0.66–0.67` | `nil` | `0` |
| 13 | `s2_mp_den_of_nalorakk` | Den of Nalorakk | 2 | `false`/`nil` | `0.65–0.68` | `nil` | `0` |
| 14 | `s2_mp_blinding_vale` | The Blinding Vale | 2 | `false`/`nil` | `0.65–0.67` | `nil` | `0` |
| 15 | `s2_mp_voidscar_arena` | Voidscar Arena | 2 | `false`/`nil` | `0.65–0.67` | `nil` | `0` |
| 16 | `s2_mp_kings_rest` | Kings' Rest | 2 | `false`/`nil` | `0.70–0.72` | `nil` | `0` |
| 17 | `s2_mp_temple_of_sethraliss` | Temple of Sethraliss | 2 | `false`/`nil` | `0.72–0.75` | `nil` | `0` |
| 18 | `s2_mp_ruby_life_pools` | Ruby Life Pools | 2 | `false`/`nil` | `0.70–0.73` | `nil` | `0` |

## 3. Season 3 PTR Encounters (`17` Encounters, `17` Mechanics — Feature-Flagged)

| # | `encounter_id` | Instance | Mechanics | `experimental` | Confidence | `instance_id` | World Coords |
| ---: | --- | --- | ---: | --- | --- | --- | ---: |
| 1 | `s3_wc_azhemoth` | The Worldcore | 1 | `true` | `0.54` | `nil` | `0` |
| 2 | `s3_wc_kethrezar` | The Worldcore | 1 | `true` | `0.55` | `nil` | `0` |
| 3 | `s3_wc_eccutus` | The Worldcore | 1 | `true` | `0.52` | `nil` | `0` |
| 4 | `s3_wc_vixilath` | The Worldcore | 1 | `true` | `0.52` | `nil` | `0` |
| 5 | `s3_wc_gemellus_prime` | The Worldcore | 1 | `true` | `0.53` | `nil` | `0` |
| 6 | `s3_wc_the_oracle` | The Worldcore | 1 | `true` | `0.52` | `nil` | `0` |
| 7 | `s3_wc_echo_of_archaedas` | The Worldcore | 1 | `true` | `0.54` | `nil` | `0` |
| 8 | `s3_wc_xalatath` | The Worldcore | 1 | `true` | `0.56` | `nil` | `0` |
| 9 | `s3_gh_noctinaxx` | The Gearhold | 1 | `true` | `0.53` | `nil` | `0` |
| 10 | `s3_mp_thraegars_stand` | Thraegar's Stand | 1 | `true` | `0.50` | `nil` | `0` |
| 11 | `s3_mp_magisters_terrace` | Magisters' Terrace | 1 | `true` | `0.55` | `nil` | `0` |
| 12 | `s3_mp_maisara_caverns` | Maisara Caverns | 1 | `true` | `0.50` | `nil` | `0` |
| 13 | `s3_mp_the_underrot` | The Underrot | 1 | `true` | `0.59` | `nil` | `0` |
| 14 | `s3_mp_iron_docks` | Iron Docks | 1 | `true` | `0.58` | `nil` | `0` |
| 15 | `s3_mp_sanguine_depths` | Sanguine Depths | 1 | `true` | `0.60` | `nil` | `0` |
| 16 | `s3_mp_the_stonecore` | The Stonecore | 1 | `true` | `0.57` | `nil` | `0` |
| 17 | `s3_mp_uldaman_legacy_of_tyr` | Uldaman: Legacy of Tyr | 1 | `true` | `0.60` | `nil` | `0` |

---

## 4. Drawing Engine Audit Matrix

| Area | Status | Evidence |
| --- | --- | --- |
| Geometry (`dist`, `dist2`, `dist_xy`, `advance`, `in_circle`, `in_ring`, `in_cone`, `in_polygon`, loop generators) | **PASS** | Handles `±pi` wrap, concave polygons, `NaN`/`±inf` closed-fail, plain-table fast paths (`2037a29`). |
| Primitives (`circle`, `ring`, `line`, `arc`, `cone`, `polygon`, `text`, `countdown_timer`, `world_marker`, `screen_marker`, `range_indicator`) | **PASS** | Native 3D + `w2s` 2D fallback + off-screen rejection (`drawing 46–50`). |
| Colorblind Palettes (`default`, `deuteranopia`, `protanopia`, `tritanopia`, `high_contrast`) | **PASS** | 21 roles, cached `RESOLVER_CACHE`, non-mutating RGBA scaling `[0, 255]` (`drawing 52`). |
| Density Budget & Visibility Flags | **PASS** | `maxPrimitivesPerFrame` cap sets `truncated = true`; all 6 layer toggles independently suppress output (`drawing 53`). |
| S3 Feature-Flag Isolation | **PASS** | `build_default_library({ include_s3 = false })` returns `18`; `{ include_s3 = true }` returns `35` (`drawing 45`). |
| Screen-Space Banner Fallback | **PASS** | Unpositioned mechanics always stay `space = "screen"` / `screen_banner` with `pos = nil` (`drawing 54`). |
| Rendering Fault Isolation | **PASS** | `a:set_graphics_fault(true)` throws on every graphics call without disrupting `RuntimeManager:tick_analysis()` (`drawing 55`). |
| Lifecycle Cleanup (`[P2-BUG-08]`) | **PASS** | Cleared on encounter end, player death (`player_dead`), zoning, spec swap (`inactive_spec`), and `on_unload()` (`drawing 56–58`). |
| LuaJIT Trace Blacklists | **PASS** | `primitives.lua:21` & `:34` fast-pathed -> **`0` blacklists** (`2037a29`). |
| Live-Client Visual Check | **PENDING** | See `docs/LIVE_VALIDATION_CHECKLIST.md`. |
