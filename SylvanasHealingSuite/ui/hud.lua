--[[ SylvanasHealingSuite — ui/hud.lua
     2D Mistweaver Jade/Emerald Advisory HUD supporting both `compact` and
     `expanded` display modes (`cfg.ui.mode`). Strictly read-only display of
     RuntimeManager state; zero cast APIs; zero hardcoded Mistweaver spell IDs;
     nil-safe headless execution; NEVER displays stale recommendations on
     RUNTIME_ERROR or SUITE_DISABLED.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Config = require("core/config")
local Util   = require("core/util")

local M = {}

local function safe_require(p)
  local loaded = (type(package) == "table" and type(package.loaded) == "table") and package.loaded or nil
  local prev = loaded and loaded[p] or nil
  local ok, mod = pcall(require, p)
  if ok then
    return mod
  end
  if loaded and prev == nil and loaded[p] ~= nil then
    loaded[p] = nil
  end
  return nil
end

local function truncate(s, max_len)
  local str = tostring(s or "")
  if #str > max_len then
    return string.sub(str, 1, math.max(1, max_len - 3)) .. "..."
  end
  return str
end

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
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

local function next_encounter_event(enc)
  if type(enc) ~= "table" then
    return nil
  end
  if type(enc.next_critical_event) == "table" and is_finite(enc.next_critical_event.eta_sec) then
    return enc.next_critical_event
  end
  if type(enc.next_raid_damage) == "table" and is_finite(enc.next_raid_damage.eta_sec) then
    return enc.next_raid_damage
  end
  if type(enc.next_tank_buster) == "table" and is_finite(enc.next_tank_buster.eta_sec) then
    return enc.next_tank_buster
  end
  if type(enc.damage_timeline) == "table" and type(enc.damage_timeline[1]) == "table"
      and is_finite(enc.damage_timeline[1].eta_sec) then
    return enc.damage_timeline[1]
  end
  return nil
end

local function format_expanded_group(health, roster)
  local size = (type(roster) == "table" and Util.safe_num(roster.size, 0)) or 0
  if size > 5 and type(health) == "table" and type(health.subgroup_health) == "table" then
    local parts = {}
    for g = 1, 8 do
      local sg = health.subgroup_health[g]
      if type(sg) == "table" and (sg.size or 0) > 0 then
        parts[#parts + 1] = string.format("G%d:%.0f%%", g, Util.safe_num(sg.mean_hp_pct, 100))
      end
    end
    if #parts > 0 then
      local ws = health.worst_subgroup
      local worst_g = (type(ws) == "table") and ws.subgroup or ws
      local worst = (worst_g ~= nil) and (" (worst G" .. tostring(worst_g) .. ")") or ""
      return "Subgroups: " .. table.concat(parts, " ") .. worst
    end
  end
  if type(health) == "table" and type(health.most_injured) == "table" and #health.most_injured > 0 then
    local items = {}
    local n = math.min(3, #health.most_injured)
    for i = 1, n do
      local m = health.most_injured[i]
      if type(m) == "table" then
        items[#items + 1] = string.format("%s %.0f%%", tostring(m.name or m.key or "?"), Util.safe_num(m.hp_pct, 0))
      end
    end
    if #items > 0 then
      return "Injured: " .. table.concat(items, " | ")
    end
  end
  return "Group: stable"
end

function M.render(runtime)
  if type(runtime) ~= "table" then
    return false
  end
  local cfg = type(runtime.config) == "table" and runtime.config or {}
  local ui_cfg = type(cfg.ui) == "table" and cfg.ui or {}
  if ui_cfg.showHud == false then
    return false
  end
  if not (core and core.graphics and core.graphics.rect_2d_filled and core.graphics.text_2d) then
    return false
  end

  local vec2  = safe_require("common/geometry/vector_2")
  local color = safe_require("common/color")
  if not (vec2 and color) then
    return false
  end

  local rt_cfg = type(cfg.runtime) == "table" and cfg.runtime or {}
  local rec = type(runtime.last_rec) == "table" and runtime.last_rec or nil
  local analysis = type(runtime.last_analysis) == "table" and runtime.last_analysis or {}
  local health = type(analysis.health) == "table" and analysis.health or nil
  local mana = type(analysis.mana) == "table" and analysis.mana or nil
  local roster = type(analysis.roster) == "table" and analysis.roster or nil
  local encounter = type(analysis.encounter) == "table" and analysis.encounter or nil
  local spec_diag = type(analysis.spec_diag) == "table" and analysis.spec_diag or nil

  local suite_disabled = (rt_cfg.enabled == false) or (rec ~= nil and rec.reason_code == "SUITE_DISABLED")
  local runtime_err_msg = (runtime.last_err ~= nil and tostring(runtime.last_err) ~= "") and tostring(runtime.last_err) or nil
  local runtime_error = (rec ~= nil and rec.reason_code == "RUNTIME_ERROR") or (runtime_err_msg ~= nil)
  if runtime_error and runtime_err_msg == nil and rec ~= nil then
    runtime_err_msg = tostring(rec.reason or "Evaluation tick failed")
  end

  local expanded = (ui_cfg.mode == "expanded")
  local profile_tag = (cfg.activeProfile == "raid") and "Raid" or "M+"
  local season_tag = (Config.is_season3_active(cfg) or (spec_diag and spec_diag.season3_active == true))
    and "S3-PTR" or "S2"

  local degraded = get_degraded_list(runtime, (not runtime_error and not suite_disabled) and rec or nil)
  local deg_count, has_critical, has_degraded, deg_names = summarize_degraded(degraded)

  local x = Util.safe_num(ui_cfg.hudX, 860)
  local y = Util.safe_num(ui_cfg.hudY, 120)
  local w = expanded and 420 or 360

  -- Mistweaver Jade/Emerald palette
  local bg      = color.new(12, 22, 20, 222)
  local border  = color.new(46, 186, 132, 240)
  local jade_c  = color.new(58, 224, 158, 255)
  local ptr_c   = color.new(210, 150, 255, 255)
  local text_c  = color.new(238, 248, 243, 255)
  local sub_c   = color.new(182, 206, 196, 255)
  local cyan_c  = color.new(105, 208, 248, 255)
  local amber_c = color.new(248, 192, 68, 255)
  local err_c   = color.new(248, 92, 88, 255)

  local status_line = nil
  local status_col = amber_c

  if runtime_error then
    bg = color.new(38, 14, 16, 232)
    border = err_c
    jade_c = err_c
  elseif suite_disabled then
    bg = color.new(34, 26, 12, 228)
    border = amber_c
    jade_c = amber_c
  elseif deg_count > 0 then
    if has_critical then
      border = err_c
      status_col = err_c
      status_line = truncate(string.format("CRITICAL (%d): %s", deg_count, deg_names), 58)
    elseif has_degraded then
      border = amber_c
      status_col = amber_c
      status_line = truncate(string.format("DEGRADED (%d): %s", deg_count, deg_names), 58)
    else
      border = amber_c
      status_col = amber_c
      status_line = truncate(string.format("OPT MISSING (%d): %s", deg_count, deg_names), 58)
    end
  end

  local extra_lines = 0
  if status_line then extra_lines = extra_lines + 1 end
  if expanded and not runtime_error and not suite_disabled then
    extra_lines = extra_lines + 2
  end
  local h = 84 + (extra_lines * 16)

  local exec_cfg = type(cfg.execution) == "table" and cfg.execution or {}
  local last_exec = type(runtime.last_execution) == "table" and runtime.last_execution or nil
  local exec_tag = "MANUAL"
  if exec_cfg.enabled == true and exec_cfg.mode == "simulated" then
    exec_tag = "SIM"
  elseif exec_cfg.enabled == true and exec_cfg.mode == "live" then
    exec_tag = "LIVE"
  end
  local is_paused = (exec_cfg.paused == true) or (last_exec ~= nil and (last_exec.paused == true or last_exec.reason_code == "REJECT_PAUSED"))
  local is_ovr = (last_exec ~= nil and (last_exec.reason_code == "MANUAL_OVERRIDE_ACTIVE" or last_exec.reason_code == "REJECT_MANUAL_OVERRIDE"))
  if is_paused then
    exec_tag = exec_tag .. "|PAUSED"
  elseif is_ovr then
    exec_tag = exec_tag .. "|OVR"
  end

  local ok_draw = pcall(function()
    local pos = vec2.new(x, y)
    core.graphics.rect_2d_filled(pos, w, h, bg, 6)
    if core.graphics.rect_2d then
      core.graphics.rect_2d(pos, w, h, border, 1.5, 6)
    end

    if runtime_error then
      core.graphics.text_2d(
        string.format("SylvanasHeal [%s | %s | %s] ERR", profile_tag, season_tag, exec_tag),
        vec2.new(x + 10, y + 7), 12, err_c, false)
      core.graphics.text_2d("Advisory: NONE (RUNTIME_ERROR)", vec2.new(x + 10, y + 26), 14, err_c, false)
      core.graphics.text_2d(truncate(runtime_err_msg or "Evaluation tick failed", 54), vec2.new(x + 10, y + 46), 11, text_c, false)
      core.graphics.text_2d(status_line or "Stale recommendations suppressed for safety", vec2.new(x + 10, y + 63), 11, status_line and status_col or sub_c, false)
      return
    end

    if suite_disabled then
      core.graphics.text_2d(
        string.format("SylvanasHeal [%s | %s | %s] OFF", profile_tag, season_tag, exec_tag),
        vec2.new(x + 10, y + 7), 12, amber_c, false)
      core.graphics.text_2d("Advisory: NONE (SUITE_DISABLED)", vec2.new(x + 10, y + 26), 14, amber_c, false)
      core.graphics.text_2d("Analysis disabled — re-enable in settings", vec2.new(x + 10, y + 46), 11, sub_c, false)
      core.graphics.text_2d(status_line or "No stale recommendations displayed", vec2.new(x + 10, y + 63), 11, status_line and status_col or sub_c, false)
      return
    end

    local hdr_col = (season_tag == "S3-PTR") and ptr_c or jade_c
    local header = string.format("SylvanasHeal [%s | %s | %s]", profile_tag, season_tag, exec_tag)
    core.graphics.text_2d(header, vec2.new(x + 10, y + 7), 12, hdr_col, false)

    local cy = y + 26
    if rec then
      local action = tostring((rec.spell_name and rec.spell_name ~= "" and rec.spell_name) or rec.action_id or "none")
      local tgt = tostring((rec.target_name and rec.target_name ~= "" and rec.target_name) or "Self/Grp")
      core.graphics.text_2d(truncate(string.format("Advise: %s -> %s", action, tgt), expanded and 54 or 46),
        vec2.new(x + 10, cy), 14, text_c, false)
      cy = cy + 19

      local conf_pct = math.floor(Util.clamp(Util.safe_num(rec.confidence, 0) * 100, 0, 100) + 0.5)
      local unc_pct = math.floor(Util.clamp(Util.safe_num(rec.uncertainty, 1 - conf_pct / 100) * 100, 0, 100) + 0.5)
      local band = string.upper(tostring(rec.confidence_band or "UNK"))
      core.graphics.text_2d(string.format("Conf: %d%% [%s ±%d%%] | %s",
        conf_pct, band, unc_pct, truncate(rec.reason_code or "-", 24)),
        vec2.new(x + 10, cy), 11, sub_c, false)
      cy = cy + 16
    else
      core.graphics.text_2d("Waiting for first analysis tick...", vec2.new(x + 10, cy), 13, sub_c, false)
      cy = cy + 35
    end

    -- Mana & HoT coverage summary line
    local mana_txt = "Mana: n/a"
    if mana and is_finite(mana.mana_pct) then
      mana_txt = string.format("Mana: %.0f%%", mana.mana_pct)
    end
    local rm_txt = "HoT: n/a"
    if spec_diag and type(spec_diag.rm_coverage) == "table" then
      local rm = spec_diag.rm_coverage
      rm_txt = string.format("RM: %d/%d (%.0f%%)", rm.count or 0, rm.target_count or 0, Util.safe_num(rm.pct, 0))
    elseif health and is_finite(health.hot_coverage_pct) then
      rm_txt = string.format("HoT: %.0f%%", health.hot_coverage_pct)
    end
    core.graphics.text_2d(mana_txt .. " | " .. rm_txt, vec2.new(x + 10, cy), 11, cyan_c, false)
    cy = cy + 16

    if expanded then
      core.graphics.text_2d(truncate(format_expanded_group(health, roster), 60),
        vec2.new(x + 10, cy), 11, text_c, false)
      cy = cy + 16

      local ev = next_encounter_event(encounter)
      local enc_txt
      if ev then
        enc_txt = string.format("Next: %s in %.1fs [%s]",
          tostring(ev.name or "event"), math.max(0, Util.safe_num(ev.eta_sec, 0)),
          tostring(ev.category or "event"))
      else
        enc_txt = "Next: No active encounter timer"
      end
      core.graphics.text_2d(truncate(enc_txt, 60), vec2.new(x + 10, cy), 11, sub_c, false)
      cy = cy + 16
    end

    if status_line then
      core.graphics.text_2d(status_line, vec2.new(x + 10, cy), 11, status_col, false)
    end
  end)

  return ok_draw
end

return M
