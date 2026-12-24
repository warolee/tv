--[[ SylvanasDPSSuite — core/config.lua
     Configuration Manager: schema defaults, environment profiles
     (Raid, Mythic+, Training Dummy, Open World, Custom), validation,
     and profile import/export. ]]

local Util = require("core/util")

local M = {}

M.SUITE_NAME    = "SylvanasDPSSuite"
M.SUITE_VERSION = "1.1.0"
M.BUILD_TAG     = "midnight-12.1.7"

function M.default_config()
  return {
    version = 1,
    activeProfile = "raid",
    runtime = {
      enabled = true,
      executionMode = "recommend", -- "recommend" | "assist"
      tickThrottleMs = 0,          -- 0 = every update tick; >0 throttles eval rate
      dismountGraceSec = 0.8,
      maxTargetRange = 40,
      meleeRange = 6.5,
      aoeScanRadius = 10.0,
    },
    rotation = {
      mode = "auto",               -- "auto" | "single_target" | "aoe"
      aoeThreshold = 2,
      useCooldowns = true,
      useMajorCooldowns = true,
      useTrinkets = true,
      useRacials = true,
      usePotions = false,
      minTtdMajorCdSec = 14,
      minTtdAoeCdSec = 16,
      minTtdMinorCdSec = 8,
      minTtdDotApplySec = 10,
      allowPooling = true,
      poolEnergyThreshold = 60,
      priorityTargetMode = "smart", -- "smart" | "current" | "lowest_hp" | "highest_hp"
      pandemicRatio = 0.30,
      useAplDiagnostics = true,
    },
    encounter = {
      enabled = true,
      mirrorDbm = true,
      mirrorBigWigs = true,
      useProfiles = true,
      delayCdOnMovementSec = 5.0,
      delayCdOnInvulnSec = 6.0,
      poolBeforeAddSec = 4.0,
      burstSyncWindowSec = 4.0,
      warnChannelInterruptConflict = true,
    },
    prediction = {
      enabled = true,
      horizons = { 1, 3, 5, 10, 15, 30 },
      maxHorizonSec = 30,
      compareAlternatives = true,
    },
    defensives = {
      enabled = true,
      feintHpPct = 75,
      feintIncomingPct = 20,
      cloakHpPct = 60,
      cloakMagicPct = 15,
      evasionHpPct = 55,
      evasionPhysPct = 20,
      crimsonVialHpPct = 65,
      lockoutSec = 1.25,
    },
    interrupts = {
      enabled = true,
      kickDelayPct = 35,
      priorityOnly = false,
      useStunBackup = false,
      maxRange = 10,
    },
    movement = {
      trackFacing = true,
      requireLos = true,
      forcedMoveWarnSec = 3.0,
    },
    telemetry = {
      enabled = true,
      maxSnapshots = 600,
      maxDecisionLog = 300,
      recordResourceHistory = true,
    },
    diagnostics = {
      verbosity = "normal", -- "quiet" | "normal" | "verbose"
      logDecisions = false,
      benchmarkWindow = 120,
    },
    ui = {
      windowOpen = true,
      toggleKey = 0x78, -- F9
      showHud = true,
      hudX = 860,
      hudY = 140,
      accessibilityScalePct = 100,
      theme = "rogue",
    },
    specs = {
      rogue_assassination = {
        autoStealthOoc = true,
        autoPoisons = true,
        lethalMainPoison = "deadly",     -- "deadly" | "instant"
        lethalOffPoison = "amplifying",  -- "amplifying" | "instant" | "none"
        nonLethalPoison = "atrophic",    -- "atrophic" | "crippling" | "numbing"
        autoTricksOnTank = true,
        useVanishOffensively = true,
        syncKingsbaneWithDeathmark = true,
        envenomChainWindowSec = 1.2,
        crimsonTempestSpread = true,
        darkestNightSevenCp = true,
        thistleTeaAutoPct = 30,
        minFinisherCp = 5,
        causticSpatterRouting = true,
        tierSetOverride = "auto",        -- "auto" | "none" | "mid1_2pc" | "mid1_4pc" | "mid2_2pc" | "mid2_4pc"
      },
    },
  }
end

M.PROFILES = {
  raid = {
    label = "Raid",
    patch = {
      rotation = {
        mode = "auto",
        aoeThreshold = 2,
        useCooldowns = true,
        useMajorCooldowns = true,
        minTtdMajorCdSec = 18,
        minTtdAoeCdSec = 20,
        allowPooling = true,
      },
      encounter = {
        enabled = true,
        delayCdOnMovementSec = 5.0,
        delayCdOnInvulnSec = 6.0,
        poolBeforeAddSec = 4.0,
      },
      interrupts = {
        enabled = true,
        priorityOnly = true,
      },
      specs = {
        rogue_assassination = {
          useVanishOffensively = true,
          nonLethalPoison = "atrophic",
        },
      },
    },
  },
  mythic_plus = {
    label = "Mythic+",
    patch = {
      rotation = {
        mode = "auto",
        aoeThreshold = 2,
        useCooldowns = true,
        useMajorCooldowns = true,
        minTtdMajorCdSec = 12,
        minTtdAoeCdSec = 14,
        minTtdDotApplySec = 8,
        allowPooling = true,
      },
      encounter = {
        enabled = true,
        delayCdOnMovementSec = 3.5,
        poolBeforeAddSec = 3.0,
      },
      interrupts = {
        enabled = true,
        priorityOnly = false,
        kickDelayPct = 25,
        useStunBackup = true,
      },
      specs = {
        rogue_assassination = {
          useVanishOffensively = true,
          crimsonTempestSpread = true,
          nonLethalPoison = "atrophic",
        },
      },
    },
  },
  training_dummy = {
    label = "Training Dummy",
    patch = {
      rotation = {
        mode = "auto",
        aoeThreshold = 2,
        useCooldowns = true,
        useMajorCooldowns = true,
        minTtdMajorCdSec = 1,
        minTtdAoeCdSec = 1,
        allowPooling = true,
      },
      encounter = {
        enabled = false,
      },
      defensives = {
        enabled = false,
      },
      interrupts = {
        enabled = false,
      },
    },
  },
  open_world = {
    label = "Open World",
    patch = {
      rotation = {
        mode = "auto",
        aoeThreshold = 2,
        useCooldowns = true,
        useMajorCooldowns = false,
        minTtdMajorCdSec = 10,
        minTtdDotApplySec = 6,
        allowPooling = false,
      },
      encounter = {
        enabled = false,
      },
      interrupts = {
        enabled = true,
        kickDelayPct = 20,
      },
      specs = {
        rogue_assassination = {
          useVanishOffensively = false,
          nonLethalPoison = "crippling",
        },
      },
    },
  },
  custom = {
    label = "Custom",
    patch = {},
  },
}

function M.new(initial)
  local cfg = M.default_config()
  if type(initial) == "table" then
    Util.deep_merge(cfg, initial)
  end
  return cfg
end

function M.apply_profile(cfg, profile_id)
  if type(cfg) ~= "table" then
    return false, "invalid config"
  end
  local prof = M.PROFILES[profile_id]
  if not prof then
    return false, "unknown profile: " .. tostring(profile_id)
  end
  cfg.activeProfile = profile_id
  if type(prof.patch) == "table" then
    Util.deep_merge(cfg, prof.patch)
  end
  return true
end

M.TIER_SET_OVERRIDES = {
  auto = true,
  none = true,
  mid1_2pc = true,
  mid1_4pc = true,
  mid2_2pc = true,
  mid2_4pc = true,
}

local ENUM_FIELDS = {
  ["config.specs.rogue_assassination.tierSetOverride"] = M.TIER_SET_OVERRIDES,
}

local function validate_node(schema, incoming, path)
  if type(incoming) ~= "table" then
    return false, path .. " must be a table"
  end
  for k, v in pairs(incoming) do
    local expected = schema[k]
    if expected ~= nil then
      local et, vt = type(expected), type(v)
      if et ~= vt then
        return false, string.format("%s.%s expected %s, got %s", path, tostring(k), et, vt)
      end
      if et == "number" and (v ~= v or v == math.huge or v == -math.huge) then
        return false, string.format("%s.%s must be finite", path, tostring(k))
      end
      local field_path = path .. "." .. tostring(k)
      local allowed = ENUM_FIELDS[field_path]
      if allowed and not allowed[v] then
        return false, string.format("%s invalid enum value '%s'", field_path, tostring(v))
      end
      if et == "table" and not Util.is_array(expected) then
        local ok, err = validate_node(expected, v, field_path)
        if not ok then return false, err end
      elseif et == "table" and Util.is_array(expected) then
        if #v == 0 then
          return false, string.format("%s must be a non-empty array", field_path)
        end
        for i = 1, #v do
          local elem = v[i]
          if type(elem) ~= type(expected[1]) then
            return false, string.format("%s[%d] expected %s", field_path, i, type(expected[1]))
          end
          if type(elem) == "number" and (elem ~= elem or elem == math.huge or elem == -math.huge) then
            return false, string.format("%s[%d] must be finite", field_path, i)
          end
        end
      end
    end
  end
  return true
end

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
  return true
end

function M.export_profile(cfg)
  local payload = Util.deep_copy(cfg)
  return Util.serialize_lua(payload)
end

function M.import_profile(cfg, text)
  if type(text) ~= "string" or text == "" then
    return false, "empty profile string"
  end
  local tbl, err = Util.parse_lua_data(text)
  if not tbl or type(tbl) ~= "table" then
    return false, "parse error: " .. tostring(err or "invalid profile payload")
  end
  local ok, verr = M.validate_and_merge(cfg, tbl)
  if not ok then
    return false, "validation error: " .. tostring(verr)
  end
  cfg.activeProfile = "custom"
  return true
end

return M
