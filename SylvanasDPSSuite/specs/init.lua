--[[ SylvanasDPSSuite — specs/init.lua
     Centralized specialization bootstrap module. Decouples core/ from
     concrete specialization implementations so adding or removing specs
     requires edits only under specs/. ]]

local Assassination = require("specs/rogue/assassination")

local M = {}

local function resolve_contract_version(registry)
  if registry and type(registry.contract_version) == "function" then
    return registry:contract_version()
  end
  return 2
end

local function build_assassination_descriptor(adapter, registry)
  local contract_ver = resolve_contract_version(registry)
  if type(Assassination.build_descriptor) == "function" then
    local desc = Assassination.build_descriptor(adapter)
    if type(desc) == "table" then
      if desc.key == nil then
        desc.key = desc.id or "rogue_assassination"
      end
      if desc.id == nil then
        desc.id = desc.key
      end
      if desc.contract_version == nil then
        desc.contract_version = contract_ver
      end
      return desc
    end
  end

  -- Wave 1 fallback wrapper for pre-v2 Assassination exports
  local class_ids = (adapter and type(adapter.class_ids) == "function" and adapter:class_ids()) or {}
  local spec_enum = (adapter and type(adapter.spec_enum) == "function" and adapter:spec_enum()) or nil
  local assa_spec_id = 1
  if spec_enum and spec_enum.get_spec_id_from_enum and spec_enum.spec_enum and spec_enum.spec_enum.ASSASSINATION_ROGUE then
    local ok, id = pcall(spec_enum.get_spec_id_from_enum, spec_enum.spec_enum.ASSASSINATION_ROGUE)
    if ok and type(id) == "number" and id > 0 then
      assa_spec_id = id
    end
  end

  return {
    key = "rogue_assassination",
    id = "rogue_assassination",
    contract_version = contract_ver,
    class_id = class_ids.ROGUE or 4,
    spec_id = assa_spec_id,
    spec_name = "Assassination Rogue",
    role = "dps",
    watched_cooldowns = Assassination.watched_cooldowns,
    count_active_bleeds = Assassination.count_active_bleeds,
    cooldown_sync_pairs = Assassination.cooldown_sync_pairs,
    defensive_kit = Assassination.defensive_kit,
    interrupt_kit = Assassination.interrupt_kit,
    telemetry_auras = Assassination.telemetry_auras,
    has_venomous_wounds = true,
    recommend = Assassination.recommend,
  }
end

--- Return the list of active specialization keys registered by this bootstrap.
--- Note: specs/_template/spec_template.lua intentionally remains unregistered.
function M.active_modules()
  return { "rogue_assassination" }
end

--- Register all active specialization descriptors into the provided ClassRegistry.
---@param registry table ClassRegistry instance
---@param adapter table APIAdapter instance (or MockAdapter)
---@return table registry
---@return string[] registered_keys
function M.register_all(registry, adapter)
  assert(type(registry) == "table" and type(registry.register) == "function", "ClassRegistry instance required")
  local registered = {}

  local assa_desc = build_assassination_descriptor(adapter, registry)
  registry:register(assa_desc)
  registered[#registered + 1] = assa_desc.key

  return registry, registered
end

return M
