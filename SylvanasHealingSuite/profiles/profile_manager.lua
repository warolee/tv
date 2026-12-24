--[[ SylvanasHealingSuite — profiles/profile_manager.lua
     Unified coordinator owning independent Mythic+ and Raid profile instances
     plus EnvironmentDetector.
     Preserves subgroup_source, connection_source, season_mode, season3_active,
     and explicit uncertainty tags across every evaluation envelope.
     Zero global game-client references, zero boss-mod globals, zero cast calls,
     zero hardcoded specialization spell IDs.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Config = require("core/config")
local Util = require("core/util")
local EnvironmentDetector = require("profiles/environment_detector")
local MythicPlusProfile = require("profiles/mythic_plus_profile")
local RaidProfile = require("profiles/raid_profile")

local M = {}

local VALID_OVERRIDES = {
  auto = true,
  mythic_plus = true,
  raid = true,
}

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function extract_mana_pct(ctx)
  if type(ctx) ~= "table" then
    return nil
  end
  if is_finite(ctx.mana_pct) then
    return Util.clamp(ctx.mana_pct, 0, 100)
  end
  if type(ctx.mana) == "table" and is_finite(ctx.mana.mana_pct) then
    return Util.clamp(ctx.mana.mana_pct, 0, 100)
  end
  local combat = ctx.combat
  if type(combat) == "table" then
    if is_finite(combat.mana_pct) then
      return Util.clamp(combat.mana_pct, 0, 100)
    end
    if is_finite(combat.mana) and is_finite(combat.max_mana) and combat.max_mana > 0 then
      return Util.clamp((combat.mana / combat.max_mana) * 100, 0, 100)
    end
  end
  return nil
end

local function extract_uncertainty(ctx, profile_res)
  local pred = (type(ctx) == "table") and ctx.prediction or nil
  local max_unc = nil
  local min_conf = nil
  if type(pred) == "table" then
    if is_finite(pred.max_uncertainty) then max_unc = pred.max_uncertainty end
    if is_finite(pred.min_confidence) then min_conf = pred.min_confidence end
  elseif type(profile_res) == "table" and type(profile_res.damage_forecast) == "table" then
    max_unc = profile_res.damage_forecast.max_uncertainty
    min_conf = profile_res.damage_forecast.min_confidence
  end
  local unknowns = {}
  if type(profile_res) == "table" and type(profile_res.unknown_factors) == "table" then
    for i = 1, #profile_res.unknown_factors do
      unknowns[i] = profile_res.unknown_factors[i]
    end
  end
  return {
    max_uncertainty = max_unc,
    min_confidence = min_conf,
    unknown_factors = unknowns,
    has_incoming_heals = (type(profile_res) == "table" and profile_res.has_incoming_heals == true),
    has_heal_absorbs = (type(profile_res) == "table" and profile_res.has_heal_absorbs == true),
  }
end

--- Create a new unified ProfileManager coordinating Mythic+ and Raid profiles.
--- Optional `opts` supports injecting `s2_encounters`, `s3_encounters`,
--- `detector`, `mythic_plus`, or `raid`.
function M.new(opts)
  local o = (type(opts) == "table") and opts or {}
  local inst = {
    _detector = o.detector or EnvironmentDetector.new(o),
    _mythic_plus = o.mythic_plus or MythicPlusProfile.new(),
    _raid = o.raid or RaidProfile.new(),
    _override_mode = nil,
    _active_profile_name = "mythic_plus",
    _combat_profile_name = nil,
    _last_env = nil,
    _last_result = nil,
  }

  function inst:reset()
    self._detector:reset()
    self._mythic_plus:reset()
    self._raid:reset()
    self._override_mode = nil
    self._active_profile_name = "mythic_plus"
    self._combat_profile_name = nil
    self._last_env = nil
    self._last_result = nil
  end

  --- Set manager-level profile override (`"auto" | "mythic_plus" | "raid" | nil`).
  --- `"auto"` explicitly forces auto-detection even if cfg.profileMode is manual;
  --- `nil` defers back to `cfg.profileMode`.
  function inst:set_override(mode)
    if mode == nil then
      self._override_mode = nil
      return true, nil
    end
    if type(mode) ~= "string" or not VALID_OVERRIDES[mode] then
      return false, "invalid profile mode: " .. tostring(mode)
    end
    self._override_mode = mode
    return true, mode
  end

  function inst:get_override()
    return self._override_mode
  end

  function inst:get_active_profile()
    return self._active_profile_name
  end

  function inst:get_detector()
    return self._detector
  end

  function inst:get_mythic_plus_profile()
    return self._mythic_plus
  end

  function inst:get_raid_profile()
    return self._raid
  end

  function inst:get_last_result()
    return self._last_result
  end

  --- Resolve active profile name and environment detection snapshot.
  function inst:resolve_profile(adapter, roster, cfg)
    local env = self._detector:detect(adapter, roster, cfg, self._override_mode)
    self._active_profile_name = env.profile
    self._last_env = env
    return env.profile, env
  end

  --- Forward combat state transitions to active profile (and close any prior
  --- active combat profile cleanly if profile mode switched mid-combat).
  function inst:on_combat_change(in_combat, now, ctx)
    local active = self._active_profile_name or "mythic_plus"
    local entering = (in_combat == true)
    local mana_pct = extract_mana_pct(ctx)

    if entering then
      self._combat_profile_name = active
      if active == "raid" then
        self._raid:on_combat_change(true, now, ctx)
      else
        self._mythic_plus:on_combat_change(true, now, mana_pct)
      end
    else
      local prev = self._combat_profile_name
      self._combat_profile_name = nil
      if active == "raid" then
        self._raid:on_combat_change(false, now, ctx)
      else
        self._mythic_plus:on_combat_change(false, now, mana_pct)
      end
      if prev ~= nil and prev ~= active then
        if prev == "raid" then
          self._raid:on_combat_change(false, now, ctx)
        else
          self._mythic_plus:on_combat_change(false, now, mana_pct)
        end
      end
    end
  end

  --- Evaluate the resolved profile and return a unified envelope preserving
  --- provenance and explicit uncertainty metadata.
  function inst:evaluate(ctx, cfg)
    local c = (type(ctx) == "table") and ctx or {}
    local active_cfg = (type(cfg) == "table") and cfg or c.cfg
    local adapter = c.adapter
    local roster = c.roster or c.group

    local active_name, env = self:resolve_profile(adapter, roster, active_cfg)

    -- Shallow-copy context to attach resolved environment without mutating caller input
    local eval_ctx = Util.shallow_copy(c)
    eval_ctx.environment = env

    local profile_res
    if active_name == "raid" then
      profile_res = self._raid:evaluate(eval_ctx, active_cfg)
    else
      profile_res = self._mythic_plus:evaluate(eval_ctx, active_cfg)
    end

    local in_combat = (type(c.combat) == "table" and c.combat.in_combat == true)
    if in_combat then
      self._combat_profile_name = active_name
    elseif self._combat_profile_name ~= nil and self._combat_profile_name ~= active_name then
      local prev = self._combat_profile_name
      self._combat_profile_name = nil
      if prev == "raid" then
        self._raid:on_combat_change(false, profile_res.updated_at, eval_ctx)
      else
        self._mythic_plus:on_combat_change(false, profile_res.updated_at, extract_mana_pct(eval_ctx))
      end
    end

    local label = (Config.PROFILES[active_name] and Config.PROFILES[active_name].label)
      or ((active_name == "raid") and "Raid" or "Mythic+")
    local unc = extract_uncertainty(eval_ctx, profile_res)

    local envelope = {
      profile = active_name,
      profile_label = label,
      source = env.source,
      confidence = env.confidence,
      override_mode = self._override_mode or env.requested_mode or "auto",
      override_active = env.override_active,
      season_mode = env.season_mode,
      season3_active = env.season3_active,
      experimental = env.experimental or (profile_res.experimental == true),
      subgroup_source = profile_res.subgroup_source or env.subgroup_source,
      connection_source = profile_res.connection_source or env.connection_source,
      has_native_subgroups = (profile_res.has_native_subgroups == true),
      has_native_connection = (profile_res.has_native_connection == true),
      has_incoming_heals = (profile_res.has_incoming_heals == true),
      has_heal_absorbs = (profile_res.has_heal_absorbs == true),
      environment = env,
      data = profile_res,
      mythic_plus = (active_name == "mythic_plus") and profile_res or nil,
      raid = (active_name == "raid") and profile_res or nil,
      uncertainty = unc,
      unknown_factors = unc.unknown_factors,
      updated_at = profile_res.updated_at,
    }
    self._last_result = envelope
    return envelope
  end

  --- Retrieve bounded post-encounter raid reports (<= 20) and M+ pull history (<= 25).
  function inst:get_recent_reports()
    local raid_reports = self._raid:get_encounter_reports()
    local mp_pulls = self._mythic_plus:get_pull_history()
    return {
      raid_encounters = raid_reports,
      mythic_plus_pulls = mp_pulls,
      raid_count = #raid_reports,
      mythic_plus_pull_count = #mp_pulls,
      max_raid_encounters = 20,
      max_mythic_plus_pulls = 25,
    }
  end

  return inst
end

return M
