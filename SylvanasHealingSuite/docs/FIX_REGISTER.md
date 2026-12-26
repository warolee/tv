# Fix Register — SylvanasHealingSuite `v0.2.0`

All fixes include reproducible verification in `tests/` and were verified on both `Lua 5.4.6` and `LuaJIT 2.1.1703358377`.

## 1. Phase 1 Wave 1–3 Pre-Audit & Integration Fixes

| ID | Commit | File(s) | Defect | Fix |
| --- | --- | --- | --- | --- |
| `INT-01` | `2cfa4bc` | `tests/mock_adapter.lua`, `core/api_adapter.lua` | Hostile units defaulted `party_member/is_player=true`; ally fallback skipped `can_attack` | Fixed mock defaults & added `can_attack` filter |
| `INT-02` | `7982c93` | `drawing/draw_engine.lua`, `drawing/encounter_bridge.lua` | Corrupt `ctx` metatable outside `pcall`; filtered experimental keywords leaked unmatched | Moved `read_now()` inside `pcall`; dropped filtered experimental alerts |
| `INT-03` | `7982c93` | `engine/combat_state.lua`, `engine/group_state.lua`, `engine/cooldown_analysis.lua` | ms-mode aura duration, `set_spec_hooks(nil)` cleared equipped cache, clock-zero `dt` | Normalized ms duration, preserved equipped cache, supplemented `get_all_objects()`, `_last_now = nil` |
| `INT-04` | `72499db` | `main.lua` | Duplicate `register_addon_bridges` alongside `encounter_state:bind_adapter` | Removed duplicate registration in `main.lua` |
| `INT-05` | `72499db` | `main.lua` | Called nonexistent `APIAdapter.new()` | Changed to `APIAdapter.create_live()` |
| `INT-06` | `72499db` | `core/runtime_manager.lua` | `run_analysis_inner()` referenced nil global `self`; `preflight()` validated summary table | Passed `self` via `pcall(run_analysis_inner, self)`; looked up `registry:get(key)` |
| `INT-07` | `72499db` | `ui/astro_ui.lua`, `ui/panels.lua`, `telemetry/telemetry.lua` | Boolean ternary traps; LuaJIT `package.loaded` sentinel; omitted latency pushed `0` | Fixed ternaries, `safe_require`, field mappings, and nil latency guard |

## 2. Phase 1 Adversarial Audit Fixes (`fd4aec0`)

| ID | Severity | File(s) | Fix Applied | Regression Test |
| --- | --- | --- | --- | --- |
| `BUG-01` | Low | `core/api_capabilities.lua`, `tests/test_core_api.lua` | Added optional `core.play_sound_by_id` (total 111) | `test_core_api.lua` (`[BUG-01]`) |
| `BUG-02` | Medium | `core/runtime_manager.lua` | Fixed `Util.throttle_error(label, err, ctx)` argument order | `test_core_api.lua` (`[BUG-02]`) |
| `BUG-03` | High | `engine/encounter_state.lua` | Multi-encounter registry map, merged `spell_categories`, `clear_encounters()` | `test_healing_engine.lua` (`[BUG-03]`) |
| `BUG-04` | Medium | `engine/mana_model.lua` | Raised `MAX_SAMPLES` `120 -> 480` (24 s at 50 ms) | `test_healing_engine.lua` (`[BUG-04]`) |
| `BUG-05` | Medium | `specs/monk/mistweaver.lua` | Required `fw.in_melee and diag.enemy_unit ~= nil` for free RSK | `test_mistweaver.lua` (`[BUG-05]`) |
| `BUG-06` | Medium | `specs/monk/mistweaver.lua` | Exported talent-aware `dispel_capabilities(ctx)` function | `test_mistweaver.lua` (`[BUG-06]`) |
| `BUG-07` | Medium | `specs/monk/mistweaver.lua` | Added `mana_model_hooks.regen_potential` using Mana Tea stacks | `test_mistweaver.lua` (`[BUG-07]`) |
| `BUG-08` | Low | `specs/monk/mistweaver.lua` | Exported season-aware `external_absorb_ids(ctx)` (adds `1325195` in S3) | `test_mistweaver.lua` (`[BUG-08]`) |
| `BUG-09` | Medium | `specs/monk/mistweaver.lua` | Removed hardcoded `BUFF_TYPE_NAMES`; mapped numeric `d.type` strictly via `adapter:buff_types()` | `test_mistweaver.lua` (`[BUG-09]`) |
| `BUG-10` | High | `drawing/encounter_bridge.lua` | Read `timer.eta_sec` before falling back to `duration` | `test_drawing.lua` (`[BUG-10]`) |
| `BUG-11` | Medium | `drawing/draw_engine.lua` | Guarded `hot_min_remaining > 0` and `hot_count > 0` in `hot_status()` | `test_drawing.lua` (`[BUG-11]`) |
| `BUG-12` | Medium | `ui/hud.lua`, `ui/panels.lua` | Unwrapped `health.worst_subgroup` table to `.subgroup` integer | `test_ui_telemetry_replay.lua` (`[BUG-12]`) |
| `BUG-13` | Medium | `ui/panels.lua` | Mapped Panel 11 to `api_failures`/`draw_failures` & `sampled_ticks`/`total_ticks_seen` | `test_ui_telemetry_replay.lua` (`[BUG-13]`) |
| `BUG-14` | Medium | `ui/panels.lua` | Mapped Panel 8 to Title Case aura names & `combat.melee_uptime_pct` | `test_ui_telemetry_replay.lua` (`[BUG-14]`) |
| `BUG-15` | Medium | `ui/astro_ui.lua` | Removed duplicate `HUD.render(runtime)` (owned by `main.lua`) | `test_ui_telemetry_replay.lua` (`[BUG-15]`) |
| `BUG-16` | Low | `telemetry/replay.lua` | Replaced `require("tests/mock_adapter")` with self-contained replay shim | `test_ui_telemetry_replay.lua` (`[BUG-16]`) |
| `BUG-17` | Medium | `core/runtime_manager.lua` | Cleared & re-registered S2 encounters when toggling S3 PTR off | `test_adversarial_audit.lua` (`[BUG-17]`) |
| `BUG-18` | Low | `engine/combat_state.lua`, `core/runtime_manager.lua` | Accepted both `(spell_id, caster, target)` and table payload | `test_adversarial_audit.lua` (`[BUG-18]`) |
| `BUG-19` | Low | `data/encounters_midnight_s3_ptr.lua`, `core/runtime_manager.lua` | Tagged all 17 outer S3 encounters `experimental = true` + `season ~= "season3"` guard | `test_adversarial_audit.lua` (`[BUG-19]`) |
| `BUG-20` | Low | `astro_custom_ui/rotation_settings_ui.lua` | Replaced 2 `goto` jumps with pure Lua 5.1 `if` blocks | `test_adversarial_audit.lua` (`[BUG-20]`) |
| `OBS-01` | Low | `engine/recommendation_engine.lua` | Added `target_member.in_los == false` rejection guard | Engine safety hardening |

## 3. Phase 2 Independent Adversarial Audit Fixes (`v0.2.0`)

| ID | Severity | Commit(s) | File(s) | Remediation Summary | Verification / Regression Test |
| --- | --- | --- | --- | --- | --- |
| `PERF-01` | High | `0f2bb5e`, `2037a29` | `core/util.lua`, `engine/{combat_state,group_state,health_analysis,mana_model,cooldown_analysis,prediction_engine,recommendation_engine}.lua`, `profiles/raid_profile.lua`, `specs/monk/{mistweaver,talents_mistweaver}.lua`, `drawing/{geometry,primitives,palette,encounter_bridge}.lua` | Low-register `health_analysis` split; pooled scratch tables across engines & MW diag; batched `pcall`s with per-item fallback; `RingBuffer:at()`; integer clearing; plain-table `geometry`/`primitives` fast paths; cached `palette` resolvers; `pool ~= nil` snapshot trust guard. **Zero `jit.off()` or `jit.opt` changes.** | LuaJIT `ABORT=0`, `blacklisted=0` (down from `4,005`); Lua 5.4 `p95` `-31.5%` to `-50.5%` (`40p PASS`); LuaJIT `p95` `-35.2%` to `-48.7%` (`40p med 0.503–0.671 ms`). Remaining Linux ASLR `mcode` tail documented in `PERFORMANCE_COMPARISON.md`. |
| `P2-BUG-01` | High | `fa772f9` | `engine/group_state.lua` | Trimmed `_hash_parts[count+1..#]` tail before sort and skipped sort/hash when membership & subgroups unchanged | `test_phase2_audit.lua` (`[P2-BUG-01]`) |
| `P2-BUG-02` | High | `fa772f9` | `engine/recommendation_engine.lua` | Preserved spec `alternatives_rejected`, `mistweaver_diag`, `priority_tier`, and `warnings` | `test_phase2_audit.lua` (`[P2-BUG-02]`) |
| `P2-BUG-03` | High | `fa772f9` | `engine/recommendation_engine.lua` | Separated reactive `0s` emergency confidence from forecast-hold confidence clamped to `pred_conf` | `test_phase2_audit.lua` (`[P2-BUG-03]`) |
| `P2-BUG-04` | High | `67e269a` | `specs/monk/mistweaver.lua`, `tests/test_mistweaver.lua` | Modeled `Rushing Wind Kick (467307)` replacing `Rising Sun Kick (107428)` in `rsk_ready` and `tft_options`; updated `test_mistweaver.lua` #20 to test RWK-talented vs RWK-untalented (`l2[467307] = false`) | `test_phase2_audit.lua` (`[P2-BUG-04]`) |
| `P2-BUG-05` | High | `67e269a` | `specs/monk/mistweaver.lua` | Moving suppresses `Sheilun's Gift`, Spiritfont/hard `EM`, and non-Vivacious `Vivify`; allows instants, `Celestial Conduit (443028)`, and `Mana Tea (115294)` (`-40%` move speed) | `test_phase2_audit.lua` (`[P2-BUG-05]`) |
| `P2-BUG-06` | Medium | `67e269a` | `specs/monk/mistweaver.lua` | Excluded co-healer RM/EM (`is_mine == false`) via `find_owned_aura` while tracking `cohealer_count` | `test_phase2_audit.lua` (`[P2-BUG-06]`) |
| `P2-BUG-07` | Medium | `fa772f9` | `engine/encounter_state.lua` | Multi-encounter dynamic selection and string phase labels (`_active_encounter_def` separated cleanly from registered map) | `test_phase2_audit.lua` (`[P2-BUG-07]`) |
| `P2-BUG-08` | Medium | `fa772f9` | `core/runtime_manager.lua`, `drawing/draw_engine.lua` | Cleanup/clear on encounter end, player death, zoning, spec swap, and `on_unload()` | `test_phase2_audit.lua` (`[P2-BUG-08]`), `test_phase2_scenarios.lua` (`56–58`) |
| `P2-BUG-09` | Medium | `67e269a` | `specs/monk/{spells_mistweaver,mistweaver}.lua` | Verified `Pool of Mists (173841)` 3 RM charges, `Zen Pulse` proc `446334`, `Sheilun's Gift` cloud `399497`/`399510`, `Ancient Teachings` `388023`/`347553`, `Spear Hand Strike (116705)` `mistweaver_available = false` | `test_phase2_audit.lua` (`[P2-BUG-09]`) |
| `P2-BUG-10` | Medium | `fa772f9` | `telemetry/replay.lua` | Default replay runner honors player `moving` flag and preserves rejected alternatives | `test_phase2_audit.lua` (`[P2-BUG-10]`) |
| `P2-BUG-11` | Medium | `fa772f9` | `core/api_capabilities.lua`, `ui/panels.lua` | Migrated catalog to 7 canonical statuses (`verified_live = 0`, `verified_offline = 5`, `total = 111`) and rendered read-only Panel 9 diagnostics | `test_phase2_audit.lua` (`[P2-BUG-11]`), `test_phase2_scenarios.lua` (`64`) |
| `P2-BUG-12` | Low | `fa772f9` | `drawing/encounter_bridge.lua` | `build_default_library` compiles all 35 encounters cleanly (`18` S2 + `17` S3 PTR) | `test_phase2_audit.lua` (`[P2-BUG-12]`), `test_phase2_scenarios.lua` (`45`) |
| `P2-BUG-13` | High | `fa772f9` | `engine/combat_state.lua`, `specs/monk/talents_mistweaver.lua` | Delegated talent cache through captured snapshot to avoid redundant spellbook probes | `test_phase2_audit.lua` (`[P2-BUG-13]`) |
| `P2-INFO-01` | Info | `67e269a` | `specs/monk/mistweaver.lua` | Documented `Mana Tea` `0.0288` SimC scaled coeff vs `0.0300` configurable baseline + `Spiritfont (1260565)` `-50%` EM cast time (`2.0s -> 1.0s`) | `docs/MISTWEAVER_MECHANICS.md` |

## 4. Remaining Open Observations

- **`PERF-01` (Linux ASLR `mcode` / Lua 5.4 `5p/20p` p95):** Code-level aborts and blacklists are eliminated (`0`/`0`), and `40p` Lua 5.4 passes (`1.513 ms` p95) while `40p` LuaJIT median beats the `1.0 ms` stretch (`0.503–0.671 ms`). Remaining LuaJIT `p95` tail on Linux `6.18.65 x86_64` is due to 32 KB ASLR `mmap` arena flushes (`mcode_fail=65`); see `docs/PERFORMANCE_COMPARISON.md` and validate on live Windows client.
- **`CFG-RANGE-01` (Low — Improvement Opportunity, Stage E discovery):** `Config.validate_and_merge` rejects `NaN`/`±inf` and invalid enums, but does not clamp finite out-of-range `drawing.opacity` (e.g. `99.0` passes merge validation; runtime `Palette.resolve`/`Primitives.to_color` clamps `[0, 1]`).

## 4. `v0.2.1` & `v0.3.0` Fixes

| ID | Severity | Commit | File(s) | Fix Applied | Verification |
| --- | --- | --- | --- | --- | --- |
| `V021-SBX-01` | High | `47c2cad` | `core/runtime_manager.lua`, `ui/{hud,astro_ui,control_panel,panels}.lua` | Guarded `os.clock()` (`type(os) == "table" and type(os.clock) == "function"`) and `package.loaded` in `safe_require` to fix live Project Sylvanas sandbox crash | `test_core_api.lua`, `test_v030_execution.lua` (`exec 40`) |
| `V021-DRW-01` | High | `78b5e99` | `main.lua` | Passed `force = true` (`runtime.tick_draw, runtime, true`) inside `core.register_on_render_callback` so immediate-mode primitives render every frame without sub-33ms flicker | `test_ui_telemetry_replay.lua` |
| `V030-VIS-01` | Medium | `1f8502f` | `drawing/draw_engine.lua`, `drawing/palette.lua` | Nested `showMeleeRange` inside `showRangeIndicators` (`drawing 53`); restored `high_contrast.soak` to cyan `RGB(0,255,255)`; fixed `render_forecasts` fields (`mana_pct`/`projected_mana_pct`/`mean_hp_pct`/`projected_group_hp_pct`); removed unused `proxy_mt`; tightened display-list cache invalidation (`pal`, `real_g`, `px/py/pz`, `ev_in_n`, `tm_in_n`) | `test_drawing.lua` (`drawing 53`), `test_v030_visualization.lua` (`vis 09`, `vis 21`, `vis 23–24`) |
| `V030-EXE-01` | Medium | `2960b8d` | `telemetry/{telemetry,replay}.lua`, `ui/{hud,panels}.lua` | Aligned execution result & diagnostic field mapping (`at`/`executed`/`rejected`/`REJECT_PAUSED`/`REJECT_MANUAL_OVERRIDE`) across telemetry, replay, HUD badges, and Panel 1 | `test_v030_execution.lua` (`exec 34–35`), `test_v030_visualization.lua` (`vis 32`) |
| `V030-TST-01` | Low | `29111de` | `tests/test_v030_execution.lua` | Reset simulated backend state before seeding `MW_SOOTHING` channel in `exec 29` so prior `r1` cast window did not block setup; asserted `seed_res.executed == true` | `362/362 PASS` (Lua 5.4.6 & LuaJIT 2.1) |
