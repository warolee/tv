# Advanced Encounter Intelligence (`v0.3.0`)

## 1. Overview & Layer Boundary

`engine/encounter_intelligence.lua` (**Layer 4b**) unifies encounter signals from **ExBoss** (`fixed`, `fixed_ai`, `trash`, `blizzard`), **ExwindTools**, **DBM**, **BigWigs / LittleWigs**, and live unit casts into a single normalized timeline, priority queue, and healing cooldown plan.

- **Strict Dependency Isolation:** Imports only `core/util` and `core/config`. Zero upward imports into `specs/`, `drawing/`, `ui/`, or `execution/`. Zero hardcoded Mistweaver spell IDs.
- **Pooled Scratch State:** Reuses `_unified`, `_boss_mechs`, `_trash_mechs`, `_raid_prio`, `_cd_plan`, `_cd_reserved`, `_mech_counts`, and `_out` across ticks to minimize GC churn.

## 2. Cross-Source Reliability & Deduplication

| Source | Reliability Weight |
|---|---:|
| `boss_cast` | `0.96` |
| `ExBoss:fixed` / `ExBoss:fixed_ai` | `0.90` |
| `enemy_cast` | `0.88` |
| `ExBoss` (default) | `0.88` |
| `ExBoss:trash` | `0.86` |
| `DBM` / `BigWigs` | `0.85` |
| `ExBoss:blizzard` | `0.82` |
| `Addon` (generic fallback) | `0.65` |

- **Deduplication Window:** Incoming events with the same positive `spell_id` **or** matching lowercase normalized `name` within `DEDUPE_ETA_WINDOW_SEC = 1.5s` are merged into a single unified entry.
- **Upgrade & Corroboration:** The higher-reliability source supplies primary timing/source metadata; corroborating sources are recorded in `corroborated_by`, confidence increases by `+0.06` (capped at `0.97`), `confirmation` upgrades to `"confirmed"`, and an `"unknown"` primary category upgrades to the incoming classified category.

## 3. Confirmation Classification

Every unified event is classified honestly as:
- **`confirmed`:** Corroborated across multiple sources, live `boss_cast`/`enemy_cast`, `ExBoss` non-Blizzard source (`fixed`, `fixed_ai`, `trash`), or positive `spell_id` with confidence `>= 0.80`.
- **`inferred`:** Single-source addon timer, experimental S3 PTR event, or `ExBoss:blizzard` with confidence `> 0.55`.
- **`uncertain`:** `ExBoss:blizzard` with confidence `<= 0.55`, or `"unknown"` category with confidence `< 0.70`.

## 4. Reschedule & Cancellation Tracking

Keyed by stable source timer key in bounded ring buffers (`MAX_RESCHEDULED = 64`, `MAX_CANCELLED = 64`):
- **Reschedule:** Adjusts previous ETA by elapsed time `t - pe.at`; flags a genuine reschedule when `|new_eta - expected_eta| > 1.0s` (normal countdown ticks are ignored).
- **Cancellation:** When a tracked timer disappears with `remaining_est > 1.0s`, records a premature cancellation event (natural expirations `<= 1.0s` are ignored).

## 5. Granular Damage Patterns & Scope Separation

- **`engine/encounter_state.lua`** adds `KW_PERIODIC_DAMAGE` (EN/CN keywords) and exposes `next_periodic_damage` alongside `next_raid_damage`, `next_tank_buster`, `next_dispel_event`, and `next_heal_absorb`.
- **`damage_pattern`:** Maps categories to `"periodic"`, `"group_burst"`, `"tank_spike"`, `"heal_absorb"`, `"dispel"`, `"positioning"`, `"enrage"`, or `"general"`.
- **Mythic+ Boss vs Trash Separation:** Splits unified events into `boss_mechanics` and `trash_mechanics` (`ExBoss:trash`, non-boss `enemy_cast`, or `is_boss == false` in M+).
- **Raid Prioritization:** Computes `priority_score` for `raid_priority_events` weighting `raid_damage` (`+30`) and `periodic_damage` (`+24`) highest in Raid profiles versus `tank_buster` (`+22`) highest in Mythic+ profiles.

## 6. Healing Cooldown Planner (30s Horizon)

For each actionable event (`raid_damage`, `periodic_damage`, `heal_absorb`, `tank_buster`, `dispel`) within `30.0s`:
- Reserves the soonest learned, unreserved matching cooldown (`rem <= eta_sec + 0.5s`) — preventing double-booking of a single cooldown.
- Statuses:
  - **`pre_ramp`:** Assigned cooldown for event `<= 6.0s` away (sets `pre_ramp_active = true`).
  - **`assigned`:** Assigned cooldown for event `> 6.0s` away.
  - **`gap_warning`:** No available matching cooldown (increments `cooldown_gaps_count`).
- **`overlap_warning`:** Set when another `high`/`critical` event lands within `6.0s`.

## 7. Phase History, Encounter History & Season 3 Filtering

- Phase transitions push to bounded `_phase_history` (`max 32`).
- `on_encounter_end(now, outcome)` archives a bounded `post_combat_summary` (`max 24`) passed to `Telemetry:record_encounter_history()`.
- Events marked `experimental = true` are filtered out in `season2_live` and included only when `Config.is_season3_active(cfg)` is true.
