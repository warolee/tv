# Drawing & Visualization Presets (`v0.3.0`)

`drawing/presets.lua` defines **7 independently configurable visualization presets**, orthogonal to the **5 colorblind-accessible palettes** in `drawing/palette.lua`. `Presets.resolve(cfg_drawing, out_tbl)` writes directly into a caller-provided pooled table with zero per-frame allocation.

## 1. The 7 Visualization Presets

| Preset | Purpose | Cap (max prims) | Default Hz | Default Thickness | Special Rules |
|---|---|---:|---:|---:|---|
| `minimal` | Critical warnings, dispels, and stack/spread alerts only | `48` | `20` | `1.6` | `criticalOnly = true` |
| `mythic_plus` | Five-player healing coverage, melee range, dispel, CD & encounter info | `160` | `30` | `1.5` | Full 5p layers (`mana_fc = false`) |
| `raid` | Scalable group coverage & major encounter warnings | `128` | `20` | `1.3` | `majorOnly = true`, `raidScalable = true` (top `12` urgent members when `>10`) |
| `mistweaver` | HoT coverage, expiring HoTs, Life Cocoon, melee range, CD/mana/HP bars | `148` | `30` | `1.5` | `showGroupPositions = false` to reduce clutter |
| `encounter` | Boss and trash mechanics, dispels, stack/spread, encounter & CD timelines | `160` | `30` | `2.0` | Suppresses range/HoT/group/forecast layers |
| `developer` | Full layers + API, display-list, trig-cache, EI, and execution diagnostics | `256` | `60` | `1.5` | Forces `showDeveloperOverlay`, `showExperimental`, `showLowConfidence = true` |
| `custom` | Passes through every individual field of `cfg.drawing` verbatim | user (`128` def) | user (`30` def) | user (`1.5` def) | User-controlled layer matrix |

For named presets (`!= "custom"`), `maxPrimitivesPerFrame` resolves to `math.min(user_cap, preset_cap)` so explicit lower user budgets are always honored.

### Layer Enable Matrix

| Layer Flag | `minimal` | `mythic_plus` | `raid` | `mistweaver` | `encounter` | `developer` |
|---|:---:|:---:|:---:|:---:|:---:|:---:|
| `showWorldMarkers` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `showScreenMarkers` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `showRangeIndicators` | — | ✓ | ✓ | ✓ | — | ✓ |
| `showMeleeRange` | — | ✓ | — | ✓ | — | ✓ |
| `showTimeline` | — | ✓ | ✓ | ✓ | ✓ | ✓ |
| `showCooldownTimeline` | — | ✓ | ✓ | ✓ | ✓ | ✓ |
| `showManaForecast` | — | — | ✓ | ✓ | — | ✓ |
| `showHealthForecast` | — | ✓ | ✓ | ✓ | — | ✓ |
| `showGroupPositions` | — | ✓ | ✓ | — | — | ✓ |
| `showHotCoverage` | — | ✓ | ✓ | ✓ | — | ✓ |
| `showProtectionIndicators` | — | ✓ | ✓ | ✓ | — | ✓ |
| `showDispelMarkers` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `showStackSpread` | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `showDeveloperOverlay` | — | — | — | — | — | ✓ |

## 2. The 5 Colorblind Palettes (`drawing/palette.lua`)

All 5 palettes (`default`, `deuteranopia`, `protanopia`, `tritanopia`, `high_contrast`) preserve every existing `v0.1.0`/`v0.2.0` color (including `high_contrast.soak = RGB(0, 255, 255)`) and add **4 new semantic roles** in `v0.3.0`:

- `protection` — active external absorb / Life Cocoon rings and `PROT` labels
- `cooldown` — cooldown plan timeline bars and assigned markers
- `mana` — mana forecast progress bar
- `health` — group health forecast progress bar

Total semantic roles: **`25`**.

## 3. User Color Overrides (`cfg.drawing.colorOverrides`)

`Palette.resolve(preset_name, global_opacity, color_overrides)` accepts an optional map of `{ [role_name] = { r, g, b, a } }` (or 4-element numeric array). Overrides:
- Clamp finite values to `[0, 255]` (default `a = 235` if omitted).
- Reject non-table or non-finite (`NaN`/`±inf`) entries silently without throwing.
- **Never** mutate cached base palette tables.
- Reuse a single snapshot-checked `OVERRIDE_CACHE` entry to avoid per-frame allocations when overrides are unchanged.
