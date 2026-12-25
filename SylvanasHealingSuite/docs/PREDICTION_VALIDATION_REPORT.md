# Prediction Validation Report — SylvanasHealingSuite `v0.2.0`

**Module Audited:** `engine/prediction_engine.lua` (with `engine/health_analysis.lua` and `engine/mana_model.lua`)  
**Verification Date:** `2026-12-25`  
**Regression Coverage:** `tests/test_phase2_scenarios.lua` (`prediction 29–42`) + `tests/stress_phase2.lua` (Part 3, 40 synthetic scenarios)

> **Engineering Honesty Notice:** All error and correlation metrics below come from reproducible **synthetic** scenarios (`20` high-information + `20` degraded missing-API scenarios). Real Warcraft Logs combat replay validation has **NOT** been performed yet.

---

## 1. Audited Mathematical Formulation

1. **Effective Health & Shields (`group_state.lua` / `health_analysis.lua` / `prediction_engine.lua`):**
   - Each member's raw HP and shield/external absorb totals are summed into `effective_hp` without treating unavailable heal-absorbs as zero certainty.
   - `lowest_member_survival_sec` accounts for shield buffer when estimating survival under negative HP trend or incoming damage.
2. **Damped Horizon Projection (`damping_horizon(h)`):**
   - For `h <= 5 s`: undamped linear projection (`eff_h = h`, so `1s -> 1.0`, `3s -> 3.0`, `5s -> 5.0`).
   - For `h > 5 s`: damped extrapolation `eff_h = 5 + 0.35 * (h - 5)` (`10s -> 6.75`, `30s -> 13.75`) to curb runaway linear forecasts during long fights where player reactions and healing cooldowns dominate.
   - Outputs are strictly clamped to `[0, 100]`% and never propagate `NaN` or `±inf`.
3. **Anti-Double-Counting Min-Envelope:**
   - When both observed negative HP trend (`trend_delta_pct < 0`) and `health_prediction` incoming damage (`inc_delta_pct < 0`) are negative, the engine computes `math.min(trend_delta_pct, inc_delta_pct)` rather than summing them, preventing double-counting of damage already reflected in recent HP deltas.
4. **Encounter & HoT Window Counters:**
   - Scheduled encounter timers with `eta_sec <= h` increment `timeline_events_in_window` for that horizon (e.g., `eta = 4.0s` appears in `5s / 10s / 30s` and **not** in `1s / 3s`).
   - Expiring HoT counts reflect active player-owned aura expirations within `[0, h]`.
5. **Mana Forecast Alignment:**
   - `projected_mana_pct` mirrors `ManaModel.projections[h].projected_mana_pct` when available, otherwise applies linear `net_pct_per_sec * h` clamped to `[0, 100]`.
6. **Uncertainty & Confidence Formula:**
   - `uncertainty = clamp(0.08 + 0.42 * (h / (h + 8.0)) + base_unc_add + missing_inc_heals_penalty, 0.05, 0.98)`
   - `confidence = round(clamp(1.0 - uncertainty, 0.02, 0.95), 4)`
   - Confidence bands: `high` (`>= 0.75`), `medium` (`>= 0.55`), `low` (`>= 0.35`), `very_low` (`< 0.35`).
   - **Mandatory Unknown Disclosures:** `missing_other_healer_incoming_heals` and `heal_absorbs_unavailable` are always included; `health_prediction_unavailable`, `insufficient_trend_samples`, `no_encounter_timers`, `insufficient_mana_samples`, and `long_horizon_extrapolation` (`h >= 10 s`) are appended honestly when applicable.
7. **Reactive vs Forecast Confidence Separation (`[P2-BUG-03]`):**
   - Immediate reactive emergencies (`horizon = 0s`, e.g., Life Cocoon on a `25%` tank) retain their high reactive confidence instead of being dragged down by degraded 5s forecast confidence; forecast-driven holds/pre-ramps clamp to `prediction.primary.confidence`.

---

## 2. Empirical Synthetic Validation (`40` Scenarios, Identical on Lua 5.4.6 & LuaJIT 2.1)

Executed via `tests/stress_phase2.lua` (Part 3): `20` high-information scenarios (active `health_prediction`, `12` trend samples, encounter timer context, `12` mana samples) + `20` degraded scenarios (`health_prediction` unavailable, `1` trend sample, no timers, no mana history, larger unmodeled damage bursts).

| Horizon | MAE (%) | RMSE (%) | Mean Uncertainty | Mean Confidence | Pearson `r(conf, |err|)` |
| ---: | ---: | ---: | ---: | ---: | ---: |
| **`1s`** | `3.901%` | `5.555%` | `0.4517` | `0.5483` | **`-0.9472`** |
| **`3s`** | `6.374%` | `9.079%` | `0.5295` | `0.4705` | **`-0.9537`** |
| **`5s`** | `8.847%` | `12.641%` | `0.5865` | `0.4135` | **`-0.9510`** |
| **`10s`** | `11.616%` | `16.571%` | `0.6833` | `0.3167` | **`-0.9499`** |
| **`30s`** | `22.693%` | `32.297%` | `0.7816` | `0.2184` | **`-0.9478`** |

**Verified Properties (`tests/test_phase2_scenarios.lua`):**
- Undamped `1s`, `3s`, `5s` linear decay matches closed-form ground truth within `0.01%` (`prediction 29–31`).
- Damped `10s` (`eff_h = 6.75`) and `30s` (`eff_h = 13.75`) match formula and clamp `[0, 100]` (`prediction 32–33`).
- Strict monotonic uncertainty growth and non-increasing confidence across `1s < 3s < 5s < 10s < 30s` (`prediction 34`).
- Anti-double-counting min-envelope verified (`prediction 35`).
- Malformed horizons (`NaN`, negative, duplicate, `math.huge`, unsorted) sanitize cleanly (`prediction 41`).
- Negative confidence-vs-error Pearson correlation exceeds `-0.35` threshold on every horizon (synthetic `r = -0.9472` to `-0.9537`).

---

## 3. Known Prediction Limitations

- **Synthetic vs Real Data:** High negative correlation above reflects deliberate contrast between high-info and degraded synthetic cases; real WoW raid encounters with unannounced burst damage or co-healer cooldowns will exhibit noisier calibration.
- **Unobservable Inputs:** Incoming heals from other healers and numeric heal-absorb values are not exposed by Project Sylvanas stubs; long-horizon (`10s / 30s`) forecasts should always be treated as directional advisories.
- **No Machine-Learned Calibration:** Thresholds and damping weights (`0.35`) are deterministic engineering heuristics, tunable after collecting live telemetry/Warcraft Logs comparisons in Phase 3.
