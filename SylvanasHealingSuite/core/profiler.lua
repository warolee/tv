--[[ SylvanasHealingSuite — core/profiler.lua
     Lightweight bounded per-subsystem microsecond profiler backed by
     Util.RingBuffer (<= 32 buckets, default 256 samples per bucket). ]]

local Util = require("core/util")

local M = {}

local MAX_BUCKETS = 32
local DEFAULT_CAPACITY = 256

M.MAX_BUCKETS = MAX_BUCKETS
M.DEFAULT_CAPACITY = DEFAULT_CAPACITY

function M.new(adapter_or_opts, maybe_capacity)
  local adapter = nil
  local cap = DEFAULT_CAPACITY
  if type(adapter_or_opts) == "number" then
    cap = adapter_or_opts
  elseif type(adapter_or_opts) == "table" then
    if type(adapter_or_opts.now_us) == "function" then
      adapter = adapter_or_opts
      if type(maybe_capacity) == "number" then
        cap = maybe_capacity
      end
    else
      if type(adapter_or_opts.adapter) == "table" and type(adapter_or_opts.adapter.now_us) == "function" then
        adapter = adapter_or_opts.adapter
      end
      if type(adapter_or_opts.capacity) == "number" then
        cap = adapter_or_opts.capacity
      end
    end
  end
  cap = math.max(1, math.floor(Util.safe_num(cap, DEFAULT_CAPACITY)))

  local prof = {
    _adapter = adapter,
    _capacity = cap,
    _buckets = {},
    _bucket_count = 0,
  }

  local function clock_us()
    if prof._adapter ~= nil then
      local ok, t = pcall(prof._adapter.now_us, prof._adapter)
      if ok then
        local n = Util.safe_num(t, -1)
        if n >= 0 then
          return n
        end
      end
    end
    if type(os) == "table" and type(os.clock) == "function" then
      return os.clock() * 1e6
    end
    return 0
  end

  local function get_or_create_bucket(name)
    if type(name) ~= "string" or name == "" then
      return nil
    end
    local b = prof._buckets[name]
    if b ~= nil then
      return b
    end
    if prof._bucket_count >= MAX_BUCKETS then
      return nil
    end
    b = Util.new_ring_buffer(prof._capacity)
    prof._buckets[name] = b
    prof._bucket_count = prof._bucket_count + 1
    return b
  end

  --- Start a timing sample and return t0 in microseconds.
  function prof:begin_sample(_name)
    return clock_us()
  end

  --- Record an explicit duration in microseconds. Returns true if stored.
  function prof:record(name, elapsed_us)
    if type(elapsed_us) ~= "number" or elapsed_us ~= elapsed_us or elapsed_us == math.huge or elapsed_us == -math.huge then
      return false
    end
    local b = get_or_create_bucket(name)
    if b == nil then
      return false
    end
    if elapsed_us < 0 then
      elapsed_us = 0
    end
    b:push(elapsed_us)
    return true
  end

  --- Finish a timing sample started with begin_sample(), returning elapsed_us.
  function prof:end_sample(name, t0_us)
    local t1 = clock_us()
    local start = Util.safe_num(t0_us, t1)
    local elapsed = t1 - start
    if elapsed < 0 then
      elapsed = 0
    end
    self:record(name, elapsed)
    return elapsed
  end

  --- Return percentile summary `{ count, min, median, mean, p95, p99, max }` for `name`.
  function prof:summary(name)
    local b = self._buckets[name]
    if b == nil then
      return Util.percentiles({})
    end
    return Util.percentiles(b:to_array())
  end

  --- Return a table mapping every tracked bucket name to its percentile summary.
  function prof:all_summaries()
    local out = {}
    local names = Util.table_keys_sorted(self._buckets)
    for i = 1, #names do
      local n = names[i]
      out[n] = Util.percentiles(self._buckets[n]:to_array())
    end
    return out
  end

  function prof:bucket_names()
    return Util.table_keys_sorted(self._buckets)
  end

  function prof:bucket_count()
    return self._bucket_count
  end

  function prof:reset(name)
    if name ~= nil then
      local b = self._buckets[name]
      if b ~= nil then
        b:clear()
      end
      return
    end
    self._buckets = {}
    self._bucket_count = 0
  end

  return prof
end

return M
