--[[ SylvanasDPSSuite — core/util.lua
     Fault boundaries, throttled error logging, safe math, serialization,
     and bounded ring-buffer utilities. Zero Sylvanas global assumptions. ]]

local M = {}

local LAST_ERROR_AT = {}
local DEFAULT_THROTTLE_SEC = 2.0

local function default_clock()
  if type(os) == "table" and type(os.clock) == "function" then
    return os.clock()
  end
  return 0
end

--- Safe call with throttled error logging via optional logger callback.
---@param label string
---@param fn function
---@param ctx? table { throttle?: number, now?: fun():number, warn?: fun(msg:string), on_error?: fun(label:string, err:any) }
---@return any|nil
function M.safe_call(label, fn, ctx)
  if type(fn) ~= "function" then
    return nil
  end
  local ok, res = pcall(fn)
  if ok then
    return res
  end
  local now_fn = (ctx and ctx.now) or default_clock
  local t = now_fn()
  local throttle = (ctx and ctx.throttle) or DEFAULT_THROTTLE_SEC
  local last = LAST_ERROR_AT[label] or -1e9
  if t - last >= throttle then
    LAST_ERROR_AT[label] = t
    local msg = string.format("[SylvanasDPSSuite] %s failed: %s", tostring(label), tostring(res))
    if ctx and type(ctx.warn) == "function" then
      pcall(ctx.warn, msg)
    end
  end
  if ctx and type(ctx.on_error) == "function" then
    pcall(ctx.on_error, label, res)
  end
  return nil
end

--- Boolean-returning safe wrapper for tick/render callbacks.
---@param label string
---@param fn function
---@param ctx? table
---@return boolean ok, any err_or_res
function M.try(label, fn, ctx)
  if type(fn) ~= "function" then
    return false, "not a function"
  end
  local ok, res = pcall(fn)
  if ok then
    return true, res
  end
  local now_fn = (ctx and ctx.now) or default_clock
  local t = now_fn()
  local throttle = (ctx and ctx.throttle) or DEFAULT_THROTTLE_SEC
  local last = LAST_ERROR_AT[label] or -1e9
  if t - last >= throttle then
    LAST_ERROR_AT[label] = t
    local msg = string.format("[SylvanasDPSSuite] %s failed: %s", tostring(label), tostring(res))
    if ctx and type(ctx.warn) == "function" then
      pcall(ctx.warn, msg)
    end
  end
  if ctx and type(ctx.on_error) == "function" then
    pcall(ctx.on_error, label, res)
  end
  return false, res
end

function M.reset_error_throttle()
  LAST_ERROR_AT = {}
end

function M.clamp(x, lo, hi)
  if type(x) ~= "number" or x ~= x then
    return lo
  end
  if x < lo then return lo end
  if x > hi then return hi end
  return x
end

function M.round(x, decimals)
  if type(x) ~= "number" or x ~= x then
    return 0
  end
  if not decimals or decimals <= 0 then
    return math.floor(x + 0.5)
  end
  local p = 10 ^ decimals
  return math.floor(x * p + 0.5) / p
end

function M.deep_copy(v, seen)
  if type(v) ~= "table" then
    return v
  end
  seen = seen or {}
  if seen[v] then
    return seen[v]
  end
  local r = {}
  seen[v] = r
  for k, val in pairs(v) do
    r[M.deep_copy(k, seen)] = M.deep_copy(val, seen)
  end
  return r
end

function M.is_array(t)
  if type(t) ~= "table" then
    return false
  end
  local n = #t
  if n == 0 then
    return false
  end
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or k > n or k ~= math.floor(k) then
      return false
    end
  end
  return true
end

function M.deep_merge(dst, src)
  if type(dst) ~= "table" or type(src) ~= "table" then
    return dst
  end
  for k, val in pairs(src) do
    if type(val) == "table" and type(dst[k]) == "table" and not M.is_array(val) and not M.is_array(dst[k]) then
      M.deep_merge(dst[k], val)
    else
      dst[k] = M.deep_copy(val)
    end
  end
  return dst
end

function M.fmt_num(n)
  if type(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then
    return "0"
  end
  if n == math.floor(n) and math.abs(n) < 1e14 then
    return string.format("%d", math.floor(n))
  end
  local short = string.format("%.14g", n)
  if tonumber(short) == n then
    return short
  end
  return string.format("%.17g", n)
end

--- Deterministic Lua table serializer (text-only round-trip).
function M.serialize_lua(v, depth)
  depth = depth or 0
  if depth > 24 then
    return "{}"
  end
  local tv = type(v)
  if tv == "nil" then return "nil" end
  if tv == "boolean" then return v and "true" or "false" end
  if tv == "number" then return M.fmt_num(v) end
  if tv == "string" then return string.format("%q", v) end
  if tv ~= "table" then return "nil" end
  if M.is_array(v) then
    local parts = {}
    for i = 1, #v do
      parts[i] = M.serialize_lua(v[i], depth + 1)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  local keys = {}
  for k in pairs(v) do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local parts = {}
  for i = 1, #keys do
    local k = keys[i]
    local val = v[k]
    if val ~= nil then
      local ks
      if type(k) == "string" and k:match("^[%a_][%w_]*$") then
        ks = k .. "="
      else
        ks = "[" .. M.serialize_lua(k, depth + 1) .. "]="
      end
      parts[#parts + 1] = ks .. M.serialize_lua(val, depth + 1)
    end
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

--- Minimal JSON encoder (handles strings, numbers, booleans, arrays, objects).
local function json_escape(s)
  return s
    :gsub("\\", "\\\\")
    :gsub('"', '\\"')
    :gsub("\b", "\\b")
    :gsub("\f", "\\f")
    :gsub("\n", "\\n")
    :gsub("\r", "\\r")
    :gsub("\t", "\\t")
end

function M.encode_json(v, depth)
  depth = depth or 0
  if depth > 24 then return "null" end
  local tv = type(v)
  if tv == "nil" then return "null" end
  if tv == "boolean" then return v and "true" or "false" end
  if tv == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "0" end
    return M.fmt_num(v)
  end
  if tv == "string" then
    return '"' .. json_escape(v) .. '"'
  end
  if tv ~= "table" then
    return "null"
  end
  if M.is_array(v) then
    local parts = {}
    for i = 1, #v do
      parts[i] = M.encode_json(v[i], depth + 1)
    end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  local keys = {}
  for k in pairs(v) do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local parts = {}
  for i = 1, #keys do
    local k = keys[i]
    local val = v[k]
    if val ~= nil then
      parts[#parts + 1] = '"' .. json_escape(tostring(k)) .. '":' .. M.encode_json(val, depth + 1)
    end
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

--- Bounded ring buffer to avoid unbounded allocations in long fights.
---@param capacity integer
function M.new_ring_buffer(capacity)
  local cap = math.max(1, capacity or 128)
  local buf = { _cap = cap, _head = 0, _count = 0, _items = {} }

  function buf:push(item)
    self._head = (self._head % self._cap) + 1
    self._items[self._head] = item
    if self._count < self._cap then
      self._count = self._count + 1
    end
  end

  function buf:count()
    return self._count
  end

  function buf:clear()
    self._head = 0
    self._count = 0
    self._items = {}
  end

  --- Returns items in chronological order (oldest -> newest).
  function buf:to_array()
    local out = {}
    if self._count == 0 then
      return out
    end
    if self._count < self._cap then
      for i = 1, self._count do
        out[i] = self._items[i]
      end
      return out
    end
    local idx = 0
    for i = self._head + 1, self._cap do
      idx = idx + 1
      out[idx] = self._items[i]
    end
    for i = 1, self._head do
      idx = idx + 1
      out[idx] = self._items[i]
    end
    return out
  end

  function buf:latest()
    if self._count == 0 then return nil end
    return self._items[self._head]
  end

  return buf
end

return M
