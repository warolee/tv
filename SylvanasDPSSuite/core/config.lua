--[[ SylvanasDPSSuite — core/config.lua
     Configuration Manager: schema defaults, environment profiles
     (Raid, Mythic+, Training Dummy, Open World, Custom), validation,
     and profile import/export. ]]

local Util = require("core/util")

local M = {}

M.SUITE_NAME    = "SylvanasDPSSuite"
M.SUITE_VERSION = "1.0.0"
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

function M.export_profile(cfg)
  local payload = Util.deep_copy(cfg)
  return Util.serialize_lua(payload)
end

function M.import_profile(cfg, text)
  if type(text) ~= "string" or text == "" or text:sub(1, 1) == "\27" then
    return false, "empty or binary profile string"
  end
  local body = text
  if not body:match("^%s*return%s+") then
    body = "return " .. body
  end
  local chunk, err
  if type(setfenv) == "function" then
    local l = loadstring or load
    chunk, err = l(body, "imported_profile")
    if chunk then setfenv(chunk, {}) end
  else
    chunk, err = load(body, "imported_profile", "t", {})
  end
  if not chunk then
    return false, "parse error: " .. tostring(err)
  end
  local ok, tbl = pcall(chunk)
  if not ok or type(tbl) ~= "table" then
    return false, "invalid profile payload"
  end
  Util.deep_merge(cfg, tbl)
  cfg.activeProfile = "custom"
  return true
end

return M
