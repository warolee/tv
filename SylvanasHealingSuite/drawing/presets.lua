--[[ SylvanasHealingSuite — drawing/presets.lua
     Seven independently configurable visualization presets:
       minimal, mythic_plus, raid, mistweaver, encounter, developer, custom.
     Resolves into a caller-provided pooled table (zero per-frame allocations).
     Preserves all 5 colorblind palettes and user opacity/scale/override settings.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local M = {}

M.PRESET_ORDER = {
  "minimal",
  "mythic_plus",
  "raid",
  "mistweaver",
  "encounter",
  "developer",
  "custom",
}

local function is_finite(n)
  return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function clamp(x, lo, hi, fallback)
  if not is_finite(x) then
    return fallback
  end
  if x < lo then return lo end
  if x > hi then return hi end
  return x
end

local PRESET_DEFS = {
  minimal = {
    label = "Minimal",
    description = "Critical warnings, dispels, and stack/spread alerts only.",
    maxPrimitivesPerFrame = 48,
    updateFrequencyHz = 20,
    thickness = 1.6,
    showWorldMarkers = true,
    showScreenMarkers = true,
    showRangeIndicators = false,
    showMeleeRange = false,
    showTimeline = false,
    showCooldownTimeline = false,
    showManaForecast = false,
    showHealthForecast = false,
    showGroupPositions = false,
    showHotCoverage = false,
    showProtectionIndicators = false,
    showDispelMarkers = true,
    showStackSpread = true,
    showDeveloperOverlay = false,
    criticalOnly = true,
    majorOnly = true,
    raidScalable = false,
  },
  mythic_plus = {
    label = "Mythic+",
    description = "Five-player healing coverage, melee range, dispel, and encounter info.",
    maxPrimitivesPerFrame = 160,
    updateFrequencyHz = 30,
    thickness = 1.5,
    showWorldMarkers = true,
    showScreenMarkers = true,
    showRangeIndicators = true,
    showMeleeRange = true,
    showTimeline = true,
    showCooldownTimeline = true,
    showManaForecast = false,
    showHealthForecast = true,
    showGroupPositions = true,
    showHotCoverage = true,
    showProtectionIndicators = true,
    showDispelMarkers = true,
    showStackSpread = true,
    showDeveloperOverlay = false,
    criticalOnly = false,
    majorOnly = false,
    raidScalable = false,
  },
  raid = {
    label = "Raid",
    description = "Scalable group coverage (prioritizing urgent targets) and major encounter warnings.",
    maxPrimitivesPerFrame = 128,
    updateFrequencyHz = 20,
    thickness = 1.3,
    showWorldMarkers = true,
    showScreenMarkers = true,
    showRangeIndicators = true,
    showMeleeRange = false,
    showTimeline = true,
    showCooldownTimeline = true,
    showManaForecast = true,
    showHealthForecast = true,
    showGroupPositions = true,
    showHotCoverage = true,
    showProtectionIndicators = true,
    showDispelMarkers = true,
    showStackSpread = true,
    showDeveloperOverlay = false,
    criticalOnly = false,
    majorOnly = true,
    raidScalable = true,
  },
  mistweaver = {
    label = "Mistweaver",
    description = "Renewing Mist coverage, expiring HoTs, Life Cocoon, melee range, and mana/CD timelines.",
    maxPrimitivesPerFrame = 148,
    updateFrequencyHz = 30,
    thickness = 1.5,
    showWorldMarkers = true,
    showScreenMarkers = true,
    showRangeIndicators = true,
    showMeleeRange = true,
    showTimeline = true,
    showCooldownTimeline = true,
    showManaForecast = true,
    showHealthForecast = true,
    showGroupPositions = false,
    showHotCoverage = true,
    showProtectionIndicators = true,
    showDispelMarkers = true,
    showStackSpread = true,
    showDeveloperOverlay = false,
    criticalOnly = false,
    majorOnly = false,
    raidScalable = false,
  },
  encounter = {
    label = "Encounter",
    description = "Boss and trash mechanic-focused visualization and cooldown timelines.",
    maxPrimitivesPerFrame = 160,
    updateFrequencyHz = 30,
    thickness = 2.0,
    showWorldMarkers = true,
    showScreenMarkers = true,
    showRangeIndicators = false,
    showMeleeRange = false,
    showTimeline = true,
    showCooldownTimeline = true,
    showManaForecast = false,
    showHealthForecast = false,
    showGroupPositions = false,
    showHotCoverage = false,
    showProtectionIndicators = false,
    showDispelMarkers = true,
    showStackSpread = true,
    showDeveloperOverlay = false,
    criticalOnly = false,
    majorOnly = false,
    raidScalable = false,
  },
  developer = {
    label = "Developer",
    description = "Full layers plus API, geometry, trig-cache, display-list, and confidence diagnostics.",
    maxPrimitivesPerFrame = 256,
    updateFrequencyHz = 60,
    thickness = 1.5,
    showWorldMarkers = true,
    showScreenMarkers = true,
    showRangeIndicators = true,
    showMeleeRange = true,
    showTimeline = true,
    showCooldownTimeline = true,
    showManaForecast = true,
    showHealthForecast = true,
    showGroupPositions = true,
    showHotCoverage = true,
    showProtectionIndicators = true,
    showDispelMarkers = true,
    showStackSpread = true,
    showDeveloperOverlay = true,
    showExperimental = true,
    showLowConfidence = true,
    criticalOnly = false,
    majorOnly = false,
    raidScalable = false,
  },
  custom = {
    label = "Custom",
    description = "Individually configured drawing elements.",
  },
}

local BOOL_DEFAULTS = {
  enabled = true,
  showWorldMarkers = true,
  showScreenMarkers = true,
  showRangeIndicators = true,
  showMeleeRange = true,
  showTimeline = true,
  showCooldownTimeline = false,
  showManaForecast = false,
  showHealthForecast = false,
  showGroupPositions = false,
  showHotCoverage = true,
  showProtectionIndicators = true,
  showDispelMarkers = true,
  showStackSpread = true,
  showDeveloperOverlay = false,
  showExperimental = false,
  showLowConfidence = false,
}

--- Return a fresh array of all 7 supported preset names in canonical order.
function M.list_presets()
  local out = {}
  for i = 1, #M.PRESET_ORDER do
    out[i] = M.PRESET_ORDER[i]
  end
  return out
end

--- Return preset definition table (read-only reference) or nil if unknown.
function M.get(name)
  if type(name) ~= "string" then
    return nil
  end
  return PRESET_DEFS[name]
end

--- Resolve effective drawing settings for `cfg_drawing` into `out_tbl`.
--- Never allocates when `out_tbl` is provided.
function M.resolve(cfg_drawing, out_tbl)
  local src = type(cfg_drawing) == "table" and cfg_drawing or {}
  local out = type(out_tbl) == "table" and out_tbl or {}

  local vp = src.visualPreset
  if type(vp) ~= "string" or PRESET_DEFS[vp] == nil then
    vp = "custom"
  end
  local pdef = PRESET_DEFS[vp]

  out.visualPreset = vp
  out.preset = type(src.preset) == "string" and src.preset or "default"
  out.enabled = (src.enabled ~= false)
  out.opacity = clamp(src.opacity, 0, 1, 0.85)
  out.scale = clamp(src.scale, 0.25, 4.0, 1.0)
  out.durationScale = clamp(src.durationScale, 0.1, 5.0, 1.0)
  out.colorOverrides = type(src.colorOverrides) == "table" and src.colorOverrides or nil

  if vp == "custom" then
    out.thickness = clamp(src.thickness, 0.5, 4.0, 1.5)
    out.updateFrequencyHz = math.floor(clamp(src.updateFrequencyHz, 5, 120, 30))
    out.maxPrimitivesPerFrame = math.floor(clamp(src.maxPrimitivesPerFrame, 0, 4096, 128))
    for k, def in pairs(BOOL_DEFAULTS) do
      if k ~= "enabled" then
        if src[k] ~= nil then
          out[k] = src[k] == true
        else
          out[k] = def
        end
      end
    end
    out.criticalOnly = false
    out.majorOnly = false
    out.raidScalable = false
  else
    out.thickness = clamp(src.thickness, 0.5, 4.0, pdef.thickness or 1.5)
    out.updateFrequencyHz = math.floor(clamp(src.updateFrequencyHz, 5, 120, pdef.updateFrequencyHz or 30))
    local pmax = pdef.maxPrimitivesPerFrame or 128
    if is_finite(src.maxPrimitivesPerFrame) then
      local umax = math.floor(clamp(src.maxPrimitivesPerFrame, 0, 4096, pmax))
      out.maxPrimitivesPerFrame = math.min(umax, pmax)
    else
      out.maxPrimitivesPerFrame = pmax
    end
    for k, def in pairs(BOOL_DEFAULTS) do
      if k ~= "enabled" then
        if k == "showExperimental" then
          out[k] = (pdef.showExperimental == true) or (src.showExperimental == true)
        elseif k == "showLowConfidence" then
          out[k] = (pdef.showLowConfidence == true) or (src.showLowConfidence == true)
        elseif pdef[k] ~= nil then
          out[k] = pdef[k] == true
        else
          out[k] = def
        end
      end
    end
    out.criticalOnly = pdef.criticalOnly == true
    out.majorOnly = pdef.majorOnly == true
    out.raidScalable = pdef.raidScalable == true
  end

  return out
end

return M
