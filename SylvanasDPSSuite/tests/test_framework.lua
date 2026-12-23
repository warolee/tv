--[[ SylvanasDPSSuite — tests/test_framework.lua
     Zero-dependency deterministic Lua 5.4 unit/integration test runner. ]]

local M = {}

local total = 0
local passed = 0
local failed = 0
local current_suite = ""

function M.suite(name, fn)
  current_suite = name
  io.write(string.format("\n[%s]\n", name))
  fn(M)
end

function M.test(name, fn)
  total = total + 1
  local ok, err = xpcall(fn, debug.traceback)
  if ok then
    passed = passed + 1
    io.write(string.format("  PASS  %s\n", name))
  else
    failed = failed + 1
    io.write(string.format("  FAIL  %s\n        %s\n", name, tostring(err)))
  end
end

function M.ok(cond, msg)
  if not cond then
    error(msg or "expected truthy value", 2)
  end
end

function M.eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format("%s (expected %s, got %s)", msg or "equality failed", tostring(expected), tostring(actual)), 2)
  end
end

function M.neq(actual, unexpected, msg)
  if actual == unexpected then
    error(string.format("%s (unexpected %s)", msg or "inequality failed", tostring(actual)), 2)
  end
end

function M.gt(a, b, msg)
  if not (a > b) then
    error(string.format("%s (expected %s > %s)", msg or "gt failed", tostring(a), tostring(b)), 2)
  end
end

function M.ge(a, b, msg)
  if not (a >= b) then
    error(string.format("%s (expected %s >= %s)", msg or "ge failed", tostring(a), tostring(b)), 2)
  end
end

function M.lt(a, b, msg)
  if not (a < b) then
    error(string.format("%s (expected %s < %s)", msg or "lt failed", tostring(a), tostring(b)), 2)
  end
end

function M.contains(str, sub, msg)
  if type(str) ~= "string" or not str:find(sub, 1, true) then
    error(string.format("%s (expected %q to contain %q)", msg or "contains failed", tostring(str), tostring(sub)), 2)
  end
end

function M.summary()
  io.write(string.format("\nSummary: %d/%d passed, %d failed\n", passed, total, failed))
  return { total = total, passed = passed, failed = failed }
end

return M
