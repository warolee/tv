--[[ SylvanasDPSSuite — ui/hud.lua
     2D Recommendation, Swap Target, Degraded Status & Encounter Override HUD
     via core.graphics. Strictly read-only display of RuntimeManager state. ]]

local Util = require("core/util")

local M = {}

local function safe_require(p)
  local ok, mod = pcall(require, p)
  if ok then return mod end
  return nil
end

local function truncate(s, max_len)
  local str = tostring(s or "")
  if #str > max_len then
    return str:sub(1, max_len - 3) .. "..."
  end
  return str
end

local function get_degraded_list(runtime, rec)
  if runtime and type(runtime.degraded_capabilities) == "function" then
    local ok, list = pcall(runtime.degraded_capabilities, runtime)
    if ok and type(list) == "table" then
      return list
    end
  end
  if rec and type(rec.degraded_capabilities) == "table" then
    return rec.degraded_capabilities
  end
  return {}
end

local function summarize_degraded(list)
  local count = 0
  local has_critical = false
  local has_degraded = false
  local names = {}
  for i = 1, #list do
    local entry = list[i]
    count = count + 1
    if type(entry) == "table" then
      local sev = tostring(entry.severity or "degraded")
      if sev == "critical" then
        has_critical = true
      elseif sev ~= "optional" then
        has_degraded = true
      end
      if #names < 3 then
        names[#names + 1] = tostring(entry.capability or entry.name or "unknown")
      end
    else
      has_degraded = true
      if #names < 3 then
        names[#names + 1] = tostring(entry)
      end
    end
  end
  local suffix = ""
  if count > #names then
    suffix = string.format(" +%d", count - #names)
  end
  return count, has_critical, has_degraded, table.concat(names, ", ") .. suffix
end

function M.render(runtime)
  if not runtime then return end
  local cfg = runtime.config
  if not (cfg and cfg.ui and cfg.ui.showHud ~= false) then return end
  if not (core and core.graphics and core.graphics.rect_2d_filled and core.graphics.text_2d) then return end

  local vec2  = safe_require("common/geometry/vector_2")
  local color = safe_require("common/color")
  if not (vec2 and color) then return end

  local rt_cfg = cfg.runtime or {}
  local rec = runtime.last_rec
  local suite_disabled = (rt_cfg.enabled == false) or (rec ~= nil and rec.reason_code == "SUITE_DISABLED")
  local runtime_error = (rec ~= nil and rec.reason_code == "RUNTIME_ERROR")
  local degraded = get_degraded_list(runtime, rec)
  local deg_count, has_critical, has_degraded, deg_names = summarize_degraded(degraded)

  local x = cfg.ui.hudX or 860
  local y = cfg.ui.hudY or 140
  local w = 360

  local bg      = color.new(18, 18, 22, 220)
  local border  = color.new(170, 40, 40, 240)
  local title_c = color.new(235, 190, 80, 255)
  local text_c  = color.new(240, 240, 245, 255)
  local sub_c   = color.new(185, 190, 200, 255)
  local swap_c  = color.new(255, 205, 80, 255)
  local amber_c = color.new(245, 185, 60, 255)
  local err_c   = color.new(245, 85, 80, 255)
  local warn_c  = color.new(255, 120, 80, 255)

  local status_line = nil
  local status_col = amber_c

  if runtime_error then
    border = err_c
    bg = color.new(34, 14, 16, 230)
    title_c = err_c
  elseif suite_disabled then
    border = amber_c
    bg = color.new(30, 24, 14, 225)
    title_c = amber_c
  elseif deg_count > 0 then
    if has_critical then
      border = err_c
      status_col = err_c
      status_line = truncate(string.format("CRITICAL (%d): %s", deg_count, deg_names), 56)
    elseif has_degraded then
      border = amber_c
      status_col = amber_c
      status_line = truncate(string.format("DEGRADED (%d): %s", deg_count, deg_names), 56)
    else
      border = amber_c
      status_col = amber_c
      status_line = truncate(string.format("OPT MISSING (%d): %s", deg_count, deg_names), 56)
    end
  end

  local swap_target = nil
  if not suite_disabled and not runtime_error and rec then
    local primary_name = rec.context_summary and rec.context_summary.primary_name or nil
    local cand = rec.target_name or rec.caustic_spatter_target
    if type(cand) == "string" and cand ~= "" and cand ~= "None"
        and primary_name ~= nil and primary_name ~= "" and cand ~= primary_name then
      swap_target = cand
    end
  end

  local extra_lines = 0
  if swap_target then extra_lines = extra_lines + 1 end
  if status_line then extra_lines = extra_lines + 1 end
  local h = 82 + (extra_lines * 16)

  pcall(function()
    local pos = vec2.new(x, y)
    core.graphics.rect_2d_filled(pos, w, h, bg, 6)
    if core.graphics.rect_2d then
      core.graphics.rect_2d(pos, w, h, border, 1.5, 6)
    end

    if runtime_error then
      core.graphics.text_2d("SylvanasDPS [RUNTIME ERROR]", vec2.new(x + 10, y + 8), 13, err_c, false)
      core.graphics.text_2d("Status: HALTED (RUNTIME_ERROR)", vec2.new(x + 10, y + 27), 14, err_c, false)
      core.graphics.text_2d(truncate(rec.reason or "Evaluation tick failed", 54), vec2.new(x + 10, y + 46), 11, text_c, false)
      if status_line then
        core.graphics.text_2d(status_line, vec2.new(x + 10, y + 63), 11, status_col, false)
      else
        core.graphics.text_2d("Stale recommendations cleared for safety", vec2.new(x + 10, y + 63), 11, sub_c, false)
      end
      return
    end

    if suite_disabled then
      core.graphics.text_2d("SylvanasDPS [SUITE DISABLED]", vec2.new(x + 10, y + 8), 13, amber_c, false)
      core.graphics.text_2d("Status: DISABLED (SUITE_DISABLED)", vec2.new(x + 10, y + 27), 14, amber_c, false)
      core.graphics.text_2d("SylvanasDPSSuite is disabled in settings", vec2.new(x + 10, y + 46), 11, sub_c, false)
      if status_line then
        core.graphics.text_2d(status_line, vec2.new(x + 10, y + 63), 11, status_col, false)
      else
        core.graphics.text_2d("No recommendations active while disabled", vec2.new(x + 10, y + 63), 11, sub_c, false)
      end
      return
    end

    local mode_label = "RECOMMEND"
    if rt_cfg.executionMode == "assist" and runtime.assist_active then
      mode_label = "ASSIST ON"
    end
    local header = string.format("SylvanasDPS [%s | %s]",
      (rec and rec.spec_name) or "Dormant", mode_label)
    core.graphics.text_2d(header, vec2.new(x + 10, y + 8), 13, title_c, false)

    local cy = y + 27
    if rec then
      local conf_pct = math.floor(Util.clamp((tonumber(rec.confidence) or 0) * 100, 0, 100) + 0.5)
      local line1 = string.format("Next: %s [%d%%] (%s)",
        tostring(rec.spell_name or rec.action_id), conf_pct, tostring(rec.reason_code or ""))
      core.graphics.text_2d(truncate(line1, 48), vec2.new(x + 10, cy), 14, text_c, false)
      cy = cy + 19

      core.graphics.text_2d(truncate(rec.reason or "", 54), vec2.new(x + 10, cy), 11, sub_c, false)
      cy = cy + 17

      if swap_target then
        core.graphics.text_2d(truncate("SWAP -> " .. swap_target, 52), vec2.new(x + 10, cy), 11, swap_c, false)
        cy = cy + 16
      end

      if status_line then
        core.graphics.text_2d(status_line, vec2.new(x + 10, cy), 11, status_col, false)
        cy = cy + 16
      end

      local ov = rec.encounter_overrides and rec.encounter_overrides[1]
      if ov then
        core.graphics.text_2d(truncate("ENC: " .. tostring(ov.message or ov.reason_code), 54), vec2.new(x + 10, cy), 11, warn_c, false)
      elseif rec.context_summary then
        local cs = rec.context_summary
        local mode_short = "ST"
        if cs.is_aoe then mode_short = "AoE" end
        local foot = string.format("E:%d/%d  CP:%d/%d  Tgts:%d (%s)  %.0fus",
          cs.energy or 0, cs.max_energy or 100, cs.cp or 0, cs.max_cp or 5,
          cs.target_count or 0, mode_short, rec.eval_time_us or 0)
        core.graphics.text_2d(foot, vec2.new(x + 10, cy), 11, sub_c, false)
      end
    else
      core.graphics.text_2d("Waiting for evaluation tick...", vec2.new(x + 10, cy), 12, sub_c, false)
      if status_line then
        core.graphics.text_2d(status_line, vec2.new(x + 10, cy + 18), 11, status_col, false)
      end
    end
  end)
end

return M
