--[[ SylvanasHealingSuite — core/util.lua
     Fault boundaries, throttled error logging, safe math, single-pcall method
     dispatch, deterministic pure-data Lua serialization/parsing (zero code
     execution), RFC 8259 JSON encoding, RFC 4180 CSV escaping, HTML escaping,
     bounded ring buffers, and percentile statistics.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local M = {}

local LAST_ERROR_AT = {}
local LAST_ERROR_COUNT = 0
local MAX_ERROR_LABELS = 256
local DEFAULT_THROTTLE_SEC = 2.0

local LUA_KEYWORDS = {
  ["and"] = true, ["break"] = true, ["do"] = true, ["else"] = true,
  ["elseif"] = true, ["end"] = true, ["false"] = true, ["for"] = true,
  ["function"] = true, ["goto"] = true, ["if"] = true, ["in"] = true,
  ["local"] = true, ["nil"] = true, ["not"] = true, ["or"] = true,
  ["repeat"] = true, ["return"] = true, ["then"] = true, ["true"] = true,
  ["until"] = true, ["while"] = true,
}

local JSON_ARRAY_MT = { _is_json_array = true }

--- Tag a table (especially an empty one) so encode_json emits `[]` instead of `{}`.
function M.json_array(t)
  t = t or {}
  return setmetatable(t, JSON_ARRAY_MT)
end

local function default_clock()
  if type(os) == "table" and type(os.clock) == "function" then
    return os.clock()
  end
  return 0
end

local function record_throttle(label, t)
  if LAST_ERROR_AT[label] == nil then
    if LAST_ERROR_COUNT >= MAX_ERROR_LABELS then
      LAST_ERROR_AT = {}
      LAST_ERROR_COUNT = 0
    end
    LAST_ERROR_COUNT = LAST_ERROR_COUNT + 1
  end
  LAST_ERROR_AT[label] = t
end

--- Log an error with per-label throttling (capped at 256 labels).
--- Backward clock jumps reset the throttle gate so errors are not suppressed.
--- Returns true if the error was emitted, false if throttled.
function M.throttle_error(label, err, ctx)
  local key = tostring(label)
  local now_fn = (ctx and ctx.now) or default_clock
  local t = M.safe_num(now_fn(), 0)
  local throttle = M.safe_num(ctx and ctx.throttle, DEFAULT_THROTTLE_SEC)
  if throttle < 0 then
    throttle = 0
  end
  local last = LAST_ERROR_AT[key]
  local should_log = (last == nil) or (t < last) or ((t - last) >= throttle)
  if should_log then
    record_throttle(key, t)
    local msg = string.format("[SylvanasHealingSuite] %s failed: %s", key, tostring(err))
    if ctx and type(ctx.warn) == "function" then
      pcall(ctx.warn, msg)
    end
  end
  if ctx and type(ctx.on_error) == "function" then
    pcall(ctx.on_error, label, err)
  end
  return should_log
end

--- Safe call with throttled error logging via optional logger callback.
function M.safe_call(label, fn, ctx)
  if type(fn) ~= "function" then
    return nil
  end
  local ok, res = pcall(fn)
  if ok then
    return res
  end
  M.throttle_error(label, res, ctx)
  return nil
end

--- Boolean-returning safe wrapper for tick/render callbacks.
function M.try(label, fn, ctx)
  if type(fn) ~= "function" then
    return false, "not a function"
  end
  local ok, res = pcall(fn)
  if ok then
    return true, res
  end
  M.throttle_error(label, res, ctx)
  return false, res
end

function M.reset_error_throttle()
  LAST_ERROR_AT = {}
  LAST_ERROR_COUNT = 0
end

function M.clamp(x, lo, hi)
  if type(x) ~= "number" or x ~= x then
    return lo
  end
  if x < lo then return lo end
  if x > hi then return hi end
  return x
end

local NO_METHOD = {}

local function call_method0(obj, method_name)
  local fn = obj[method_name]
  if type(fn) ~= "function" then
    return NO_METHOD
  end
  return fn(obj)
end

local function call_method1(obj, method_name, arg1)
  local fn = obj[method_name]
  if type(fn) ~= "function" then
    return NO_METHOD
  end
  return fn(obj, arg1)
end

--- Return `v` if it is a finite number (not NaN or +/-inf), else `fallback` (default 0).
function M.safe_num(v, fallback)
  if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
    return v
  end
  if fallback == nil then
    return 0
  end
  return fallback
end

--- Safely invoke `obj[method_name](obj)` with zero closure allocation and a single pcall.
--- Preserves `false` and `nil` return values on success (no ternary trap).
function M.safe_method(obj, method_name, fallback)
  if obj == nil then
    return fallback
  end
  local ot = type(obj)
  if ot ~= "table" and ot ~= "userdata" and ot ~= "cdata" then
    return fallback
  end
  local ok, res = pcall(call_method0, obj, method_name)
  if ok and res ~= NO_METHOD then
    return res
  end
  return fallback
end

--- Safely invoke `obj[method_name](obj, arg1)` with zero closure allocation and a single pcall.
--- Preserves `false` and `nil` return values on success (no ternary trap).
function M.safe_method1(obj, method_name, arg1, fallback)
  if obj == nil then
    return fallback
  end
  local ot = type(obj)
  if ot ~= "table" and ot ~= "userdata" and ot ~= "cdata" then
    return fallback
  end
  local ok, res = pcall(call_method1, obj, method_name, arg1)
  if ok and res ~= NO_METHOD then
    return res
  end
  return fallback
end

--- Round a finite number to `decimals` places; returns 0 on NaN / +/-inf / non-number.
function M.round(x, decimals)
  if type(x) ~= "number" or x ~= x or x == math.huge or x == -math.huge then
    return 0
  end
  if not decimals or decimals <= 0 then
    if x >= 0 then
      return math.floor(x + 0.5)
    end
    return math.ceil(x - 0.5)
  end
  local p = 10 ^ decimals
  if x >= 0 then
    return math.floor(x * p + 0.5) / p
  end
  return math.ceil(x * p - 0.5) / p
end

--- Shallow-copy a table (non-tables returned as-is).
function M.shallow_copy(t)
  if type(t) ~= "table" then
    return t
  end
  local r = {}
  for k, v in pairs(t) do
    r[k] = v
  end
  if getmetatable(t) == JSON_ARRAY_MT then
    setmetatable(r, JSON_ARRAY_MT)
  end
  return r
end

--- Deep-copy a table while preserving cycles and the private JSON_ARRAY_MT tag.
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
  if getmetatable(v) == JSON_ARRAY_MT then
    setmetatable(r, JSON_ARRAY_MT)
  end
  return r
end

function M.is_array(t)
  if type(t) ~= "table" then
    return false
  end
  local mt = getmetatable(t)
  if mt == JSON_ARRAY_MT then
    return true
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

--- Return table keys sorted deterministically by tostring(k).
function M.table_keys_sorted(t)
  local keys = {}
  if type(t) ~= "table" then
    return keys
  end
  for k in pairs(t) do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  return keys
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

--- Cross-version (Lua 5.1 / LuaJIT / Lua 5.4) deterministic string literal escaper.
local function lua_quote(s)
  local out = { '"' }
  for i = 1, #s do
    local b = string.byte(s, i)
    if b == 92 then out[#out + 1] = "\\\\"
    elseif b == 34 then out[#out + 1] = '\\"'
    elseif b == 10 then out[#out + 1] = "\\n"
    elseif b == 13 then out[#out + 1] = "\\r"
    elseif b == 9 then out[#out + 1] = "\\t"
    elseif b < 32 or b >= 127 then
      out[#out + 1] = string.format("\\%03d", b)
    else
      out[#out + 1] = string.char(b)
    end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

--- Deterministic Lua table serializer (text-only, Lua 5.1/5.4 safe, keyword-safe).
function M.serialize_lua(v, depth)
  depth = depth or 0
  if depth > 24 then
    return "{}"
  end
  local tv = type(v)
  if tv == "nil" then return "nil" end
  if tv == "boolean" then
    if v then return "true" else return "false" end
  end
  if tv == "number" then return M.fmt_num(v) end
  if tv == "string" then return lua_quote(v) end
  if tv ~= "table" then return "nil" end
  if M.is_array(v) and #v > 0 then
    local parts = {}
    for i = 1, #v do
      parts[i] = M.serialize_lua(v[i], depth + 1)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  local keys = M.table_keys_sorted(v)
  local parts = {}
  for i = 1, #keys do
    local k = keys[i]
    local val = v[k]
    if val ~= nil then
      local ks
      if type(k) == "string" and string.match(k, "^[%a_][%w_]*$") and not LUA_KEYWORDS[k] then
        ks = k .. "="
      else
        ks = "[" .. M.serialize_lua(k, depth + 1) .. "]="
      end
      parts[#parts + 1] = ks .. M.serialize_lua(val, depth + 1)
    end
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

--- Pure-Lua data-only parser for serialized Lua tables (ZERO code execution,
--- immune to loops/string-metatable DoS, identical across Lua 5.1/LuaJIT/5.4).
function M.parse_lua_data(text, opts)
  if type(text) ~= "string" or text == "" or string.sub(text, 1, 1) == "\27" then
    return nil, "empty or binary input"
  end
  local max_len = (opts and opts.max_bytes) or 262144
  if #text > max_len then
    return nil, "input exceeds max size"
  end
  local max_depth = (opts and opts.max_depth) or 32
  local max_entries = (opts and opts.max_entries) or 16384
  local entry_count = 0
  local pos = 1
  local n = #text

  local function skip_ws()
    while pos <= n do
      local ch = string.sub(text, pos, pos)
      if ch == " " or ch == "\t" or ch == "\n" or ch == "\r" then
        pos = pos + 1
      elseif string.sub(text, pos, pos + 1) == "--" then
        pos = pos + 2
        while pos <= n and string.sub(text, pos, pos) ~= "\n" do
          pos = pos + 1
        end
      else
        break
      end
    end
  end

  local parse_value

  local function parse_string()
    local q = string.sub(text, pos, pos)
    pos = pos + 1
    local buf = {}
    while pos <= n do
      local ch = string.sub(text, pos, pos)
      if ch == q then
        pos = pos + 1
        return table.concat(buf)
      elseif ch == "\\" then
        pos = pos + 1
        if pos > n then return nil, "unterminated escape" end
        local esc = string.sub(text, pos, pos)
        if esc == "n" then buf[#buf + 1] = "\n"; pos = pos + 1
        elseif esc == "r" then buf[#buf + 1] = "\r"; pos = pos + 1
        elseif esc == "t" then buf[#buf + 1] = "\t"; pos = pos + 1
        elseif esc == "\\" then buf[#buf + 1] = "\\"; pos = pos + 1
        elseif esc == '"' then buf[#buf + 1] = '"'; pos = pos + 1
        elseif esc == "'" then buf[#buf + 1] = "'"; pos = pos + 1
        elseif esc == "b" then buf[#buf + 1] = "\b"; pos = pos + 1
        elseif esc == "f" then buf[#buf + 1] = "\f"; pos = pos + 1
        elseif esc == "\n" then buf[#buf + 1] = "\n"; pos = pos + 1
        elseif string.match(esc, "%d") then
          local digits = string.match(text, "^%d%d?%d?", pos)
          local code = tonumber(digits)
          if not code or code > 255 then return nil, "invalid decimal escape" end
          buf[#buf + 1] = string.char(code)
          pos = pos + #digits
        else
          return nil, "unsupported escape \\" .. esc
        end
      elseif ch == "\n" or ch == "\r" then
        return nil, "unescaped newline in string"
      else
        buf[#buf + 1] = ch
        pos = pos + 1
      end
    end
    return nil, "unterminated string"
  end

  local function parse_number()
    local s, e = string.find(text, "^[%+%-]?%d*%.?%d+[eE][%+%-]?%d+", pos)
    if not s then
      s, e = string.find(text, "^[%+%-]?%d+%.?%d*", pos)
    end
    if not s then
      s, e = string.find(text, "^[%+%-]?%.%d+", pos)
    end
    if not s then
      return nil, "invalid number at " .. pos
    end
    local num = tonumber(string.sub(text, s, e))
    if not num or num ~= num or num == math.huge or num == -math.huge then
      return nil, "non-finite number at " .. pos
    end
    pos = e + 1
    return num
  end

  local function parse_table(depth)
    if depth > max_depth then
      return nil, "nesting depth exceeded"
    end
    pos = pos + 1 -- skip '{'
    local tbl = {}
    local array_idx = 1
    skip_ws()
    if pos <= n and string.sub(text, pos, pos) == "}" then
      pos = pos + 1
      return tbl
    end
    while pos <= n do
      skip_ws()
      if string.sub(text, pos, pos) == "}" then
        pos = pos + 1
        return tbl
      end
      entry_count = entry_count + 1
      if entry_count > max_entries then
        return nil, "table entry limit exceeded"
      end
      local ch = string.sub(text, pos, pos)
      if ch == "[" then
        pos = pos + 1
        skip_ws()
        local k, kerr = parse_value(depth + 1)
        if kerr then return nil, kerr end
        if k == nil then return nil, "nil table key at " .. pos end
        skip_ws()
        if string.sub(text, pos, pos) ~= "]" then
          return nil, "expected ']' at " .. pos
        end
        pos = pos + 1
        skip_ws()
        if string.sub(text, pos, pos) ~= "=" then
          return nil, "expected '=' after key at " .. pos
        end
        pos = pos + 1
        skip_ws()
        local val, verr = parse_value(depth + 1)
        if verr then return nil, verr end
        tbl[k] = val
      else
        local s, e = string.find(text, "^[%a_][%w_]*", pos)
        local is_named = false
        if s then
          local ident = string.sub(text, s, e)
          if not LUA_KEYWORDS[ident] then
            local save = pos
            pos = e + 1
            skip_ws()
            if string.sub(text, pos, pos) == "=" and string.sub(text, pos, pos + 1) ~= "==" then
              is_named = true
              pos = pos + 1
              skip_ws()
              local val, verr = parse_value(depth + 1)
              if verr then return nil, verr end
              tbl[ident] = val
            else
              pos = save
            end
          end
        end
        if not is_named then
          local val, verr = parse_value(depth + 1)
          if verr then return nil, verr end
          tbl[array_idx] = val
          array_idx = array_idx + 1
        end
      end
      skip_ws()
      local sep = string.sub(text, pos, pos)
      if sep == "," or sep == ";" then
        pos = pos + 1
      elseif sep == "}" then
        pos = pos + 1
        return tbl
      else
        return nil, "expected ',' or '}' at " .. pos
      end
    end
    return nil, "unterminated table"
  end

  parse_value = function(depth)
    skip_ws()
    if pos > n then
      return nil, "unexpected end of input"
    end
    local ch = string.sub(text, pos, pos)
    if ch == "{" then
      return parse_table(depth)
    elseif ch == '"' or ch == "'" then
      return parse_string()
    elseif string.match(ch, "[%d%.%+%-]") then
      return parse_number()
    elseif string.sub(text, pos, pos + 3) == "true" and not string.match(string.sub(text, pos + 4, pos + 4), "[%w_]") then
      pos = pos + 4
      return true
    elseif string.sub(text, pos, pos + 4) == "false" and not string.match(string.sub(text, pos + 5, pos + 5), "[%w_]") then
      pos = pos + 5
      return false
    elseif string.sub(text, pos, pos + 2) == "nil" and not string.match(string.sub(text, pos + 3, pos + 3), "[%w_]") then
      pos = pos + 3
      return nil
    end
    return nil, "unexpected token at position " .. pos
  end

  skip_ws()
  if string.sub(text, pos, pos + 5) == "return" and not string.match(string.sub(text, pos + 6, pos + 6), "[%w_]") then
    pos = pos + 6
    skip_ws()
  end
  local val, err = parse_value(0)
  if err then
    return nil, err
  end
  skip_ws()
  if string.sub(text, pos, pos) == ";" then
    pos = pos + 1
    skip_ws()
  end
  if pos <= n then
    return nil, "trailing characters at position " .. pos
  end
  return val, nil
end

--- RFC 8259 JSON string escaper (escapes all ASCII control chars U+0000..U+001F).
--- Uses a byte loop rather than a Lua pattern containing null bytes (Lua 5.1/LuaJIT safe).
local function json_escape(s)
  local str = tostring(s)
  local out = {}
  for i = 1, #str do
    local b = string.byte(str, i)
    if b == 92 then out[#out + 1] = "\\\\"
    elseif b == 34 then out[#out + 1] = '\\"'
    elseif b == 8 then out[#out + 1] = "\\b"
    elseif b == 12 then out[#out + 1] = "\\f"
    elseif b == 10 then out[#out + 1] = "\\n"
    elseif b == 13 then out[#out + 1] = "\\r"
    elseif b == 9 then out[#out + 1] = "\\t"
    elseif b < 32 then out[#out + 1] = string.format("\\u%04x", b)
    else out[#out + 1] = string.char(b)
    end
  end
  return table.concat(out)
end

function M.encode_json(v, depth)
  depth = depth or 0
  if depth > 24 then return "null" end
  local tv = type(v)
  if tv == "nil" then return "null" end
  if tv == "boolean" then
    if v then return "true" else return "false" end
  end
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
  local keys = M.table_keys_sorted(v)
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

--- RFC 4180 CSV field escaper.
function M.csv_escape(v)
  local s
  if v == nil then
    s = ""
  else
    s = tostring(v)
  end
  if string.find(s, '[,"\n\r]') then
    return '"' .. string.gsub(s, '"', '""') .. '"'
  end
  return s
end

--- HTML text/attribute escaper for safe report generation.
function M.html_escape(v)
  local s
  if v == nil then
    s = ""
  else
    s = tostring(v)
  end
  s = string.gsub(s, "&", "&amp;")
  s = string.gsub(s, "<", "&lt;")
  s = string.gsub(s, ">", "&gt;")
  s = string.gsub(s, '"', "&quot;")
  s = string.gsub(s, "'", "&#39;")
  return s
end

--- Bounded ring buffer to avoid unbounded allocations in long fights.
function M.new_ring_buffer(capacity)
  local cap = math.max(1, math.floor(M.safe_num(capacity, 128)))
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

  function buf:capacity()
    return self._cap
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

  --- O(1) zero-allocation chronological element access (1 = oldest, count = newest).
  function buf:at(idx)
    local cnt = self._count
    if idx < 1 or idx > cnt then
      return nil
    end
    if cnt < self._cap then
      return self._items[idx]
    end
    local pos = self._head + idx
    if pos > self._cap then
      pos = pos - self._cap
    end
    return self._items[pos]
  end

  --- Advance head and return existing slot table (if any) so callers can reuse records.
  function buf:advance_slot()
    self._head = (self._head % self._cap) + 1
    if self._count < self._cap then
      self._count = self._count + 1
    end
    return self._head, self._items[self._head]
  end

  function buf:set_slot(pos, item)
    self._items[pos] = item
  end

  function buf:latest()
    if self._count == 0 then return nil end
    return self._items[self._head]
  end

  return buf
end

M.RingBuffer = setmetatable({
  new = M.new_ring_buffer,
}, {
  __call = function(_, capacity)
    return M.new_ring_buffer(capacity)
  end,
})

local function percentile_at(sorted, n, p)
  if n == 1 then
    return sorted[1]
  end
  local pos = 1 + p * (n - 1)
  local lo = math.floor(pos)
  local hi = math.ceil(pos)
  if lo == hi then
    return sorted[lo]
  end
  local frac = pos - lo
  return sorted[lo] + (sorted[hi] - sorted[lo]) * frac
end

--- Compute summary statistics over numeric samples without mutating caller input.
--- Filters non-finite entries; returns zeros when empty.
function M.percentiles(samples)
  local clean = {}
  local sum = 0
  if type(samples) == "table" then
    for i = 1, #samples do
      local v = samples[i]
      if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
        clean[#clean + 1] = v
        sum = sum + v
      end
    end
  end
  local n = #clean
  if n == 0 then
    return {
      count = 0,
      min = 0,
      median = 0,
      mean = 0,
      p95 = 0,
      p99 = 0,
      max = 0,
    }
  end
  table.sort(clean)
  return {
    count = n,
    min = clean[1],
    median = percentile_at(clean, n, 0.50),
    mean = sum / n,
    p95 = percentile_at(clean, n, 0.95),
    p99 = percentile_at(clean, n, 0.99),
    max = clean[n],
  }
end

return M
