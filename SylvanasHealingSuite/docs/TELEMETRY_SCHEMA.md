# Telemetry, Replay & Comparison Schema — SylvanasHealingSuite

**Modules:** `telemetry/telemetry.lua`, `telemetry/replay.lua`, `telemetry/comparison.lua`.

## 1. Bounded Ring Buffers & Memory Caps (`telemetry/telemetry.lua`)

Every buffer is strictly bounded to prevent unbounded memory growth over multi-hour sessions:

| Buffer | Default Capacity | Contents |
| --- | --- | --- |
| `snapshots` | `600` | Combat/group/mana/encounter state snapshots (sampled per `sampleEveryTicks`) |
| `recommendations` | `400` | Evaluated recommendations, `reason_code`, `confidence`, `manual_control` |
| `events` | `600` | Damage/healing delta, aura, phase, and combat transition events |
| `casts` | `300` | Observed player casts from callback (`spell_id`, `name`, `target`, `t`, `source`) |
| `deaths` | `50` | Player/group death transitions with **10 s preceding event lookback window** (`deathLookbackSec = 10`) |
| `api_failures` | `200` | Runtime/API failures with timestamp & label |
| `draw_failures` | `200` | Isolated rendering failures |
| `analysis_latency_us` / `draw_latency_us` | `512` each | Omitted latency values never push bogus `0` samples |

When `telemetry.enabled == false`, `record()` returns `false` immediately with zero table allocations.

## 2. Diagnostic & Summary Keys

- `diagnostic_summary()`: `total_ticks_seen`, `sampled_ticks`, `buffers = { snapshots, recommendations, events, casts, deaths, api_failures, draw_failures, ... }`, `totals`, `api_failure_count`.
- `summary()`: `sampled_ticks`, `total_ticks_seen`, `aura_uptimes_pct` (keyed by spell aura name, e.g., `"Jadefire Teachings"`), `deaths_count`, `api_failure_count`, `api_failures_total`, `draw_failure_count`, `draw_failures_total`.

## 3. Export Formats

- **JSON (`export_json()`):** RFC 8259 compliant with control-character escaping (`\u00XX`), empty-array fidelity (`[]`), verified cleanly with `jq-1.7 empty`.
- **CSV (`export_csv()`):** RFC 4180 quoting for commas, quotes, and newlines.
- **HTML (`export_html()`):** Human-readable combat audit report with XSS escaping on all untrusted strings.

## 4. Pure-Data Deterministic Replay (`telemetry/replay.lua`)

- Serialization uses `Util.parse_lua_data` (pure-data parser — blocks `function`, bytecode `\27Lua`, huge payloads, deep nesting DoS, and trailing garbage; zero `load`/`loadstring`).
- **Self-Contained Offline Runner (`[BUG-16]` fix):** Zero dependency on `tests/mock_adapter`; includes an internal read-only replay adapter/unit shim (`make_replay_unit`, `make_replay_adapter`) matching `CombatState` fast-path getters (`get_class`, `get_rotation`, `is_mounted`, etc.).
- **22-Field Trace Comparison (`traces_equal`):** Verifies `index`, `t`, `action_id`, `spell_id`, `category`, `target_name`, `reason_code`, `confidence`, `uncertainty`, `manual_control`, `encounter_overrides`, `alternatives_rejected`, and health/mana/season context.

## 5. Historical Encounter Comparison (`telemetry/comparison.lua`)

Compares two encounter summaries across **14 metrics** (duration, sample count, mean group HP%, min HP%, HoT coverage%, deaths, API failures, analysis p95, overheal estimate, etc.):
- Flags non-comparable runs (different profile/encounter/duration or zero samples).
- Missing metrics stay `available = false, delta = nil` (never fabricated as `0`).
