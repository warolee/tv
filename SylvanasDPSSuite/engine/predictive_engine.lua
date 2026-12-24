--[[ SylvanasDPSSuite — engine/predictive_engine.lua
     Predictive Decision Engine: evaluates configurable forward horizons
     (1s, 3s, 5s, 10s, 15s, 30s) to compare immediate offensive CDs/spenders
     against delayed alternatives (CD sync, encounter invuln/movement/add
     windows, and resource cap avoidance). ]]

local M = {}

function M.new()
  local pe = {}

  function pe:evaluate(snap, targets, res_pred, cooldowns, encounter, cfg, sync_pairs)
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

    -- Compare immediate vs delayed CD send using spec-declared cooldown sync pairs
    local comparisons = {}
    if pc.compareAlternatives ~= false and type(sync_pairs) == "table" and cooldowns.spells then
      for i = 1, #sync_pairs do
        local pair = sync_pairs[i]
        local primary_cd = cooldowns.spells[pair.primary]
        local sec_cd = cooldowns.spells[pair.secondary]
        local sync_win = pair.sync_window_sec or 2.0
        local max_wait = pair.max_wait_sec or 5.0
        local min_ttd = pair.min_ttd or 18
        if primary_cd and sec_cd then
          if primary_cd.ready and sec_cd.remains > sync_win and sec_cd.remains <= max_wait and cooldowns.effective_ttd >= min_ttd then
            local rcode = pair.delay_reason_code or ("PRED_SYNC_" .. string.upper(pair.primary .. "_" .. pair.secondary))
            local rmsg = string.format("%s ready in %.1fs (within %.0fs horizon); brief hold aligns %s+%s burst",
              pair.secondary, sec_cd.remains, max_wait, pair.primary, pair.secondary)
            comparisons[#comparisons + 1] = {
              subject = pair.primary .. "_vs_" .. pair.secondary,
              immediate_action = pair.primary .. "_now",
              delayed_action = string.format("wait_%.1fs_for_%s", sec_cd.remains, pair.secondary),
              recommended = "delay",
              reason_code = rcode,
              reason = rmsg,
            }
            if not hold_major_cds then
              hold_major_cds = true
              hold_reason_code = rcode
              hold_reason = rmsg
            end
          elseif primary_cd.ready and sec_cd.remains <= sync_win then
            comparisons[#comparisons + 1] = {
              subject = pair.primary .. "_vs_" .. pair.secondary,
              immediate_action = pair.primary .. "_now",
              delayed_action = "hold",
              recommended = "immediate",
              reason_code = pair.synced_reason_code or ("PRED_" .. string.upper(pair.primary) .. "_SYNCED"),
              reason = string.format("%s aligned (<=%.1fs); sending %s immediately maximizes overlap",
                pair.secondary, sync_win, pair.primary),
            }
          end
        end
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
