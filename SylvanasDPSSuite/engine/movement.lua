--[[ SylvanasDPSSuite — engine/movement.lua
     Movement & Position Awareness: standing/moving state, melee distance,
     LoS checks, and behind/facing awareness. ]]

local M = {}

function M.new(adapter)
  local mv = {}

  function mv:evaluate(snap, targets, cfg)
    local p = snap.player
    local primary = targets.primary
    local in_melee = false
    local in_los = true
    local melee_dist = 999

    if primary then
      melee_dist = primary.melee_dist or 999
      in_melee = melee_dist <= ((cfg.runtime and cfg.runtime.meleeRange) or 6.5)
      if cfg.movement and cfg.movement.requireLos then
        in_los = adapter:is_line_of_sight(p.unit, primary.unit)
      end
    end

    return {
      is_moving = p.is_moving,
      standing_sec = p.standing_sec,
      in_melee = in_melee,
      melee_dist = melee_dist,
      in_los = in_los,
      can_melee_attack = (primary ~= nil) and in_melee and in_los,
    }
  end

  return mv
end

return M
