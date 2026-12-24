--[[ SylvanasDPSSuite — tests/run_tests.lua
     Unified test + benchmark runner (run from SylvanasDPSSuite/). ]]

package.path = "./?.lua;./?/init.lua;" .. package.path

local T = require("tests/test_framework")
require("tests/test_core_and_engines")
require("tests/test_assassination")
require("tests/test_replay_and_telemetry")
require("tests/test_audit_regressions")
require("tests/test_phase2_integration")

local sum = T.summary()
local bench = require("tests/benchmark").run()

-- Assert sub-millisecond performance target & bounded steady-state retention in Lua 5.4
assert(bench.st.avg_us < 1000, "ST eval exceeded 1000us budget")
assert(bench.aoe.avg_us < 2000, "8-target AoE eval exceeded 2000us budget")
assert(bench.st.mem_retained_kb < 256, "ST retained memory exceeded 256KB steady-state bound")
assert(bench.aoe.mem_retained_kb < 256, "AoE retained memory exceeded 256KB steady-state bound")

if sum.failed > 0 then
  os.exit(1)
end
