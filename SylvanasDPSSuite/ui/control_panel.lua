--[[ SylvanasDPSSuite — ui/control_panel.lua
     Sylvanas Control Panel integration for quick runtime toggles.
     Strictly read-only toward combat state and nil-safe for headless runs. ]]

local M = {}

local function safe_require(p)
  local ok, mod = pcall(require, p)
  if ok then return mod end
  return nil
end

local function key_label(key_helper, kb_el)
  if not (key_helper and kb_el and kb_el.get_key_code and key_helper.get_key_name) then
    return nil
  end
  local ok_c, code = pcall(kb_el.get_key_code, kb_el)
  if not ok_c or type(code) ~= "number" or code == 999 then
    return nil
  end
  local ok_n, name = pcall(key_helper.get_key_name, key_helper, code)
  if ok_n and type(name) == "string" and name ~= "" then
    return name
  end
  return nil
end

local function status_badge(runtime)
  if not runtime then return "" end
  local rec = runtime.last_rec
  if rec and rec.reason_code == "RUNTIME_ERROR" then
    return " [ERR]"
  end
  if type(runtime.degraded_capabilities) == "function" then
    local ok, list = pcall(runtime.degraded_capabilities, runtime)
    if ok and type(list) == "table" then
      for i = 1, #list do
        local entry = list[i]
        if type(entry) == "table" then
          if entry.severity == "critical" then return " [CRIT]" end
          if entry.severity ~= "optional" then return " [DEG]" end
        elseif entry ~= nil then
          return " [DEG]"
        end
      end
    end
  end
  return ""
end

function M.install(runtime, menu_els)
  local cp_helper = safe_require("common/utility/control_panel_helper")
  local key_helper = safe_require("common/utility/key_helper")
  if not (core and core.register_on_render_control_panel_callback and cp_helper and menu_els and runtime) then
    return
  end

  pcall(function()
    core.register_on_render_control_panel_callback(function()
      local out = {}
      local rt_cfg = runtime.config and runtime.config.runtime
      if rt_cfg and rt_cfg.enabled == false then
        return out
      end
      if not cp_helper.insert_toggle_ then
        return out
      end
      local badge = status_badge(runtime)
      if menu_els.kb_assist then
        local kname = key_label(key_helper, menu_els.kb_assist) or "?"
        cp_helper:insert_toggle_(out, string.format("[SylvanasDPS%s] Assist (%s)", badge, kname), menu_els.kb_assist, false)
      end
      if menu_els.kb_cooldowns then
        local cd_key = key_label(key_helper, menu_els.kb_cooldowns)
        local cd_label = "[SylvanasDPS] Cooldowns"
        if cd_key then
          cd_label = string.format("[SylvanasDPS] Cooldowns (%s)", cd_key)
        end
        cp_helper:insert_toggle_(out, cd_label, menu_els.kb_cooldowns, false)
      end
      return out
    end)
  end)
end

return M
