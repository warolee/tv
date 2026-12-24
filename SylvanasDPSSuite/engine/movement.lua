--[[ SylvanasDPSSuite — engine/movement.lua
     Movement & Position Awareness: standing/moving state, melee distance,
     LoS checks, and facing awareness. ]]

local M = {}

local function compute_facing(player, target_pos)
  local p_pos = player.position
  if not (p_pos and target_pos and p_pos.x and target_pos.x) then
    return true
  end
  local dx = target_pos.x - p_pos.x
  local dy = target_pos.y - p_pos.y
  local dist_sq = dx * dx + dy * dy
  if dist_sq < 0.25 then
    return true -- Virtually on top of target
  end
  local fx, fy
  local dir = player.direction
  if type(dir) == "table" and type(dir.x) == "number" and type(dir.y) == "number"
      and (dir.x ~= 0 or dir.y ~= 0) then
    fx, fy = dir.x, dir.y
  elseif type(player.rotation) == "number" then
    fx, fy = math.cos(player.rotation), math.sin(player.rotation)
  else
    return true
  end
  local dot = (dx * fx) + (dy * fy)
  return dot >= 0
end

function M.new(adapter)
  local mv = {}

  function mv:evaluate(snap, targets, cfg)
    local p = snap.player
    local primary = targets.primary
    local in_melee = false
    local in_los = true
    local is_facing = true
    local melee_dist = 999

    if primary then
      melee_dist = primary.melee_dist or 999
      in_melee = melee_dist <= ((cfg.runtime and cfg.runtime.meleeRange) or 6.5)
      if cfg.movement and cfg.movement.requireLos ~= false then
        in_los = adapter:is_line_of_sight(p.unit, primary.unit)
      end
      if cfg.movement and cfg.movement.trackFacing ~= false then
        is_facing = compute_facing(p, primary.pos)
      end
    end

    return {
      is_moving = p.is_moving,
      standing_sec = p.standing_sec,
      in_melee = in_melee,
      melee_dist = melee_dist,
      in_los = in_los,
      is_facing = is_facing,
      can_melee_attack = (primary ~= nil) and in_melee and in_los and is_facing,
    }
  end

  return mv
end

return M
