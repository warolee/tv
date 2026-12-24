--[[ SylvanasDPSSuite — engine/resource_pred.lua
     Resource Prediction Engine supporting 1s, 3s, 5s, 10s, 15s, and 30s
     horizons for Energy, Combo Points, and Mana (for future Healer/caster specs). ]]

local M = {}

M.DEFAULT_HORIZONS = { 1, 3, 5, 10, 15, 30 }

local function finite_or(v, fallback)
  if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
    return v
  end
  return fallback
end

function M.new()
  local rp = {}

  --- Forecast resource trajectory across configurable horizons.
  ---@param snap table CombatState snapshot
  ---@param targets table TargetEval result
  ---@param cfg table Config
  ---@param opts? table { energy_regen_per_sec?: number, bonus_energy_regen_per_sec?: number, mana_regen_per_sec?: number, active_bleeds?: number, has_venomous_wounds?: boolean, primary_resource?: string }
  function rp:predict(snap, targets, cfg, opts)
    opts = opts or {}
    local p = snap.player
    local base_regen = finite_or(opts.energy_regen_per_sec, 10.0)
    -- Haste & Venomous Wounds contribution (if Bleed ticks active)
    local active_bleeds = finite_or(opts.active_bleeds, 0)
    local vw_bonus = (opts.has_venomous_wounds ~= false and active_bleeds > 0) and math.min(18, active_bleeds * 2.5) or 0
    local bonus_regen = finite_or(opts.bonus_energy_regen_per_sec, 0)
    local regen_per_sec = math.max(0, base_regen + vw_bonus + bonus_regen)

    local energy = finite_or(p.energy, 0)
    local max_energy = finite_or(p.max_energy, 0)
    local energy_pct = finite_or(p.energy_pct, (max_energy > 0) and ((energy / max_energy) * 100) or 0)
    local deficit = math.max(0, max_energy - energy)
    local time_to_cap = regen_per_sec > 0 and (deficit / regen_per_sec) or 999

    local mana = finite_or(p.mana, 0)
    local max_mana = finite_or(p.max_mana, 0)
    local mana_pct = (max_mana > 0) and ((mana / max_mana) * 100) or 0
    local default_mana_regen = (max_mana > 0) and (max_mana * 0.008) or 0
    local mana_regen = math.max(0, finite_or(opts.mana_regen_per_sec, default_mana_regen))

    local primary_resource = opts.primary_resource
    if type(primary_resource) ~= "string" or primary_resource == "" then
      if max_energy > 0 then
        primary_resource = "energy"
      elseif max_mana > 0 then
        primary_resource = "mana"
      else
        primary_resource = "energy"
      end
    end

    local cp = finite_or(p.cp, 0)
    local max_cp = finite_or(p.max_cp, 0)
    local cp_deficit = finite_or(p.cp_deficit, math.max(0, max_cp - cp))

    local horizons = (cfg.prediction and cfg.prediction.horizons) or M.DEFAULT_HORIZONS
    local by_horizon = {}
    local gcd = math.max(0.75, snap.gcd or 1.0)
    for i = 1, #horizons do
      local h = horizons[i]
      local raw_e = energy + regen_per_sec * h
      local capped_e = math.min(max_energy, raw_e)
      local wasted_e = math.max(0, raw_e - max_energy)
      local possible_gcds = math.floor(h / gcd)
      local est_cp_gain = math.min(cp_deficit, possible_gcds * 1.5)
      local proj_mana = (max_mana > 0) and math.min(max_mana, mana + mana_regen * h) or 0
      by_horizon[h] = {
        horizon_sec = h,
        projected_energy = capped_e,
        overcap_energy = wasted_e,
        will_overcap = wasted_e > 0,
        projected_cp = math.min(max_cp, cp + est_cp_gain),
        projected_mana = proj_mana,
      }
    end

    local starvation
    local overcap_risk
    if primary_resource == "mana" then
      starvation = (mana_pct < 20)
      overcap_risk = (mana_pct >= 95)
    else
      starvation = (energy < 30 and regen_per_sec < 14)
      overcap_risk = (energy_pct >= 75) or (time_to_cap <= (snap.gcd or 1.0) * 1.5)
    end

    return {
      primary_resource = primary_resource,
      energy = energy,
      max_energy = max_energy,
      energy_pct = energy_pct,
      energy_deficit = deficit,
      regen_per_sec = regen_per_sec,
      bonus_energy_regen_per_sec = bonus_regen,
      time_to_cap_sec = time_to_cap,
      cp = cp,
      max_cp = max_cp,
      cp_deficit = cp_deficit,
      mana = mana,
      max_mana = max_mana,
      mana_pct = mana_pct,
      mana_regen_per_sec = mana_regen,
      starvation = starvation,
      overcap_risk = overcap_risk,
      horizons = by_horizon,
    }
  end

  return rp
end

return M
