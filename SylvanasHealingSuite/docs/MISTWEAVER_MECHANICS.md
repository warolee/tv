# Mistweaver Monk Mechanics — SylvanasHealingSuite

**Specialization:** Mistweaver Monk (`class_id = 10`, Sylvanas `spec_id = 2`, WoW Retail `WOW_SPEC_ID = 270`)  
**Verification Date:** `2026-12-24`  
**Authoritative Reference Dumps:**
- **Season 2 Live (Default):** `monk_live.txt` — WoW Midnight **`12.1.7.71586 Live`** (`seasonMode = "season2_live"`, `season3Experimental = false`)
- **Season 3 PTR (Feature-Flagged):** `monk_ptr.txt` — WoW Midnight **`12.2.0.71601 PTR`** (`seasonMode = "season3_ptr"` or `season3Experimental = true`)

**Files:** `specs/monk/spells_mistweaver.lua`, `specs/monk/season3_compat.lua`, `specs/monk/talents_mistweaver.lua`, `specs/monk/mistweaver.lua`.

## 1. Core Spell & Utility Coverage

| Ability / Mechanic | Modeling Status | Notes |
| --- | --- | --- |
| **Renewing Mist** (`115151` / buff `119611`) | Implemented | Charge-cap tracking, M+ target (`4`) vs Raid target (`8`), expiring `< 4.0 s` priority, `1.8%` mana. |
| **Vivify** (`116670`) | Implemented | Cleave target scoring across injured allies with active Renewing Mist, `Vivacious Vivification` (`392883`), `Zen Pulse` synergy, `3.0%` mana. |
| **Enveloping Mist** (`124682`) | Implemented | Tank/spike/Spiritfont/TFT-instant priority (`3.6%` mana). Dump discrepancy note: `124682` effect #2 shows `+10%` base (`+10%` Mist Wrap `197900`) vs historical `+30%`; configurable via `coeffOverrides`. |
| **Soothing Mist** (`115175`) | Implemented | Active channel check (`0.4%` mana/tick base), **Vital Expenditure** warning (`+300%` heal, `+200%` mana penalty = `3.0x` per tick). |
| **Essence Font** (`353937`) | **Removed (`11.0.0`)** | Explicitly modeled `applicable = false, removed_in = "11.0.0"` in `REMOVED_SPELLS` to prevent legacy regression. |
| **Sheilun's Gift** (`399491`) | Implemented | Cloud stack tracking (`sheilunCloudThreshold = 4`), `Tranquil Tea` interaction (`3.0%` mana). |
| **Thunder Focus Tea** (`116680`) | Implemented | Empowerment scoring (`Focused Thunder`, `Emperor's Elixir`), S3 `MID3` Void Cocoon note when S3 active. |
| **Revival / Restoral** (`115310` / `388615`) | Implemented | Mass magic (`Revival`) vs mass poison/disease (`Restoral`) differentiation (`4.374%` mana). |
| **Life Cocoon** (`116849`) | Implemented | Priority 1 emergency external (`lifeCocoonEmergencyPct = 32`), `Refreshment` Mana Tea stack grant note (`2.4%` mana). |
| **Celestials** | Implemented | `Invoke Yu'lon` (`322118`), `Invoke Chi-Ji` (`325197`), `Celestial Conduit` (`443028`), `Unity Within`. |
| **Fistweaving** | Implemented | `Jadefire Teachings` (`388026`), `Ancient Teachings`, `Teachings of the Monastery` (`202090`), `Jadefire Stomp` (`388193`), `Rising Sun Kick` (`107428`, strictly gated on `fw.in_melee`), `Rushing Wind Kick` (`467307`), `Blackout Kick`, `Spinning Crane Kick` (`101546`). |
| **Mastery: Gust of Mists** | Implemented | `249.48%` base (`gust_sp_coeff = 0.31185`), `Resplendent Mist` (`388020`) discrepancy transparently exposed via `coeffOverrides` (`+100%` in PTR dump vs `60–120%` Dec 3/15 notes). |
| **Mana Tea** (`115867`) | Implemented | Stack tracking, `Energizing Brew` / `Tranquil Tea` / `Refreshment` dual-season scaling, exported to `engine/mana_model.lua` via `mana_model_hooks.regen_potential`. |
| **Detox** (`115450`) | Implemented | Base Magic dispel; Poison & Disease unlocked dynamically via `Improved Detox` (`388874`) in descriptor `dispel_capabilities(ctx)`. Never flags Curse/Enrage. Numeric debuff types resolved strictly via `adapter:buff_types()` (`[BUG-09]` fix — zero hardcoded integers). |

## 2. Hero Talent Trees & Apex Modes

- **Conduit of the Celestials:** `Celestial Conduit`, `Unity Within`, `Heart of the Jade Serpent`, `Flight of the Red Crane`, `Strength of the Black Ox`, `Courage of the White Tiger`, `Jade Sanctuary`.
- **Master of Harmony:** `Aspect of Harmony` (Vitality pool), `Purified Spirit` (TFT expel note under PTR), `Coalescence`, `Harmonic Surge`, `Overwhelming Force`, `Endless Draught`, `Mantra of Purity`, `Clarity of Purpose`.
- **Apex Classification:** `spiritfont` (typical Raid) vs `apexless` (common M+).

## 3. Dual-Season Tier Sets

| Season | Bonus | Spell ID | Behavior |
| --- | --- | --- | --- |
| **S2 Live (Midnight S1 legacy)** | `MID1_2PC` / `MID1_4PC` | `1264840` / `1264841` | Supported in auto-detection & override when in S2 mode. |
| **S2 Live (Default active)** | `MID2_2PC` / `MID2_4PC` | `1296619` / `1296620` | RSK `+30%` dmg, RWK `+100%` heal; `4pc` free/no-CD proc `1296687` (RSK strictly requires `fw.in_melee`). |
| **S3 PTR (Feature-flagged)** | `MID3_2PC_PTR` / `MID3_4PC_PTR` | `1322239` / `1322240` | Zen Pulse applies **Void Cocoon** (`1325195`, 15 s); 4pc grants Zen Pulse `-5 s` TFT CD and Void Shatter (`1325225`) 5-target burst. Excluded from S2 `external_absorb_ids(ctx)` and blocked when S3 is off. |

## 4. Recommendation Priority Ladder (`M.recommend`)

1. Emergency Life Cocoon
2. Emergency Revival / Restoral
3. Detox dangerous dispels (Magic; Poison/Disease with Improved Detox; never Curse)
4. Free `MID2_4PC` RSK / RWK proc (`1296687`, RSK melee-gated)
5. Sheilun's Gift burst / Celestial Conduit / Invoke Yu'lon / Invoke Chi-Ji
6. Thunder Focus Tea empowerment
7. Enveloping Mist (tank / spike / Spiritfont / TFT instant)
8. Renewing Mist maintenance (charge cap / coverage / expiring `< 4 s`)
9. Vivify cleave (preferring Vivacious Vivification / Zen Pulse)
10. Mana Tea (stacks `>= manaTeaStackThreshold` & mana low)
11. Fistweaving damage-to-healing rotation
12. Idle / mana-conserve advice

`M.recommend(ctx)` reuses `ctx.spec_diag` when `ctx.spec_diag.spec_id == "monk_mistweaver"` to avoid double-running `M.analyze(ctx)`.
