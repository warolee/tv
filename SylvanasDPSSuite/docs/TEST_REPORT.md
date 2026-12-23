# Test & Validation Report

- **Build**: `SylvanasDPSSuite v1.0.0` (target WoW Midnight 12.x / `12.1.7`)
- **Test Harness**: `Lua 5.4.6` (`luac5.4` + `lua5.4 tests/run_tests.lua`) using `tests/mock_adapter.lua`
- **Live WoW Client Execution**: **Not run in this Linux VM environment** (offline `MockAdapter` contract harness only; live in-game telemetry/frame validation remains pending deployment to Project Sylvanas).

## 1. Static Syntax Check

Command run from `SylvanasDPSSuite/`:
```sh
find . -name '*.lua' -print0 | xargs -0 -n1 luac5.4 -p
```
- **Result**: Exit code `0` across all `.lua` files in `core/`, `engine/`, `data/`, `specs/`, `telemetry/`, `ui/`, `tests/`, `astro_custom_ui/`, `header.lua`, and `main.lua`.

## 2. Automated Test Suite (`26/26 passed, 0 failed`)

Command:
```sh
lua5.4 tests/run_tests.lua
```

### Core & Brain Subsystems (`12/12 PASS`)
1. **Config profiles & import/export round-trip** — Verified preset switching (`raid`, `mythic_plus`, `dummy`, `open_world`) and Lua-table profile export/import round-trip.
2. **Persistence debounced save, load, and corruption guard** — Verified `scripts_data/sylvanas_dps_suite_settings.lua` serialization, debounced flushing, schema migration, and rejection of corrupted/non-table payloads.
3. **ClassRegistry multi-spec registration & dormant fallback** — Verified registered active specs resolve cleanly while unregistered/dormant specs return `nil` without side effects.
4. **CombatState pandemic math & Improved Garrote cast snapshot** — Verified 30% Pandemic refresh threshold and stealth/Improved Garrote bleed snapshot multiplier tracking (`pmult > 1.0`).
5. **TargetEval filters immune/CC-weak and selects primary + tank ally** — Verified damage-immune and CC-weak targets are excluded and friendly tank identification works for Tricks of the Trade.
6. **ResourcePred forecasts 1s-30s horizons and overcap risk** — Verified multi-horizon (`1s`, `3s`, `5s`, `10s`, `15s`, `30s`) Energy/Combo Point forecasting with Venomous Wounds bleed regen and overcap alerts.
7. **EncounterEngine ingests timers, expires stale ones, and emits overrides** — Verified BigWigs/DBM timer normalization, stale-timer pruning, and mechanic-driven override emission (`delay_major_cd`, `pool_for_add`, `defensive_prep`).
8. **DefensiveEngine chooses Cloak on magic spike and Evasion on physical spike** — Verified damage-school classification maps magic spikes to Cloak of Shadows and physical spikes to Evasion.
9. **InterruptEngine respects kick delay % and warns on player channel conflict** — Verified Kick fires only past configurable cast-progress delay and emits channel-conflict alerts.
10. **APLEngine parses variables, operators, call_action_list & reports unsupported tokens** — Verified SimC APL variable evaluation, `/` action prefix stripping, sub-list traversal, and explicit unsupported-token reporting (`raid_event.adds.in`).
11. **Architecture contract: `engine/` and `specs/` never reference global `core`/`DBM`/`izi` directly** — Verified via regex scan across every file in `engine/` and `specs/`.
12. **RuntimeManager OOC poison/stealth -> dormant spec -> `on_unload` & UI modules load cleanly** — Verified out-of-combat poison application (`apply_lethal_poison` -> `apply_amplifying_poison`) -> `stealth`, dormant spec fallback (`UNSUPPORTED_SPEC` explainable idle state), persistence flush on unload, and nil-safe headless UI initialization (`ui/astro_ui.lua`, `ui/hud.lua`, `ui/control_panel.lua`, `ui/panels.lua`).

### Assassination Rogue 12-Scenario Regression Suite (`12/12 PASS`)
1. **Single-target Deathstalker**: Verified synced `deathmark` -> `kingsbane` -> `vanish_improved_garrote` -> `fok_darkest_night_1cp` (at 6/7 CP) -> `envenom_darkest_night` (at 7/7 CP).
2. **Single-target Fatebound**: Verified hero-tree detection (`fatebound`), 5+ CP `envenom_chain` refresh, and `mutilate` filler.
3. **Sustained AoE**: Verified `crimson_tempest` bleed spread across multi-target pack and `SCENT_OF_BLOOD_RAMP` rejection reason for holding Deathmark.
4. **Short-lived enemies**: Verified TTD gating skips `deathmark` and `rupture` and spends via `envenom_overcap`.
5. **Priority-target encounter**: Verified Deathstalker `mark_for_death` (`ASSA_DEATHSTALKER_MARK_SWAP`) on priority add lacking Deathstalker's Mark.
6. **Resource starvation**: Verified `thistle_tea` emergency energy recovery followed by graceful `wait_energy` pool state when on cooldown.
7. **Resource overcapping**: Verified high-energy Envenom dump and telemetry overcap event recording.
8. **Cooldown desynchronization**: Verified `deathmark` holds while `kingsbane` cooldown is `3s` away.
9. **Movement-heavy encounter**: Verified upcoming forced movement (`EncounterEngine` timer) delays major offensive cooldowns with explicit reason.
10. **Unexpected target loss**: Verified mid-combat target death/despawn returns explainable idle state without throwing errors.
11. **Missing API data**: Verified degraded `APIAdapter:capabilities()` flags (missing optional modules) fall back gracefully.
12. **Unsupported talents/APL expressions & Patch spell-ID variants**: Verified alternative spell IDs (`1752`, `196819`, `121411`) resolve and unsupported SimC tokens surface explicitly in telemetry.

### Telemetry & Deterministic Replay (`2/2 PASS`)
1. **Deterministic Replay**: Verified two independent replays over identical frame traces produce bit-identical decision streams (`tests/test_replay_and_telemetry.lua`).
2. **Telemetry Exports**: Verified JSON, CSV, and self-contained HTML combat audit report generation.

## 3. Performance Benchmarks (`tests/benchmark.lua`)

Measured on this Linux x86_64 VM under `Lua 5.4.6` across `10,000` ticks per profile with `collectgarbage("count")` delta tracking:

| Scenario | Iterations | Total Elapsed | Avg Tick Latency | Net Memory Delta |
|---|---:|---:|---:|---:|
| Single-Target (`1` enemy) | `10,000` | `1557.85 ms` | `155.79 us/tick` (`~0.156 ms`) | `542.39 KB` |
| Sustained AoE (`8` enemies) | `10,000` | `3067.43 ms` | `306.74 us/tick` (`~0.307 ms`) | `941.97 KB` |

> Note: Benchmark numbers reflect un-JIT'd Lua 5.4.6 over `MockAdapter`. Real WoW frame impact inside Project Sylvanas (LuaJIT + live `core.object_manager` queries) must be measured in-client via the UI Diagnostics tab latency readout (`rec.eval_us`).
