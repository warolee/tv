# Live-Client Validation Checklist — SylvanasHealingSuite `v0.1.0-rc1`

> **STATUS: NOT EXECUTED.** All verification so far ran offline against mocks (`Lua 5.4.6` & `LuaJIT 2.1.1703358377`). Complete every checklist item inside the live Project Sylvanas client before declaring production gameplay readiness.

## 1. Six `pending_live_validation` API Contracts

- [ ] `core.time` — Verify whether return value is **seconds** or **milliseconds** relative to `game_time_ms()` and `aura.expiration_time`. Confirm interval gating (`50 ms` / `33 ms`) fires at expected cadence.
- [ ] `core.get_instance_type` — Verify presence and return values (`"party"`, `"raid"`, `"none"`, etc.) inside a Mythic+ dungeon and a Raid. Confirm `EnvironmentDetector` falls back cleanly if absent.
- [ ] `core.read_data_file` — Confirm persistence loads saved `config` safely without error on fresh install and after reload.
- [ ] `core.write_data_file` — Confirm profile/settings save and `Export JSON`/`CSV`/`HTML` buttons report honest write success or failure.
- [ ] `core.create_data_folder` — Confirm plugin data subfolder creation works under `scripts_data`.
- [ ] `core.create_data_file` — Confirm initial file creation works cleanly with empty/missing file.

## 2. Other Live API Contracts to Confirm

- [ ] `common/enums.buff_type` — Verify exact integer values returned by `adapter:buff_types()` for `MAGIC`, `POISON`, `DISEASE`, `CURSE` and confirm `Detox` flags Poison/Disease only with `Improved Detox` (`388874`).
- [ ] `core.register_on_spell_cast_callback` — Verify live callback argument shape (positional `(spell_id, caster, target)` vs table payload) and confirm telemetry `casts` records actual player casts.
- [ ] `core.play_sound_by_id` — Confirm whether optional audio API exists; if absent, verify silent degradation.
- [ ] `common/modules/health_prediction` — Verify incoming damage numbers, units, and window behave reasonably on tank hits and raid AoE.
- [ ] `BigWigs` / `LittleWigs` / `DBM` bridges — Confirm bar start/stop/message events flow into `EncounterState` with accurate countdown `eta_sec` on the drawing timeline (`screen_banner` for timer-only alerts).
- [ ] `core.graphics` — Verify 2D HUD renders **once** (no double draw), 3D HoT rings show `hot_missing` vs `hot_expiring` accurately, colorblind presets render legibly, and disabling drawing suppresses all primitives.
- [ ] **Lua VM & Frame Time** — Confirm live frame-time impact (`Profiler` / Control Panel) in 5p M+ and 20–40p Raid; note whether the Sylvanas host uses JIT or interpreter mode (`[PERF-01]`).

## 3. Season 2 Live (`12.1.7.71586`) Checklist

- [ ] Confirm `seasonMode = "season2_live"` by default, `MID2_2PC`/`MID2_4PC` detected accurately when equipped.
- [ ] Confirm `MID2_4PC` proc `1296687` only suggests `Rising Sun Kick` when in melee range.
- [ ] Confirm `Essence Font` (`353937`) never appears in recommendations.
- [ ] Confirm `Enveloping Mist` (`124682`) amp% behavior matches live tooltips (adjust `coeffOverrides` if needed).
- [ ] Confirm `Vital Expenditure` warning triggers only while channeling `Soothing Mist` (`115175`).
- [ ] Confirm `Manual Control Only` invariant: plugin performs **zero** automatic casts.
- [ ] Smoke-test all 13 UI panels, compact/expanded HUD toggle, and `[ERR]/[CRIT]/[DEG]` badges.

## 4. Season 3 PTR (`12.2.0.71601 PTR`) Checklist (Separate PTR Session)

- [ ] Toggle `seasonMode = "season3_ptr"` / `season3Experimental = true` and verify `MID3_2PC_PTR` (`1322239`) / `MID3_4PC_PTR` (`1322240`) and `Void Cocoon` (`1325195`) appear in `m.absorbs` and Zen Pulse notes.
- [ ] Verify `Resplendent Mist` (`388020`) live PTR tuning (`60–120%` vs `100%`) and update `coeffOverrides` as Blizzard iterates.
- [ ] Capture verified boss `spell_id` and `instance_id` values in *The Worldcore*, *The Gearhold*, and S3 M+ dungeons (replace `nil` entries once verified).
- [ ] Toggle back to `season2_live` and verify S3 encounters disappear and `Void Cocoon` is no longer tracked.
