--[[ SylvanasHealingSuite — main.lua
     Project Sylvanas plugin entry point (v0.2.0).
     Strictly informational / manual-control only (ZERO cast execution).
     Wires RuntimeManager, Astro Custom UI, HUD, BW/DBM bridges, and callbacks. ]]

local APIAdapter     = require("core/api_adapter")
local Config         = require("core/config")
local RuntimeManager = require("core/runtime_manager")
local AstroUI        = require("ui/astro_ui")
local HUD            = require("ui/hud")

local adapter = APIAdapter.create_live()
local runtime = RuntimeManager.new(adapter)
local ui_handle = nil

if core and core.menu and core.menu.window then
  local ok_ui, built = pcall(AstroUI.install, runtime)
  if ok_ui and type(built) == "table" then
    ui_handle = built
    if built.sync then
      runtime:set_ui_sync(built.sync)
    end
    if built.push_to_menu then
      runtime.on_profile_applied = function()
        pcall(built.push_to_menu)
      end
    end
  end
end

-- Register Sylvanas lifecycle callbacks
if core and core.register_on_update_callback then
  pcall(core.register_on_update_callback, function()
    local ok, err = pcall(runtime.tick_analysis, runtime, false)
    if not ok and adapter.log_error then
      adapter:log_error("[SylvanasHealingSuite] on_update error: " .. tostring(err))
    end
  end)
end

if core and core.register_on_render_callback then
  pcall(core.register_on_render_callback, function()
    -- Project Sylvanas graphics are immediate-mode per frame; skipping <drawIntervalMs causes 30Hz flicker.
    pcall(runtime.tick_draw, runtime, true)
    if HUD and HUD.render then
      pcall(HUD.render, runtime, runtime.config)
    end
  end)
end

local function handle_cast(spell_id, caster, target)
  pcall(runtime.on_spell_cast, runtime, spell_id, caster, target)
end

local function handle_legit_cast(spell_id, caster, target)
  if runtime.on_legit_spell_cast then
    pcall(runtime.on_legit_spell_cast, runtime, spell_id, caster, target)
  else
    pcall(runtime.on_spell_cast, runtime, spell_id, caster, target)
  end
end

if core and core.register_on_spell_cast_callback then
  pcall(core.register_on_spell_cast_callback, handle_cast)
end
if core and core.register_on_legit_spell_cast_callback then
  pcall(core.register_on_legit_spell_cast_callback, handle_legit_cast)
end

if core and core.register_on_unload_callback then
  pcall(core.register_on_unload_callback, function()
    runtime:on_unload()
  end)
end

-- Preflight log
do
  local notes = runtime:preflight()
  local season_label = Config.is_season3_active(runtime.config) and "season3_ptr" or "season2_live"
  adapter:log(string.format("[SylvanasHealingSuite] Loaded v%s (Manual Control / Informational Only | %s)",
    Config.SUITE_VERSION, season_label))
  for i = 1, #notes do
    adapter:log("[SylvanasHealingSuite] Preflight: " .. tostring(notes[i]))
  end
end

return {
  adapter = adapter,
  config = runtime.config,
  persistence = runtime.persistence,
  registry = runtime.registry,
  runtime = runtime,
  ui = ui_handle,
}
