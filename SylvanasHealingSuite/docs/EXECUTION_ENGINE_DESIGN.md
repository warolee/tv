# Healing Execution Engine Design (`v0.3.0`)

## 1. Architectural Re-evaluation of `manualControlOnly`

In `v0.1.0`–`v0.2.0`, `SylvanasHealingSuite` enforced an assistant-imposed `manualControlOnly = true` invariant across all layers. In `v0.3.0`, execution is explicitly separated into a dedicated, opt-in subsystem (`execution/`) while keeping healing analysis (`engine/`), specialization logic (`specs/`), encounter intelligence (`engine/encounter_intelligence.lua`), visualization (`drawing/`), UI (`ui/`), and telemetry (`telemetry/`) completely decoupled from cast transports.

- **Default Safe Mode:** Fresh configs ship with `execution.enabled = false` and `execution.mode = "manual"`, preserving purely advisory behavior until explicitly opted in.
- **Legacy Compatibility:** `core/config.lua` retains `manualControlOnly = true` validation so all 262 pre-`v0.3.0` regression tests pass without modification; `ExecutionEngine` is controlled solely by `cfg.execution.enabled` and `cfg.execution.mode` (`"manual" | "simulated" | "live"`).
- **Platform Boundary:** Blizzard protected functions (`CastSpellByID`, `CastSpellByName`, `RunMacroText`, `UseAction`, `TargetUnit`) and Midnight `12.0` secret values are **never** invoked or bypassed. Static scans (`tests/test_v030_execution.lua`) enforce zero transport leaks outside `execution/` and zero Blizzard protected calls anywhere in production code.

## 2. Subsystem Modules

| Module | Responsibility |
|---|---|
| `execution/execution_api.lua` | 22-entry machine-readable API catalog (`verified_live = 0`), `is_secret()` taint guard, `probe()` capability discovery, and `pcall`-isolated transport wrappers. |
| `execution/execution_backend.lua` | Three swappable backends: `create_manual_backend()`, `create_simulated_backend()`, and `create_live_backend()`. |
| `execution/execution_engine.lua` | Spec-independent 12-gate safety pipeline, pause/resume/keybind/manual-override lifecycle, bounded ring buffers (`history = 256`, `failures = 64`, `dedupe = 64`), and pooled scratch request/diagnostic tables. |

## 3. Execution Backends

1. **`manual` (default):** Always available. Returns `{ executed = false, status = "manual_advisory" }`. Zero casts issued.
2. **`simulated` (offline deterministic):** Models GCD, cast time, channel duration, same-target channel instants, spell cooldowns, emergency cancellations, and a bounded cast log for deterministic offline testing and `Replay.replay_with_execution()`.
3. **`live` (documented transports):** Prefers transports in order `spell_queue` (`queue_spell_target` / `queue_spell_position`) -> `izi_sdk` (`spell(id):cast_safe`) -> `core.input` (`cast_target_spell` / `cast_position_spell`). Automatically falls back to `manual` (`FALLBACK_MANUAL_ADVISORY`) when no documented live transport is available, incrementing `diagnostics.fallbacks`.

## 4. Twelve Safety Gates

Every recommendation synthesized by `RecommendationEngine` passes through `ExecutionEngine:evaluate_and_execute(rec, bundle, cfg, adapter, now)` in strict order:

1. **Lifecycle / Pause / Manual Override:** Rejects `unloaded` (`REJECT_UNLOADED`), disabled runtime (`REJECT_SUITE_DISABLED`), software pause (`REJECT_PAUSED`), held `pauseKeyVk` (`REJECT_PAUSE_KEYBIND`), active manual override window triggered via `on_legit_spell_cast` (`REJECT_MANUAL_OVERRIDE`), and `requireInCombat` (`REJECT_OUT_OF_COMBAT`).
2. **Recommendation Validity & Confidence:** Rejects nil/non-table recs (`REJECT_INVALID_REC`), non-executable `reason_code` (`RUNTIME_ERROR`, `SUITE_DISABLED`, `SUITE_UNLOADED`, `OUT_OF_RANGE`, `NO_VALID_TARGET`), `idle`/`system`/missing `spell_id`, and confidence below `minConfidence` (unless `emergency == true`).
3. **Staleness & Clock Integrity:** Rejects non-finite `now` or future `generated_at` (`REJECT_CLOCK_ANOMALY`), and age exceeding `maxRecommendationAgeSec` (default `0.25s`, `REJECT_STALE_RECOMMENDATION`). Backward clock jumps `> 60s` clear dedupe and override timers.
4. **Midnight `12.0` Secret-Value Guard:** Checks `ExecutionAPI.is_secret()` on `spell_id`, `target`, `target_name`, and `pos` before comparisons or dispatch (`REJECT_SECRET_VALUE`).
5. **Spell Availability & Learned Check:** Rejects `meta.unavailable == true` (`REJECT_UNAVAILABLE_SPELL`) and spells reported unlearned by `adapter:has_spell` / `is_spell_learned` (`REJECT_SPELL_NOT_LEARNED`).
6. **Target Validation:** Handles `self`, `position` (finite XY), `enemy` (not dead), and friendly `target` (valid unit, alive/non-ghost, connected — `REJECT_TARGET_DEAD`, `REJECT_TARGET_DISCONNECTED`, `REJECT_INVALID_TARGET`, `REJECT_INVALID_POSITION`).
7. **Range & Line-of-Sight:** Rejects targets beyond `meta.range_yd` (`REJECT_OUT_OF_RANGE`) or with `in_los == false` (`REJECT_OUT_OF_LOS`).
8. **Resource & Cooldown Validation:** Checks `cooldowns.by_id[spell_id]` / `adapter:get_spell_cooldown` against `queueWindowSec` (default `0.15s`) when `charges <= 0` (`REJECT_ON_COOLDOWN`), and checks `mana_pct >= mana_cost_pct` unless `free_proc == true` (`REJECT_INSUFFICIENT_MANA`).
9. **GCD, Casting & Channel Management:** Rejects active casts (`REJECT_CASTING`) and GCD (`REJECT_ON_GCD` unless `off_gcd == true`) beyond `queueWindowSec`. Evaluates spec-supplied channel rules (`execution_meta.channel_spell_rules` / `protected_channel_ids`): permits instants during allowed channels (e.g., Mistweaver Soothing Mist), protects flagged channels (e.g., Celestial Conduit -> `REJECT_CHANNEL_PROTECTED`), and cancels non-protected channels only on `emergency` when `cancelChannelOnEmergency == true`.
10. **Movement Restrictions:** Rejects moving casts when `meta.cast_while_moving == false` (`REJECT_MOVING`).
11. **Duplicate Request Prevention:** Suppresses identical `spell_id:target_key` dispatches inside `dedupeWindowSec` (default `0.20s`, `REJECT_DUPLICATE_REQUEST`) unless `emergency` preemption is enabled.
12. **Backend Dispatch & Diagnostics:** Copies validated fields into a pooled scratch request table, calls `backend:execute` inside `pcall`, records dedupe timestamp on success, and updates bounded history/failure ring buffers.

## 5. Spec Ownership Rule

`execution/` contains **zero hardcoded Mistweaver spell IDs**. All Mistweaver-specific cast times, mana percentages, movement rules, and channel protection IDs (`Soothing Mist 115175`, `Celestial Conduit 443028`, `Mana Tea 115294`) live exclusively inside `specs/monk/mistweaver.lua` and are passed into `ExecutionEngine` via optional `rec.execution_meta` (documented in `specs/_template/healer_spec_template.lua`).

## 6. UI, Telemetry & Deterministic Replay

- **UI:** Tab 1 (`ui/astro_ui.lua`) exposes Enable, Mode, Backend, Pause, Emergency Preempt, Cancel Channel on Emergency, and Protect Celestial Conduit. Control Panel (`ui/control_panel.lua`) adds a quick `Pause Execution` toggle. HUD (`ui/hud.lua`) renders `MANUAL`, `SIM`, or `LIVE` with `|PAUSED` / `|OVR` badges. Panel 1 (`ui/panels.lua`) shows mode/backend/status/pause/`last_reason_code`/`exec`/`rej` counts.
- **Telemetry:** `telemetry/telemetry.lua` records bounded `executions` (`maxExecutions = 300`), surfaced in `diagnostic_summary()`, `summary()`, `export_json()`, and `export_html()`.
- **Replay:** `Replay.replay_with_execution(records, opts)` replays snapshots deterministically through the full Mistweaver + 8-engine + `EncounterIntelligence` + `ExecutionEngine` (`simulated`) pipeline and verifies execution trace fields via `Replay.traces_equal()`.
