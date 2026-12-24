--[[ SylvanasHealingSuite — main.lua
     Wave 1 minimal bootstrap entry point.
     Loads APIAdapter, Config, Persistence, and SpecRegistry (Healing Contract v3).
     Wave 3 Orchestrator wires the full 10-layer RuntimeManager and Astro UI here.
     Strictly manual control / informational only. ]]

local APIAdapter   = require("core/api_adapter")
local Config       = require("core/config")
local Persistence  = require("core/persistence")
local SpecRegistry = require("core/spec_registry")

local adapter = APIAdapter.create_live()
local cfg = Config.default_config()
local store = Persistence.new(adapter, cfg)
local registry = SpecRegistry.new()

store:load()

local mode_label = "Season 2 Live"
if Config.is_season3_active(cfg) then
  mode_label = "Season 3 PTR (Experimental)"
end

adapter:log(string.format(
  "[%s] Loaded v%s (Manual Control / Informational Only) — %s",
  Config.SUITE_NAME,
  Config.SUITE_VERSION,
  mode_label
))

return {
  adapter = adapter,
  config = cfg,
  persistence = store,
  registry = registry,
}
