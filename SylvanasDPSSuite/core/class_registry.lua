--[[ SylvanasDPSSuite — core/class_registry.lua
     Class & Specialization Registry supporting multi-spec DPS and future
     Healer modules without hardcoding specialization logic in the engine. ]]

local M = {}

function M.new()
  local reg = {
    _specs = {},       -- [key] = spec_module
    _by_pair = {},     -- [class_id] = { [spec_id] = key }
    _active_key = nil,
  }

  --- Validate and register a specialization module.
  --- Contract fields:
  ---   key, class_id, spec_id, spec_name, role ("dps"|"healer"),
  ---   spell_registry, talent_registry, resource_model,
  ---   recommend(ctx) -> Recommendation, alternatives
  ---@param spec table
  function reg:register(spec)
    assert(type(spec) == "table", "spec must be a table")
    assert(type(spec.key) == "string" and spec.key ~= "", "spec.key required")
    assert(type(spec.class_id) == "number", "spec.class_id required")
    assert(type(spec.spec_id) == "number", "spec.spec_id required")
    assert(type(spec.recommend) == "function", "spec.recommend(ctx) required")
    spec.role = spec.role or "dps"
    self._specs[spec.key] = spec
    self._by_pair[spec.class_id] = self._by_pair[spec.class_id] or {}
    self._by_pair[spec.class_id][spec.spec_id] = spec.key
    return spec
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
      }
    end
    table.sort(out, function(a, b) return a.key < b.key end)
    return out
  end

  return reg
end

return M
