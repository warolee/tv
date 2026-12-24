--[[ SylvanasDPSSuite — tests/benchmark.lua
     Measures real runtime evaluation latency and memory allocation across:
       - Single-Target (1 enemy), 10,000 ticks
       - Cleave (3 enemies), 10,000 ticks
       - Sustained AoE (8 enemies), 10,000 ticks
       - Long-Session Churn (5,000 ticks + 200 transient enemies spawned/expired),
         verifying post-GC retained KB and bounded caches (_hp_history <= 256,
         _empowered_dots <= 128).
     Also exposes `run_subsystems(iters)` for isolated CombatState / TargetEval /
     CooldownMgr microbenchmarks without loading spec modules. ]]

local MockAdapter = require("tests/mock_adapter")
local Config      = require("core/config")

local M = {}

local WARMUP_TICKS = 650
local HP_HISTORY_CAP = 256
local EMPOWERED_DOTS_CAP = 128

local function count_keys(tbl)
  local n = 0
  if type(tbl) == "table" then
    for _ in pairs(tbl) do n = n + 1 end
  end
  return n
end

local function make_bench_env(n_enemies)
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
  return adapter, player, objs
end

local function bench_scenario(RuntimeManager, label, n_enemies, ticks)
  local adapter = make_bench_env(n_enemies)
  local rt = RuntimeManager.new(adapter)
  -- Warmup past ring-buffer capacity (600 snapshots) to measure true steady-state retention
  for _ = 1, WARMUP_TICKS do rt:tick() end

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

local function bench_churn_scenario(RuntimeManager, label, ticks, transient_total)
  local adapter, player = make_bench_env(1)
  local boss = adapter._objects[2]
  local rt = RuntimeManager.new(adapter)
  local live_adds = {}
  local max_live_adds = 2
  local spawn_every = math.max(1, math.floor(ticks / transient_total))
  local spawned = 0

  -- Warmup past ring-buffer capacity (600 snapshots) before timing
  for _ = 1, WARMUP_TICKS do rt:tick() end

  collectgarbage("collect")
  local mem_before_kb = collectgarbage("count")
  local t0 = os.clock()
  for i = 1, ticks do
    adapter:set_time(100 + i * 0.05)
    if (i % spawn_every) == 1 and spawned < transient_total then
      spawned = spawned + 1
      local add = MockAdapter.make_unit({
        name = "TransientAdd" .. spawned,
        hostile = true,
        hp = 50000 - (spawned % 10000),
        max_hp = 50000,
        pos = { x = 3 + (spawned % 4), y = (spawned % 3) - 1, z = 0 },
        -- Omit fixed ttd so TargetEval._hp_history is actively populated
      })
      live_adds[#live_adds + 1] = add
      if #live_adds > max_live_adds then
        table.remove(live_adds, 1)
      end
      local objs = { player, boss }
      for j = 1, #live_adds do
        objs[#objs + 1] = live_adds[j]
      end
      adapter:set_objects(objs)
      rt:on_spell_cast(703, player, add)
    end
    rt:tick()
  end
  local elapsed_s = os.clock() - t0
  local mem_after_raw_kb = collectgarbage("count")
  collectgarbage("collect")
  local mem_after_gc_kb = collectgarbage("count")

  local hp_history_count = count_keys(rt.target_eval and rt.target_eval._hp_history)
  local empowered_dots_count = count_keys(rt.combat_state and rt.combat_state._empowered_dots)
  local bounded_ok = (hp_history_count <= HP_HISTORY_CAP) and (empowered_dots_count <= EMPOWERED_DOTS_CAP)

  local avg_us = (elapsed_s * 1e6) / ticks
  local mem_raw_delta_kb = mem_after_raw_kb - mem_before_kb
  local mem_retained_delta_kb = mem_after_gc_kb - mem_before_kb
  return {
    label = label,
    ticks = ticks,
    transient_enemies = spawned,
    total_ms = elapsed_s * 1000,
    avg_us = avg_us,
    mem_delta_kb = mem_raw_delta_kb,
    mem_retained_kb = mem_retained_delta_kb,
    mem_per_tick_bytes = (mem_raw_delta_kb * 1024) / ticks,
    hp_history_count = hp_history_count,
    hp_history_cap = HP_HISTORY_CAP,
    empowered_dots_count = empowered_dots_count,
    empowered_dots_cap = EMPOWERED_DOTS_CAP,
    bounded_ok = bounded_ok,
  }
end

function M.run()
  local RuntimeManager = require("core/runtime_manager")
  local st     = bench_scenario(RuntimeManager, "Single-Target (1 enemy)", 1, 10000)
  local cleave = bench_scenario(RuntimeManager, "Cleave (3 enemies)", 3, 10000)
  local aoe    = bench_scenario(RuntimeManager, "Sustained AoE (8 enemies)", 8, 10000)
  local churn  = bench_churn_scenario(RuntimeManager, "Long-Session Churn (200)", 5000, 200)

  io.write("\n[Performance Benchmarks]\n")
  for _, r in ipairs({ st, cleave, aoe, churn }) do
    io.write(string.format("  %-26s | %d ticks in %.2f ms | avg %.2f us/tick | raw heap delta %.2f KB | post-GC retained %.2f KB\n",
      r.label, r.ticks, r.total_ms, r.avg_us, r.mem_delta_kb, r.mem_retained_kb))
  end
  io.write(string.format("  Churn cache bounds         | spawned=%d | _hp_history=%d/%d | _empowered_dots=%d/%d | bounded=%s\n",
    churn.transient_enemies, churn.hp_history_count, churn.hp_history_cap,
    churn.empowered_dots_count, churn.empowered_dots_cap, tostring(churn.bounded_ok)))
  return { st = st, cleave = cleave, aoe = aoe, churn = churn }
end

--- Isolated per-subsystem microbenchmarks (CombatState, TargetEval, CooldownMgr).
--- Does NOT require `core/runtime_manager` or any `specs/*` module.
function M.run_subsystems(iters)
  iters = iters or 3000
  local CombatState = require("engine/combat_state")
  local TargetEval  = require("engine/target_eval")
  local CooldownMgr = require("engine/cooldown_mgr")
  local watched = {
    deathmark = 360194, kingsbane = 385627, vanish = 1856,
    shiv = 5938, thistle_tea = 381623,
  }
  local scenarios = {
    { key = "st",     label = "ST(1)",     n_enemies = 1 },
    { key = "cleave", label = "Cleave(3)", n_enemies = 3 },
    { key = "aoe",    label = "AoE(8)",    n_enemies = 8 },
  }
  local results = {}
  for i = 1, #scenarios do
    local sc = scenarios[i]
    local adapter = make_bench_env(sc.n_enemies)
    local cfg = Config.new()
    local cs = CombatState.new(adapter)
    local te = TargetEval.new(adapter)
    local cm = CooldownMgr.new(adapter)
    local snap, tgts
    for _ = 1, WARMUP_TICKS do
      snap = cs:capture(cfg)
      tgts = te:evaluate(snap, cfg)
      cm:evaluate(snap, tgts, cfg, watched)
    end
    collectgarbage("collect")
    local t0 = os.clock()
    for _ = 1, iters do snap = cs:capture(cfg) end
    local cs_us = ((os.clock() - t0) * 1e6) / iters

    collectgarbage("collect")
    t0 = os.clock()
    for _ = 1, iters do tgts = te:evaluate(snap, cfg) end
    local te_us = ((os.clock() - t0) * 1e6) / iters

    collectgarbage("collect")
    t0 = os.clock()
    for _ = 1, iters do cm:evaluate(snap, tgts, cfg, watched) end
    local cm_us = ((os.clock() - t0) * 1e6) / iters

    results[sc.key] = {
      label = sc.label,
      iters = iters,
      combat_state_us = cs_us,
      target_eval_us = te_us,
      cooldown_mgr_us = cm_us,
      sum_us = cs_us + te_us + cm_us,
    }
  end
  return results
end

return M
