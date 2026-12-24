--[[ SylvanasDPSSuite — engine/resource_pred.lua
     Resource Prediction Engine supporting 1s, 3s, 5s, 10s, 15s, and 30s
     horizons for Energy, Combo Points, and Mana (for future Healer/caster specs). ]]

local M = {}

M.DEFAULT_HORIZONS = { 1, 3, 5, 10, 15, 30 }

function M.new()
  local rp = {}

  --- Forecast resource trajectory across configurable horizons.
  ---@param snap table CombatState snapshot
  ---@param targets table TargetEval result
  ---@param cfg table Config
  ---@param opts? table { energy_regen_per_sec?: number, mana_regen_per_sec?: number, active_bleeds?: number, has_venomous_wounds?: boolean }
  function rp:predict(snap, targets, cfg, opts)
    opts = opts or {}
    local p = snap.player
    local base_regen = opts.energy_regen_per_sec or 10.0
    -- Haste & Venomous Wounds contribution (if Bleed ticks active)
    local active_bleeds = opts.active_bleeds or 0
    local vw_bonus = (opts.has_venomous_wounds ~= false and active_bleeds > 0) and math.min(18, active_bleeds * 2.5) or 0
    local regen_per_sec = base_regen + vw_bonus

    local deficit = math.max(0, p.max_energy - p.energy)
    local time_to_cap = regen_per_sec > 0 and (deficit / regen_per_sec) or 999

    local mana = p.mana or 0
    local max_mana = p.max_mana or 0
    local mana_pct = (max_mana > 0) and ((mana / max_mana) * 100) or 0
    local mana_regen = opts.mana_regen_per_sec or (max_mana > 0 and (max_mana * 0.008) or 0)

    local horizons = (cfg.prediction and cfg.prediction.horizons) or M.DEFAULT_HORIZONS
    local by_horizon = {}
    for i = 1, #horizons do
      local h = horizons[i]
      local raw_e = p.energy + regen_per_sec * h
      local capped_e = math.min(p.max_energy, raw_e)
      local wasted_e = math.max(0, raw_e - p.max_energy)
      local gcd = math.max(0.75, snap.gcd or 1.0)
      local possible_gcds = math.floor(h / gcd)
      local est_cp_gain = math.min(p.cp_deficit, possible_gcds * 1.5)
      local proj_mana = (max_mana > 0) and math.min(max_mana, mana + mana_regen * h) or 0
      by_horizon[h] = {
        horizon_sec = h,
        projected_energy = capped_e,
        overcap_energy = wasted_e,
        will_overcap = wasted_e > 0,
        projected_cp = math.min(p.max_cp, p.cp + est_cp_gain),
        projected_mana = proj_mana,
      }
    end

    local starvation = (p.energy < 30 and regen_per_sec < 14)
    local overcap_risk = (p.energy_pct >= 75) or (time_to_cap <= (snap.gcd or 1.0) * 1.5)

    return {
      energy = p.energy,
      max_energy = p.max_energy,
      energy_pct = p.energy_pct,
      energy_deficit = deficit,
      regen_per_sec = regen_per_sec,
      time_to_cap_sec = time_to_cap,
      cp = p.cp,
      max_cp = p.max_cp,
      cp_deficit = p.cp_deficit,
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
