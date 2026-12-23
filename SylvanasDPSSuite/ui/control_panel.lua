--[[ SylvanasDPSSuite — ui/control_panel.lua
     Sylvanas Control Panel integration for quick runtime toggles. ]]

local M = {}

local function safe_require(p)
  local ok, mod = pcall(require, p)
  return ok and mod or nil
end

function M.install(runtime, menu_els)
  local cp_helper = safe_require("common/utility/control_panel_helper")
  local key_helper = safe_require("common/utility/key_helper")
  if not (core and core.register_on_render_control_panel_callback and cp_helper and menu_els) then
    return
  end

  pcall(function()
    core.register_on_render_control_panel_callback(function()
      local out = {}
      if runtime.config.runtime.enabled == false then
        return out
      end
      if cp_helper.on_update then
        pcall(function() cp_helper:on_update(menu_els) end)
      end
      local key_name = "?"
      if key_helper and menu_els.kb_assist then
        pcall(function() key_name = key_helper:get_key_name(menu_els.kb_assist:get_key_code()) end)
      end
      if cp_helper.insert_toggle_ and menu_els.kb_assist then
        cp_helper:insert_toggle_(out, string.format("[SylvanasDPS] Assist (%s)", key_name), menu_els.kb_assist, false)
      end
      if cp_helper.insert_toggle_ and menu_els.kb_cooldowns then
        cp_helper:insert_toggle_(out, "[SylvanasDPS] Cooldowns", menu_els.kb_cooldowns, false)
      end
      return out
    end)
  end)
end

return M
