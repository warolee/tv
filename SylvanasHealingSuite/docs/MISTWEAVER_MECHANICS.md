# Mistweaver Monk Mechanics — SylvanasHealingSuite `v0.2.0`

**Specialization:** Mistweaver Monk (`class_id = 10`, Sylvanas `spec_id = 2`, WoW Retail `WOW_SPEC_ID = 270`)  
**Verification Date:** `2026-12-25` (Phase 2 SimC Audit, commit `67e269a`)  
**Authoritative Reference Dumps:**
- **Season 2 Live (Default):** `monk_live.txt` — WoW Midnight **`12.1.7.71586 Live`** (`seasonMode = "season2_live"`, `season3Experimental = false`)
- **Season 3 PTR (Feature-Flagged):** `monk_ptr.txt` — WoW Midnight **`12.2.0.71601 PTR`** (`seasonMode = "season3_ptr"` or `season3Experimental = true`)

**Files:** `specs/monk/spells_mistweaver.lua`, `specs/monk/season3_compat.lua`, `specs/monk/talents_mistweaver.lua`, `specs/monk/mistweaver.lua`.

## 1. Core Spell, Talent & Utility Matrix (`v0.2.0` Audited)

| Ability / Mechanic | ID(s) | Status | Phase 2 SimC Audit Notes |
| --- | --- | --- | --- |
| **Renewing Mist** | `115151` / buff `119611` | Implemented | Charge-cap tracking, M+ target (`4`) vs Raid (`8`), expiring `< 4.0 s`, `1.8%` mana. **`Pool of Mists` (`173841`)** sets max charges to `3` (`[P2-BUG-09]`). Co-healer auras (`is_mine == false`) excluded (`[P2-BUG-06]`). |
| **Vivify** | `116670` | Implemented | Cleave scoring across injured allies with owned RM; `Vivacious Vivification` (`392883`) instant check; non-instant suppressed while moving (`[P2-BUG-05]`). |
| **Enveloping Mist** | `124682` | Implemented | Tank/spike/TFT-instant priority (`3.6%` mana). **`Spiritfont` (`1260565`)** reduces cast time by **`-50%` (`2.0s -> 1.0s`)**, **not** instant — suppressed while moving unless TFT/Chi-Ji instant (`[P2-BUG-05]`, `[P2-INFO-01]`). Dump shows `+10%` base (`+10%` Mist Wrap `197900`) vs historical `+30%` (configurable via `coeffOverrides`). |
| **Soothing Mist** | `115175` | Implemented | Active channel check (`0.4%` mana/tick base), **Vital Expenditure** warning (`+300%` heal, `+200%` mana = `3.0x`). |
| **Essence Font** | `353937` | **Removed (`11.0.0`)** | Explicitly marked `applicable = false, removed_in = "11.0.0"` in `REMOVED_SPELLS`. |
| **Sheilun's Gift** | `399491` / cloud `399497`, `399510` | Implemented | Cloud aura verified (`399497`/`399510`, `[P2-BUG-09]`); hard-cast suppressed while moving (`[P2-BUG-05]`). |
| **Thunder Focus Tea** | `116680` | Implemented | Empowerment scoring dynamically replaces `Rising Sun Kick` with `Rushing Wind Kick` when RWK is talented (`[P2-BUG-04]`). |
| **Revival / Restoral** | `115310` / `388615` | Implemented | Instant cast (permitted while moving); mass magic vs mass poison/disease differentiation (`4.374%` mana). |
| **Life Cocoon** | `116849` | Implemented | Priority 1 reactive emergency (`0s` horizon retains high confidence, `[P2-BUG-03]`); `Refreshment` Mana Tea stack grant note (`2.4%` mana). |
| **Celestials** | `322118` / `325197` / `443028` | Implemented | `Invoke Yu'lon`, `Invoke Chi-Ji`, `Celestial Conduit (443028)` (**castable while moving**), `Unity Within`. |
| **Rushing Wind Kick vs Rising Sun Kick** | `467307` vs `107428` | Implemented | **SimC `12.1.7`/`12.2.0`:** `RWK (467307)` **replaces** `RSK (107428)` when talented (`[P2-BUG-04]`); `test_mistweaver.lua` #20 verifies both talented and untalented paths. |
| **Fistweaving & Zen Pulse** | `388026`, `388023`/`347553`, `202090`, `388193`, `446334`, `101546` | Implemented | Verified `Ancient Teachings` (`388023`/`347553`) and `Zen Pulse` proc `446334` (`[P2-BUG-09]`). |
| **Mastery: Gust of Mists** | `388020` | Implemented | `249.48%` base (`gust_sp_coeff = 0.31185`); `Resplendent Mist` PTR discrepancy (`+100%` vs `60–120%`) exposed via `coeffOverrides`. |
| **Mana Tea** | `115294` / stacks `115867` | Implemented | **Castable while moving** (`-40%` movement speed penalty). **Coefficient note (`[P2-INFO-01]`):** SimC scaled value is `0.0288` vs configurable baseline `0.0300` (`mana_tea_base_mana_restore_pct`). |
| **Detox** | `115450` / `388874` | Implemented | Base Magic dispel; Poison/Disease gated on `Improved Detox` (`388874`); never Curse/Enrage; numeric types strictly via `adapter:buff_types()`. |
| **Spear Hand Strike** | `116705` | **Unavailable to MW** | Explicitly marked `mistweaver_available = false` (`[P2-BUG-09]`); excluded from Mistweaver interrupt promises. |

## 2. Moving-Cast Rules (`[P2-BUG-05]`)

| Spell / Action | Castable While Moving? | Behavior When `player_moving == true` |
| --- | --- | --- |
| `Renewing Mist`, `Life Cocoon`, `Revival`, `Restoral`, `TFT`, `Detox`, `Invoke Yu'lon/Chi-Ji` | **Yes** (instant) | Recommended normally |
| `Celestial Conduit (443028)` | **Yes** (moving channel) | Recommended normally |
| `Mana Tea (115294)` | **Yes** (`-40%` move speed) | Recommended normally |
| `Vivify (116670)` | **Only with `Vivacious Vivification` (`392883`)** | Hard-cast suppressed |
| `Enveloping Mist (124682)` | **Only with `TFT` or `Chi-Ji` instant** | Hard-cast & `Spiritfont` (`1.0s`) suppressed |
| `Sheilun's Gift (399491)` | **No** | Suppressed |

## 3. Hero Talent Trees & Dual-Season Tier Sets

- **Conduit of the Celestials** & **Master of Harmony** hero trees detected cleanly via `talents_mistweaver.lua` (batched single optimistic `pcall` with per-spell fallback).
- **S2 Live Default (`season2_live`):** `MID1` (`1264840`/`1264841`) legacy & `MID2` (`1296619`/`1296620`, free/no-CD proc `1296687`, RSK melee-gated).
- **S3 PTR Flag (`season3_ptr`):** `MID3` (`1322239`/`1322240`), `Void Cocoon` (`1325195`), `Void Shatter` (`1325225`) — strictly gated off when S3 is disabled.

## 4. Multi-Mistweaver Aura Ownership (`[P2-BUG-06]`)

`find_owned_aura()` filters out `Renewing Mist` / `Enveloping Mist` auras flagged `is_mine == false` from local coverage counts and tracks them separately in `rm_coverage.cohealer_count` so another Mistweaver's HoTs never mask missing personal coverage.
