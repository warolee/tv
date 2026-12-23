--[[ SylvanasDPSSuite — core/persistence.lua
     Sandboxed persistence to `scripts_data/SylvanasDPSSuite/user_settings.lua`.
     Uses text-only `load(text, name, "t", {})` and schema migrations. ]]

local Util   = require("core/util")
local Config = require("core/config")

local M = {}

local DATA_FOLDER = "SylvanasDPSSuite"
local DATA_FILE   = "SylvanasDPSSuite/user_settings.lua"
local SAVE_DEBOUNCE_SEC = 0.85
local CURRENT_VERSION = 1

local MIGRATIONS = {
  -- [1] = function(data) return 2 end,
}

local function migrate(data)
  if type(data) ~= "table" then
    return false
  end
  local v = data.version
  if v == nil then
    v = 1
    data.version = 1
  end
  if type(v) ~= "number" or v > CURRENT_VERSION then
    return false
  end
  local guard = 0
  while v < CURRENT_VERSION do
    guard = guard + 1
    if guard > 16 then
      return false
    end
    local step = MIGRATIONS[v]
    if type(step) ~= "function" then
      return false
    end
    local nv = step(data)
    if type(nv) ~= "number" or nv <= v then
      return false
    end
    v = nv
    data.version = v
  end
  return true
end

function M.new(adapter, cfg)
  local store = {
    _adapter = adapter,
    _cfg = cfg,
    _dirty = false,
    _dirty_at = 0,
    _last_error = nil,
  }

  function store:mark_dirty()
    self._dirty = true
    self._dirty_at = self._adapter:now()
  end

  function store:decode(text)
    if type(text) ~= "string" or text == "" or text:sub(1, 1) == "\27" then
      return nil, "empty or binary"
    end
    local chunk, err
    if type(setfenv) == "function" then
      local l = loadstring or load
      chunk, err = l(text, "user_settings")
      if chunk then setfenv(chunk, {}) end
    else
      chunk, err = load(text, "user_settings", "t", {})
    end
    if not chunk then
      return nil, "parse: " .. tostring(err)
    end
    local ok, data = pcall(chunk)
    if not ok or type(data) ~= "table" then
      return nil, "eval failed"
    end
    if not migrate(data) then
      return nil, "migration rejected"
    end
    return data, nil
  end

  function store:load()
    local raw = self._adapter:read_data_file(DATA_FILE)
    if not raw then
      return false, "no saved file"
    end
    local data, err = self:decode(raw)
    if not data then
      self._last_error = err
      self._adapter:log_warning("[SylvanasDPSSuite] Persistence load ignored: " .. tostring(err))
      return false, err
    end
    Util.deep_merge(self._cfg, data)
    self._cfg.version = CURRENT_VERSION
    return true
  end

  function store:encode()
    local snap = Util.deep_copy(self._cfg)
    snap.version = CURRENT_VERSION
    return "-- SylvanasDPSSuite user_settings (auto-generated)\nreturn " .. Util.serialize_lua(snap) .. "\n"
  end

  function store:flush_now()
    local content = self:encode()
    local ok = self._adapter:write_data_file(DATA_FILE, content, DATA_FOLDER)
    if ok then
      self._dirty = false
      self._last_error = nil
    else
      self._last_error = "write_data_file failed"
    end
    return ok
  end

  function store:try_flush()
    if not self._dirty then
      return false
    end
    local now = self._adapter:now()
    if (now - self._dirty_at) < SAVE_DEBOUNCE_SEC then
      return false
    end
    return self:flush_now()
  end

  function store:export_report(filename, content)
    local rel = DATA_FOLDER .. "/reports/" .. filename
    return self._adapter:write_data_file(rel, content, DATA_FOLDER .. "/reports")
  end

  return store
end

return M
