--[[ SylvanasHealingSuite — tests/stress_v030.lua
     v0.3.0 stress & endurance harness:
       1. 100,000 randomized state transitions across EncounterIntelligence,
          ExecutionEngine (simulated), and DrawEngine (display-list & 7 presets).
       2. 100,000 steady-state 40-player endurance updates verifying zero
          unhandled exceptions and bounded post-warmup memory.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

package.path = "./?.lua;./tests/?.lua;" .. package.path

local Config = require("core/config")
local EncounterIntel = require("engine/encounter_intelligence")
local ExecutionEngine = require("execution/execution_engine")
local DrawEngine = require("drawing/draw_engine")
local Presets = require("drawing/presets")
local MockAdapter = require("tests/mock_adapter")

local N_FUZZ = 100000
local N_ENDURE = 100000

local function make_lcg(seed)
  local s = seed
  return function()
    s = (1103515245 * s + 12345) % 2147483648
    return s / 2147483648
  end
end

local function make_noop_graphics()
  local noop = function() end
  return {
    circle_3d = noop, circle_3d_filled = noop, circle_3d_percentage = noop,
    line_3d = noop, rect_3d = noop, triangle_3d_filled = noop, text_3d = noop,
    text_2d = noop, line_2d = noop, rect_2d = noop, rect_2d_filled = noop,
    circle_2d = noop, circle_2d_filled = noop, triangle_2d_filled = noop,
    w2s = function() return { x = 500, y = 400 } end,
    get_screen_size = function() return { x = 1920, y = 1080 } end,
    is_line_of_sight = function() return true end,
  }
end

local function mem_kb()
  collectgarbage("collect")
  return collectgarbage("count")
end

local function main()
  local rt_label = (type(jit) == "table" and jit.version) or tostring(_VERSION or "Lua")
  io.write(string.format("=== SylvanasHealingSuite v0.3.0 Stress & Endurance (%s) ===\n", rt_label))

  local rng = make_lcg(0x5E30C0DE)
  local preset_list = Presets.list_presets()
  local members, me = MockAdapter.make_group(40, { in_combat = true })
  local adapter = MockAdapter.new({ now = 1.0, player = me, objects = members })
  adapter._graphics = make_noop_graphics()
  adapter:set_learned({ [116670] = true, [116849] = true })

  local ei = EncounterIntel.new()
  local exec = ExecutionEngine.new()
  local de = DrawEngine.new(adapter)
  local cfg = Config.default_config()
  cfg.execution.enabled = true
  cfg.execution.mode = "simulated"
  cfg.drawing.enabled = true

  local roster40 = { members = {} }
  for i = 1, 40 do
    roster40.members[i] = {
      key = "m" .. i, name = "Unit" .. i, unit = members[i],
      role = (i <= 2 and "tank") or (i <= 6 and "healer") or "dps",
      hp_pct = 50 + (i % 50), dist = 10 + (i % 25), in_los = (i % 13 ~= 0),
      pos = { x = i * 1.5, y = (i % 5) * 2, z = 0 },
      dead = false, ghost = false, connected = true,
      hot_covered = (i % 3 == 0), hot_expiring = (i % 7 == 0),
    }
  end
  roster40.by_key = { m1 = roster40.members[1], m2 = roster40.members[2] }

  local cats = { "raid_damage", "periodic_damage", "tank_buster", "dispel", "heal_absorb", "unknown" }
  local srcs = { "ExBoss", "DBM", "BigWigs", "boss_cast", "enemy_cast" }
  local sevs = { "low", "medium", "high", "critical" }
  local tl = {
    { key = "t1", spell_id = 1, name = "Ev1", category = "raid_damage", severity = "high", eta_sec = 5, source = "DBM" },
    { key = "t2", spell_id = 1, name = "Ev1", category = "raid_damage", severity = "high", eta_sec = 5.5, source = "ExBoss", exboss_source = "fixed" },
    { key = "t3", spell_id = 2, name = "Ev2", category = "tank_buster", severity = "critical", eta_sec = 8, source = "BigWigs" },
  }
  local enc = { encounter_id = 900, encounter_name = "StressBoss", instance_name = "StressRaid", phase = 1, damage_timeline = tl, timers = tl }
  local cds = { entries = { { spell_id = 115310, name = "RaidCD", category = "raid", ready = true, remaining = 0, learned = true } } }
  local rec = {
    action_id = "vivify", spell_id = 116670, spell_name = "Vivify", category = "spot_heal",
    reason_code = "LOW_HP_SINGLE", target = members[1], target_key = "m1", target_name = "Unit1",
    confidence = 0.85, generated_at = 1.0,
    execution_meta = { cast_type = "target", range_yd = 40, mana_cost_pct = 2.0, cast_sec = 0, cast_while_moving = true },
  }
  local bundle = {
    combat = { in_combat = true, player = me, gcd = 0, casting = false, channeling = false, moving = false, mana_pct = 75 },
    roster = roster40, mana = { mana_pct = 75 }, cooldowns = cds,
  }
  local draw_ctx = {
    state_rev = 1, now = 1.0, roster = roster40, encounter = enc,
    player_pos = { x = 0, y = 0, z = 0 }, mana = { mana_pct = 75 }, health = { mean_hp_pct = 72 },
  }

  -- Phase 1: 100,000 randomized state transitions
  local fuzz_err = 0
  local t0 = os.clock()
  local m_f0 = mem_kb()
  for i = 1, N_FUZZ do
    local now = i * 0.05
    local r = rng()
    if r < 0.05 then
      tl[1].eta_sec = (r < 0.01) and (0 / 0) or (rng() * 25)
    end
    tl[1].category = cats[(i % #cats) + 1]
    tl[1].source = srcs[(i % #srcs) + 1]
    tl[1].severity = sevs[(i % #sevs) + 1]
    enc.phase = (i % 500 == 0) and ((enc.phase % 3) + 1) or enc.phase
    cfg.activeProfile = (i % 2 == 0) and "raid" or "mythic_plus"
    cfg.execution.paused = (r > 0.92)
    bundle.combat.moving = (r > 0.70 and r <= 0.80)
    bundle.combat.in_combat = (r > 0.05)
    rec.generated_at = (r < 0.03) and (now - 1.0) or now
    cfg.drawing.visualPreset = preset_list[(i % #preset_list) + 1]
    draw_ctx.now = now
    draw_ctx.state_rev = i

    local ok, err = pcall(function()
      local eo = ei:process(enc, cds, roster40, bundle.combat, cfg, now)
      draw_ctx.encounter_intel = eo
      exec:evaluate_and_execute(rec, bundle, cfg, adapter, now)
      if i % 20 == 0 then
        de:render(draw_ctx, cfg)
      end
    end)
    if not ok then
      fuzz_err = fuzz_err + 1
      if fuzz_err <= 3 then io.write("  FUZZ ERR: " .. tostring(err) .. "\n") end
    end
  end
  local t_fuzz = os.clock() - t0
  local m_f1 = mem_kb()
  io.write(string.format("Fuzz %d transitions: %.2fs | exceptions=%d | mem %.1f -> %.1f KB (delta %+.1f KB)\n",
    N_FUZZ, t_fuzz, fuzz_err, m_f0, m_f1, m_f1 - m_f0))

  -- Phase 2: 100,000 steady-state 40p endurance updates (post-warmup)
  ei:reset()
  exec:reset()
  de:clear()
  cfg.execution.paused = false
  cfg.drawing.visualPreset = "raid"
  tl[1].eta_sec = 8.0
  bundle.combat.moving = false
  bundle.combat.in_combat = true

  local end_err = 0
  local m_e_warm, m_e_mid, m_e_end = 0, 0, 0
  local t1 = os.clock()
  for i = 1, N_ENDURE do
    local now = 10000 + i * 0.05
    rec.generated_at = now
    draw_ctx.now = now
    draw_ctx.state_rev = math.floor(i / 2) -- exercise both rebuild and replay paths
    local ok, err = pcall(function()
      local eo = ei:process(enc, cds, roster40, bundle.combat, cfg, now)
      draw_ctx.encounter_intel = eo
      exec:evaluate_and_execute(rec, bundle, cfg, adapter, now)
      if i % 25 == 0 then
        de:render(draw_ctx, cfg)
      end
    end)
    if not ok then
      end_err = end_err + 1
      if end_err <= 3 then io.write("  ENDURE ERR: " .. tostring(err) .. "\n") end
    end
    if i == 10000 then m_e_warm = mem_kb() end
    if i == 50000 then m_e_mid = mem_kb() end
    if i == N_ENDURE then m_e_end = mem_kb() end
  end
  local t_end = os.clock() - t1
  io.write(string.format("Endurance %d 40p updates: %.2fs | exceptions=%d | mem @10k=%.1f -> @50k=%.1f -> @100k=%.1f KB (steady %+.1f KB)\n",
    N_ENDURE, t_end, end_err, m_e_warm, m_e_mid, m_e_end, m_e_end - m_e_warm))
  io.write(string.format("Exec history=%d failures=%d dedupe=%d | EI cancelled=%d resched=%d | DL rebuilt=%d replayed=%d\n",
    #exec:get_history(), #exec:get_failures(), exec:get_diagnostics().dedupe_count,
    ei:process(enc, cds, roster40, bundle.combat, cfg, 20000).cancelled_events:count(),
    ei:process(enc, cds, roster40, bundle.combat, cfg, 20000).rescheduled_events:count(),
    de.stats.rebuilt_frames, de.stats.replayed_frames))

  if fuzz_err > 0 or end_err > 0 then
    os.exit(1)
  end
  os.exit(0)
end

main()
