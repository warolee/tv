# Known Issues & Limitations — SylvanasHealingSuite `v0.2.0`

**Updated:** `2026-12-25` (Phase 2 Release Candidate)

## 1. Performance (Substantially Resolved; Environmental Tail Remaining)

- **Code-level `[PERF-01]` resolved:** LuaJIT `-jv` trace diagnostics dropped from `30,374` aborts / `4,005` blacklists to **`0` aborts / `0` blacklists**. `Lua 5.4.6` p95 fell `-31.5%` to `-50.5%` (`40p PASS` at `1.513 ms`, even `max < 2.0 ms`); `LuaJIT 2.1` p95 fell `-35.2%` to `-48.7%` and `40p` median reached **`0.503–0.671 ms`** (beating the `1.0 ms` stretch target).
- **Remaining offline deviations (transparently reported):**
  - On **Lua 5.4.6** (pure interpreter): `5p` p95 `0.606 ms` (`+0.106 ms` over `<0.5 ms`) and `20p` p95 `1.076 ms` (`+0.076 ms` over `<1.0 ms`).
  - On **Linux `6.18.65 x86_64` LuaJIT 2.1** with ASLR: default 32 KB `mmap` arena probing triggers `[TRACE flush]` (`mcode_fail=65`), keeping p95 at `3.26–3.94 ms` when analysis + drawing + mock share one process. A standalone 5p analysis loop (`212` traces, `0` flushes) runs in **`0.202 ms`**. Live Windows client `mcode` behavior must be verified in-game.
- No global `jit.off()` or host `jit.opt` overrides are used (ADR-008).

## 2. Unexecuted Live-Client Validation

- **`verified_live = 0`** across all `111` API catalog entries (`5` `verified_offline`, `78` `documented`, `7` `optional`, `2` `inferred`, `13` `unavailable`, `6` `pending_live_validation`).
- Exact `common/enums.buff_type` integer enum mappings and live `register_on_spell_cast_callback` argument shape remain unverified on live (defensively handled at runtime).

## 3. Documented Project Sylvanas API Limitations

- No native incoming heals from other healers, no native numeric heal-absorb readout, no native combat-log callback, no native raid subgroup index (unless exposed), and no native `is_connected` flag.
- BigWigs/LittleWigs/DBM timer bars lack world coordinates; timer-only alerts remain honestly downgraded to `screen_banner` (`position_known = false`, `pos = nil`).
- Export/Import UI buttons depend on live `core.read_data_file` / `core.write_data_file` availability.

## 4. Game-Data Discrepancies & Unverified Encounter IDs

- **Enveloping Mist (`124682`):** `monk_live.txt` effect #2 shows `+10%` base (`+10%` Mist Wrap `197900`) vs historical `+30%`. Exposed via `coeffOverrides`.
- **Mana Tea (`115294`):** SimC scaled value `0.0288` vs configurable baseline `0.0300` (`[P2-INFO-01]`).
- **Resplendent Mist (`388020`):** `monk_ptr.txt` shows `+100%` while Dec 3/15 PTR notes mention `60–120%`. Exposed via `coeffOverrides`.
- **Boss `spell_id` / `instance_id`:** Left `nil` across all `35` definitions (`18` S2 + `17` S3 PTR; `0` fabricated world coords).
- **Season 3 PTR Volatility:** All S3 PTR data (`12.2.0.71601 PTR`) is feature-flagged and subject to Blizzard tuning.

## 5. Minor Improvement Opportunities & Scope

- **`CFG-RANGE-01` (Low):** `Config.validate_and_merge` rejects `NaN`/`±inf` and invalid enums, but does not reject finite out-of-range `drawing.opacity` (runtime `Palette.resolve`/`Primitives.to_color` clamps `[0, 1]`).
- Mistweaver Monk remains the sole Phase 1–2 specialization; Restoration Shaman and Holy Paladin are deferred to Phase 3 (Contract v3 extension guide ready).
- Strictly informational / manual-control only — zero automated casting.
