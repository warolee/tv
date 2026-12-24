--[[ SylvanasHealingSuite — core/persistence.lua
     Sandboxed persistence to `SylvanasHealingSuite/user_settings.lua`.
     Uses pure-data `Util.parse_lua_data` (zero code execution), debounced
     flushing with backward-clock guard, schema migrations, and strict boolean
     I/O error reporting. ]]

local Util   = require("core/util")
local Config = require("core/config")

local M = {}

local DATA_FOLDER = "SylvanasHealingSuite"
local DATA_FILE   = "SylvanasHealingSuite/user_settings.lua"
local SAVE_DEBOUNCE_SEC = 0.85
local CURRENT_VERSION = 1

M.DATA_FOLDER = DATA_FOLDER
M.DATA_FILE = DATA_FILE
M.CURRENT_VERSION = CURRENT_VERSION
M.SAVE_DEBOUNCE_SEC = SAVE_DEBOUNCE_SEC

local MIGRATIONS = {
  -- [1] = function(data) return 2 end,
}

local function is_safe_rel_path(path)
  if type(path) ~= "string" or path == "" then
    return false
  end
  if string.sub(path, 1, 1) == "/" or string.sub(path, 1, 1) == "\\" then
    return false
  end
  if string.find(path, "\\", 1, true) ~= nil then
    return false
  end
  if string.find(path, "..", 1, true) ~= nil then
    return false
  end
  for i = 1, #path do
    if string.byte(path, i) < 32 then
      return false
    end
  end
  return true
end

local function parent_folder(rel_path)
  local last_slash = nil
  for i = #rel_path, 1, -1 do
    if string.sub(rel_path, i, i) == "/" then
      last_slash = i
      break
    end
  end
  if last_slash and last_slash > 1 then
    return string.sub(rel_path, 1, last_slash - 1)
  end
  return DATA_FOLDER
end

local function resolve_profile_path(path)
  if not is_safe_rel_path(path) then
    return nil, nil, "invalid profile path"
  end
  local prefix = DATA_FOLDER .. "/"
  local rel
  if string.sub(path, 1, #prefix) == prefix then
    rel = path
  else
    rel = DATA_FOLDER .. "/profiles/" .. path
  end
  return rel, parent_folder(rel), nil
end

local function migrate(data)
  if type(data) ~= "table" then
    return false
  end
  local v = data.version
  if v == nil then
    v = 1
    data.version = 1
  end
  if type(v) ~= "number" or v ~= v or v < 1 or v ~= math.floor(v) or v > CURRENT_VERSION then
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
    if type(nv) ~= "number" or nv ~= nv or nv ~= math.floor(nv) or nv <= v or nv > CURRENT_VERSION then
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
    self._dirty_at = Util.safe_num(self._adapter:now(), 0)
  end

  function store:is_dirty()
    return self._dirty == true
  end

  function store:last_error()
    return self._last_error
  end

  function store:decode(text)
    if type(text) ~= "string" or text == "" then
      return nil, "empty"
    end
    local data, err = Util.parse_lua_data(text)
    if not data or type(data) ~= "table" then
      return nil, "parse: " .. tostring(err or "expected table")
    end
    if not migrate(data) then
      return nil, "migration rejected"
    end
    return data, nil
  end

  function store:load()
    local raw = self._adapter:read_data_file(DATA_FILE)
    if type(raw) ~= "string" or raw == "" then
      self._last_error = "no saved file"
      return false, "no saved file"
    end
    local data, err = self:decode(raw)
    if not data then
      self._last_error = err
      self._adapter:log_warning("[SylvanasHealingSuite] Persistence load ignored: " .. tostring(err))
      return false, err
    end
    local ok, verr = Config.validate_and_merge(self._cfg, data)
    if not ok then
      self._last_error = verr
      self._adapter:log_warning("[SylvanasHealingSuite] Persistence schema rejected: " .. tostring(verr))
      return false, verr
    end
    self._cfg.version = CURRENT_VERSION
    self._last_error = nil
    return true
  end

  function store:encode()
    local snap = Util.deep_copy(self._cfg)
    snap.version = CURRENT_VERSION
    snap.manualControlOnly = true
    return "-- SylvanasHealingSuite user_settings (auto-generated)\nreturn " .. Util.serialize_lua(snap) .. "\n"
  end

  function store:save()
    local content = self:encode()
    local ok = self._adapter:write_data_file(DATA_FILE, content, DATA_FOLDER)
    if ok == true then
      self._dirty = false
      self._last_error = nil
      return true
    end
    self._last_error = "write_data_file failed"
    return false, self._last_error
  end

  function store:flush_now()
    return self:save()
  end

  --- Debounced flush (0.85s) guarded against backward clock jumps.
  function store:maybe_flush()
    if not self._dirty then
      return false
    end
    local now = Util.safe_num(self._adapter:now(), 0)
    if now >= self._dirty_at and (now - self._dirty_at) < SAVE_DEBOUNCE_SEC then
      return false
    end
    return self:save()
  end

  function store:try_flush()
    return self:maybe_flush()
  end

  function store:export_report(filename, content)
    if not is_safe_rel_path(filename) or string.find(filename, "/", 1, true) ~= nil then
      self._last_error = "invalid report filename"
      return false, self._last_error
    end
    if type(content) ~= "string" then
      self._last_error = "report content must be a string"
      return false, self._last_error
    end
    local folder = DATA_FOLDER .. "/reports"
    local rel = folder .. "/" .. filename
    local ok = self._adapter:write_data_file(rel, content, folder)
    if ok == true then
      self._last_error = nil
      return true
    end
    self._last_error = "write_data_file failed"
    return false, self._last_error
  end

  function store:export_profile_file(path, text)
    local rel, folder, perr = resolve_profile_path(path)
    if not rel then
      self._last_error = perr
      return false, perr
    end
    if type(text) ~= "string" or text == "" then
      self._last_error = "profile text must be a non-empty string"
      return false, self._last_error
    end
    local ok = self._adapter:write_data_file(rel, text, folder)
    if ok == true then
      self._last_error = nil
      return true
    end
    self._last_error = "write_data_file failed"
    return false, self._last_error
  end

  function store:import_profile_file(path)
    local rel, _folder, perr = resolve_profile_path(path)
    if not rel then
      self._last_error = perr
      return false, perr
    end
    local raw = self._adapter:read_data_file(rel)
    if type(raw) ~= "string" or raw == "" then
      self._last_error = "read_data_file failed"
      return false, self._last_error
    end
    local ok, err = Config.import_profile(self._cfg, raw)
    if not ok then
      self._last_error = err
      return false, err
    end
    self._last_error = nil
    return true
  end

  return store
end

return M
