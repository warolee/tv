--[[ SylvanasDPSSuite — engine/predictive_engine.lua
     Predictive Decision Engine: evaluates configurable forward horizons
     (1s, 3s, 5s, 10s, 15s, 30s) to compare immediate offensive CDs/spenders
     against delayed alternatives (CD sync, encounter invuln/movement/add
     windows, and resource cap avoidance). ]]

local M = {}

function M.new()
  local pe = {}

  function pe:evaluate(snap, targets, res_pred, cooldowns, encounter, cfg)
    local pc = cfg.prediction or {}
    if pc.enabled == false then
      return {
        enabled = false,
        hold_major_cds = false,
        pool_resources = false,
        burst_ready_windows = {},
        comparisons = {},
      }
    end

    local horizons = pc.horizons or { 1, 3, 5, 10, 15, 30 }
    local flags = (encounter and encounter.flags) or {}

    local hold_major_cds = false
    local hold_reason_code = nil
    local hold_reason = nil

    if flags.invuln_active or flags.invuln_soon then
      hold_major_cds = true
      hold_reason_code = flags.invuln_active and "PRED_HOLD_CD_INVULN" or "PRED_HOLD_CD_INVULN_SOON"
      hold_reason = "Encounter invulnerability/downtime inside 6s horizon -> delay major CDs"
    elseif flags.forced_movement_soon then
      hold_major_cds = true
      hold_reason_code = "PRED_HOLD_CD_MOVEMENT"
      hold_reason = "Forced movement inside 5s horizon -> delay major CDs"
    elseif flags.vulnerability_soon and not flags.vulnerability_active then
      hold_major_cds = true
      hold_reason_code = "PRED_HOLD_CD_VULN_SYNC"
      hold_reason = "Vulnerability amp inside 4s horizon -> hold major CDs to synchronize"
    end

    local pool_resources = false
    local pool_reason_code = nil
    if flags.add_spawn_soon and not res_pred.overcap_risk then
      pool_resources = true
      pool_reason_code = "PRED_POOL_FOR_ADD_SPAWN"
    end

    -- Compare immediate vs delayed CD send (e.g. Deathmark vs Kingsbane alignment)
    local comparisons = {}
    local dm = cooldowns.spells and cooldowns.spells.deathmark
    local kb = cooldowns.spells and cooldowns.spells.kingsbane
    if pc.compareAlternatives ~= false and dm and kb then
      if dm.ready and kb.remains > 2.0 and kb.remains <= 5.0 and cooldowns.effective_ttd >= 18 then
        comparisons[#comparisons + 1] = {
          subject = "deathmark_vs_kingsbane",
          immediate_action = "deathmark_now",
          delayed_action = string.format("wait_%.1fs_for_kingsbane", kb.remains),
          recommended = "delay",
          reason_code = "PRED_SYNC_DEATHMARK_KINGSBANE",
          reason = string.format("Kingsbane ready in %.1fs (within 3-5s horizon); brief hold doubles Deathmark+Kingsbane ramp", kb.remains),
        }
        if not hold_major_cds then
          hold_major_cds = true
          hold_reason_code = "PRED_SYNC_DEATHMARK_KINGSBANE"
          hold_reason = comparisons[#comparisons].reason
        end
      elseif dm.ready and kb.remains <= 2.0 then
        comparisons[#comparisons + 1] = {
          subject = "deathmark_vs_kingsbane",
          immediate_action = "deathmark_now",
          delayed_action = "hold",
          recommended = "immediate",
          reason_code = "PRED_DEATHMARK_SYNCED",
          reason = "Kingsbane aligned (<=2s); sending Deathmark immediately maximizes overlap",
        }
      end
    end

    -- Horizon summary table (1s, 3s, 5s, 10s, 15s, 30s)
    local horizon_summary = {}
    for i = 1, #horizons do
      local h = horizons[i]
      local rp = res_pred.horizons[h]
      local ready_list = cooldowns.ready_within[h] or {}
      local upcoming_enc = nil
      if encounter and encounter.upcoming then
        for j = 1, #encounter.upcoming do
          if encounter.upcoming[j].in_sec <= h then
            upcoming_enc = encounter.upcoming[j]
            break
          end
        end
      end
      horizon_summary[h] = {
        horizon_sec = h,
        projected_energy = rp and rp.projected_energy or res_pred.energy,
        will_overcap = rp and rp.will_overcap or false,
        projected_cp = rp and rp.projected_cp or res_pred.cp,
        cds_ready = ready_list,
        next_encounter_event = upcoming_enc,
      }
    end

    return {
      enabled = true,
      hold_major_cds = hold_major_cds,
      hold_reason_code = hold_reason_code,
      hold_reason = hold_reason,
      pool_resources = pool_resources,
      pool_reason_code = pool_reason_code,
      comparisons = comparisons,
      horizons = horizon_summary,
    }
  end

  return pe
end

return M
