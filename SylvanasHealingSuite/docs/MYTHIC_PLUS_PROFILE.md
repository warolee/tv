# Mythic+ Analytical Profile — SylvanasHealingSuite

**Module:** `profiles/mythic_plus_profile.lua`  
**Shared Environment Detection:** `profiles/environment_detector.lua`  
**Profile Orchestration:** `profiles/profile_manager.lua`

## 1. Purpose & Design

The Mythic+ profile targets **5-player dungeon encounters** while sharing the exact same specialization-independent healing engine (`engine/*`) used by Raid. It runs automatically when `EnvironmentDetector` classifies an instance as a 5-player party/dungeon (via `keystone_level`, `difficulty_id`, `instance_type`, or group size `<= 5`) or when manually selected via `activeProfile = "mythic_plus"`.

## 2. Analytical Dimensions

- **5-Player Group Analysis:** Tracks per-member HP%, effective HP%, missing HP, active HoTs, shields, range, and line-of-sight status.
- **Tank Survivability:** Prioritizes lowest-EHP tank alert (`tankHpPct = 55`), tracks incoming tank damage when `health_prediction` is present, and flags imminent tank-buster timers from BigWigs/LittleWigs/DBM.
- **Individual Health Trends:** Consumes bounded EWMA slopes from `HealthAnalysis` to flag rapidly falling party members without double-counting incoming damage.
- **Group Damage Patterns:** Summarizes injured counts across thresholds (`<= 90/80/65/50/35%`), spike fraction losing HP, and upcoming AoE timers.
- **Pull-by-Pull Mana Analysis:** Resets burn-rate windows on combat transitions (`on_combat_change`) and tracks OOM ETA against the short dungeon pull horizon (`90 s` default fallback when no encounter timer exists).
- **Dangerous Debuff Visualization:** Surfaces the prioritized `dispel_queue` respecting dynamic spec capabilities (e.g., Mistweaver `Improved Detox` for Poison/Disease).
- **Interrupt & Crowd-Control Awareness:** Reports active enemy interruptible casts when exposed by `unit:is_active_spell_interruptable()`.
- **Melee Uptime & Damage Contribution:** Surfaces `combat.melee_uptime_pct` and `last_pull_melee_uptime_pct` (never fabricating unavailable DPS meter numbers).
- **Dungeon Encounter Timelines:** Filters encounter definitions matching the active season (`data/encounters_midnight_s2.lua` — 8 S2 M+ dungeons; `data/encounters_midnight_s3_ptr.lua` — 8 S3 PTR M+ dungeons when S3 enabled).
- **Cooldown Utilization:** Tracks major defensive/healing cooldown readiness and drift relative to active pulls.

## 3. Default Thresholds (`core/config.lua`)

- `emergencyHpPct`: `38`
- `tankHpPct`: `55`
- `groupDeficitPct`: `28`
- `cooldownHoldTtdSec`: `10`
- `renewingMistTargetMPlus`: `4` (under `specs.monk_mistweaver`)

## 4. Honesty & Degradation

- If `dungeons_helper` or `core.get_instance_type` is absent (pending live validation), `EnvironmentDetector` falls back cleanly to `difficulty_id`, `keystone_level`, and group size and tags detection source accordingly.
- No fabricated damage contribution, incoming heals from other players, or dungeon boss world positions.
