--[[ SylvanasDPSSuite — main.lua
     Project Sylvanas plugin entrypoint (required filename).
     Wires APIAdapter -> RuntimeManager -> AstroUI + Sylvanas callbacks. ]]

local Util           = require("core/util")
local APIAdapter     = require("core/api_adapter")
local RuntimeManager = require("core/runtime_manager")
local AstroUI        = require("ui/astro_ui")

local adapter = APIAdapter.create_live()
local runtime = RuntimeManager.new(adapter)
runtime:install()

local ui_ctrl = AstroUI.install(runtime)

if core and core.register_on_update_callback then
  core.register_on_update_callback(function()
    Util.try("main.on_update", function()
      if ui_ctrl and ui_ctrl.sync then ui_ctrl.sync() end
      runtime:tick()
    end, {
      now = function() return adapter:now() end,
      warn = function(msg) adapter:log_warning(msg) end,
      on_error = function(label, err) runtime.telemetry:record_error(label, err, adapter:now()) end,
    })
  end)
end

if core and core.register_on_spell_cast_callback then
  core.register_on_spell_cast_callback(function(data)
    if type(data) == "table" then
      runtime:on_spell_cast(data.spell_id, data.caster, data.target)
    end
  end)
end

if core and core.register_on_legit_spell_cast_callback then
  pcall(function()
    core.register_on_legit_spell_cast_callback(function(data)
      if type(data) == "table" then
        runtime:on_spell_cast(data.spell_id, data.caster or adapter:get_local_player(), data.target)
      end
    end)
  end)
end

if core and core.register_on_unload_callback then
  pcall(function()
    core.register_on_unload_callback(function()
      runtime:on_unload()
    end)
  end)
end

-- Preflight report
do
  local notes = runtime:preflight()
  adapter:log("[SylvanasDPSSuite] Loaded v1.0.1 (midnight-12.1.7)")
  for i = 1, #notes do
    adapter:log("[SylvanasDPSSuite] Preflight: " .. tostring(notes[i]))
  end
end

return runtime
