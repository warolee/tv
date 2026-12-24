# Prediction Model — SylvanasHealingSuite

**Module:** `engine/prediction_engine.lua`  
**Default Horizons:** `{1, 3, 5, 10, 30}` seconds (`cfg.prediction.horizons`, finite-positive deduplicated and sorted).

## 1. Forward-Looking Inputs

All calculations execute from a single precomputed pass over `roster.members` (hoisted flat scratch arrays `_alive_keys`, `_alive_hp_pct`, `_alive_slope`, `_alive_inc_pct`, `_hot_rems`, `_ev_etas` outside the horizon loop):

- **Observed HP% Trends:** Damped EWMA slope (`damping_horizon(h) = h` for `h <= 5`, `5 + (h - 5) * 0.35` for `h > 5`) to prevent absurd linear extrapolation at 10–30 s.
- **Known Incoming Damage:** Only included when `health_prediction` reports `incoming_damage_known == true` (scaled `h / 3.0` for `h <= 3`, clamped at `1.0` for `h > 3`).
- **No Double Counting:** When both trend delta and incoming damage delta are negative, the predictor uses `math.min(trend_delta_pct, inc_delta_pct)` rather than summing both.
- **Survival Estimate:** `lowest_member_survival_sec` is computed strictly from positive observed loss (`> 0.5 HP/s`) or known incoming damage; otherwise `nil` (`has_survival_estimate = false`).
- **Mana Projections:** Uses `mana_model` projections per horizon (or `mana_pct - net_pct_per_sec * h` clamped to `[0, 100]`).
- **HoT Expiry & Timeline Counts:** Counts active HoTs expiring within `h` and known encounter timeline events with `0 <= eta_sec <= h`.

## 2. Explicit Uncertainty & `unknown_factors`

Every horizon snapshot emits `uncertainty` (`[0.05, 0.98]`), `confidence = clamp(1 - uncertainty, 0.02, 0.95)`, `confidence_band`, `low_confidence_warning` (`conf < minConfidenceWarn`, default `0.55`), and `unknown_factors`:

| Band | Confidence Range |
| --- | --- |
| `high` | `>= 0.75` |
| `medium` | `0.55 .. 0.7499` |
| `low` | `0.35 .. 0.5499` |
| `very_low` | `< 0.35` |

Uncertainty increases monotonically with horizon `h` (`0.08 + 0.42 * h / (h + 8.0)`) and adds explicit penalties for:
- `missing_other_healer_incoming_heals` (`+0.05` + up to `+0.05` over 10 s)
- `heal_absorbs_unavailable` (`+0.02`)
- `health_prediction_unavailable` (`+0.14`) or `partial_health_prediction` (`+0.07`)
- `insufficient_trend_samples` (`< 3`, `+0.14`)
- `no_encounter_timers` (`+0.08`)
- `long_horizon_extrapolation` (`h >= 10`)
- Trend variance (`min(0.18, sqrt(variance) / 50.0)`)

## 3. Honesty Guarantees

- Missing incoming heals from other healers are **never** fabricated as zero-risk or guessed HPS.
- If `health_prediction` drops out mid-fight, `uncertainty` rises immediately and `health_prediction_unavailable` is surfaced in `unknown_factors`.
