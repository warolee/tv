# Raid Analytical Profile — SylvanasHealingSuite

**Module:** `profiles/raid_profile.lua`  
**Shared Environment Detection:** `profiles/environment_detector.lua`  
**Profile Orchestration:** `profiles/profile_manager.lua`

## 1. Purpose & Design

The Raid profile scales the shared healing engine to **up to 40 group members** across **8 subgroups** (5 players per subgroup). It activates automatically when `EnvironmentDetector` detects a raid instance or group size `> 5`, or via manual override `activeProfile = "raid"`.

## 2. Analytical Dimensions

- **Up to 40-Player Roster & Subgroup Health Analysis:** Evaluates subgroups `G1..G8` with mean HP%, min HP%, deficit%, `< 50%` count, HoT coverage, and explicit `subgroup_source` (`"native"`, `"mixed"`, or `"virtual_index"` when `get_subgroup` is absent). Unwraps `health.worst_subgroup` table cleanly to its integer subgroup index in UI/HUD (`[BUG-12]` fix).
- **Multi-Horizon Raid Damage Forecasting:** Projects raid HP%, deficit, members at risk, mana%, expiring HoTs, and timeline events across `{1, 3, 5, 10, 30}` s with explicit `confidence`, `uncertainty`, and `unknown_factors`.
- **HoT Coverage Visualization Feed:** Spec-agnostic feed of HoT-covered vs uncovered members, expiring `< 4.0 s` candidates (capped `<= 8` candidates / `<= 10` expiring entries), and target coverage ratio.
- **Healing Cooldown Timelines:** Maps ready/coming-up major cooldowns against upcoming `raid_damage` / `tank_buster` / `dispel` events (`<= 16` mappings).
- **Encounter Phase Awareness:** Reflects `EncounterState` phase labels and boss HP% phase transition reasons.
- **Encounter-Wide Mana Sustainability:** Evaluates rolling burn rate (`20 s` window, `MAX_SAMPLES = 480`) and spec `regen_potential` against raid encounter horizon (`300 s` default fallback).
- **Healing Distribution & Role Breakdown:** Summarizes tank/healer/DPS distribution, observed-delta healing efficiency, and conservative overheal estimates.
- **Position & Range Cluster Summary:** Tracks `positions_known` count explicitly alongside out-of-range member lists (`<= 10`) — never fabricating coordinates for hidden/invalid units.
- **Raid Mechanic Visual Feed:** Exposes up to `24` structured mechanic alerts aligned with active season encounters (`The Venomous Abyss` 8 bosses + `Kith'ix` + `Tidebound Grotto` in S2; `The Worldcore` 8 bosses + `The Gearhold` in S3 PTR when enabled).
- **Bounded Post-Encounter Reports:** Retains at most `20` completed encounter summaries (`MAX_ENCOUNTER_HISTORY = 20`) with `ended_at = max(now, acc.ended_at)` for historical comparison via `telemetry/comparison.lua`.

## 3. Season Isolation

Season 2 live encounters are always available. Season 3 PTR encounters (`experimental = true`) appear only when `seasonMode = "season3_ptr"` or `season3Experimental = true`, and are purged on toggle back to `season2_live` (`[BUG-17]` / `[BUG-19]` fixes).
