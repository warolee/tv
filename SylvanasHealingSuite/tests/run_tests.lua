--[[ SylvanasHealingSuite — tests/run_tests.lua
     Top-level deterministic test runner executing all 9 test modules.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4.
     Usage:
       lua5.4 tests/run_tests.lua
       luajit tests/run_tests.lua
       lua5.4 tests/run_tests.lua --bench   (also runs tests/benchmark.lua) ]]

package.path = "./?.lua;./tests/?.lua;" .. package.path

local T = require("tests/test_framework")
T.reset()

local modules = {
  "tests/test_core_api",
  "tests/test_healing_engine",
  "tests/test_mistweaver",
  "tests/test_profiles",
  "tests/test_drawing",
  "tests/test_ui_telemetry_replay",
  "tests/test_adversarial_audit",
  "tests/test_phase2_audit",
  "tests/test_phase2_scenarios",
  "tests/test_v030_execution",
  "tests/test_v030_encounter_intel",
  "tests/test_v030_visualization",
}

local run_bench = false
if type(arg) == "table" then
  for i = 1, #arg do
    if arg[i] == "--bench" then
      run_bench = true
    end
  end
end

local runtime_label = (type(jit) == "table" and jit.version) or tostring(_VERSION or "Lua")
io.write(string.format("=== SylvanasHealingSuite Test Suite (%s) ===\n", runtime_label))

for i = 1, #modules do
  local mod = require(modules[i])
  mod.run()
end

local summary = T.summary()

if run_bench then
  io.write("\n")
  local Bench = require("tests/benchmark")
  Bench.run()
end

if summary.failed > 0 then
  os.exit(1)
end
os.exit(0)
