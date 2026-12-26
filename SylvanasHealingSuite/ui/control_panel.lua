--[[ SylvanasHealingSuite — ui/control_panel.lua
     Nil-safe Sylvanas Control Panel quick toggles for SylvanasHealingSuite:
       - Enable Analysis
       - Enable Drawing
       - Compact / Expanded view
       - M+ / Raid / Auto profile mode
     Displays [ERR] / [CRIT] / [DEG] health badges and remains strictly
     read-only toward combat/group state (zero cast APIs).
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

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

--- Compute concise runtime health badge: " [ERR]", " [CRIT]", " [DEG]", or "".
function M.status_badge(runtime)
  if type(runtime) ~= "table" then
    return ""
  end
  local rec = type(runtime.last_rec) == "table" and runtime.last_rec or nil
  if (rec ~= nil and rec.reason_code == "RUNTIME_ERROR")
      or (runtime.last_err ~= nil and tostring(runtime.last_err) ~= "") then
    return " [ERR]"
  end
  if type(runtime.degraded_capabilities) == "function" then
    local ok, list = pcall(runtime.degraded_capabilities, runtime)
    if ok and type(list) == "table" then
      local has_deg = false
      for i = 1, #list do
        local entry = list[i]
        if type(entry) == "table" then
          if entry.severity == "critical" then
            return " [CRIT]"
          end
          if entry.severity ~= "optional" then
            has_deg = true
          end
        elseif entry ~= nil then
          has_deg = true
        end
      end
      if has_deg then
        return " [DEG]"
      end
    end
  end
  return ""
end

local function profile_mode_short(runtime)
  local cfg = (type(runtime) == "table" and type(runtime.config) == "table") and runtime.config or {}
  local pm = cfg.profileMode or "auto"
  if pm == "raid" then
    return "Raid"
  end
  if pm == "mythic_plus" then
    return "M+"
  end
  local ap = cfg.activeProfile or "mythic_plus"
  return "Auto:" .. ((ap == "raid") and "Raid" or "M+")
end

--- Build the control panel entries list (also callable directly in headless tests).
function M.build_items(runtime, menu_els, cp_helper)
  local out = {}
  if type(runtime) ~= "table" or type(menu_els) ~= "table" or type(cp_helper) ~= "table" then
    return out
  end
  if type(cp_helper.insert_toggle_) ~= "function" then
    return out
  end

  local badge = M.status_badge(runtime)
  local cfg = type(runtime.config) == "table" and runtime.config or {}
  local rt_cfg = type(cfg.runtime) == "table" and cfg.runtime or {}
  local disabled_tag = (rt_cfg.enabled == false) and " [OFF]" or ""

  if menu_els.cb_enabled then
    cp_helper:insert_toggle_(
      out,
      string.format("[SylvanasHeal%s%s] Enable Analysis", badge, disabled_tag),
      menu_els.cb_enabled,
      false
    )
  end

  if menu_els.cb_draw_enabled then
    cp_helper:insert_toggle_(
      out,
      "[SylvanasHeal] Enable Drawing",
      menu_els.cb_draw_enabled,
      false
    )
  end

  if menu_els.cb_ui_expanded then
    local mode_lbl = (type(cfg.ui) == "table" and cfg.ui.mode == "expanded") and "Expanded" or "Compact"
    cp_helper:insert_toggle_(
      out,
      string.format("[SylvanasHeal] Compact/Expanded (%s)", mode_lbl),
      menu_els.cb_ui_expanded,
      false
    )
  end

  if menu_els.combo_profile_mode and type(cp_helper.insert_combobox_) == "function" then
    cp_helper:insert_combobox_(
      out,
      string.format("[SylvanasHeal] Profile (%s)", profile_mode_short(runtime)),
      menu_els.combo_profile_mode,
      { "Auto", "M+", "Raid" }
    )
  elseif menu_els.cb_cp_profile_raid then
    cp_helper:insert_toggle_(
      out,
      string.format("[SylvanasHeal] M+/Raid/Auto (%s)", profile_mode_short(runtime)),
      menu_els.cb_cp_profile_raid,
      false
    )
  end

  if menu_els.cb_exec_paused then
    local ex_cfg = type(cfg.execution) == "table" and cfg.execution or {}
    local is_paused = (ex_cfg.paused == true)
    if runtime.execution_engine and type(runtime.execution_engine.is_paused) == "function" then
      local ok_p, pv = pcall(runtime.execution_engine.is_paused, runtime.execution_engine)
      if ok_p and type(pv) == "boolean" then
        is_paused = pv
      end
    end
    cp_helper:insert_toggle_(
      out,
      string.format("[SylvanasHeal] Pause Execution (%s)", is_paused and "PAUSED" or "ACTIVE"),
      menu_els.cb_exec_paused,
      false
    )
  end

  return out
end

function M.install(runtime, menu_els)
  local cp_helper = safe_require("common/utility/control_panel_helper")
  if not (core and core.register_on_render_control_panel_callback and cp_helper and menu_els and runtime) then
    return false
  end

  local ok = pcall(function()
    core.register_on_render_control_panel_callback(function()
      return M.build_items(runtime, menu_els, cp_helper)
    end)
  end)
  return ok
end

return M
