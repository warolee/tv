# Known Issues & Limitations — SylvanasHealingSuite `v0.3.0`

**Updated:** `2026-12-26` (Healing Execution & Encounter Intelligence Release)

## 1. Performance (Code-Level Clean; Environmental ASLR & Interpreter Tail Remaining)

- **Code-level `[PERF-01]` remains clean:** LuaJIT `-jv` trace diagnostics remain at **`0` aborts / `0` blacklists** (`traces=57,584`), even after adding `execution/`, `engine/encounter_intelligence.lua`, `drawing/presets.lua`, and the 512-slot display-list cache. Steady-state (`500w/1000m`) Lua 5.4.6 `drawing` mean fell `-35%` to `-38%` (`426.6 -> 275.0`, `845.8 -> 531.7`, `1256.9 -> 775.0 us`), and `40p` analysis **PASS** (`1.534 ms` p95, `max 1.840 ms`).
- **Remaining offline deviations (transparently reported as `FAIL`):**
  - On **Lua 5.4.6** (`500w/1000m`, pure interpreter): `5p` p95 `0.708 ms` (`+0.208 ms` over `<0.5 ms`) and `20p` p95 `1.090 ms` (`+0.090 ms` over `<1.0 ms`). (`50w/300m` cold-warmup saw transient spikes: `5p` p95 `1.102 ms`, `20p` p95 `1.888 ms`, `40p` p95 `1.730 ms` **PASS**.)
  - On **Linux `6.18.65 x86_64` LuaJIT 2.1** with ASLR: default 32 KB `mmap` arena probing triggers `[TRACE flush]` (`mcode_fail=80`, up from `65` in `v0.2.0` due to the added `v0.3.0` subsystems sharing one process). Steady-state (`500w/1000m`) p95 is `3.381 / 3.886 / 4.499 ms` (`40p` median **`0.807 ms`**, beating the `1.0 ms` stretch target). Live Windows client `mcode` behavior must be verified in-game.
- No global `jit.off()` or host `jit.opt` overrides are used (ADR-008).

## 2. Unexecuted Live-Client Validation

- **`verified_live = 0`** across all **`135`** cataloged API entries:
  - Read-only `core/api_capabilities.lua` (`113` entries): `78` `documented`, `5` `verified_offline`, `0` `verified_live`, `9` `optional`, `2` `inferred`, `13` `unavailable`, `6` `pending_live_validation`.
  - Execution `execution/execution_api.lua` (`22` entries): `9` `documented`, `7` `pending_live_validation`, `4` `optional`, `2` `unavailable`, `0` `verified_offline`, `0` `verified_live`, `0` `inferred`.
- Live execution transport signatures (`spell_queue`, `izi_sdk`, `core.input.cast_*`, `cancel_spells`, `set_target`), `common/enums.buff_type` integer mappings, and live `register_on_spell_cast_callback` argument shape remain unverified on live (defensively handled with fail-closed `manual` fallback).

## 3. Documented Project Sylvanas API Limitations

- No native incoming heals from other healers, no native numeric heal-absorb readout, no native combat-log callback, no native raid subgroup index (unless exposed), and no native `is_connected` flag.
- BigWigs/LittleWigs/DBM/ExBoss timer bars lack world coordinates; timer-only alerts (including `stack`/`spread`) remain honestly downgraded to screen space (`position_known = false`, `pos = nil`).
- `core.input.cast_self_spell` is absent from `core_api.lua` (use `cast_target_spell(spell_id, local_player)`).
- Blizzard protected functions (`CastSpellByID`, `CastSpellByName`, `RunMacroText`, `UseAction`, `TargetUnit`) are **unavailable / never invoked or bypassed**.
- Export/Import UI buttons depend on live `core.read_data_file` / `core.write_data_file` availability.

## 4. Game-Data Discrepancies & Unverified Encounter IDs

- **Enveloping Mist (`124682`):** `monk_live.txt` effect #2 shows `+10%` base (`+10%` Mist Wrap `197900`) vs historical `+30%`. Exposed via `coeffOverrides`.
- **Mana Tea (`115294`):** SimC scaled value `0.0288` vs configurable baseline `0.0300` (`[P2-INFO-01]`).
- **Resplendent Mist (`388020`):** `monk_ptr.txt` shows `+100%` while Dec 3/15 PTR notes mention `60–120%`. Exposed via `coeffOverrides`.
- **Boss `spell_id` / `instance_id`:** Left `nil` across all `35` definitions (`18` S2 + `17` S3 PTR; `0` fabricated world coords).
- **Season 3 PTR Volatility:** All S3 PTR data (`12.2.0.71601 PTR`) is feature-flagged and subject to Blizzard tuning.

## 5. Minor Improvement Opportunities & Scope

- **`CFG-RANGE-01` (Low):** `Config.validate_and_merge` rejects `NaN`/`±inf` and invalid enums, but does not reject finite out-of-range `drawing.opacity` (runtime `Palette.resolve`/`Primitives.to_color` clamps `[0, 1]`).
- Mistweaver Monk remains the sole implemented specialization; Restoration Shaman and Holy Paladin are deferred to Phase 4 (Contract v3 extension guide + `execution_meta` contract ready).
- `execution/` defaults safely to `enabled = false`, `mode = "manual"` (strictly advisory unless explicitly opted in).
