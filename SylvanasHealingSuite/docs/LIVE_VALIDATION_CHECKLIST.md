# Live-Client Validation Checklist — SylvanasHealingSuite `v0.3.0`

> **STATUS: NOT EXECUTED (`verified_live = 0`).** All verification through `v0.3.0` ran offline against mocks (`Lua 5.4.6` & `LuaJIT 2.1.1703358377`). Complete every checklist item inside the live Project Sylvanas client before declaring production gameplay readiness.

## 1. Six Read-Only `pending_live_validation` API Contracts (`core/api_capabilities.lua`)

- [ ] `core.time` — Verify whether return value is **seconds** or **milliseconds** relative to `game_time_ms()` and `aura.expiration_time`. Confirm interval gating (`50 ms` / `33 ms`) fires at expected cadence.
- [ ] `core.get_instance_type` — Verify presence and return values (`"party"`, `"raid"`, `"none"`, etc.) inside a Mythic+ dungeon and a Raid.
- [ ] `core.read_data_file` — Confirm persistence loads saved `config` safely on fresh install and after reload.
- [ ] `core.write_data_file` — Confirm profile/settings save and `Export JSON`/`CSV`/`HTML` report honest write status.
- [ ] `core.create_data_folder` — Confirm plugin data subfolder creation works under `scripts_data`.
- [ ] `core.create_data_file` — Confirm initial file creation works cleanly with empty/missing file.

## 2. Phase 2 Live Diagnostics & Runtime Checks

- [ ] **Panel 9 Read-Only API Diagnostics (`[P2-BUG-11]`)** — Open Panel 9 and confirm 7-status counts render cleanly (`113` read-only entries, `verified_live = 0` until verified live).
- [ ] **Windows LuaJIT `mcode` Frame Time (`[PERF-01]`)** — Measure live `Profiler` / Control Panel analytical latency in 5p M+ and 20–40p Raid. Confirm whether Windows LuaJIT avoids Linux ASLR 32 KB `mcode` arena flushes (`p95 < 0.5 / 1.0 / 2.0 ms`).
- [ ] **Multi-Mistweaver Raid Ownership (`[P2-BUG-06]`)** — Test alongside another Mistweaver Monk; verify `is_mine == false` Renewing Mist / Enveloping Mist auras populate `cohealer_count` without inflating local coverage.
- [ ] **Moving-Cast Behavior (`[P2-BUG-05]`)** — Run continuously while strafing: confirm `Sheilun's Gift`, `Spiritfont` EM (`1.0s`), and non-Vivacious `Vivify` are suppressed, while instants, `Celestial Conduit (443028)`, and `Mana Tea (115294)` (`-40%` move speed) remain allowed.
- [ ] **Lifecycle Draw Cleanup (`[P2-BUG-08]`)** — Verify drawings clear immediately on encounter end, player death, zoning, spec swap, and plugin unload.
- [ ] **Spell Cast Callback & Buff Types** — Verify `register_on_spell_cast_callback` argument shape and `common/enums.buff_type` integer values.
- [ ] **ExBoss & ExwindTools Live Timer Bridge (`optional`)** — Verify live `ExBoss.Timeline.Scheduler:GetActiveTimers()`, `GetTime()` clock alignment across `fixed`/`fixed_ai`/`trash`/`blizzard` bars, Midnight `12.0` `issecretvalue()` safety on Blizzard timeline bars, and `ExwindTools` `EXBOSS_BOSS_TRANSITION` phase switches & `ENCOUNTER_END` cleanup.
- [ ] **Default Advisory Invariant** — Confirm a fresh config (`execution.enabled = false`, `execution.mode = "manual"`) performs **zero** automatic casts in live combat.

## 3. `v0.3.0` Execution Engine (`execution/execution_api.lua`, `7 pending_live_validation`)

- [ ] `common/modules/spell_queue:queue_spell_target` — Verify module presence, queue priority, return value, and non-conflict with manual inputs.
- [ ] `common/modules/spell_queue:queue_spell_position` — Verify ground-targeted position queueing with valid finite `vec3` coordinates.
- [ ] `common/izi_sdk.spell:cast_safe` — Verify fallback invocation when `spell_queue` is absent.
- [ ] `core.input.cast_target_spell` — Verify fallback behavior only when explicitly opted into `live` mode and both preferred transports are absent.
- [ ] `core.input.cast_position_spell` — Verify ground-targeted fallback behavior.
- [ ] `core.input.cancel_spells` — Verify emergency channel cancellation honors `protectCelestialConduit = true` (`443028`) and cancels non-protected channels only when `cancelChannelOnEmergency = true`.
- [ ] `core.input.set_target` — Verify optional target behavior (not auto-invoked during advisory flow).
- [ ] **Pause / Override Controls** — Test software `Pause Execution` button in Control Panel, `pauseKeyVk` key hold, and manual player spell cast (`on_legit_spell_cast` -> `|OVR` badge in HUD).
- [ ] **Midnight `12.0` Secret-Value Guard** — Confirm `issecretvalue()` blocks execution fail-closed (`REJECT_SECRET_VALUE`) if triggered during combat taint events.

## 4. `v0.3.0` Encounter Intelligence & Adaptive Visualization Checks

- [ ] **Cross-Source Deduplication** — Run alongside ExBoss + DBM/BigWigs simultaneously; confirm `Developer` preset overlay shows `deduped` counts and `corroborated_by` without duplicate banners.
- [ ] **Anti-Flicker Display-List Cache** — Toggle all 7 presets (`minimal`, `mythic_plus`, `raid`, `mistweaver`, `encounter`, `developer`, `custom`) at 60–240 FPS and confirm steady, flicker-free rendering with display-list replay counts rising on unchanged frames.
- [ ] **Forecast & Cooldown Timeline Bars** — Confirm `showCooldownTimeline`, `showManaForecast`, and `showHealthForecast` match live mana %, group HP %, and Mistweaver cooldown readiness without overlapping default WoW frames.
- [ ] **Raid Member Cap (`40p`)** — Verify `raid` preset keeps frame drawings under `maxPrimitivesPerFrame` (`128`), prioritizing dispels, Life Cocoon/protection, low HP, `!LOS`/`!RNG`, and expiring HoTs.

## 5. Season 2 Live (`12.1.7.71586`) Checklist

- [ ] Confirm `seasonMode = "season2_live"` default, `MID2_2PC`/`MID2_4PC` detection, and `MID2_4PC` proc `1296687` melee gating.
- [ ] Confirm `Rushing Wind Kick (467307)` replaces `Rising Sun Kick (107428)` in recommendations & TFT options when talented (`[P2-BUG-04]`).
- [ ] Confirm `Pool of Mists (173841)` shows 3 max RM charges, `Zen Pulse` proc `446334` fires properly, and `Spear Hand Strike (116705)` never appears (`[P2-BUG-09]`).
- [ ] Confirm `Essence Font (353937)` never appears, `Mana Tea` restore matches `0.0288` vs `0.0300` (`[P2-INFO-01]`), and `Enveloping Mist (124682)` amp% matches live tooltips.
- [ ] Capture verified live boss `spell_id` and `instance_id` values across *The Venomous Abyss*, *Kith'ix*, *Tidebound Grotto*, and S2 M+ dungeons to replace `nil` entries.

## 6. Season 3 PTR (`12.2.0.71601 PTR`) Checklist

- [ ] Toggle `seasonMode = "season3_ptr"` / `season3Experimental = true` and verify `MID3_2PC_PTR` (`1322239`) / `MID3_4PC_PTR` (`1322240`) and `Void Cocoon` (`1325195`).
- [ ] Verify `Resplendent Mist (388020)` live PTR tuning (`60–120%` vs `100%`) via `coeffOverrides`.
- [ ] Capture verified boss `spell_id` / `instance_id` values across *The Worldcore*, *The Gearhold*, and S3 M+ dungeons.
- [ ] Toggle back to `season2_live` and confirm all S3 encounters & Void Cocoon tracking purge cleanly.
