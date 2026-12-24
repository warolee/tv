--[[ SylvanasDPSSuite — core/class_registry.lua
     Class & Specialization Registry (Contract v2) supporting multi-spec DPS,
     Tank, and future Healer modules without hardcoding specialization logic
     in the engine or core runtime. ]]

local M = {}

M.CONTRACT_VERSION = 2

local VALID_ROLES = {
  dps = true,
  healer = true,
  tank = true,
}

local function is_finite_number(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function is_table_or_function(v)
  local t = type(v)
  return t == "table" or t == "function"
end

function M.contract_version()
  return M.CONTRACT_VERSION
end

--- Validate a specialization descriptor against Contract v2.
--- Minimal v1 specs (key or id, class_id, spec_id, recommend) remain valid;
--- optional v2 hooks are strictly type-checked whenever present.
---@param spec table
---@return boolean ok
---@return string[] errors
function M.validate_spec(spec_or_self, maybe_spec)
  local spec = spec_or_self
  if spec_or_self == M then
    spec = maybe_spec
  end
  local errors = {}
  if type(spec) ~= "table" then
    errors[#errors + 1] = "spec must be a table"
    return false, errors
  end

  local spec_key = spec.key
  if spec_key == nil then
    spec_key = spec.id
  end
  if type(spec_key) ~= "string" or spec_key == "" then
    errors[#errors + 1] = "spec.key (or spec.id) must be a non-empty string"
  end
  if spec.id ~= nil then
    if type(spec.id) ~= "string" or spec.id == "" then
      errors[#errors + 1] = "spec.id must be a non-empty string when provided"
    elseif spec.key ~= nil and spec.id ~= spec.key then
      errors[#errors + 1] = "spec.id must match spec.key when both are provided"
    end
  end
  if not is_finite_number(spec.class_id) then
    errors[#errors + 1] = "spec.class_id must be a finite number"
  end
  if not is_finite_number(spec.spec_id) then
    errors[#errors + 1] = "spec.spec_id must be a finite number"
  end
  if spec.spec_name ~= nil and (type(spec.spec_name) ~= "string" or spec.spec_name == "") then
    errors[#errors + 1] = "spec.spec_name must be a non-empty string when provided"
  end
  if spec.role ~= nil and not VALID_ROLES[spec.role] then
    errors[#errors + 1] = "spec.role must be one of 'dps', 'healer', 'tank'"
  end
  if type(spec.recommend) ~= "function" then
    errors[#errors + 1] = "spec.recommend(ctx) must be a function"
  end

  -- Optional v1/v2 compatibility flag
  if spec.has_venomous_wounds ~= nil and type(spec.has_venomous_wounds) ~= "boolean" then
    errors[#errors + 1] = "spec.has_venomous_wounds must be a boolean when provided"
  end

  -- Optional v2 contract metadata
  if spec.contract_version ~= nil then
    if not is_finite_number(spec.contract_version)
        or spec.contract_version ~= math.floor(spec.contract_version)
        or spec.contract_version < 1
        or spec.contract_version > M.CONTRACT_VERSION then
      errors[#errors + 1] = string.format(
        "spec.contract_version must be an integer between 1 and %d",
        M.CONTRACT_VERSION
      )
    end
  end

  -- Optional hooks (allow table or function for hooks that historically returned tables)
  if spec.watched_cooldowns ~= nil and not is_table_or_function(spec.watched_cooldowns) then
    errors[#errors + 1] = "spec.watched_cooldowns must be a table or function when provided"
  end
  if spec.cooldown_sync_pairs ~= nil and not is_table_or_function(spec.cooldown_sync_pairs) then
    errors[#errors + 1] = "spec.cooldown_sync_pairs must be a table or function when provided"
  end
  if spec.defensive_kit ~= nil and not is_table_or_function(spec.defensive_kit) then
    errors[#errors + 1] = "spec.defensive_kit must be a table or function when provided"
  end
  if spec.interrupt_kit ~= nil and not is_table_or_function(spec.interrupt_kit) then
    errors[#errors + 1] = "spec.interrupt_kit must be a table or function when provided"
  end
  if spec.telemetry_auras ~= nil and not is_table_or_function(spec.telemetry_auras) then
    errors[#errors + 1] = "spec.telemetry_auras must be a table or function when provided"
  end
  if spec.resource_model ~= nil and not is_table_or_function(spec.resource_model) then
    errors[#errors + 1] = "spec.resource_model must be a function or table when provided"
  end
  if spec.spell_registry ~= nil and not is_table_or_function(spec.spell_registry) then
    errors[#errors + 1] = "spec.spell_registry must be a table or function when provided"
  end
  if spec.talent_registry ~= nil and not is_table_or_function(spec.talent_registry) then
    errors[#errors + 1] = "spec.talent_registry must be a table or function when provided"
  end

  -- Strict optional v2 hook types
  if spec.combat_state_hooks ~= nil and type(spec.combat_state_hooks) ~= "table" then
    errors[#errors + 1] = "spec.combat_state_hooks must be a table when provided"
  end
  if spec.count_active_bleeds ~= nil and type(spec.count_active_bleeds) ~= "function" then
    errors[#errors + 1] = "spec.count_active_bleeds must be a function when provided"
  end
  if spec.config_defaults ~= nil and type(spec.config_defaults) ~= "table" then
    errors[#errors + 1] = "spec.config_defaults must be a table when provided"
  end
  if spec.validate_config ~= nil and type(spec.validate_config) ~= "function" then
    errors[#errors + 1] = "spec.validate_config must be a function when provided"
  end

  return (#errors == 0), errors
end

function M.new()
  local reg = {
    _specs = {},       -- [key] = spec_module
    _by_pair = {},     -- [class_id] = { [spec_id] = key }
    _active_key = nil,
  }

  function reg:contract_version()
    return M.CONTRACT_VERSION
  end

  function reg:validate_spec(spec)
    return M.validate_spec(spec)
  end

  --- Validate and register a specialization module.
  --- Contract v2 fields:
  ---   key (or id), class_id, spec_id, spec_name, role ("dps"|"healer"|"tank"),
  ---   contract_version, spell_registry, talent_registry,
  ---   watched_cooldowns, cooldown_sync_pairs, defensive_kit, interrupt_kit,
  ---   resource_model, combat_state_hooks, telemetry_auras, count_active_bleeds,
  ---   config_defaults, validate_config, recommend(ctx) -> rec, diag
  ---@param spec table
  function reg:register(spec)
    local ok, errs = M.validate_spec(spec)
    assert(ok, "Invalid spec: " .. table.concat(errs, "; "))

    if spec.key == nil then
      spec.key = spec.id
    end
    spec.role = spec.role or "dps"

    -- Remove stale class/spec index entry if overwriting an existing key
    local prev = self._specs[spec.key]
    if prev and prev.class_id ~= nil and prev.spec_id ~= nil then
      local prev_by_c = self._by_pair[prev.class_id]
      if prev_by_c and prev_by_c[prev.spec_id] == spec.key then
        prev_by_c[prev.spec_id] = nil
        if next(prev_by_c) == nil then
          self._by_pair[prev.class_id] = nil
        end
      end
    end

    self._specs[spec.key] = spec
    self._by_pair[spec.class_id] = self._by_pair[spec.class_id] or {}
    self._by_pair[spec.class_id][spec.spec_id] = spec.key
    return spec
  end

  --- Unregister a specialization by key (string) or by (class_id, spec_id).
  ---@param key_or_class string|number
  ---@param maybe_spec_id? number
  ---@return boolean removed
  function reg:unregister(key_or_class, maybe_spec_id)
    local key = nil
    if type(key_or_class) == "string" and key_or_class ~= "" then
      key = key_or_class
    elseif type(key_or_class) == "number" and type(maybe_spec_id) == "number" then
      local by_c = self._by_pair[key_or_class]
      key = by_c and by_c[maybe_spec_id] or nil
    end
    if not key then
      return false
    end
    local spec = self._specs[key]
    if not spec then
      return false
    end
    self._specs[key] = nil
    local by_c = self._by_pair[spec.class_id]
    if by_c and by_c[spec.spec_id] == key then
      by_c[spec.spec_id] = nil
      if next(by_c) == nil then
        self._by_pair[spec.class_id] = nil
      end
    end
    if self._active_key == key then
      self._active_key = nil
    end
    return true
  end

  function reg:resolve(class_id, spec_id)
    local by_c = self._by_pair[class_id]
    local key = by_c and by_c[spec_id] or nil
    if key then
      self._active_key = key
      return self._specs[key], key
    end
    self._active_key = nil
    return nil, nil
  end

  function reg:get(key)
    return self._specs[key]
  end

  function reg:active()
    return self._active_key and self._specs[self._active_key] or nil
  end

  function reg:list()
    local out = {}
    for k, s in pairs(self._specs) do
      out[#out + 1] = {
        key = k,
        class_id = s.class_id,
        spec_id = s.spec_id,
        spec_name = s.spec_name or k,
        role = s.role,
        contract_version = s.contract_version or 1,
      }
    end
    table.sort(out, function(a, b) return a.key < b.key end)
    return out
  end

  return reg
end

return M
