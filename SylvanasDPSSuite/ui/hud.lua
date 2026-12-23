--[[ SylvanasDPSSuite — ui/hud.lua
     2D Recommendation & Encounter Override HUD Pill via core.graphics.
     Strictly read-only display of RuntimeManager.last_rec. ]]

local M = {}

local function safe_require(p)
  local ok, mod = pcall(require, p)
  return ok and mod or nil
end

function M.render(runtime)
  local cfg = runtime.config
  if not (cfg and cfg.runtime and cfg.runtime.enabled ~= false) then return end
  if not (cfg.ui and cfg.ui.showHud ~= false) then return end
  if not (core and core.graphics and core.graphics.rect_2d_filled and core.graphics.text_2d) then return end

  local vec2  = safe_require("common/geometry/vector_2")
  local color = safe_require("common/color")
  if not (vec2 and color) then return end

  local rec = runtime.last_rec
  local x = cfg.ui.hudX or 860
  local y = cfg.ui.hudY or 140
  local w, h = 340, 82

  local bg     = color.new(18, 18, 22, 215)
  local border = color.new(170, 40, 40, 240)
  local title_c= color.new(235, 190, 80, 255)
  local text_c = color.new(240, 240, 245, 255)
  local sub_c  = color.new(185, 190, 200, 255)
  local warn_c = color.new(255, 120, 80, 255)

  pcall(function()
    local pos = vec2.new(x, y)
    core.graphics.rect_2d_filled(pos, w, h, bg, 6)
    if core.graphics.rect_2d then
      core.graphics.rect_2d(pos, w, h, border, 1.5, 6)
    end
    local header = string.format("SylvanasDPS [%s | %s]",
      (rec and rec.spec_name) or "Dormant",
      (cfg.runtime.executionMode == "assist" and runtime.assist_active) and "ASSIST ON" or "RECOMMEND"
    )
    core.graphics.text_2d(header, vec2.new(x + 10, y + 8), 13, title_c, false)

    if rec then
      local line1 = string.format("Next: %s  (%s)", tostring(rec.spell_name or rec.action_id), tostring(rec.reason_code or ""))
      core.graphics.text_2d(line1, vec2.new(x + 10, y + 27), 14, text_c, false)
      local reason = tostring(rec.reason or "")
      if #reason > 52 then reason = reason:sub(1, 49) .. "..." end
      core.graphics.text_2d(reason, vec2.new(x + 10, y + 46), 11, sub_c, false)

      local ov = rec.encounter_overrides and rec.encounter_overrides[1]
      if ov then
        core.graphics.text_2d("ENC: " .. tostring(ov.message or ov.reason_code), vec2.new(x + 10, y + 63), 11, warn_c, false)
      elseif rec.context_summary then
        local cs = rec.context_summary
        local foot = string.format("E:%d/%d  CP:%d/%d  Tgts:%d (%s)  %.0fus",
          cs.energy or 0, cs.max_energy or 100, cs.cp or 0, cs.max_cp or 5,
          cs.target_count or 0, cs.is_aoe and "AoE" or "ST", rec.eval_time_us or 0)
        core.graphics.text_2d(foot, vec2.new(x + 10, y + 63), 11, sub_c, false)
      end
    end
  end)
end

return M
