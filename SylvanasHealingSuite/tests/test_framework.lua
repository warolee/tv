--[[ SylvanasHealingSuite — tests/test_framework.lua
     Zero-dependency deterministic unit/integration test runner.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local M = {}

local total = 0
local passed = 0
local failed = 0
local current_suite = ""

local function err_handler(e)
  if type(debug) == "table" and type(debug.traceback) == "function" then
    return debug.traceback(tostring(e), 2)
  end
  return tostring(e)
end

function M.reset()
  total = 0
  passed = 0
  failed = 0
  current_suite = ""
end

function M.describe(name, fn)
  current_suite = tostring(name)
  io.write(string.format("\n[%s]\n", current_suite))
  fn(M)
end

function M.it(name, fn)
  total = total + 1
  local ok, err = xpcall(fn, err_handler)
  if ok then
    passed = passed + 1
    io.write(string.format("  PASS  %s\n", tostring(name)))
  else
    failed = failed + 1
    io.write(string.format("  FAIL  %s\n        %s\n", tostring(name), tostring(err)))
  end
end

function M.assert_eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format(
      "%s (expected %s, got %s)",
      msg or "assert_eq failed",
      tostring(expected),
      tostring(actual)
    ), 2)
  end
end

function M.assert_near(actual, expected, tol, msg)
  local tolerance = tol or 1e-6
  if type(actual) ~= "number" or type(expected) ~= "number"
      or actual ~= actual or expected ~= expected
      or math.abs(actual - expected) > tolerance then
    error(string.format(
      "%s (expected %s +/- %s, got %s)",
      msg or "assert_near failed",
      tostring(expected),
      tostring(tolerance),
      tostring(actual)
    ), 2)
  end
end

function M.assert_true(val, msg)
  if val ~= true then
    error(string.format(
      "%s (expected true, got %s)",
      msg or "assert_true failed",
      tostring(val)
    ), 2)
  end
end

function M.assert_false(val, msg)
  if val ~= false then
    error(string.format(
      "%s (expected false, got %s)",
      msg or "assert_false failed",
      tostring(val)
    ), 2)
  end
end

function M.assert_nil(val, msg)
  if val ~= nil then
    error(string.format(
      "%s (expected nil, got %s)",
      msg or "assert_nil failed",
      tostring(val)
    ), 2)
  end
end

function M.assert_not_nil(val, msg)
  if val == nil then
    error(msg or "assert_not_nil failed (got nil)", 2)
  end
end

function M.assert_error(fn, substr, msg)
  if type(fn) ~= "function" then
    error("assert_error expects a function", 2)
  end
  local ok, err = pcall(fn)
  if ok then
    error(msg or "assert_error expected an error, but function succeeded", 2)
  end
  if substr ~= nil then
    local es = tostring(err)
    if not string.find(es, tostring(substr), 1, true) then
      error(string.format(
        "%s (error %q did not contain %q)",
        msg or "assert_error substring mismatch",
        es,
        tostring(substr)
      ), 2)
    end
  end
  return err
end

function M.summary()
  io.write(string.format("\nSummary: %d/%d passed, %d failed\n", passed, total, failed))
  return { total = total, passed = passed, failed = failed }
end

return M
