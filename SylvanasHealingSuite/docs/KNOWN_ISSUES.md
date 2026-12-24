# Known Issues & Limitations — SylvanasHealingSuite `v0.1.0-rc1`

**Updated:** `2026-12-24` (post-remediation commit `fd4aec0`)

## 1. Performance

- **`[PERF-01]` (High — Open for Phase 2):**
  - On **Lua 5.4.6**, `5p` (`0.902 ms` p95) and `20p` (`1.545 ms` p95) exceed the `<0.5 ms` and `<1.0 ms` stretch targets (`40p` **PASS** at `1.868 ms` p95).
  - On **LuaJIT 2.1 default JIT**, repeated trace aborts / NYI trace thrashing (`pcall`, `pairs`, `table.sort`) raise medians to `1.425–1.574 ms` and p95 to `3.348–7.860 ms`.
  - On **LuaJIT 2.1 `-joff` (pure interpreter)**, the exact same code achieves `5p 0.450 ms med / 0.745 ms p95`, `20p 0.664 ms med / 0.994 ms p95` (**PASS**), and `40p 0.948 ms med / 1.415 ms p95` (**PASS**).
  - Mitigation: `analysisIntervalMs = 50` and `drawIntervalMs = 33` keep frame-time overhead bounded; no global `jit.off()` is forced in production.

## 2. Unexecuted Live-Client Validation

- **0** entries in `core/api_capabilities.lua` are marked `verified` against a live WoW Midnight client; `6` APIs remain `pending_live_validation` (`core.time` units, `core.get_instance_type`, `core.read_data_file`, `core.write_data_file`, `core.create_data_folder`, `core.create_data_file`).
- Exact `common/enums.buff_type` integer enum mappings and live `register_on_spell_cast_callback` argument shape remain unverified on live (defensively handled at runtime).

## 3. Documented Project Sylvanas API Limitations

- No native incoming heals from other healers, no native numeric heal-absorb readout, no native combat-log callback, no native raid subgroup index (unless exposed), and no native `is_connected` flag.
- BigWigs/LittleWigs/DBM timer bars lack world coordinates; timer-only alerts are honestly downgraded to `screen_banner` (`position_known = false`).
- Export/Import UI buttons depend on live `core.read_data_file` / `core.write_data_file` availability and display honest status banners when unavailable.

## 4. Game-Data Discrepancies & Unverified Encounter IDs

- **Enveloping Mist (`124682`):** `monk_live.txt` effect #2 shows `+10%` base (`+10%` Mist Wrap `197900`) vs historical `+30%`. Exposed via `coeffOverrides`.
- **Resplendent Mist (`388020`):** `monk_ptr.txt` shows `+100%` while Dec 3/15 PTR notes mention `60–120%`. Exposed via `coeffOverrides`.
- **Boss `spell_id` / `instance_id`:** Left `nil` across S2 (`18` encounters) and S3 PTR (`17` encounters) wherever authoritative IDs were not verified.
- **Season 3 PTR Volatility:** All S3 PTR data (`12.2.0.71601 PTR`) is feature-flagged and subject to Blizzard tuning before live release.

## 5. Scope Limitations

- Mistweaver Monk is the sole Phase 1 specialization. Restoration Shaman and Holy Paladin are **not** implemented (Contract v3 extension guide provided).
- Strictly informational / manual-control only — zero automated casting.
