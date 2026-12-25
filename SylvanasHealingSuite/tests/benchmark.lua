--[[ SylvanasHealingSuite — tests/benchmark.lua
     Real-world performance benchmark & long-duration endurance harness.
     Benchmarks 5p, 20p, and 40p rosters using MockAdapter.make_group(5|20|40),
     real Specs.register_all Mistweaver, all 8 engine/* modules, DrawEngine,
     and Telemetry. Measures Analytical Update and Rendering/Drawing SEPARATELY
     with exact median, mean, p95, p99, max (us & ms), raw heap delta, and
     post-GC retained memory. Never fabricates or suppresses measurements.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")
local Config = require("core/config")
local SpecRegistry = require("core/spec_registry")
local Specs = require("specs/init")
local SpellsMW = require("specs/monk/spells_mistweaver")
local CombatState = require("engine/combat_state")
local GroupState = require("engine/group_state")
local EncounterState = require("engine/encounter_state")
local HealthAnalysis = require("engine/health_analysis")
local ManaModel = require("engine/mana_model")
local CooldownAnalysis = require("engine/cooldown_analysis")
local PredictionEngine = require("engine/prediction_engine")
local RecommendationEngine = require("engine/recommendation_engine")
local DrawEngine = require("drawing/draw_engine")
local Telemetry = require("telemetry/telemetry")
local MockAdapter = require("tests/mock_adapter")

local M = {}

local TARGETS_MS = {
  [5] = 0.5,
  [20] = 1.0,
  [40] = 2.0,
}

local function runtime_name()
  if type(jit) == "table" and type(jit.version) == "string" then
    return jit.version
  end
  return tostring(_VERSION or "Lua")
end

local function count_keys(tbl)
  local n = 0
  if type(tbl) == "table" then
    for _ in pairs(tbl) do
      n = n + 1
    end
  end
  return n
end

local function build_learned_mw()
  local learned = {}
  local function add_group(tbl)
    if type(tbl) ~= "table" then return end
    for _, list in pairs(tbl) do
      if type(list) == "table" then
        for i = 1, #list do
          local id = list[i]
          if type(id) == "number" and id > 0 then
            learned[id] = true
          end
        end
      end
    end
  end
  add_group(SpellsMW.SPELLS)
  add_group(SpellsMW.TALENTS)
  learned[SpellsMW.REMOVED_SPELLS.ESSENCE_FONT.ids[1]] = false
  learned[SpellsMW.TIER_SETS.MID2_2PC] = true
  learned[SpellsMW.TIER_SETS.MID2_4PC] = true
  return learned
end

local function make_bench_cfg(group_size)
  local cfg = Config.default_config()
  cfg.activeProfile = (group_size <= 5) and "mythic_plus" or "raid"
  cfg.seasonMode = "season2_live"
  cfg.season3Experimental = false
  cfg.drawing.enabled = true
  cfg.drawing.showWorldMarkers = true
  cfg.drawing.showScreenMarkers = true
  cfg.drawing.showRangeIndicators = true
  cfg.drawing.showTimeline = true
  cfg.drawing.showGroupPositions = true
  cfg.drawing.showHotCoverage = true
  cfg.drawing.maxPrimitivesPerFrame = 128
  cfg.telemetry.enabled = true
  cfg.telemetry.sampleEveryTicks = 1
  return cfg
end

local function setup_env(group_size, now_start)
  local members, self_unit = MockAdapter.make_group(group_size, {
    in_combat = true,
    hp_pct = 82,
    spacing = 3.5,
  })
  local boss = MockAdapter.make_unit({
    name = "BenchmarkBoss",
    npc_id = 230001,
    is_boss = true,
    hostile = true,
    friendly = false,
    is_player = false,
    party_member = false,
    in_combat = true,
    hp = 85000000,
    max_hp = 100000000,
    pos = { x = 4.0, y = 0.0, z = 0.0 },
    casting = true,
    cast_spell_id = 455001,
    cast_start = now_start,
    cast_end = now_start + 3.0,
    interruptable = false,
  })
  local add1 = MockAdapter.make_unit({
    name = "BenchmarkAdd1",
    npc_id = 230002,
    is_boss = false,
    hostile = true,
    friendly = false,
    is_player = false,
    party_member = false,
    in_combat = true,
    hp = 5000000,
    max_hp = 5000000,
    pos = { x = 5.0, y = 2.0, z = 0.0 },
  })
  local add2 = MockAdapter.make_unit({
    name = "BenchmarkAdd2",
    npc_id = 230003,
    is_boss = false,
    hostile = true,
    friendly = false,
    is_player = false,
    party_member = false,
    in_combat = true,
    hp = 4500000,
    max_hp = 5000000,
    pos = { x = 4.5, y = -2.0, z = 0.0 },
  })

  local enemies = { boss, add1, add2 }
  local objs = {}
  for i = 1, #members do
    objs[#objs + 1] = members[i]
  end
  for i = 1, #enemies do
    objs[#objs + 1] = enemies[i]
  end

  local adapter = MockAdapter.new({
    now = now_start,
    player = self_unit,
    objects = objs,
    learned = build_learned_mw(),
    caps = {
      core = true,
      object_manager = true,
      visible_objects = true,
      spell_book = true,
      spell_costs = true,
      spell_max_range = true,
      equipped_items = true,
      graphics_2d = true,
      graphics_3d = true,
      graphics_los = true,
      graphics_w2s = true,
      file_io = true,
      sound = true,
      cpu_ticks = true,
      enums = true,
      izi_sdk = true,
      health_prediction = true,
      buff_manager = true,
      combat_forecast = true,
      unit_helper = true,
      dungeons_helper = true,
      cooldown_tracker = true,
      dbm = false,
      bigwigs = true,
      cast_callback = true,
      legit_cast_callback = true,
      unload_callback = true,
      manual_control_only = true,
    },
  })
  adapter:set_spell_name(455001, "Void Nova")
  adapter:set_incoming(65000, 30000, 35000)

  -- Seed player buffs & cooldowns
  self_unit._buffs = {
    { spell_id = 388026, name = "Jadefire Teachings", remaining = 12.0, duration = 15.0, stacks = 1, caster = self_unit },
    { spell_id = 115867, name = "Mana Tea", remaining = 90.0, duration = 120.0, stacks = 12, caster = self_unit },
    { spell_id = 202090, name = "Teachings of the Monastery", remaining = 15.0, duration = 20.0, stacks = 2, caster = self_unit },
    { spell_id = 392883, name = "Vivacious Vivification", remaining = 10.0, duration = 15.0, stacks = 1, caster = self_unit },
  }
  self_unit._target = boss
  self_unit._powers[0] = 78000
  self_unit._max_powers[0] = 100000

  -- Seed HoTs, shields, and one dispellable magic debuff
  for i = 1, #members do
    local u = members[i]
    if i <= math.max(2, math.floor(#members * 0.4)) then
      u._buffs[#u._buffs + 1] = {
        spell_id = 119611,
        name = "Renewing Mist",
        remaining = 6.0 + (i % 10),
        duration = 20.0,
        stacks = 1,
        caster = self_unit,
      }
    end
    if u._role_id == 0 then
      u._shield = 180000
      u._buffs[#u._buffs + 1] = {
        spell_id = 116849,
        name = "Life Cocoon",
        remaining = 8.0,
        duration = 12.0,
        stacks = 1,
        caster = self_unit,
      }
    end
    if i == math.min(#members, 3) then
      u._debuffs = {
        { spell_id = 455123, name = "Shadow Affliction", type = 1, type_name = "MAGIC", remaining = 7.0, duration = 10.0, stacks = 1 },
      }
    end
  end

  local cfg = make_bench_cfg(group_size)
  local registry = SpecRegistry.new()
  Specs.register_all(registry, adapter)

  local env = {
    adapter = adapter,
    cfg = cfg,
    registry = registry,
    members = members,
    self_unit = self_unit,
    enemies = enemies,
    boss = boss,
    combat_state = CombatState.new(adapter),
    group_state = GroupState.new(adapter),
    encounter_state = EncounterState.new(adapter),
    health_analysis = HealthAnalysis.new(),
    mana_model = ManaModel.new(),
    cooldown_analysis = CooldownAnalysis.new(),
    prediction_engine = PredictionEngine.new(),
    rec_engine = RecommendationEngine.new(),
    draw_engine = DrawEngine.new(adapter),
  }

  env.encounter_state:bind_adapter(adapter)
  env.encounter_state:on_timer_start("BigWigs", "raid_nova", 455001, 14.0, "Void Nova")
  env.encounter_state:on_timer_start("BigWigs", "tank_slam", 455002, 8.0, "Tank Slam")
  env.encounter_state:on_timer_start("BigWigs", "dispel_wave", 455003, 18.0, "Magic Dispel Wave")

  return env
end

local function mutate_tick_state(env, tick, now)
  env.adapter:set_time(now)
  local members = env.members
  local n = #members
  for i = 1, n do
    local u = members[i]
    if not u._dead then
      local wave = math.sin((tick * 0.17) + (i * 0.65))
      local pct = 68 + wave * 24
      if i == 2 then
        pct = 45 + (wave * 20)
      end
      u._hp = u._max_hp * (pct * 0.01)
      if i <= math.max(2, math.floor(n * 0.4)) then
        local b = u._buffs[#u._buffs]
        if b and b.spell_id == 119611 then
          b.remaining = 2.5 + ((tick + i) % 16)
        end
      end
    end
  end
  env.self_unit._powers[0] = math.max(15000, 95000 - ((tick * 120) % 70000))
  env.boss._cast_start = now - (tick % 3) * 0.5
  env.boss._cast_end = now + 2.5 - (tick % 3) * 0.5
  env.adapter:set_cooldown(115450, (tick % 8 == 0) and 0 or 4.0)
  env.adapter:set_cooldown(116680, (tick % 12 == 0) and 0 or 15.0)
  env.adapter:set_cooldown(107428, (tick % 6 == 0) and 0 or 5.0)
  env.adapter:set_charges(115151, (tick % 5 == 0) and 2 or 1, 2)
  if tick % 120 == 0 then
    env.encounter_state:on_timer_start("BigWigs", "raid_nova", 455001, 14.0, "Void Nova")
    env.encounter_state:on_timer_start("BigWigs", "tank_slam", 455002, 8.0, "Tank Slam")
  end
end

local function step_analysis(env)
  local a = env.adapter
  local cfg = env.cfg
  local cs = env.combat_state:capture(cfg, a, env.enemies)
  local active_spec = env.registry:resolve(cs.class_id, cs.spec_id)
  local roster = env.group_state:scan(cfg, active_spec, a, cs)
  local enc = env.encounter_state:update(cfg, a, cs.pos, env.enemies)
  local health = env.health_analysis:analyze(roster, cs, enc, cfg)
  local mana = env.mana_model:update(cs, cfg, active_spec, a, 240)
  local cds = env.cooldown_analysis:evaluate(cs, enc, active_spec, cfg, a)
  local pred = env.prediction_engine:predict(roster, health, mana, enc, cfg)
  local rec = env.rec_engine:synthesize({
    adapter = a,
    combat = cs,
    combat_state = env.combat_state,
    group = roster,
    encounter = enc,
    health = health,
    mana = mana,
    cooldowns = cds,
    prediction = pred,
    active_spec = active_spec,
    cfg = cfg,
  })
  return cs, roster, enc, health, mana, cds, pred, rec, active_spec
end

local function to_ms_stats(us_stats)
  return {
    count = us_stats.count,
    min = us_stats.min * 0.001,
    median = us_stats.median * 0.001,
    mean = us_stats.mean * 0.001,
    p95 = us_stats.p95 * 0.001,
    p99 = us_stats.p99 * 0.001,
    max = us_stats.max * 0.001,
  }
end

local function benchmark_size(group_size, warmup, ticks)
  local now = 100.0
  local env = setup_env(group_size, now)
  local target_ms = TARGETS_MS[group_size] or 2.0

  -- Warmup both analysis and drawing paths (clear draw calls each frame)
  for w = 1, warmup do
    now = now + 0.05
    mutate_tick_state(env, w, now)
    local cs, roster, enc = step_analysis(env)
    env.draw_engine:render({ roster = roster, encounter = enc, player_pos = cs.pos, now = now }, env.cfg)
    env.adapter:clear_draw_calls()
  end

  -- Phase 1: Benchmark Analytical Update ONLY
  collectgarbage("collect")
  collectgarbage("collect")
  local a_mem_before = collectgarbage("count")
  local analysis_samples_us = {}
  local last_cs, last_roster, last_enc
  for i = 1, ticks do
    now = now + 0.05
    mutate_tick_state(env, warmup + i, now)
    local t0 = os.clock()
    local cs, roster, enc = step_analysis(env)
    local t1 = os.clock()
    analysis_samples_us[i] = (t1 - t0) * 1e6
    last_cs, last_roster, last_enc = cs, roster, enc
  end
  local a_mem_raw_after = collectgarbage("count")
  collectgarbage("collect")
  collectgarbage("collect")
  local a_mem_gc_after = collectgarbage("count")

  local a_us = Util.percentiles(analysis_samples_us)
  local a_ms = to_ms_stats(a_us)

  -- Phase 2: Benchmark Rendering / Drawing ONLY
  local draw_ctx = {
    roster = last_roster,
    encounter = last_enc,
    player_pos = last_cs.pos,
    now = now,
  }
  collectgarbage("collect")
  collectgarbage("collect")
  local d_mem_before = collectgarbage("count")
  local draw_samples_us = {}
  local total_prims = 0
  for i = 1, ticks do
    draw_ctx.now = now + (i * 0.033)
    local t0 = os.clock()
    local dres = env.draw_engine:render(draw_ctx, env.cfg)
    local t1 = os.clock()
    draw_samples_us[i] = (t1 - t0) * 1e6
    total_prims = total_prims + (dres.frame_drawn or 0)
    env.adapter:clear_draw_calls()
  end
  local d_mem_raw_after = collectgarbage("count")
  collectgarbage("collect")
  collectgarbage("collect")
  local d_mem_gc_after = collectgarbage("count")

  local d_us = Util.percentiles(draw_samples_us)
  local d_ms = to_ms_stats(d_us)

  return {
    group_size = group_size,
    warmup = warmup,
    ticks = ticks,
    target_ms = target_ms,
    analysis = {
      us = a_us,
      ms = a_ms,
      raw_heap_delta_kb = a_mem_raw_after - a_mem_before,
      post_gc_retained_kb = a_mem_gc_after - a_mem_before,
      pass_p95 = (a_ms.p95 < target_ms),
      pass_median = (a_ms.median < target_ms),
    },
    drawing = {
      us = d_us,
      ms = d_ms,
      avg_primitives_drawn = total_prims / ticks,
      raw_heap_delta_kb = d_mem_raw_after - d_mem_before,
      post_gc_retained_kb = d_mem_gc_after - d_mem_before,
      pass_p95 = (d_ms.p95 < target_ms),
    },
  }
end

local function run_endurance(endurance_ticks)
  local now = 1000.0
  local env = setup_env(40, now)
  local tel = Telemetry.new(env.cfg, { label = "40p_endurance" })
  local errors = {}
  local transient_idx = 0
  local dead_unit = nil
  local dead_until = -1
  local injected_draw_faults = 0
  local injected_api_faults = 0
  local baseline_gc_kb = nil
  local baseline_tick = math.min(200, math.floor(endurance_ticks * 0.1))
  local steady_gc_kb = nil
  local steady_tick = math.min(700, math.floor(endurance_ticks * 0.35))

  local function endurance_step(tick)
    now = now + 0.05
    local mod200 = tick % 200
    local in_combat = (mod200 >= 40)
    for i = 1, #env.members do
      env.members[i]._in_combat = in_combat
    end

    -- Periodic transient churn replacing a DPS member's key/name
    if tick % 25 == 0 then
      transient_idx = transient_idx + 1
      local slot = env.members[#env.members]
      slot._name = "TransientAlly_" .. tostring(transient_idx)
    end

    -- Periodic death & resurrection
    if dead_unit ~= nil and tick >= dead_until then
      dead_unit._dead = false
      dead_unit._hp = dead_unit._max_hp * 0.65
      dead_unit = nil
    end
    if tick % 150 == 0 and #env.members >= 10 then
      dead_unit = env.members[10]
      dead_unit._dead = true
      dead_unit._hp = 0
      dead_until = tick + 20
    end

    -- Talent cache spam (must stay <= 16)
    env.combat_state:set_talent_cache("endurance_key_" .. tostring(tick), (tick % 2 == 0), 120.0, now)

    -- BW / DBM timer spam (must stay <= 64)
    if tick % 10 == 0 then
      env.encounter_state:on_timer_start("BigWigs", "spam_" .. tostring(tick), 100000 + tick, 30.0, "Raid Pulse " .. tostring(tick))
      env.encounter_state:on_timer_start("DBM", "dbm_" .. tostring(tick), 200000 + tick, 25.0, "Tank Slam " .. tostring(tick))
    end

    -- Periodic injected draw failure (must stay isolated & bounded <= 64)
    local fault_active = (tick % 50 == 0)
    if fault_active then
      env.adapter:set_graphics_fault("circle_3d")
      injected_draw_faults = injected_draw_faults + 1
    else
      env.adapter:set_graphics_fault(nil)
    end

    mutate_tick_state(env, tick, now)

    local ta0 = os.clock()
    local cs, roster, enc, health, mana, cds, pred, rec, active_spec = step_analysis(env)
    local analysis_us = (os.clock() - ta0) * 1e6

    local td0 = os.clock()
    local dres = env.draw_engine:render({ roster = roster, encounter = enc, player_pos = cs.pos, now = now }, env.cfg)
    local draw_us = (os.clock() - td0) * 1e6
    env.adapter:clear_draw_calls()

    if tick % 100 == 0 then
      injected_api_faults = injected_api_faults + 1
      tel:record_api_failure("endurance_probe", "simulated api hiccup #" .. tostring(injected_api_faults), now)
    end
    tel:record({
      t = now,
      combat = cs,
      roster = roster,
      health = health,
      mana = mana,
      cooldowns = cds,
      encounter = enc,
      prediction = pred,
      recommendation = rec,
      active_spec = active_spec,
      cfg = env.cfg,
      analysis_us = analysis_us,
      draw_us = draw_us,
      draw_stats = dres and dres.stats or nil,
    })
  end

  for tick = 1, endurance_ticks do
    local ok, err = pcall(endurance_step, tick)
    if not ok then
      errors[#errors + 1] = string.format("tick %d: %s", tick, tostring(err))
      if #errors >= 10 then
        break
      end
    end
    if tick == baseline_tick then
      collectgarbage("collect")
      collectgarbage("collect")
      baseline_gc_kb = collectgarbage("count")
    end
    if tick == steady_tick then
      collectgarbage("collect")
      collectgarbage("collect")
      steady_gc_kb = collectgarbage("count")
    end
  end

  collectgarbage("collect")
  collectgarbage("collect")
  local end_gc_kb = collectgarbage("count")
  local diag = tel:diagnostic_summary()
  local hp_trends_n = env.health_analysis:trend_count()
  local hp_trends_keys = count_keys(env.health_analysis._hp_trends)
  local talent_n = env.combat_state:talent_cache_count()
  local talent_keys = count_keys(env.combat_state._talent_cache)
  local timers_n = env.encounter_state._timer_count or 0
  local timers_keys = count_keys(env.encounter_state._timers)
  local draw_err_n = env.draw_engine._recent_errors:count()

  -- Exercise exports to ensure no crash under full bounded buffers
  local export_ok = true
  local export_err = nil
  local ok_ex, err_ex = pcall(function()
    local j = tel:export_json()
    local c = tel:export_csv()
    local h = tel:export_html()
    assert(type(j) == "string" and #j > 20, "json export empty")
    assert(type(c) == "string" and #c > 20, "csv export empty")
    assert(type(h) == "string" and #h > 50, "html export empty")
  end)
  if not ok_ex then
    export_ok = false
    export_err = tostring(err_ex)
  end

  local bufs = diag.buffers
  local bounds_ok =
    (#errors == 0)
    and export_ok
    and (bufs.snapshots.count <= bufs.snapshots.capacity)
    and (bufs.recommendations.count <= bufs.recommendations.capacity)
    and (bufs.events.count <= bufs.events.capacity)
    and (bufs.casts.count <= bufs.casts.capacity)
    and (bufs.deaths.count <= bufs.deaths.capacity)
    and (bufs.api_failures.count <= bufs.api_failures.capacity)
    and (bufs.draw_failures.count <= bufs.draw_failures.capacity)
    and (bufs.analysis_latencies.count <= 512)
    and (bufs.draw_latencies.count <= 512)
    and (hp_trends_n <= 64) and (hp_trends_keys <= 64)
    and (talent_n <= 16) and (talent_keys <= 16)
    and (timers_n <= 64) and (timers_keys <= 64)
    and (draw_err_n <= 64)

  return {
    ticks = endurance_ticks,
    zero_exceptions = (#errors == 0),
    errors = errors,
    export_ok = export_ok,
    export_err = export_err,
    bounds_ok = bounds_ok,
    hp_trends = hp_trends_n,
    hp_trends_keys = hp_trends_keys,
    talent_cache = talent_n,
    talent_cache_keys = talent_keys,
    timers = timers_n,
    timers_keys = timers_keys,
    draw_recent_errors = draw_err_n,
    injected_draw_faults = injected_draw_faults,
    injected_api_faults = injected_api_faults,
    baseline_tick = baseline_tick,
    baseline_gc_kb = baseline_gc_kb or 0,
    steady_tick = steady_tick,
    steady_gc_kb = steady_gc_kb or 0,
    end_gc_kb = end_gc_kb,
    post_gc_growth_kb = end_gc_kb - (baseline_gc_kb or end_gc_kb),
    steady_post_gc_growth_kb = end_gc_kb - (steady_gc_kb or end_gc_kb),
    telemetry_buffers = bufs,
    telemetry_counts = diag.counts,
    analysis_percentiles_us = diag.analysis_percentiles,
    draw_percentiles_us = diag.draw_percentiles,
  }
end

local function fmt_stage_row(size_label, stage, stats, target_ms)
  local status = "-"
  local tgt = "-"
  if target_ms ~= nil then
    status = stats.pass_p95 and "PASS" or "FAIL"
    tgt = string.format("<%.1fms", target_ms)
  end
  return string.format(
    "%-4s | %-8s | %7.1f (%5.3f) | %7.1f (%5.3f) | %7.1f (%5.3f) | %7.1f (%5.3f) | %7.1f (%5.3f) | %8.1f | %8.1f | %-7s | %s",
    size_label,
    stage,
    stats.us.median, stats.ms.median,
    stats.us.mean, stats.ms.mean,
    stats.us.p95, stats.ms.p95,
    stats.us.p99, stats.ms.p99,
    stats.us.max, stats.ms.max,
    stats.raw_heap_delta_kb,
    stats.post_gc_retained_kb,
    tgt,
    status
  )
end

local function print_report(report)
  local lines = {}
  local function w(s) lines[#lines + 1] = s end
  w(string.format("=== SylvanasHealingSuite %s Benchmark (%s) ===", Config.SUITE_VERSION, report.runtime))
  w(string.format("Warmup: %d ticks | Measured: %d ticks/size | Endurance: %d ticks (40p)",
    report.warmup, report.ticks, report.endurance.ticks))
  w("")
  w("Size | Stage    | median us (ms)  | mean us (ms)    | p95 us (ms)     | p99 us (ms)     | max us (ms)     | raw dKB  | gc retKB | target  | p95")
  w("-----+----------+-----------------+-----------------+-----------------+-----------------+-----------------+----------+----------+---------+----")
  for i = 1, #report.results do
    local r = report.results[i]
    local lbl = tostring(r.group_size) .. "p"
    w(fmt_stage_row(lbl, "analysis", r.analysis, r.target_ms))
    w(fmt_stage_row(lbl, "drawing", r.drawing, nil))
  end
  w("")
  local e = report.endurance
  w(string.format("=== Endurance Test (%dp, %d ticks) ===", 40, e.ticks))
  w(string.format("Exceptions: %d | Exports OK: %s | Bounds OK: %s",
    #e.errors, tostring(e.export_ok), tostring(e.bounds_ok)))
  w(string.format("Bounded caches: _hp_trends=%d/%d (cap 64) | _talent_cache=%d/%d (cap 16) | _timers=%d/%d (cap 64) | draw_recent_errors=%d (cap 64)",
    e.hp_trends, e.hp_trends_keys, e.talent_cache, e.talent_cache_keys, e.timers, e.timers_keys, e.draw_recent_errors))
  local b = e.telemetry_buffers
  w(string.format("Telemetry fills: snaps=%d/%d recs=%d/%d events=%d/%d casts=%d/%d deaths=%d/%d api_fail=%d/%d draw_fail=%d/%d a_lat=%d/%d d_lat=%d/%d",
    b.snapshots.count, b.snapshots.capacity,
    b.recommendations.count, b.recommendations.capacity,
    b.events.count, b.events.capacity,
    b.casts.count, b.casts.capacity,
    b.deaths.count, b.deaths.capacity,
    b.api_failures.count, b.api_failures.capacity,
    b.draw_failures.count, b.draw_failures.capacity,
    b.analysis_latencies.count, b.analysis_latencies.capacity,
    b.draw_latencies.count, b.draw_latencies.capacity))
  w(string.format("Memory (post-GC): t%d=%.1f KB -> t%d (post-fill)=%.1f KB -> t%d=%.1f KB (total=%+.1f KB, steady=%+.1f KB)",
    e.baseline_tick, e.baseline_gc_kb, e.steady_tick, e.steady_gc_kb, e.ticks, e.end_gc_kb, e.post_gc_growth_kb, e.steady_post_gc_growth_kb))
  w(string.format("Endurance counters: deaths_total=%d api_failures_total=%d draw_failures_total=%d events_total=%d casts_total=%d",
    e.telemetry_counts.total_deaths, e.telemetry_counts.total_api_failures,
    e.telemetry_counts.total_draw_failures, e.telemetry_counts.total_events,
    e.telemetry_counts.total_casts))
  if #e.errors > 0 then
    w("Errors:")
    for i = 1, #e.errors do
      w("  " .. e.errors[i])
    end
  end
  if e.export_err then
    w("Export error: " .. e.export_err)
  end
  local text = table.concat(lines, "\n") .. "\n"
  io.write(text)
  return text
end

--- Run full 5p/20p/40p benchmarks + long-duration 40p endurance test.
function M.run(opts)
  opts = (type(opts) == "table") and opts or {}
  local warmup = opts.warmup or 50
  local ticks = opts.ticks or 300
  local endurance_ticks = opts.endurance_ticks or 2000
  local sizes = opts.sizes or { 5, 20, 40 }
  local quiet = (opts.quiet == true)

  local results = {}
  local all_targets_pass = true
  for i = 1, #sizes do
    local res = benchmark_size(sizes[i], warmup, ticks)
    results[#results + 1] = res
    if not res.analysis.pass_p95 then
      all_targets_pass = false
    end
  end

  local endurance = run_endurance(endurance_ticks)
  local report = {
    runtime = runtime_name(),
    suite = Config.SUITE_NAME,
    version = Config.SUITE_VERSION,
    warmup = warmup,
    ticks = ticks,
    results = results,
    endurance = endurance,
    all_targets_pass = all_targets_pass,
    overall_pass = all_targets_pass and endurance.bounds_ok and endurance.zero_exceptions,
  }

  if not quiet then
    print_report(report)
  end
  return report
end

-- Allow direct execution via `lua5.4 tests/benchmark.lua [--warmup=N --ticks=N --endurance=N]`.
if type(arg) == "table" and type(arg[0]) == "string" and string.match(arg[0], "benchmark%.lua$") then
  local cli_opts = {}
  for i = 1, #arg do
    local a = tostring(arg[i] or "")
    local w = string.match(a, "^%-%-warmup=(%d+)$")
    local t = string.match(a, "^%-%-ticks=(%d+)$")
    local e = string.match(a, "^%-%-endurance=(%d+)$")
    if w ~= nil then cli_opts.warmup = tonumber(w) end
    if t ~= nil then cli_opts.ticks = tonumber(t) end
    if e ~= nil then cli_opts.endurance_ticks = tonumber(e) end
  end
  local report = M.run(cli_opts)
  if not report.overall_pass then
    -- Exit non-zero if endurance bounds or exceptions failed; keep informative exit for target inspection
    if not report.endurance.bounds_ok or not report.endurance.zero_exceptions then
      os.exit(1)
    end
  end
end

return M
