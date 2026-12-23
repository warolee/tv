--[[ SylvanasDPSSuite — tests/run_tests.lua
     Unified test + benchmark runner (run from SylvanasDPSSuite/). ]]

package.path = "./?.lua;./?/init.lua;" .. package.path

local T = require("tests/test_framework")
require("tests/test_core_and_engines")
require("tests/test_assassination")
require("tests/test_replay_and_telemetry")

local sum = T.summary()
local bench = require("tests/benchmark").run()

-- Assert sub-millisecond performance target in Lua 5.4
assert(bench.st.avg_us < 1000, "ST eval exceeded 1000us budget")
assert(bench.aoe.avg_us < 2000, "8-target AoE eval exceeded 2000us budget")

if sum.failed > 0 then
  os.exit(1)
end
