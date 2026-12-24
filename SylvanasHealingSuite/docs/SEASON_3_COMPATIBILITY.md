# Dual-Season Compatibility (Midnight S2 Live & S3 PTR) — SylvanasHealingSuite

**Verification Date:** `2026-12-24`  
**Default Active Mode:** `seasonMode = "season2_live"`, `season3Experimental = false`  
**Feature-Flagged Mode:** `seasonMode = "season3_ptr"` or `season3Experimental = true`

## 1. Authoritative Sources

| Source | Build | Role |
| --- | --- | --- |
| `monk_live.txt` (SimC Midnight dump) | **`12.1.7.71586 Live`** | Authoritative Season 2 Live spell/talent/tier-set baseline |
| `monk_ptr.txt` (SimC Midnight PTR dump) | **`12.2.0.71601 PTR`** | Season 3 PTR experimental overlay (never active by default) |
| `bluesilvi/project-sylvanas` `legacy/_api` | Reference stubs | Documented API boundaries |

## 2. Season 2 Live vs Season 3 PTR Matrix

| Subsystem | Season 2 Live (`season2_live`, Default) | Season 3 PTR (`season3_ptr`, Feature Flag) |
| --- | --- | --- |
| **Mistweaver Tier Sets** | `MID1` (`1264840`/`1264841`) & `MID2` (`1296619`/`1296620`, free proc `1296687`) | Adds `MID3_2PC_PTR` (`1322239`, Zen Pulse -> Void Cocoon `1325195`) & `MID3_4PC_PTR` (`1322240`, `-5 s` TFT CD, Void Shatter `1325225`) |
| **External Absorb Tracking** | `{116849, 414143}` (Life Cocoon, etc.) | Dynamically adds `Void Cocoon` (`1325195`) via `external_absorb_ids(ctx)` (`[BUG-08]` fix) |
| **Mana Tea / Refreshment** | `tick_sec = 0.50 s`, `Energizing Brew -50%` (`0.25 s`), `Refreshment = 5` stacks | `tick_sec = 0.40 s`, `Energizing Brew -40%` (`0.24 s`), `Refreshment = 3` stacks |
| **Essence Font (`353937`)** | Removed in `11.0.0` (`applicable = false`) | Removed in `11.0.0` (`applicable = false`) |
| **Enveloping Mist (`124682`)** | Dump effect #2 `+10%` (+`10%` Mist Wrap) vs ref `+30%` via `coeffOverrides` | Same transparency via `coeffOverrides` |
| **Resplendent Mist (`388020`)** | Live baseline | PTR dump `+100%` (Dec 3/15 notes mention `60–120%`), configurable via `coeffOverrides` |
| **Encounters Loaded** | 18 S2 Live encounters (`encounters_midnight_s2.lua`) | Adds 17 S3 PTR encounters (`encounters_midnight_s3_ptr.lua`, all `experimental = true`) |
| **Drawing Filter** | S3 experimental visuals hidden when `showExperimental = false` | Shown only when `showExperimental = true` and S3 mode active |

## 3. Toggle & Isolation Guarantees

- Toggling `season3_ptr` -> `season2_live` triggers `sync_season_encounters()` in `core/runtime_manager.lua`, which calls `encounter_state:clear_encounters()` and re-registers **only** Season 2 encounters (`[BUG-17]` fix).
- Outer tables in `data/encounters_midnight_s3_ptr.lua` all carry `experimental = true` (`[BUG-19]` fix), and `register_encounter_defs` additionally guards `d.season ~= "season3"` when `skip_experimental == true`.
- `Talents.detect` keys its 2.0 s cache by `mistweaver_talents:<s2|s3>:<override>` so switching seasons never serves stale tier-set detections.
- `tierSetOverride` rejects `mid3_*_ptr` overrides when Season 3 mode is disabled (with explicit warning).

## 4. Feature Flags & Overrides

Users can override coefficients safely under `config.specs.monk_mistweaver.coeffOverrides` (finite numeric values with string keys enforced by `Mistweaver.validate_config`) as live hotfixes land.
