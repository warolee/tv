--[[ SylvanasHealingSuite — tests/stress_phase2.lua
     Phase 2 Stage E heavy validation harness:
       Part 1: 100,000 seeded randomized adversarial state transitions (0..40p)
       Part 2: 100,000 analytical 40-player endurance updates + memory/CPU/bounds
       Part 3: 40-scenario synthetic prediction validation ({1,3,5,10,30}s)
               reporting exact MAE, RMSE, uncertainty, confidence, and Pearson r.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4.
     Usage:
       lua5.4 tests/stress_phase2.lua
       luajit tests/stress_phase2.lua
       (Optional: --fuzz=N --endurance=N --warmup=N) ]]

package.path = "./?.lua;./tests/?.lua;" .. package.path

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

local function runtime_name()
  if type(jit) == "table" and type(jit.version) == "string" then
    return jit.version
  end
  return tostring(_VERSION or "Lua")
end

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function count_keys(tbl)
  local n = 0
  if type(tbl) == "table" then
    for _ in pairs(tbl) do n = n + 1 end
  end
  return n
end

local function gc_kb()
  collectgarbage("collect")
  collectgarbage("collect")
  return collectgarbage("count")
end

local function build_learned_mw()
  local learned = {}
  local function add_group(tbl)
    if type(tbl) ~= "table" then return end
    for _, list in pairs(tbl) do
      if type(list) == "table" then
        for i = 1, #list do
          local id = list[i]
          if type(id) == "number" and id > 0 then learned[id] = true end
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

local function setup_env(group_size, now_start)
  local members, self_unit = MockAdapter.make_group(group_size, {
    in_combat = true,
    hp_pct = 82,
    spacing = 3.5,
  })
  local boss = MockAdapter.make_unit({
    name = "StressBoss",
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
  })
  local enemies = { boss }
  local objs = {}
  for i = 1, #members do objs[#objs + 1] = members[i] end
  objs[#objs + 1] = boss

  local adapter = MockAdapter.new({
    now = now_start,
    player = self_unit,
    objects = objs,
    learned = build_learned_mw(),
  })
  adapter:set_incoming(65000, 30000, 35000)

  if self_unit then
    self_unit._buffs = {
      { spell_id = 388026, name = "Jadefire Teachings", remaining = 12.0, duration = 15.0, stacks = 1, caster = self_unit },
      { spell_id = 115867, name = "Mana Tea", remaining = 90.0, duration = 120.0, stacks = 12, caster = self_unit },
      { spell_id = 202090, name = "Teachings of the Monastery", remaining = 15.0, duration = 20.0, stacks = 2, caster = self_unit },
    }
    self_unit._target = boss
    self_unit._powers[0] = 78000
    self_unit._max_powers[0] = 100000
  end
  for i = 1, #members do
    if i <= math.max(2, math.floor(#members * 0.4)) then
      members[i]._buffs = {
        { spell_id = 119611, name = "Renewing Mist", remaining = 8.0 + (i % 9), duration = 20.0, stacks = 1, caster = self_unit },
      }
    end
    if i == 2 then
      members[i]._shield = 180000
      members[i]._buffs[#members[i]._buffs + 1] = {
        spell_id = 116849, name = "Life Cocoon", remaining = 8.0, duration = 12.0, stacks = 1, caster = self_unit,
      }
    end
    if i == 3 then
      members[i]._debuffs = {
        { spell_id = 455123, name = "Shadow Affliction", type = 1, type_name = "MAGIC", remaining = 7.0, duration = 10.0, stacks = 1 },
      }
    end
  end

  local cfg = Config.default_config()
  cfg.activeProfile = (group_size <= 5) and "mythic_plus" or "raid"
  cfg.drawing.enabled = true
  cfg.drawing.maxPrimitivesPerFrame = 96
  cfg.telemetry.enabled = true
  cfg.telemetry.sampleEveryTicks = 10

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
    telemetry = Telemetry.new({ enabled = true, sample_every = 10 }),
  }
  env.encounter_state:bind_adapter(adapter)
  return env
end

local function step_analysis(env, fight_dur)
  local a = env.adapter
  local cfg = env.cfg
  local cs = env.combat_state:capture(cfg, a, env.enemies)
  local active_spec = env.registry:resolve(cs.class_id, cs.spec_id)
  local roster = env.group_state:scan(cfg, active_spec, a, cs)
  local enc = env.encounter_state:update(cfg, a, cs.pos, env.enemies)
  local health = env.health_analysis:analyze(roster, cs, enc, cfg)
  local mana = env.mana_model:update(cs, cfg, active_spec, a, fight_dur or 240)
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

-- ============================================================================
-- Part 1: 100,000 Seeded Randomized Adversarial State Transitions
-- ============================================================================
local function run_fuzz(iterations)
  math.randomseed(20261225)
  local env = setup_env(40, 100.0)
  local pool = env.members
  local cohealer = MockAdapter.make_unit({ name = "OtherMW", role = "healer" })
  local slices = { 0, 1, 5, 10, 20, 30, 40 }
  local active_objs = {}
  local exceptions = 0
  local manual_violations = 0
  local non_finite_conf = 0
  local empty_reason = 0
  local draws_run = 0
  local last_err = nil
  local now = 100.0

  local t_start = os.clock()
  local function body(tick)
    -- Mutate time (forward usually, occasional backward jump or zero)
    local r_time = math.random(100)
    if r_time <= 3 then
      now = math.max(0.0, now - math.random(1, 50) * 0.5)
    elseif r_time == 4 then
      now = now
    else
      now = now + math.random(1, 20) * 0.05
    end
    env.adapter:set_time(now)

    -- Choose roster slice size 0..40 (reusing pre-built objects to keep test fast)
    local sz = slices[math.random(#slices)]
    for i = #active_objs, 1, -1 do active_objs[i] = nil end
    for i = 1, sz do active_objs[i] = pool[i] end
    active_objs[sz + 1] = env.boss
    env.adapter:set_objects(active_objs)

    -- Randomly toggle S2 / S3 PTR
    if tick % 250 == 0 then
      local s3 = (math.random(2) == 1)
      env.cfg.seasonMode = s3 and "season3_ptr" or "season2_live"
      env.cfg.season3Experimental = s3
      env.cfg.activeProfile = (sz <= 5) and "mythic_plus" or "raid"
    end

    -- Inject adversarial unit states
    local n_mut = (sz > 0) and math.min(sz, 4) or 0
    for _ = 1, n_mut do
      local idx = math.random(sz)
      local u = pool[idx]
      local mode = math.random(20)
      if mode == 1 then
        u._hp = 0 / 0
      elseif mode == 2 then
        u._hp = math.huge
      elseif mode == 3 then
        u._hp = -50000
      elseif mode == 4 then
        u._max_hp = 0
      elseif mode == 5 then
        u._dead = true; u._hp = 0
      elseif mode == 6 then
        u._dead = false; u._ghost = false; u._max_hp = 1000000; u._hp = math.random(1, 100) * 10000
      elseif mode == 7 then
        u._shield = (math.random(2) == 1) and (0 / 0) or math.random(0, 400000)
      elseif mode == 8 then
        u._pos = { x = math.random(-60, 60), y = math.random(-60, 60), z = 0 }
      elseif mode == 9 then
        u._buffs = {
          { spell_id = 119611, name = "Renewing Mist", remaining = math.random(-2, 20), duration = 20, caster = (math.random(2) == 1) and env.self_unit or cohealer },
        }
      else
        u._dead = false
        u._max_hp = 1000000
        u._hp = math.random(10, 100) * 10000
      end
    end

    -- Player states
    local pm = math.random(25)
    if pm == 1 then
      env.self_unit._dead = true; env.self_unit._hp = 0
    elseif pm == 2 then
      env.self_unit._powers[0] = 0 / 0
    elseif pm == 3 then
      env.self_unit._powers[0] = -1000
    else
      env.self_unit._dead = false
      env.self_unit._powers[0] = math.random(0, 100000)
      env.self_unit._moving = (math.random(3) == 1)
    end

    -- Occasional timer churn & graphics faults
    if tick % 100 == 0 then
      env.encounter_state:on_timer_start("BigWigs", "rnd_" .. tostring(tick % 10), 455000 + (tick % 5), math.random(2, 20), (tick % 2 == 0) and "Void Nova" or "Tank Slam")
    end
    if tick % 300 == 0 then
      env.adapter:set_graphics_fault((math.random(2) == 1) and true or nil)
    end

    local cs, roster, enc, _, _, _, _, rec = step_analysis(env, 240)
    if rec.manual_control ~= true then manual_violations = manual_violations + 1 end
    if not is_finite(rec.confidence) or rec.confidence < 0 or rec.confidence > 1 then
      non_finite_conf = non_finite_conf + 1
    end
    if type(rec.reason_code) ~= "string" or rec.reason_code == "" then
      empty_reason = empty_reason + 1
    end

    if tick % 200 == 0 then
      draws_run = draws_run + 1
      env.draw_engine:render({ roster = roster, encounter = enc, player_pos = cs.pos, now = now }, env.cfg)
      env.adapter:clear_draw_calls()
    end
  end

  for i = 1, iterations do
    local ok, err = pcall(body, i)
    if not ok then
      exceptions = exceptions + 1
      last_err = tostring(err)
      if exceptions <= 5 then
        io.write(string.format("  [FUZZ ERR #%d @ %d] %s\n", exceptions, i, last_err))
      end
    end
  end

  local elapsed_sec = os.clock() - t_start
  io.write(string.format(
    "Part 1 — Fuzz (%d transitions, %.2fs, %d draws):\n  exceptions=%d | manual_violations=%d | bad_conf=%d | empty_reason=%d\n",
    iterations, elapsed_sec, draws_run, exceptions, manual_violations, non_finite_conf, empty_reason
  ))
  return (exceptions == 0 and manual_violations == 0 and non_finite_conf == 0 and empty_reason == 0)
end

-- ============================================================================
-- Part 2: 100,000 Analytical 40-Player Endurance Updates
-- ============================================================================
local function run_endurance(warmup, ticks)
  local now = 100.0
  local env = setup_env(40, now)
  local members = env.members

  local function mutate(tick)
    now = now + 0.05
    env.adapter:set_time(now)
    for i = 1, 40 do
      local u = members[i]
      if not u._dead then
        local wave = math.sin((tick * 0.17) + (i * 0.65))
        local pct = 68 + wave * 24
        if i == 2 then pct = 45 + wave * 20 end
        u._hp = u._max_hp * (pct * 0.01)
      end
    end
    env.self_unit._powers[0] = math.max(15000, 95000 - ((tick * 120) % 70000))
    if tick % 200 == 0 then
      env.encounter_state:on_timer_start("BigWigs", "raid_nova", 455001, 14.0, "Void Nova")
      env.encounter_state:on_timer_start("BigWigs", "tank_slam", 455002, 8.0, "Tank Slam")
    end
  end

  for w = 1, warmup do
    mutate(w)
    step_analysis(env, 360)
  end

  local mem_t0 = gc_kb()
  local mem_at = { [0] = mem_t0 }
  local samples_us = {}
  local exceptions = 0
  local spikes_gt_5ms = 0
  local t_cpu_start = os.clock()

  for i = 1, ticks do
    mutate(warmup + i)
    local t0 = os.clock()
    local ok, cs, roster, enc, health, mana, cds, pred, rec, spec = pcall(step_analysis, env, 360)
    local t1 = os.clock()
    if not ok then
      exceptions = exceptions + 1
    else
      env.telemetry:record({
        t = now, combat = cs, roster = roster, health = health, mana = mana,
        cooldowns = cds, encounter = enc, prediction = pred, rec = rec,
        active_spec = spec, cfg = env.cfg,
      })
    end
    local us = (t1 - t0) * 1e6
    samples_us[i] = us
    if us > 5000.0 then spikes_gt_5ms = spikes_gt_5ms + 1 end
    if i == 2000 or i == 10000 or i == 50000 or i == ticks then
      mem_at[i] = gc_kb()
    end
  end

  local total_cpu_sec = os.clock() - t_cpu_start
  local stats = Util.percentiles(samples_us)
  -- Release sample table before measuring true engine retention
  samples_us = nil
  local mem_after_free = gc_kb()

  local hp_trends_n = count_keys(env.health_analysis._hp_trends)
  local talent_cache_n = count_keys(env.combat_state._talent_cache)
  local timers_n = count_keys(env.encounter_state._timers)
  local missing_n = count_keys(env.group_state._missing_since)
  local tdiag = env.telemetry:diagnostic_summary()
  local tb = tdiag.buffers
  local bounds_ok = (hp_trends_n <= 64 and talent_cache_n <= 16 and timers_n <= 64 and missing_n <= 64)

  local mem2k = mem_at[2000] or mem_at[ticks]
  local mem10k = mem_at[10000] or mem_at[ticks]
  local mem50k = mem_at[50000] or mem_at[ticks]
  local mem_end = mem_at[ticks]
  local steady_kb = mem_after_free - mem_t0
  local mean_ms = stats.mean * 0.001
  local cpu_10hz = (mean_ms / 100.0) * 100.0
  local cpu_20hz = (mean_ms / 50.0) * 100.0

  io.write(string.format(
    "Part 2 — Endurance (40p, warmup=%d, ticks=%d, cpu=%.2fs):\n" ..
    "  latency us (ms): min=%.1f (%.3f) | med=%.1f (%.3f) | mean=%.1f (%.3f) | p95=%.1f (%.3f) | p99=%.1f (%.3f) | max=%.1f (%.3f)\n" ..
    "  spikes>5ms=%d | exceptions=%d | est_cpu_10Hz=%.2f%% | est_cpu_20Hz=%.2f%%\n" ..
    "  memory post-GC incl samples_us (KB): t0=%.1f -> t2k=%.1f -> t10k=%.1f -> t50k=%.1f -> tEnd=%.1f | after samples_us freed=%.1f KB (net vs t0=%+.1f KB)\n" ..
    "  bounds: _hp_trends=%d/64 _talent_cache=%d/16 _timers=%d/64 _missing_since=%d/64 | bounds_ok=%s\n" ..
    "  telemetry rings: snaps=%d/%d recs=%d/%d events=%d/%d\n",
    warmup, ticks, total_cpu_sec,
    stats.min, stats.min * 0.001,
    stats.median, stats.median * 0.001,
    stats.mean, mean_ms,
    stats.p95, stats.p95 * 0.001,
    stats.p99, stats.p99 * 0.001,
    stats.max, stats.max * 0.001,
    spikes_gt_5ms, exceptions, cpu_10hz, cpu_20hz,
    mem_t0, mem2k, mem10k, mem50k, mem_end, mem_after_free, steady_kb,
    hp_trends_n, talent_cache_n, timers_n, missing_n, tostring(bounds_ok),
    tb.snapshots.count, tb.snapshots.capacity,
    tb.recommendations.count, tb.recommendations.capacity,
    tb.events.count, tb.events.capacity
  ))
  return (exceptions == 0 and bounds_ok and steady_kb < 2048.0)
end

-- ============================================================================
-- Part 3: 40-Scenario Prediction Validation ({1, 3, 5, 10, 30}s)
-- ============================================================================
local function pearson_r(xs, ys)
  local n = #xs
  if n < 2 then return 0 end
  local sx, sy = 0, 0
  for i = 1, n do sx = sx + xs[i]; sy = sy + ys[i] end
  local mx, my = sx / n, sy / n
  local num, dx2, dy2 = 0, 0, 0
  for i = 1, n do
    local dx = xs[i] - mx
    local dy = ys[i] - my
    num = num + dx * dy
    dx2 = dx2 + dx * dx
    dy2 = dy2 + dy * dy
  end
  local den = math.sqrt(dx2 * dy2)
  if den <= 1e-12 then return 0 end
  return num / den
end

local function run_prediction_validation()
  local horizons = { 1, 3, 5, 10, 30 }
  local pe = PredictionEngine.new()
  local cfg = Config.default_config()
  local errs_by_h, confs_by_h, uncs_by_h = {}, {}, {}
  for i = 1, #horizons do
    errs_by_h[horizons[i]] = {}
    confs_by_h[horizons[i]] = {}
    uncs_by_h[horizons[i]] = {}
  end

  for s = 1, 40 do
    local high_info = (s <= 20)
    local start_hp = 72 + ((s % 5) * 4)
    local true_slope = -(1.2 + ((s % 4) * 0.6))
    local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = start_hp })
    local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
    if not high_info then
      adapter:degrade("health_prediction")
    end
    local roster = GroupState.new(adapter):scan(cfg, nil, adapter)
    local health = HealthAnalysis.new():analyze(roster, nil, nil, cfg)
    health.sample_count = high_info and 12 or 1
    health.group_pct_per_sec = high_info and true_slope or 0.0
    local enc = high_info and { has_timeline_data = true, damage_timeline = (s % 4 == 0) and { { name = "Nova", eta_sec = 4.0, severity = "high", category = "raid_damage" } } or {} } or nil
    local mana = high_info and { sample_count = 12, mana_pct = 80, net_pct_per_sec = 0.4 } or nil
    local pred = pe:predict(roster, health, mana, enc, cfg)

    for i = 1, #horizons do
      local h = horizons[i]
      local snap = pred.by_horizon[h]
      local eff_h = (h <= 5) and h or (5 + (h - 5) * 0.35)
      local noise = high_info and (((s % 3) - 1) * 0.4 * (h / 10.0 + 0.5)) or (-(3.0 + (s % 5) * 1.1) * (1.0 + h / 15.0))
      local realized = Util.clamp(start_hp + true_slope * eff_h + noise, 0, 100)
      local ae = math.abs(snap.projected_group_hp_pct - realized)
      errs_by_h[h][s] = ae
      confs_by_h[h][s] = snap.confidence
      uncs_by_h[h][s] = snap.uncertainty
    end
  end

  io.write("Part 3 — Prediction Validation (40 synthetic scenarios: 20 high-info + 20 degraded):\n")
  io.write("  H(s) |   MAE%  |  RMSE%  | mean_unc | mean_conf | pearson_r(conf,|err|)\n")
  io.write("  -----+---------+---------+----------+-----------+----------------------\n")
  for i = 1, #horizons do
    local h = horizons[i]
    local errs, confs, uncs = errs_by_h[h], confs_by_h[h], uncs_by_h[h]
    local sum_e, sum_e2, sum_c, sum_u = 0, 0, 0, 0
    for s = 1, 40 do
      sum_e = sum_e + errs[s]
      sum_e2 = sum_e2 + errs[s] * errs[s]
      sum_c = sum_c + confs[s]
      sum_u = sum_u + uncs[s]
    end
    local mae = sum_e / 40
    local rmse = math.sqrt(sum_e2 / 40)
    local r = pearson_r(confs, errs)
    io.write(string.format("  %3ds | %7.3f | %7.3f | %8.4f | %9.4f | %+.4f\n",
      h, mae, rmse, sum_u / 40, sum_c / 40, r))
  end
  return true
end

-- Parse CLI flags
local fuzz_n = 100000
local end_n = 100000
local warmup_n = 500
if type(arg) == "table" then
  for i = 1, #arg do
    local a = tostring(arg[i] or "")
    local fn = string.match(a, "^%-%-fuzz=(%d+)$")
    local en = string.match(a, "^%-%-endurance=(%d+)$")
    local wn = string.match(a, "^%-%-warmup=(%d+)$")
    if fn ~= nil then fuzz_n = tonumber(fn) end
    if en ~= nil then end_n = tonumber(en) end
    if wn ~= nil then warmup_n = tonumber(wn) end
  end
end

io.write(string.format("=== SylvanasHealingSuite %s Phase 2 Stress & Validation (%s) ===\n", Config.SUITE_VERSION, runtime_name()))
local ok1 = run_fuzz(fuzz_n)
local ok2 = run_endurance(warmup_n, end_n)
local ok3 = run_prediction_validation()
io.write(string.format("OVERALL: fuzz=%s endurance=%s prediction=%s\n", tostring(ok1), tostring(ok2), tostring(ok3)))
if not (ok1 and ok2 and ok3) then
  os.exit(1)
end
os.exit(0)
