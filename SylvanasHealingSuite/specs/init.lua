--[[ SylvanasHealingSuite — specs/init.lua
     Specialization loader & registry entrypoint for Healing Contract v3.
     Phase 1 ships Mistweaver Monk exclusively.
     specs/_template/healer_spec_template.lua is intentionally NOT registered.
     Strictly informational / manual-control only.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Mistweaver = require("specs/monk/mistweaver")

local M = {}

local REGISTERED_MODULES = {
  Mistweaver,
}

--- Return the list of active Phase 1 specialization modules.
function M.list_registered_modules()
  local out = {}
  for i = 1, #REGISTERED_MODULES do
    out[i] = REGISTERED_MODULES[i]
  end
  return out
end

--- Register all active Phase 1 healer specializations into `registry`.
--- Keeps specs/_template/healer_spec_template.lua unregistered.
function M.register_all(registry, adapter)
  assert(type(registry) == "table" and type(registry.register) == "function",
    "specs/init.lua: registry with :register(spec) method is required")
  local registered = {}
  for i = 1, #REGISTERED_MODULES do
    local mod = REGISTERED_MODULES[i]
    local desc = mod.build_descriptor(adapter)
    registered[#registered + 1] = registry:register(desc)
  end
  return registered
end

return M
