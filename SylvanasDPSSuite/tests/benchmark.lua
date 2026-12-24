--[[ SylvanasDPSSuite — tests/benchmark.lua
     Measures real runtime evaluation latency and memory allocation across
     10,000 ticks in Single-Target and 8-Target AoE scenarios. ]]

local MockAdapter    = require("tests/mock_adapter")
local RuntimeManager = require("core/runtime_manager")

local M = {}

local function bench_scenario(label, n_enemies, ticks)
  local player = MockAdapter.make_unit({
    is_player = true, in_combat = true,
    powers = { [3] = 65, [4] = 4 }, max_powers = { [3] = 100, [4] = 7 },
    buffs = {
      { buff_id = 32645, expire_time = 104, duration = 6, count = 1 },
      { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
    },
  })
  local objs = { player }
  for i = 1, n_enemies do
    objs[#objs + 1] = MockAdapter.make_unit({
      name = "Enemy" .. i, hostile = true, is_boss = (i == 1),
      pos = { x = 2 + (i % 3), y = (i % 2), z = 0 }, ttd = 45,
      debuffs = {
        { buff_id = 703, expire_time = 114, duration = 18, count = 1 },
        { buff_id = 1943, expire_time = 120, duration = 24, count = 1 },
      },
    })
  end
  player._target = objs[2]
  local adapter = MockAdapter.new({
    now = 100, player = player, objects = objs,
    learned = MockAdapter.default_assa_learned(),
  })
  local rt = RuntimeManager.new(adapter)
  -- Warmup past ring-buffer capacity (600 snapshots) to measure true steady-state retention
  for _ = 1, 650 do rt:tick() end

  collectgarbage("collect")
  local mem_before_kb = collectgarbage("count")
  local t0 = os.clock()
  for _ = 1, ticks do
    rt:tick()
  end
  local elapsed_s = os.clock() - t0
  local mem_after_raw_kb = collectgarbage("count")
  collectgarbage("collect")
  local mem_after_gc_kb = collectgarbage("count")

  local avg_us = (elapsed_s * 1e6) / ticks
  local mem_raw_delta_kb = mem_after_raw_kb - mem_before_kb
  local mem_retained_delta_kb = mem_after_gc_kb - mem_before_kb
  return {
    label = label,
    ticks = ticks,
    total_ms = elapsed_s * 1000,
    avg_us = avg_us,
    mem_delta_kb = mem_raw_delta_kb,
    mem_retained_kb = mem_retained_delta_kb,
    mem_per_tick_bytes = (mem_raw_delta_kb * 1024) / ticks,
  }
end

function M.run()
  local st  = bench_scenario("Single-Target (1 enemy)", 1, 10000)
  local aoe = bench_scenario("Sustained AoE (8 enemies)", 8, 10000)
  io.write("\n[Performance Benchmarks]\n")
  for _, r in ipairs({ st, aoe }) do
    io.write(string.format("  %-26s | %d ticks in %.2f ms | avg %.2f us/tick | raw heap delta %.2f KB | post-GC retained %.2f KB\n",
      r.label, r.ticks, r.total_ms, r.avg_us, r.mem_delta_kb, r.mem_retained_kb))
  end
  return { st = st, aoe = aoe }
end

return M
