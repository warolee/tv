# Live-Client Validation Checklist — WoW Midnight `12.1.7`

> **STATUS: NOT EXECUTED (0 / 13 sections run)**
>
> **NONE of the live-client checks in this document have been executed yet.** All validation to date has been performed strictly **offline** in a Linux VM using `Lua 5.4.6` and `LuaJIT 2.1` (`Lua 5.1` ABI) against mocked `core`, `game_object`, and `LibStub` environments (`tests/mock_adapter.lua`). Live Project Sylvanas injection into WoW Midnight `12.1.7` must complete every check below before any live-readiness claim is made.

- **Target Game Build**: World of Warcraft Midnight `12.1.7` (reference spell dump: `12.1.7.71586 Live`)
- **Target Loader Runtime**: Project Sylvanas (`LuaJIT 2.1` / `Lua 5.1` ABI)
- **Suite Version**: `SylvanasDPSSuite` Phase 2 (`v1.0.1` -> `v1.1.0`)
- **Default Execution Mode**: **Recommend-Only** (never switch to Assist until Check #12 passes)

---

## Pre-Flight Setup

- [ ] Confirm Project Sylvanas loads `SylvanasDPSSuite/main.lua` with zero Lua syntax or runtime errors in the loader console.
- [ ] Log output of `adapter:capabilities(true)` and `adapter:degraded_capabilities(true)` in Diagnostics / Preflight.
- [ ] Confirm `core.register_on_unload_callback` presence (or confirm guarded absence does not raise an error).
- [ ] Confirm Assassination Rogue test character is standing at a **Single-Target Training Dummy** with a **Multi-Target Dummy** cluster available nearby.

---

## 1. Clock Units (`core.time()` vs `core.game_time()`) — **CRITICAL**

*Why*: `bluesilvi/project-sylvanas` `legacy/_api/core.lua` (lines 59–63) comments `core.time()` as returning **milliseconds** since injection, while live plugins treat `core.time()` diffs as **seconds**; `core.game_time()` (lines 77–81) returns **milliseconds** since game start.

- [ ] Record `t0 = core.time()` and `g0 = core.game_time()`. Wait exactly **5 real seconds** (stopwatch). Record `t1 = core.time()` and `g1 = core.game_time()`.
  - **Expected**: Confirm whether `t1 - t0` is `~5.0` (seconds) or `~5000` (milliseconds), and confirm `g1 - g0` is `~5000` (milliseconds).
  - **Action if `core.time()` is ms**: Stop immediately and report blocker — `APIAdapter:now()` and all timers/throttles expect seconds.
- [ ] Verify `adapter:game_time_ms()` matches `core.game_time()` (or `izi.now_game_time_ms()`) without 1000x inflation.
- [ ] Verify `adapter:now_us()` increases monotonically and `core.cpu_ticks_per_second() > 0` (no `os.clock()` fallback unless `cpu_ticks` absent).
- [ ] Verify `adapter:get_ping_ms()` matches WoW latency tooltip (home/world ms) and stays within `[0, 5000]`.
- [ ] Verify `adapter:get_global_cooldown(me)` returns finite Rogue GCD duration (`~1.0`s, clamped within `[0.5, 5.0]`), never `0`, negative, `NaN`, or `inf`.

---

## 2. Aura Duration & Expiry Units (Seconds vs Milliseconds)

- [ ] Apply a short buff (e.g., `Envenom` `32645`, `Slice and Dice` `315496`) and target debuff (`Garrote` `703`, `Rupture` `1943`).
- [ ] Inspect raw `expire_time` and `duration` fields on `unit:get_buffs()` / `unit:get_debuffs()` / `unit:get_auras()` entries:
  - Record exact unit (`seconds` vs `milliseconds`) and clock base (`core.time()` vs `core.game_time()` vs `GetTime()`).
  - Verify `CombatState` computed `remains` counts down cleanly (`~6s` -> `0s`, `~18s` -> `0s`, no `1,800,000s` or `0.006s` scaling bugs).
- [ ] Verify **client uptime `< 2.77h`** (`core.game_time() < 1e7` ms) still normalizes ms-based `expire_time` correctly.
- [ ] Against a casting AND a channeling NPC, verify `get_active_spell_cast_start_time()` / `end_time()` and `get_active_channel_cast_start_time()` / `end_time()` normalize correctly in `TargetEval` (`InterruptEngine` progress % matches cast bar).

---

## 3. Weapon Poison Durations (`3600s`)

- [ ] Apply each weapon poison out of combat and inspect raw `buff.duration`, `buff.expire_time`, and `CombatState` normalized `duration` / `remains`:
  - [ ] `Deadly Poison` (`2823`) — expected `duration` ≈ `3600`s (NOT `3.6`s).
  - [ ] `Instant Poison` (`315584`) — expected `duration` ≈ `3600`s.
  - [ ] `Amplifying Poison` (`381664`) — expected `duration` ≈ `3600`s.
  - [ ] `Atrophic Poison` (`381637`) — expected `duration` ≈ `3600`s.
  - [ ] `Crippling Poison` (`3408`) — expected `duration` ≈ `3600`s.
  - [ ] `Numbing Poison` (`5761`) — expected `duration` ≈ `3600`s.
- [ ] Verify OOC recommendations progress from `apply_lethal_poison` -> `apply_amplifying_poison` -> `stealth` without falsely recommending poison refresh at 3.6s.

---

## 4. `get_spell_resource_cost(spell_id, power_type, fallback)`

*Note*: Queries documented `core.spell_book.get_spell_costs(spell_id)` (`spell_costs` struct: `min_cost`, `cost`, `cost_per_sec`, `cost_type`, `required_buff_id`). No undocumented `spell_helper:get_spell_cost` is called.

- [ ] Confirm `core.spell_book.get_spell_costs` exists and record exact return shape (array of structs vs flat struct).
- [ ] Query `adapter:get_spell_resource_cost(spell_id, power_type, -1)` for:
  - [ ] `Mutilate` (`1329`, Energy `3`) — reference dump value: `50` Energy.
  - [ ] `Garrote` (`703`, Energy `3`) — reference dump value: `45` Energy (`35` if 12.0 4pc `1264857` applies dynamically).
  - [ ] `Kingsbane` (`385627`, Energy `3`) — reference dump value: `35` Energy.
  - [ ] `Kidney Shot` (`408`, Energy `3` and Combo Points `4`) — reference dump value: `25` Energy + `1–5` Combo Points (`min_cost = 1`, `cost = 5`).
  - [ ] `Envenom` (`32645`, Energy `3` and Combo Points `4`) — verify exact Energy cost and CP cost returned.
  - [ ] `Kick` (`1766`, Energy `3`) — verify `0` or fallback (free spell must not be corrupted if `cost == 0`).
- [ ] Verify `capabilities().spell_costs` reflects live availability accurately and `degraded_capabilities()` lists `spell_costs` only if absent.

---

## 5. `get_equipped_item_ids(me)` & `capabilities(force_refresh)` Caching

- [ ] Confirm whether `me:get_equipped_items()` exists and returns `{ { object = game_object, slot_id = int }, ... }` (per `legacy/_api/game_object.lua:222`).
- [ ] Verify `adapter:get_equipped_item_ids(me)` returns valid item IDs for:
  - [ ] Trinket slots `13` and `14` (compare against WoW character pane / Wowhead IDs).
  - [ ] Armor tier slots `1` (Head), `3` (Shoulder), `5` (Chest), `7` (Legs), `10` (Hands).
- [ ] Swap a trinket and verify the returned map updates accurately.
- [ ] If `me:get_equipped_items()` is absent or empty, confirm fallback `me:get_item_at_inventory_slot(1..19)` populates slots properly.
- [ ] Confirm `adapter:capabilities()` returns a cached table within `5.0s` and `adapter:capabilities(true)` forces an immediate re-probe.
- [ ] Confirm `adapter:degraded_capabilities()` accurately reports every missing/unavailable capability with `severity`, `reason`, and `impact` (and zero fabricated capabilities).

---

## 6. Tier-Set Passive IDs (`1264856`, `1264857`, `1296590`, `1296591`)

*Reference definitions from `12.1.7.71586 Live` spell dump*:
- `1264856`: **Rogue Assassination 12.0 Class Set 2pc** (Passive, Hidden — +30% direct damage on Garrote `703`/`360830`)
- `1264857`: **Rogue Assassination 12.0 Class Set 4pc** (Passive, Hidden — -10 Energy cost on Garrote `703`/`360830`)
- `1296590`: **Rogue Assassination 12.1 Class Set 2pc** (Passive, Hidden — +10% direct damage on Envenom `32645`)
- `1296591`: **Rogue Assassination 12.1 Class Set 4pc** (Passive, Hidden — Deadly Poison `2818` Effect 2 +10)

- [ ] With **0pc**, **2pc**, and **4pc** equipped (record whether testing 12.0 set, 12.1 set, or both):
  - [ ] Check `core.spell_book.is_spell_learned(id)` and `core.spell_book.has_spell(id)` for all four IDs.
  - [ ] Check whether any hidden aura appears in `me:get_buffs()` / `me:get_auras()` (expected hidden due to *Do Not Display* attribute `7`, so record honestly).
  - [ ] If 12.0 4pc (`1264857`) is equipped, check whether `core.spell_book.get_spell_costs(703)` reflects modified `35` Energy or base `45` Energy.
  - [ ] Record whether tier detection must rely on equipped item IDs (`get_equipped_item_ids`) rather than spellbook passive probing.

---

## 7. Caustic Spatter (`421975` / `421976`)

- [ ] Talent into `Caustic Spatter` (`421975`, Passive) and verify `adapter:is_spell_learned(421975)` (and untalented returns `false`).
- [ ] Trigger `Caustic Spatter` on the dummy cluster and verify debuff `421976` (Nature, duration `10s`, Max Targets `1`):
  - [ ] Confirm `buff_id == 421976`, `duration ≈ 10`, `expire_time` ticks down cleanly, and `caster` matches local player (`me`).
  - [ ] Confirm debuff appears only on the single primary target (`Max Targets: 1`).

---

## 8. Kingsbane (`385627` / `394095`)

- [ ] Cast `Kingsbane` (`385627`, 35 Energy, 60s CD, 14s duration) on target dummy.
- [ ] Verify `adapter:get_spell_cooldown(385627)` starts near `60s` and counts down smoothly (never negative / `NaN`).
- [ ] Inspect target debuffs for both `385627` and stacking proc aura `394095` (14s duration, max 50 stacks):
  - [ ] Record which aura ID(s) appear, whether `.count` increments on poison applications, and verify `CombatState` tracks remaining duration accurately.

---

## 9. Deathmark (`360194`)

- [ ] Apply `Garrote` (`703`) and `Rupture` (`1943`), then cast `Deathmark` (`360194`, 120s CD, 16s duration).
- [ ] Verify `adapter:get_spell_cooldown(360194)` starts near `120s`.
- [ ] Verify target debuff `360194` appears with `~16s` duration.
- [ ] Inspect duplicated Garrote/Rupture/Poison debuffs on the target to confirm duplicate aura IDs do not crash or overwrite the player's primary bleed timers with wrong remaining times.
- [ ] Verify `Improved Garrote` snapshot (`on_spell_cast` hook) resets cleanly to `pmultiplier = 1.0` after empowered Garrote expires (no permanent lockout of Garrote refresh).

---

## 10. BigWigs / DBM Bar Events

- [ ] Verify `core.game_ui.get_global_env()` returns a WoW global environment table (or document fallback to `_G`).
- [ ] With **BigWigs** (or **LittleWigs**) loaded:
  - [ ] Verify `type(LibStub)` (`"table"` vs `"function"`) and confirm `capabilities().bigwigs == true`.
  - [ ] Trigger `/bw` test bars (`BigWigs_StartBar`, `BigWigs_Message`, `BigWigs_StopBar`).
  - [ ] Confirm `EncounterEngine` displays the timer, classifies keyword matches, and cancels immediately when `BigWigs_StopBar` fires with bar **text** (not key).
- [ ] With **DBM** loaded:
  - [ ] Verify `capabilities().dbm == true` and run `/dbm test`.
  - [ ] Confirm `DBM_TimerStart`, `DBM_Announce`, and `DBM_TimerStop` fire and cancel accurately.
- [ ] With neither boss addon loaded, confirm zero errors and clean silent degradation.

---

## 11. Astro UI Persistence & Export

- [ ] Verify `capabilities().file_io` matches actual presence of `core.read_data_file` / `core.write_data_file` / `core.create_data_folder` / `core.create_data_file`.
- [ ] Change a setting (e.g., `aoeThreshold`, profile -> `mythic_plus`), wait `> 1.0s` for debounce flush, confirm file written to `scripts_data/SylvanasDPSSuite/user_settings.lua`.
- [ ] Perform `/reload` (or reinject plugin) and confirm settings reload identically (profile not clobbered by stale menu defaults).
- [ ] Toggle `kb_cooldowns` and `rot_mode` combobox (confirm 1-based index: `1=auto`, `2=single_target`, `3=aoe`) and verify bidirectional UI sync.
- [ ] Test **Export JSON**, **Export CSV**, and **Export HTML** telemetry reports:
  - [ ] Validate exported JSON parses strictly (`jq .`) with empty arrays formatted as `[]`.
  - [ ] Confirm `write_data_file` returning `false` displays a warning instead of claiming export succeeded.
- [ ] Test invalid profile import (e.g., `os.exit(1)`, `return { runtime = 'broken' }`) and confirm pure-data parser rejects it cleanly without crashing.

---

## 12. Recommend-Only Safety Check

- [ ] Confirm default execution mode on fresh load is **`recommend`** (Recommend-Only).
- [ ] Fight training dummy for **3+ minutes** without pressing Assist keybind:
  - [ ] Confirm **zero** automated spell casts (`core.input.cast_target_spell` / `izi.spell:cast_safe`) and **zero** automated item uses (`core.input.use_item`).
- [ ] Manually cast a defensive (e.g., `Cloak of Shadows` `31224` or `Feint` `1966`) and verify `on_spell_cast` engages `DefensiveEngine` lockout.
- [ ] Test **F9** toggle / Suite Enable checkbox OFF -> confirm stale recommendation is immediately replaced by `SUITE_DISABLED` (`wait`).
- [ ] Confirm out-of-LoS target behind a pillar emits `ASSA_OUT_OF_LOS` (if `core.graphics.is_line_of_sight` is functional).

---

## 13. Latency, Frame-Time & Stability Logging

- [ ] Run a **10-minute sustained combat session** (target dummy + at least one dungeon/raid pull or AoE dummy cluster).
- [ ] Record telemetry summary (`eval_time_us` avg / p95 / max, `errors`, `energy_overcap_events`, LuaJIT `collectgarbage("count")` delta):
  - **Target budgets**: ST avg `< 1000us`, 8-target AoE avg `< 2000us`, zero unhandled errors, stable post-GC heap (no monotonic leak).
- [ ] Confirm `core.log` / `core.log_warning` / `core.log_error` output is properly throttled (no console spam during repeated faults).
- [ ] Reload/unload cleanly and confirm no dangling render or update errors.

---

## Observed Results Log (To Be Filled During Live Testing)

| Field | Value |
|---|---|
| Test Date | `NOT RUN` |
| WoW Client Build | `NOT RUN` |
| Project Sylvanas Loader Version | `NOT RUN` |
| Character / Spec / Tier Set | `NOT RUN` |
| `core.time()` Measured Unit (5s delta) | `NOT RUN` |
| `core.game_time()` Measured Unit (5s delta) | `NOT RUN` |
| Raw Aura `expire_time` / `duration` Unit | `NOT RUN` |
| `get_spell_costs()` Live Shape | `NOT RUN` |
| `get_equipped_items()` Live Shape | `NOT RUN` |
| Hidden Tier Passives Visible? | `NOT RUN` |
| Recommend-Only Zero-Cast Verified? | `NOT RUN` |
| Avg / p95 / Max `eval_time_us` (ST & AoE) | `NOT RUN` |
| Discrepancies / Follow-up Bugs | `NOT RUN` |
