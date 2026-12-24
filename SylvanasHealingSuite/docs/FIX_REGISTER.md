# Fix Register — SylvanasHealingSuite `v0.1.0-rc1`

All fixes include reproducible verification in `tests/` and were verified on both `Lua 5.4.6` and `LuaJIT 2.1.1703358377`.

## 1. Wave 1–3 Pre-Audit & Integration Fixes

| ID | Commit | File(s) | Defect | Fix |
| --- | --- | --- | --- | --- |
| `INT-01` | `2cfa4bc` | `tests/mock_adapter.lua`, `core/api_adapter.lua` | Hostile units defaulted `party_member/is_player=true`; ally fallback skipped `can_attack` | Fixed mock defaults & added `can_attack` filter |
| `INT-02` | `7982c93` | `drawing/draw_engine.lua`, `drawing/encounter_bridge.lua` | Corrupt `ctx` metatable outside `pcall`; filtered experimental keywords leaked unmatched | Moved `read_now()` inside `pcall`; dropped filtered experimental alerts |
| `INT-03` | `7982c93` | `engine/combat_state.lua`, `engine/group_state.lua`, `engine/cooldown_analysis.lua` | ms-mode aura duration, `set_spec_hooks(nil)` cleared equipped cache, clock-zero `dt` | Normalized ms duration, preserved equipped cache, supplemented `get_all_objects()`, `_last_now = nil` |
| `INT-04` | `72499db` | `main.lua` | Duplicate `register_addon_bridges` alongside `encounter_state:bind_adapter` | Removed duplicate registration in `main.lua` |
| `INT-05` | `72499db` | `main.lua` | Called nonexistent `APIAdapter.new()` | Changed to `APIAdapter.create_live()` |
| `INT-06` | `72499db` | `core/runtime_manager.lua` | `run_analysis_inner()` referenced nil global `self`; `preflight()` validated summary table | Passed `self` via `pcall(run_analysis_inner, self)`; looked up `registry:get(key)` |
| `INT-07` | `72499db` | `ui/astro_ui.lua`, `ui/panels.lua`, `telemetry/telemetry.lua` | Boolean ternary traps; LuaJIT `package.loaded` sentinel; omitted latency pushed `0` | Fixed ternaries, `safe_require`, field mappings, and nil latency guard |

## 2. Phase E Adversarial Audit Fixes (`fd4aec0`)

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
| `BUG-16` | Low | `telemetry/replay.lua` | Replaced `require("tests/mock_adapter")` with self-contained replay shim (+ `get_class`/`get_rotation`/`is_mounted`) | `test_ui_telemetry_replay.lua` (`[BUG-16]`) |
| `BUG-17` | Medium | `core/runtime_manager.lua` | Cleared & re-registered S2 encounters when toggling S3 PTR off | `test_adversarial_audit.lua` (`[BUG-17]`) |
| `BUG-18` | Low | `engine/combat_state.lua`, `core/runtime_manager.lua` | Accepted both `(spell_id, caster, target)` and table payload | `test_adversarial_audit.lua` (`[BUG-18]`) |
| `BUG-19` | Low | `data/encounters_midnight_s3_ptr.lua`, `core/runtime_manager.lua` | Tagged all 17 outer S3 encounters `experimental = true` + `season ~= "season3"` guard | `test_adversarial_audit.lua` (`[BUG-19]`) |
| `BUG-20` | Low | `astro_custom_ui/rotation_settings_ui.lua` | Replaced 2 `goto` jumps with pure Lua 5.1 `if` blocks | `test_adversarial_audit.lua` (`[BUG-20]`) |
| `OBS-01` | Low | `engine/recommendation_engine.lua` | Added `target_member.in_los == false` rejection guard | Engine safety hardening |

## 3. Open Items

- **`PERF-01` (High, Performance):** Lua 5.4 `5p`/`20p` p95 and LuaJIT 2.1 default JIT trace-thrashing miss `<0.5 / <1.0 / <2.0 ms` targets (whereas LuaJIT `-joff` hits `0.450 / 0.664 / 0.948 ms` medians). Scheduled for Phase 2 trace-stability optimization.
