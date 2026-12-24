# Test & Validation Report

- **Build**: `SylvanasDPSSuite v1.0.1` (target WoW Midnight 12.x / `12.1.7`, functional fix commit `09c9f45`)
- **Pre-Audit Baseline**: `v1.0.0` (`74f2d02`, tag `sylvanas-dps-v1.0.0-baseline`)
- **Verified Runtimes**:
  - `Lua 5.4.6` (`luac5.4 -p` + `lua5.4 tests/run_tests.lua`)
  - `LuaJIT 2.1.1703358377` (`Lua 5.1` ABI, `luajit -bl` + `luajit tests/run_tests.lua`)
  - `jq` (RFC 8259 JSON syntax & schema verification on `Telemetry:export_json()`)
- **Live WoW Client Execution**: **Not run in this Linux VM environment** (offline `MockAdapter` + mocked `core`/`LibStub` harness only; live in-game telemetry/frame validation remains pending deployment to Project Sylvanas).

---

## 1. Pre-Fix Baseline Reproduction (`v1.0.0` / `74f2d02`)

Before applying any fixes, the 22-test adversarial audit regression suite (`tests/test_audit_regressions.lua`) was executed against the unmodified `v1.0.0` baseline:

- **Result**: `1/22 passed, 21 failed` (only `AUDIT-20`, the static forbidden-API guard on `core/api_adapter.lua`, passed; all 21 defect-reproduction tests failed as expected, proving every defect prior to remediation).
- **Additional LuaJIT Runtime Defect Found During Remediation**: Running under `LuaJIT 2.1` caught `core/util.lua: malformed pattern (missing ']')` on an embedded `\000` byte in `json_escape` (`45/48 passed, 3 failed`), which `Lua 5.4` did not flag. Replaced with a cross-version byte loop.

---

## 2. Static Syntax Verification (`v1.0.1`)

Commands run from `SylvanasDPSSuite/`:

```sh
find . -name '*.lua' -print0 | xargs -0 -n1 luac5.4 -p
find . -name '*.lua' -print0 | xargs -0 -n1 luajit -bl >/dev/null
```

- **`luac5.4 -p`**: Exit code `0` across all `.lua` files (`core/`, `engine/`, `data/`, `specs/`, `telemetry/`, `ui/`, `tests/`, `astro_custom_ui/`, `header.lua`, `main.lua`).
- **`luajit -bl`**: Exit code `0` across all `.lua` files (proving full Lua 5.1 / LuaJIT syntax compatibility).

---

## 3. Automated Test Suite (`48/48 passed, 0 failed` on BOTH Lua 5.4.6 & LuaJIT 2.1)

Commands:

```sh
lua5.4 tests/run_tests.lua
luajit tests/run_tests.lua
```

### Suite 1: Core & Brain Subsystems (`12/12 PASS`)
1. **Config profiles & import/export round-trip** — Verified preset switching (`raid` -> `mythic_plus`), pure-data export/import round-trip, and rejection of executable code (`os.exit(1)`).
2. **Persistence debounced save, load, and corruption guard** — Verified `SylvanasDPSSuite/user_settings.lua` serialization, 0.85s debounced flush, schema validation on load, and rejection of non-table payloads.
3. **ClassRegistry multi-spec registration & dormant fallback** — Verified DPS + Healer registration, resolution, and `nil` fallback for unregistered specs.
4. **CombatState pandemic math & Improved Garrote cast snapshot** — Verified 30% Pandemic refresh threshold and stealth-empowered Garrote `pmultiplier = 1.5` capture.
5. **TargetEval filters immune/CC-weak and selects primary + tank ally** — Verified immune/CC-weak exclusion, Boss selection, and Tank ally triage.
6. **ResourcePred forecasts 1s-30s horizons and overcap risk** — Verified `1s`, `3s`, `5s`, `10s`, `15s`, `30s` Energy/CP forecasting with Venomous Wounds bleed regen.
7. **EncounterEngine ingests timers, expires stale ones, and emits overrides** — Verified timer ingestion, override emission (`HOLD_MAJOR_CD`, `DEFENSIVE_PREP`), and expiration cleanup.
8. **DefensiveEngine chooses Cloak on magic spike and Evasion on physical spike** — Verified physical vs. magical incoming damage routing.
9. **InterruptEngine respects kick delay % and warns on player channel conflict** — Verified cast-progress delay gating and `INT_CHANNEL_CONFLICT` warnings.
10. **APLEngine parses variables, operators, `call_action_list` & reports unsupported tokens** — Verified Kleene taint skipping of tainted first line, supported fallback match, and explicit `raid_event.adds.in` reporting.
11. **Architecture contract** — Verified via comment-stripped scan that no file in `engine/` or `specs/` references global `core.*`, `_G.DBM`, or `common/izi_sdk`.
12. **RuntimeManager lifecycle & headless UI safety** — Verified OOC poison sequence (`apply_lethal_poison` -> `apply_amplifying_poison` -> `stealth`), dormant `UNSUPPORTED_SPEC` wait state, `on_unload` flush, and nil-safe UI calls.

### Suite 2: Assassination Rogue 12-Scenario Regression Suite (`12/12 PASS`)
1. Single-target Deathstalker (`deathmark` -> `kingsbane` -> `vanish_improved_garrote` -> `fok_darkest_night_1cp` -> `envenom_darkest_night`).
2. Single-target Fatebound (`fatebound` detection, `envenom_chain`, `mutilate`).
3. Sustained AoE (`crimson_tempest` bleed spread + `SCENT_OF_BLOOD_RAMP` Deathmark rejection).
4. Short-lived enemies (TTD gating skips `deathmark` & `rupture` -> `envenom_overcap`).
5. Priority-target encounter (`mark_for_death` / `ASSA_DEATHSTALKER_MARK_SWAP`).
6. Resource starvation (`thistle_tea` -> `wait_energy` pool state).
7. Resource overcapping (`envenom_overcap` + telemetry overcap tracking).
8. Cooldown desynchronization (`deathmark` held via `PRED_SYNC_DEATHMARK_KINGSBANE` when Kingsbane is 3s away).
9. Movement-heavy encounter (upcoming forced movement delays `deathmark` with `ENC_FORCED_MOVEMENT_SOON`).
10. Unexpected target loss (mid-combat target removal recovers cleanly with `NO_VALID_ACTION`).
11. Missing API data (degraded capabilities fall back without throwing).
12. Unsupported APL expressions & Patch spell-ID variants (`196819` Envenom, `1752` Mutilate, `121411` Crimson Tempest, and explicit `raid_event.adds.in` reporting in `rec.unsupported_expressions`).

### Suite 3: Telemetry & Deterministic Replay (`2/2 PASS`)
1. **Deterministic Replay** — Deep structural comparison across two runs of all deterministic recommendation fields (`Replay.traces_equal`).
2. **Telemetry Exports** — Verified JSON, CSV, and HTML audit outputs.

### Suite 4: Adversarial Audit Regression Suite (`22/22 PASS`)
- `AUDIT-01` through `AUDIT-21b` covering SimC `>?`/`<?`/`%`/`%%`/`^`/`floor`/`ceil`/`+`/`@`, strict parser validation, Kleene 3-valued taint propagation, full SimC variable ops, deep replay equality, fail-safe stale-rec invalidation, `game_time_ms` units, `write_data_file` false return, table `LibStub` BigWigs bridge, plain keyword matching, BigWigs text cancellation, 3600s poison durations & ms aura/channel normalization, pure-data config/persistence parser & schema validation & keyword keys, expired empowered Garrote reset & TTL cache pruning, RFC 8259 JSON / RFC 4180 CSV / OOC overcap reset, bidirectional UI profile sync / `kb_cooldowns` / `combo_rot_mode`, `allowPooling=false`, LoS gate, Feint HP% fallback, forbidden-API scan, action-scoped APL tokens, recommend-mode defensive lockout, clock-regression throttle safety, `Movement.is_facing`, and `ResourcePred` Mana projection.

### Additional JSON Validation (`jq`)
```sh
lua5.4 -e 'package.path="./?.lua;"..package.path; local T=require("telemetry/telemetry").new(require("core/config").new()); io.write(T:export_json())' \
  | jq -e '.decisions == [] and .errors == [] and .suite == "SylvanasDPSSuite"'
```
- **Result**: Exit code `0` (`jq OK`).

---

## 4. Performance & Steady-State Memory Benchmarks (`tests/benchmark.lua`)

Measured on this Linux x86_64 VM across `10,000` ticks after a `650`-tick warmup (saturating the 600-slot telemetry ring buffer so post-GC retained delta reflects true steady-state memory growth):

### Lua 5.4.6 (Un-JIT'd Reference VM)

| Scenario | Iterations | Total Elapsed | Avg Tick Latency | Raw Heap Delta (pre-GC) | Post-GC Retained Delta |
|---|---:|---:|---:|---:|---:|
| Single-Target (`1` enemy) | `10,000` | `1807.27 ms` | `180.73 us/tick` (`~0.181 ms`) | `677.91 KB` | **`0.00 KB`** |
| Sustained AoE (`8` enemies) | `10,000` | `3462.17 ms` | `346.22 us/tick` (`~0.346 ms`) | `422.91 KB` | **`0.00 KB`** |

### LuaJIT 2.1.1703358377 (Lua 5.1 ABI)

| Scenario | Iterations | Total Elapsed | Avg Tick Latency | Raw Heap Delta (pre-GC) | Post-GC Retained Delta |
|---|---:|---:|---:|---:|---:|
| Single-Target (`1` enemy) | `10,000` | `899.23 ms` | `89.92 us/tick` (`~0.090 ms`) | `267.66 KB` | **`7.06 KB`** |
| Sustained AoE (`8` enemies) | `10,000` | `1668.00 ms` | `166.80 us/tick` (`~0.167 ms`) | `1952.95 KB` | **`11.27 KB`** |

> **Honest Scope Note**: These numbers measure offline execution over `MockAdapter` and do not include WoW client C++ `core.object_manager` traversal or ImGui rendering overhead. Live frame impact must be validated in-client via the Diagnostics tab (`rec.eval_time_us` / `Telemetry:summary()`).
