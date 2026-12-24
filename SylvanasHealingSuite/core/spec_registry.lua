--[[ SylvanasHealingSuite — core/spec_registry.lua
     Specialization Registry implementing Healing Contract v3.
     Cleanly decouples core/engine/ui/drawing/telemetry from any specific
     healer spec so Mistweaver ships in Phase 1 and Restoration Shaman /
     Holy Paladin can register later with zero core rewrites. ]]

local M = {}

M.CONTRACT_VERSION = 3

local VALID_ROLES = {
  healer = true,
  dps = true,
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

--- Validate a specialization module descriptor against Healing Contract v3.
--- Required fields: id (or matching key), class_id, spec_id, role, recommend.
--- Optional v3 hooks are strictly type-checked whenever present.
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

  local spec_id_str = spec.id
  if spec_id_str == nil then
    spec_id_str = spec.key
  end
  if type(spec_id_str) ~= "string" or spec_id_str == "" then
    errors[#errors + 1] = "spec.id must be a non-empty string"
  end
  if spec.key ~= nil then
    if type(spec.key) ~= "string" or spec.key == "" then
      errors[#errors + 1] = "spec.key must be a non-empty string when provided"
    elseif spec.id ~= nil and spec.key ~= spec.id then
      errors[#errors + 1] = "spec.key must match spec.id when both are provided"
    end
  end

  if not is_finite_number(spec.class_id) then
    errors[#errors + 1] = "spec.class_id must be a finite number"
  end
  if not is_finite_number(spec.spec_id) then
    errors[#errors + 1] = "spec.spec_id must be a finite number"
  end
  if not VALID_ROLES[spec.role] then
    errors[#errors + 1] = "spec.role must be one of 'healer', 'dps', 'tank'"
  end
  if type(spec.recommend) ~= "function" then
    errors[#errors + 1] = "spec.recommend(ctx) must be a function"
  end

  if spec.spec_name ~= nil and (type(spec.spec_name) ~= "string" or spec.spec_name == "") then
    errors[#errors + 1] = "spec.spec_name must be a non-empty string when provided"
  end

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

  -- Optional table-or-function v3 hooks
  local dual_fields = {
    "spell_registry",
    "talent_registry",
    "hot_aura_ids",
    "external_absorb_ids",
    "dispel_capabilities",
    "watched_cooldowns",
    "mana_model_hooks",
    "resource_model",
    "season_overlay",
    "telemetry_auras",
  }
  for i = 1, #dual_fields do
    local f = dual_fields[i]
    if spec[f] ~= nil and not is_table_or_function(spec[f]) then
      errors[#errors + 1] = "spec." .. f .. " must be a table or function when provided"
    end
  end

  -- Strict optional table / function hooks
  if spec.combat_state_hooks ~= nil and type(spec.combat_state_hooks) ~= "table" then
    errors[#errors + 1] = "spec.combat_state_hooks must be a table when provided"
  end
  if spec.analyze ~= nil and type(spec.analyze) ~= "function" then
    errors[#errors + 1] = "spec.analyze(ctx) must be a function when provided"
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
    _specs = {},
    _by_pair = {},
    _active_id = nil,
  }

  function reg:contract_version()
    return M.CONTRACT_VERSION
  end

  function reg:validate_spec(spec)
    return M.validate_spec(spec)
  end

  --- Validate and register a specialization module under Healing Contract v3.
  function reg:register(spec)
    local ok, errs = M.validate_spec(spec)
    assert(ok, "Invalid spec: " .. table.concat(errs, "; "))

    local spec_id_str = spec.id
    if spec_id_str == nil then
      spec_id_str = spec.key
      spec.id = spec_id_str
    end
    if spec.key == nil then
      spec.key = spec_id_str
    end

    local prev = self._specs[spec_id_str]
    if prev and prev.class_id ~= nil and prev.spec_id ~= nil then
      local prev_by_c = self._by_pair[prev.class_id]
      if prev_by_c and prev_by_c[prev.spec_id] == spec_id_str then
        prev_by_c[prev.spec_id] = nil
        if next(prev_by_c) == nil then
          self._by_pair[prev.class_id] = nil
        end
      end
    end

    self._specs[spec_id_str] = spec
    self._by_pair[spec.class_id] = self._by_pair[spec.class_id] or {}
    self._by_pair[spec.class_id][spec.spec_id] = spec_id_str
    return spec
  end

  --- Unregister a specialization by id/key string or by (class_id, spec_id).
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
    if self._active_id == key then
      self._active_id = nil
    end
    return true
  end

  --- Resolve and activate a specialization by numeric (class_id, spec_id).
  function reg:resolve(class_id, spec_id)
    local by_c = self._by_pair[class_id]
    local key = by_c and by_c[spec_id] or nil
    if key then
      self._active_id = key
      return self._specs[key], key
    end
    self._active_id = nil
    return nil, nil
  end

  function reg:get(key)
    return self._specs[key]
  end

  --- Explicitly set the active spec (registered spec table, id/key string, or nil to clear).
  function reg:set_active(spec)
    if spec == nil then
      self._active_id = nil
      return true
    end
    if type(spec) == "string" then
      if self._specs[spec] == nil then
        return false, "unknown spec id: " .. spec
      end
      self._active_id = spec
      return true
    end
    if type(spec) == "table" then
      local id = spec.id
      if id == nil then id = spec.key end
      if type(id) ~= "string" or self._specs[id] == nil then
        return false, "spec is not registered"
      end
      self._active_id = id
      return true
    end
    return false, "spec must be a registered table, id string, or nil"
  end

  function reg:active()
    if self._active_id == nil then
      return nil
    end
    return self._specs[self._active_id]
  end

  function reg:list()
    local out = {}
    for k, s in pairs(self._specs) do
      out[#out + 1] = {
        id = s.id or k,
        key = k,
        class_id = s.class_id,
        spec_id = s.spec_id,
        spec_name = s.spec_name or k,
        role = s.role,
        contract_version = s.contract_version or M.CONTRACT_VERSION,
      }
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
  end

  return reg
end

return M
