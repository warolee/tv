--[[ SylvanasHealingSuite — core/config.lua
     Dual-season configuration schema (Season 2 Live default + Season 3 PTR
     feature flag), independent Mythic+ / Raid tuning profiles, strict validation
     enforcing finite numbers, valid enums, and manualControlOnly == true, and
     pure-data profile import/export (zero code execution). ]]

local Util = require("core/util")

local M = {}

M.SUITE_NAME    = "SylvanasHealingSuite"
M.SUITE_VERSION = "0.3.0"
M.BUILD_TAG     = "midnight-12.1.7-s2+12.2.0-s3ptr"

M.SEASON_MODES = { "season2_live", "season3_ptr" }
M.PROFILE_MODES = { "auto", "mythic_plus", "raid" }
M.EXECUTION_MODES = { "manual", "simulated", "live" }
M.EXECUTION_BACKENDS = { "auto", "spell_queue", "izi_sdk", "core_input", "manual", "simulated" }
M.TIER_SET_OVERRIDES = {
  "auto",
  "none",
  "mid1_2pc",
  "mid1_4pc",
  "mid2_2pc",
  "mid2_4pc",
  "mid3_2pc_ptr",
  "mid3_4pc_ptr",
}
M.COLOR_PRESETS = {
  "default",
  "deuteranopia",
  "protanopia",
  "tritanopia",
  "high_contrast",
}
M.VISUAL_PRESETS = {
  "minimal",
  "mythic_plus",
  "raid",
  "mistweaver",
  "encounter",
  "developer",
  "custom",
}
M.UI_MODES = { "compact", "expanded" }

local ACTIVE_PROFILES = { "mythic_plus", "raid" }

local function make_set(list)
  local s = {}
  for i = 1, #list do
    s[list[i]] = true
  end
  return s
end

local ENUM_SETS = {
  ["config.seasonMode"] = make_set(M.SEASON_MODES),
  ["config.activeProfile"] = make_set(ACTIVE_PROFILES),
  ["config.profileMode"] = make_set(M.PROFILE_MODES),
  ["config.execution.mode"] = make_set(M.EXECUTION_MODES),
  ["config.execution.backend"] = make_set(M.EXECUTION_BACKENDS),
  ["config.drawing.preset"] = make_set(M.COLOR_PRESETS),
  ["config.drawing.visualPreset"] = make_set(M.VISUAL_PRESETS),
  ["config.ui.mode"] = make_set(M.UI_MODES),
  ["config.specs.monk_mistweaver.tierSetOverride"] = make_set(M.TIER_SET_OVERRIDES),
}

local OPEN_NUMERIC_MAPS = {
  ["config.specs.monk_mistweaver.coeffOverrides"] = true,
}

local COLOR_OVERRIDES_MAPS = {
  ["config.drawing.colorOverrides"] = true,
}

M.PROFILES = {
  mythic_plus = { label = "Mythic+" },
  raid = { label = "Raid" },
}

function M.default_config()
  return {
    version = 1,
    seasonMode = "season2_live",
    season3Experimental = false,
    activeProfile = "mythic_plus",
    profileMode = "auto",
    manualControlOnly = true,
    runtime = {
      enabled = true,
      analysisIntervalMs = 50,
      drawIntervalMs = 33,
      maxGroupSize = 40,
      scanRange = 60,
      healingRange = 40,
      meleeRange = 6.5,
      disconnectGraceSec = 20.0,
    },
    prediction = {
      horizons = { 1, 3, 5, 10, 30 },
      minConfidenceWarn = 0.55,
      trendWindowSec = 8.0,
      manaWindowSec = 20.0,
    },
    profiles = {
      mythic_plus = {
        emergencyHpPct = 38,
        tankHpPct = 55,
        groupDeficitPct = 28,
        hotTargetCount = 4,
        manaReservePct = 20,
        meleeUptimeTarget = 0.65,
        subgroupAlertPct = 40,
        dispelAlert = true,
        cooldownHoldTtdSec = 10,
      },
      raid = {
        emergencyHpPct = 32,
        tankHpPct = 48,
        groupDeficitPct = 32,
        hotTargetCount = 8,
        manaReservePct = 25,
        meleeUptimeTarget = 0.55,
        subgroupAlertPct = 35,
        dispelAlert = true,
        cooldownHoldTtdSec = 18,
      },
    },
    drawing = {
      enabled = true,
      preset = "default",
      visualPreset = "custom",
      opacity = 0.85,
      scale = 1.0,
      thickness = 1.5,
      durationScale = 1.0,
      updateFrequencyHz = 30,
      maxPrimitivesPerFrame = 128,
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
      colorOverrides = {},
    },
    execution = {
      enabled = false,
      mode = "manual",
      backend = "auto",
      paused = false,
      pauseKeyVk = 0,
      manualOverrideSec = 0.75,
      dedupeWindowSec = 0.20,
      maxRecommendationAgeSec = 0.25,
      queueWindowSec = 0.15,
      allowEmergencyPreempt = true,
      cancelChannelOnEmergency = true,
      protectCelestialConduit = true,
      requireInCombat = false,
      minConfidence = 0.35,
    },
    ui = {
      mode = "compact",
      showConfidence = true,
      showExplanations = true,
      showFistweavingStats = true,
      showApiDiagnostics = true,
      showPerfMonitor = true,
      scale = 1.0,
    },
    telemetry = {
      enabled = true,
      sampleEveryTicks = 1,
      maxSnapshots = 600,
      maxRecommendations = 400,
      maxExecutions = 300,
      maxEncounterHistory = 24,
      maxEvents = 600,
      maxCasts = 300,
      maxDeaths = 50,
      deathLookbackSec = 10.0,
      maxErrors = 200,
      maxDrawFailures = 200,
      maxApiFailures = 200,
    },
    specs = {
      monk_mistweaver = {
        enabled = true,
        tierSetOverride = "auto",
        preferApexlessInMPlus = true,
        vitalExpenditureAlert = true,
        renewingMistTargetMPlus = 4,
        renewingMistTargetRaid = 8,
        manaTeaStackThreshold = 10,
        sheilunCloudThreshold = 4,
        lifeCocoonEmergencyPct = 32,
        revivalRaidDeficitPct = 35,
        revivalInjuredCount = 4,
        detoxPriority = true,
        fistweavingEnabled = true,
        coeffOverrides = {},
      },
    },
  }
end

function M.new(initial)
  local cfg = M.default_config()
  if type(initial) == "table" then
    local ok, err = M.validate_and_merge(cfg, initial)
    if not ok then
      return nil, err
    end
  end
  return cfg, nil
end

--- Return true when Season 3 PTR experimental overlay is enabled.
function M.is_season3_active(cfg)
  if type(cfg) ~= "table" then
    return false
  end
  return cfg.seasonMode == "season3_ptr" or cfg.season3Experimental == true
end

--- Switch active profile between "mythic_plus" and "raid".
function M.apply_profile(cfg, name)
  if type(cfg) ~= "table" then
    return false, "invalid config"
  end
  if name ~= "mythic_plus" and name ~= "raid" then
    return false, "unknown profile: " .. tostring(name)
  end
  if type(cfg.profiles) ~= "table" or type(cfg.profiles[name]) ~= "table" then
    local defaults = M.default_config()
    cfg.profiles = cfg.profiles or {}
    cfg.profiles[name] = Util.deep_copy(defaults.profiles[name])
  end
  cfg.activeProfile = name
  return true
end

local function is_finite_number(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function validate_node(schema, incoming, path)
  if type(incoming) ~= "table" then
    return false, path .. " must be a table"
  end
  if path == "config" and incoming.manualControlOnly ~= nil and incoming.manualControlOnly ~= true then
    return false, "config.manualControlOnly must remain true (manual-control / informational only)"
  end
  for k, v in pairs(incoming) do
    local expected = schema[k]
    if expected ~= nil then
      local et, vt = type(expected), type(v)
      local field_path = path .. "." .. tostring(k)
      if et ~= vt then
        return false, string.format("%s expected %s, got %s", field_path, et, vt)
      end
      if et == "number" and not is_finite_number(v) then
        return false, string.format("%s must be finite", field_path)
      end
      local allowed = ENUM_SETS[field_path]
      if allowed and not allowed[v] then
        return false, string.format("%s invalid enum value '%s'", field_path, tostring(v))
      end
      if et == "table" and OPEN_NUMERIC_MAPS[field_path] then
        for mk, mv in pairs(v) do
          if not is_finite_number(mv) then
            return false, string.format("%s[%s] must be a finite number", field_path, tostring(mk))
          end
        end
      elseif et == "table" and COLOR_OVERRIDES_MAPS[field_path] then
        for mk, mv in pairs(v) do
          if type(mk) ~= "string" or type(mv) ~= "table" then
            return false, string.format("%s[%s] must be an RGBA table", field_path, tostring(mk))
          end
          local chans = { "r", "g", "b", "a" }
          for ci = 1, #chans do
            local ch = chans[ci]
            local cv = mv[ch]
            if cv ~= nil and (not is_finite_number(cv) or cv < 0 or cv > 255) then
              return false, string.format("%s[%s].%s must be in [0, 255]", field_path, mk, ch)
            end
          end
        end
      elseif et == "table" and not Util.is_array(expected) then
        local ok, err = validate_node(expected, v, field_path)
        if not ok then
          return false, err
        end
      elseif et == "table" and Util.is_array(expected) then
        if not Util.is_array(v) or #v == 0 then
          return false, string.format("%s must be a non-empty array", field_path)
        end
        local elem_type = type(expected[1])
        for i = 1, #v do
          local elem = v[i]
          if type(elem) ~= elem_type then
            return false, string.format("%s[%d] expected %s", field_path, i, elem_type)
          end
          if elem_type == "number" then
            if not is_finite_number(elem) then
              return false, string.format("%s[%d] must be finite", field_path, i)
            end
            if field_path == "config.prediction.horizons" and elem <= 0 then
              return false, string.format("%s[%d] must be > 0", field_path, i)
            end
          end
        end
      end
    end
  end
  return true
end

--- Validate `data` against default schema before merging into `cfg`.
--- Leaves `cfg` unmodified when validation fails.
function M.validate_and_merge(cfg, data)
  if type(cfg) ~= "table" or type(data) ~= "table" then
    return false, "invalid config payload"
  end
  local schema = M.default_config()
  local ok, err = validate_node(schema, data, "config")
  if not ok then
    return false, err
  end
  Util.deep_merge(cfg, data)
  cfg.manualControlOnly = true
  return true
end

--- Export config table as deterministic pure-data Lua text.
function M.export_profile(cfg)
  local payload = Util.deep_copy(cfg)
  payload.manualControlOnly = true
  return Util.serialize_lua(payload)
end

--- Pure-data profile importer (no load/loadstring).
--- Supports both `import_profile(text) -> cfg|nil, err`
--- and `import_profile(cfg, text) -> ok_bool, err`.
function M.import_profile(arg1, arg2)
  if type(arg1) == "string" and arg2 == nil then
    if arg1 == "" then
      return nil, "empty profile string"
    end
    local tbl, err = Util.parse_lua_data(arg1)
    if not tbl or type(tbl) ~= "table" then
      return nil, "parse error: " .. tostring(err or "invalid profile payload")
    end
    local cfg = M.default_config()
    local ok, verr = M.validate_and_merge(cfg, tbl)
    if not ok then
      return nil, "validation error: " .. tostring(verr)
    end
    return cfg, nil
  end

  local cfg = arg1
  local text = arg2
  if type(cfg) ~= "table" or type(text) ~= "string" or text == "" then
    return false, "invalid profile import arguments"
  end
  local tbl, err = Util.parse_lua_data(text)
  if not tbl or type(tbl) ~= "table" then
    return false, "parse error: " .. tostring(err or "invalid profile payload")
  end
  local ok, verr = M.validate_and_merge(cfg, tbl)
  if not ok then
    return false, "validation error: " .. tostring(verr)
  end
  return true, nil
end

return M
