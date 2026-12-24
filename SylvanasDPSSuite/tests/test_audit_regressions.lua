--[[ SylvanasDPSSuite — tests/test_audit_regressions.lua
     Adversarial regression suite reproducing every confirmed defect from the
     v1.0.0 engineering audit (SimC semantics, taint propagation, parser validation,
     replay completeness, runtime fail-safe, API contracts, security, memory
     bounds, telemetry integrity, UI state sync, and combat logic edge cases). ]]

local T              = require("tests/test_framework")
local MockAdapter    = require("tests/mock_adapter")
local Util           = require("core/util")
local Config         = require("core/config")
local Persistence    = require("core/persistence")
local APIAdapter     = require("core/api_adapter")
local RuntimeManager = require("core/runtime_manager")
local CombatState    = require("engine/combat_state")
local TargetEval     = require("engine/target_eval")
local Encounter      = require("engine/encounter_engine")
local Defensive      = require("engine/defensive_engine")
local Interrupt      = require("engine/interrupt_engine")
local APLEngine      = require("engine/apl_engine")
local Telemetry      = require("telemetry/telemetry")
local Replay         = require("telemetry/replay")
local AstroUI        = require("ui/astro_ui")
local Panels         = require("ui/panels")

local function eval_single_expr(expr, resolver)
  local apl = APLEngine.parse_apl({
    "actions=variable,name=out,value=" .. expr,
    "actions+=/pass_action,if=" .. expr,
  })
  local ev = APLEngine.new_evaluator(resolver or function() return 0, false, "unmapped" end)
  local hit = ev:run(apl, {})
  return ev._vars.out, (hit ~= nil and hit.action == "pass_action"), ev:unsupported_list()
end

T.suite("Audit Regression Suite (Confirmed Defects)", function()
  -- AUDIT-01: Reversed SimC min (>?) and max (<?) operators
  T.test("AUDIT-01: SimC >? is MIN and <? is MAX (per simc expressions.cpp)", function()
    local min_val = eval_single_expr("8>?20")
    local max_val = eval_single_expr("8<?20")
    T.eq(min_val, 8, "8>?20 must evaluate to min(8,20)=8")
    T.eq(max_val, 20, "8<?20 must evaluate to max(8,20)=20")

    -- Gameplay case: Scent of Blood cap on 2 targets: (2*2*2>?20) == 8, so 8 stacks satisfies >=8
    local apl = APLEngine.parse_apl({
      "actions=deathmark,if=buff.scent_of_blood.stack>=(2*talent.scent_of_blood.rank*spell_targets.fan_of_knives>?20)",
    })
    local ev = APLEngine.new_evaluator(function(ident)
      if ident == "buff.scent_of_blood.stack" then return 8, true end
      if ident == "talent.scent_of_blood.rank" then return 2, true end
      if ident == "spell_targets.fan_of_knives" then return 2, true end
      return 0, false
    end)
    local hit = ev:run(apl, {})
    T.ok(hit ~= nil and hit.action == "deathmark", "8 stacks must satisfy >= (4*2 >? 20) == 8")
  end)

  -- AUDIT-02: SimC division (%) and modulus (%%), plus floor/ceil/XOR/unary +/@
  T.test("AUDIT-02: SimC % division, %% fmod modulus, ^ XOR, floor/ceil, unary +/@", function()
    local div_val, div_ok, div_unsup = eval_single_expr("3%2")
    T.eq(div_val, 1.5, "3%2 must equal 1.5")
    T.eq(div_ok, true)
    T.eq(#div_unsup, 0, "% must not be flagged unsupported")

    local mod_val, mod_ok, mod_unsup = eval_single_expr("9%%2.5")
    T.eq(mod_val, 1.5, "9%%2.5 must equal 1.5")
    T.eq(mod_ok, true)
    T.eq(#mod_unsup, 0, "%% must not be flagged unsupported")

    local neg_mod = eval_single_expr("-9%%2.5")
    T.eq(neg_mod, -1.5, "SimC %% must preserve dividend sign (fmod)")

    local div0 = eval_single_expr("10%0")
    T.eq(div0, 0, "division by zero must safely yield 0")

    local xor1 = eval_single_expr("1^0")
    local xor0 = eval_single_expr("1^1")
    T.eq(xor1, 1, "1^0 must equal 1")
    T.eq(xor0, 0, "1^1 must equal 0")

    local fl = eval_single_expr("floor(-2.5)")
    local cl = eval_single_expr("ceil(2.1)")
    local ab = eval_single_expr("@(-7)")
    T.eq(fl, -3, "floor(-2.5) must equal -3")
    T.eq(cl, 3, "ceil(2.1) must equal 3")
    T.eq(ab, 7, "@(-7) must equal 7")

    -- Slash '/' inside an expression is NOT valid SimC division; must be rejected
    local _, slash_ok, slash_unsup = eval_single_expr("10/2")
    T.eq(slash_ok, false, "'/' inside SimC expression must not silently evaluate as valid")
    T.gt(#slash_unsup, 0, "'/' must be recorded as unsupported/syntax error")
  end)

  -- AUDIT-03: Parser must validate complete token consumption & balanced parentheses
  T.test("AUDIT-03: Parser rejects unbalanced parens, trailing garbage, and truncated ops", function()
    local cases = {
      "(1+2",
      "1+2)",
      "1 2",
      "combo_points>=5 trailing_junk",
      "combo_points>=",
      "1+",
      "()",
    }
    local resolver = function(ident)
      if ident == "combo_points" then return 5, true end
      return 0, false
    end
    for _, expr in ipairs(cases) do
      local apl = APLEngine.parse_apl({ "actions=envenom,if=" .. expr })
      local ev = APLEngine.new_evaluator(resolver)
      local hit = ev:run(apl, {})
      T.eq(hit, nil, "Malformed expression '" .. expr .. "' must NOT evaluate as true")
      T.gt(#ev:unsupported_list(), 0, "Malformed expression '" .. expr .. "' must report parse/syntax error")
    end
  end)

  -- AUDIT-04: Unsupported expressions must NOT produce true conditions via 0-substitution
  T.test("AUDIT-04: Unsupported tokens taint expressions (Kleene 3-valued logic)", function()
    local resolver = function(ident)
      if ident == "combo_points" then return 5, true end
      return 0, false, "unmapped_simc_token"
    end
    local must_fail = {
      "!buff.unknown.up",
      "buff.unknown.remains<=5",
      "buff.unknown.stack=0",
      "combo_points>=5&raid_event.adds.in>10",
      "!(raid_event.adds.in<=30)",
      "0|buff.unknown.up",
    }
    for _, expr in ipairs(must_fail) do
      local apl = APLEngine.parse_apl({ "actions=envenom,if=" .. expr })
      local ev = APLEngine.new_evaluator(resolver)
      local hit = ev:run(apl, {})
      T.eq(hit, nil, "Tainted condition '" .. expr .. "' must NOT evaluate to true")
      T.gt(#ev:unsupported_list(), 0, "Unsupported token in '" .. expr .. "' must be reported")
    end

    -- Known-true OR branch and known-false AND branch short-circuit cleanly
    local apl_or = APLEngine.parse_apl({ "actions=envenom,if=combo_points>=5|buff.unknown.up" })
    local ev_or = APLEngine.new_evaluator(resolver)
    local hit_or = ev_or:run(apl_or, {})
    T.ok(hit_or ~= nil and hit_or.action == "envenom", "true | unknown must short-circuit to true")

    -- Taint must also propagate through APL variables
    local apl_var = APLEngine.parse_apl({
      "actions=variable,name=bad,value=buff.unknown.up",
      "actions+=/envenom,if=!variable.bad",
    })
    local ev_var = APLEngine.new_evaluator(resolver)
    local hit_var = ev_var:run(apl_var, {})
    T.eq(hit_var, nil, "!variable.bad must remain tainted and not pass")
  end)

  -- AUDIT-05: Full SimulationCraft variable operation semantics
  T.test("AUDIT-05: SimC variable op=set/add/sub/mul/div/pow/mod/min/max/floor/ceil/reset/setif", function()
    local apl = APLEngine.parse_apl({
      "actions=variable,name=v,default=10,op=add,value=5",          -- 15
      "actions+=/variable,name=v,op=sub,value=3",                   -- 12
      "actions+=/variable,name=v,op=mul,value=2",                   -- 24
      "actions+=/variable,name=v,op=div,value=5",                   -- 4.8
      "actions+=/variable,name=v,op=floor",                         -- 4
      "actions+=/variable,name=v,op=pow,value=2",                   -- 16
      "actions+=/variable,name=v,op=mod,value=5",                   -- 1
      "actions+=/variable,name=v,op=max,value=3.2",                 -- 3.2
      "actions+=/variable,name=v,op=ceil",                          -- 4
      "actions+=/variable,name=v,op=min,value=2",                   -- 2
      "actions+=/variable,name=res,op=set,value=variable.v",        -- save 2
      "actions+=/variable,name=v,op=reset",                         -- reset to default 10
      "actions+=/variable,name=cond_t,op=setif,condition=variable.v=10,value=77,value_else=88",
      "actions+=/variable,name=cond_f,op=setif,condition=variable.v=99,value=77,value_else=88",
      "actions+=/variable,name=div0,default=5,op=div,value=0",      -- 0
      "actions+=/variable,name=bad_op,op=bogus_op,value=1",         -- unsupported op
      "actions+=/done,if=variable.res=2&variable.v=10&variable.cond_t=77&variable.cond_f=88&variable.div0=0",
    })
    local ev = APLEngine.new_evaluator(function() return 0, false end)
    local hit = ev:run(apl, {})
    T.ok(hit ~= nil and hit.action == "done", "All variable ops must match SimC variable.cpp semantics")
    T.gt(#ev:unsupported_list(), 0, "Unknown variable op=bogus_op must be reported as unsupported")
  end)

  -- AUDIT-06: Replay determinism must compare full recommendation payload, not just 3 fields
  T.test("AUDIT-06: Replay traces_equal detects differences in reason, category, target, overrides, rejected", function()
    local base = {
      {
        frame = 1, t = 100, action_id = "envenom", spell_id = 32645,
        category = "finisher", target_name = "Boss", reason_code = "ASSA_SPEND",
        reason = "Reason A", confidence = 0.94, hero_tree = "deathstalker",
        override_count = 1, encounter_overrides = { { reason_code = "ENC_A" } },
        alternatives_rejected = { { action_id = "deathmark", reason_code = "HOLD_A" } },
        unsupported_expressions = {},
      },
    }
    -- Different reason string
    local diff_reason = Util.deep_copy(base); diff_reason[1].reason = "Reason B"
    local same1 = Replay.traces_equal(base, diff_reason)
    T.eq(same1, false, "traces_equal must detect differing reason text")

    -- Different override list
    local diff_ov = Util.deep_copy(base); diff_ov[1].encounter_overrides[1].reason_code = "ENC_B"
    local same2 = Replay.traces_equal(base, diff_ov)
    T.eq(same2, false, "traces_equal must detect differing encounter_overrides")

    -- Different rejected alternatives
    local diff_rej = Util.deep_copy(base); diff_rej[1].alternatives_rejected[1].reason_code = "HOLD_B"
    local same3 = Replay.traces_equal(base, diff_rej)
    T.eq(same3, false, "traces_equal must detect differing alternatives_rejected")

    -- Different target_name
    local diff_tgt = Util.deep_copy(base); diff_tgt[1].target_name = "Add"
    local same4 = Replay.traces_equal(base, diff_tgt)
    T.eq(same4, false, "traces_equal must detect differing target_name")
  end)

  -- AUDIT-07: Stale recommendations must NOT survive runtime errors or suite disable
  T.test("AUDIT-07: RuntimeManager invalidates stale last_rec on runtime error and when disabled", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true,
      powers = { [3] = 80, [4] = 5 }, max_powers = { [3] = 100, [4] = 7 },
      buffs = { { buff_id = 32645, expire_time = 105, duration = 6, count = 1 } },
    })
    local boss = MockAdapter.make_unit({
      name = "Boss", hostile = true, is_boss = true, pos = { x = 2, y = 0, z = 0 }, ttd = 90,
      debuffs = {
        { buff_id = 703, expire_time = 115, duration = 18, count = 1 },
        { buff_id = 1943, expire_time = 120, duration = 24, count = 1 },
        { buff_id = 457129, expire_time = 150, duration = 60, count = 2 },
      },
    })
    player._target = boss
    local adapter = MockAdapter.new({
      now = 100, player = player, objects = { player, boss },
      learned = MockAdapter.default_assa_learned(),
    })
    local rt = RuntimeManager.new(adapter)
    local rec1 = rt:tick()
    T.eq(rec1.action_id, "deathmark")

    -- Inject a runtime fault inside rotation:evaluate
    local orig_eval = rt.rotation.evaluate
    rt.rotation.evaluate = function() error("simulated crash") end
    local rec_err = rt:tick()
    T.neq(rec_err.action_id, "deathmark", "Stale deathmark must NOT survive a runtime failure")
    T.eq(rec_err.action_id, "wait")
    T.eq(rec_err.reason_code, "RUNTIME_ERROR")
    T.eq(rt.last_rec.reason_code, "RUNTIME_ERROR")
    T.eq(rt.last_ctx, nil, "Stale last_ctx must be cleared on error")

    -- Recover and then disable suite
    rt.rotation.evaluate = orig_eval
    local rec_ok = rt:tick()
    T.eq(rec_ok.action_id, "deathmark")
    rt.config.runtime.enabled = false
    local rec_dis = rt:tick()
    T.neq(rec_dis.action_id, "deathmark", "Stale recommendation must NOT survive suite disable")
    T.eq(rec_dis.reason_code, "SUITE_DISABLED")
  end)

  -- AUDIT-08 & AUDIT-11 & LibStub: APIAdapter contract checks
  T.test("AUDIT-08/11/12: APIAdapter game_time_ms units, write_data_file false when missing, table LibStub", function()
    local orig_core = _G.core
    local bw_registered = false
    local fake_ace = {
      RegisterMessage = function(_listener, _ev, _fn) bw_registered = true end,
    }
    local fake_libstub = setmetatable({
      GetLibrary = function(_self, name)
        if name == "AceEvent-3.0" then return fake_ace end
        return nil
      end,
    }, {
      __call = function(self, name) return self:GetLibrary(name) end,
    })
    _G.core = {
      time = function() return 120.5 end,
      game_time = function() return 543210 end, -- Already in milliseconds per Sylvanas API
      game_ui = {
        get_global_env = function() return { LibStub = fake_libstub } end,
      },
    }
    local live = APIAdapter.create_live()
    -- game_time_ms must NOT multiply ms by 1000
    T.eq(live:game_time_ms(), 543210, "core.game_time() is already ms and must not be multiplied by 1000")
    -- write_data_file must return false when core.write_data_file is absent
    T.eq(live:write_data_file("test.lua", "data", "dir"), false, "write_data_file must return false when API absent")
    -- LibStub as callable table must be detected and registered for BigWigs
    local caps = live:capabilities()
    T.eq(caps.bigwigs, true, "Table-based WoW LibStub must be detected for BigWigs")
    local bstat = live:register_addon_bridges(function() end, function() end, function() end)
    T.eq(bstat.bigwigs, true, "BigWigs bridge must register with table-based LibStub")
    T.eq(bw_registered, true)
    _G.core = orig_core
  end)

  -- AUDIT-09 & AUDIT-23: EncounterEngine keyword fallback & BigWigs_StopBar cancel by text
  T.test("AUDIT-09/23: EncounterEngine keyword matching (no regex |) & BigWigs text cancellation", function()
    local adapter = MockAdapter.new({ now = 100 })
    local ee = Encounter.new(adapter)
    -- Unmapped spell_id (nil) with keyword bar text
    local ok1 = ee:ingest_timer("BigWigs", "bw_key_1", nil, 3.0, "Void Eruption")
    local ok2 = ee:ingest_timer("DBM", "dbm_key_1", nil, 2.5, "Sweeping Beam")
    T.eq(ok1, true, "Keyword 'eruption' must match 'Void Eruption' without spell ID")
    T.eq(ok2, true, "Keyword 'beam' must match 'Sweeping Beam' without spell ID")

    -- BigWigs_StopBar passes bar text ('Void Eruption'), not key ('bw_key_1')
    ee:cancel_timer("Void Eruption")
    local cs = CombatState.new(MockAdapter.new({ now = 100, player = MockAdapter.make_unit({ is_player = true }) }))
    local enc = ee:evaluate(cs:capture(Config.new()), { enemies = {} }, Config.new())
    T.eq(enc.flags.raid_damage_soon, false, "BigWigs cancel by bar text must remove timer stored by key")
    T.eq(enc.flags.forced_movement_soon, true)
  end)

  -- AUDIT-10: Aura duration (3600s poisons) & ms clock normalization + channel cast times
  T.test("AUDIT-10: CombatState preserves 3600s poison duration, normalizes game_time_ms auras, reads channel times", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true,
      buffs = {
        { buff_id = 2823, expire_time = 3700, duration = 3600, count = 1 }, -- 1h poison in seconds
        { buff_id = 32645, expire_time = 1805000, duration = 6000, count = 1 }, -- ms game_time clock (<1e7!)
      },
    })
    local adapter = MockAdapter.new({ now = 100, player = player, objects = { player } })
    -- Simulate real client where core.time()=100s and core.game_time()=1800000ms (30m uptime < 1e7)
    adapter.game_time_ms = function() return 1800000 end
    local cs = CombatState.new(adapter)
    local snap = cs:capture(Config.new())

    T.eq(snap.player.buffs[2823].duration, 3600, "3600s poison duration must NOT be divided by 1000")
    local env_rem = snap.player.buffs[32645].remains
    T.ok(env_rem >= 4.5 and env_rem <= 5.5, "ms-clock expire_time 1805000 vs game_time_ms 1800000 must yield ~5s, got " .. tostring(env_rem))
  end)

  -- AUDIT-13: Config/Persistence security (no code execution / string metatable DoS / type corruption) & keyword keys
  T.test("AUDIT-13: Pure-data parser blocks code/metatable DoS, validates schema types, and quotes Lua keyword keys", function()
    local cfg = Config.new()
    -- String-metatable DoS / function execution must be rejected without running Lua code
    local ok_dos = Config.import_profile(cfg, "return ('a'):rep(10000000)")
    T.eq(ok_dos, false, "Pure-data parser must reject method calls / expressions")
    local ok_loop = Config.import_profile(cfg, "while true do end")
    T.eq(ok_loop, false, "Pure-data parser must reject loops")

    -- Schema type corruption must not overwrite table fields with primitives
    local ok_bad_type = Config.import_profile(cfg, "return { runtime = 'broken', rotation = 42 }")
    T.eq(type(cfg.runtime), "table", "cfg.runtime must remain a table after malformed import")
    T.eq(type(cfg.rotation), "table", "cfg.rotation must remain a table after malformed import")
    T.eq(ok_bad_type, false, "Type-corrupted profile payload must be rejected")

    -- Reserved Lua keyword keys must serialize and round-trip cleanly
    local tbl = { ["end"] = 1, ["if"] = true, ["local"] = "ok", normal = 42 }
    local ser = Util.serialize_lua(tbl)
    local parsed, perr = Util.parse_lua_data(ser)
    T.ok(parsed ~= nil, "Serialized table with Lua keyword keys must parse cleanly: " .. tostring(perr))
    T.eq(parsed["end"], 1)
    T.eq(parsed["if"], true)
    T.eq(parsed["local"], "ok")
  end)

  -- AUDIT-15 & AUDIT-18: Empowered Garrote pmult expiry + bounded caches
  T.test("AUDIT-15/18: Expired empowered Garrote resets pmultiplier to 1.0 and prunes stale unit caches", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true,
      powers = { [3] = 80, [4] = 2 }, max_powers = { [3] = 100, [4] = 7 },
      buffs = {
        { buff_id = 1784, expire_time = 110, duration = 0, count = 1 }, -- Stealthed
        { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
        { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 },
        { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
      },
    })
    local boss = MockAdapter.make_unit({
      name = "Boss", hostile = true, is_boss = true, pos = { x = 2, y = 0, z = 0 }, ttd = 90,
      debuffs = {
        { buff_id = 1943, expire_time = 150, duration = 24, count = 1 },
        { buff_id = 457129, expire_time = 180, duration = 60, count = 2 },
      },
    })
    player._target = boss
    local adapter = MockAdapter.new({
      now = 100, player = player, objects = { player, boss },
      learned = MockAdapter.default_assa_learned(),
      cooldowns = { [360194] = 60, [385627] = 30, [1856] = 90, [5938] = 10 },
    })
    local rt = RuntimeManager.new(adapter)
    rt:tick()
    -- Cast empowered Garrote from Stealth
    rt:on_spell_cast(703, player, boss)
    T.eq(rt.combat_state:get_dot_pmultiplier(boss, 703, 18), 1.5)

    -- 25s later: Stealth gone AND Garrote expired (debuff absent from boss)
    adapter:set_time(125)
    player._buffs = {
      { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 },
      { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
    }
    local rec = rt:tick()
    T.eq(rec.action_id, "garrote", "After empowered Garrote expires, Rogue MUST reapply Garrote (not stuck at pmult=1.5)")
    T.eq(rt.combat_state:get_dot_pmultiplier(boss, 703, 0), 1.0)
  end)

  -- AUDIT-16: Telemetry JSON empty arrays, control char escaping, CSV quoting, OOC overcap reset
  T.test("AUDIT-16: Telemetry JSON valid empty arrays & control chars, CSV quoting, OOC overcap reset", function()
    local cfg = Config.new()
    local tm = Telemetry.new(cfg)
    local json = tm:export_json()
    T.contains(json, '"decisions":[]', "Empty decisions must serialize as JSON array []")
    T.contains(json, '"errors":[]', "Empty errors must serialize as JSON array []")

    -- Control characters < 0x20 must be \u00xx escaped in JSON
    local esc_json = Util.encode_json({ s = "a\001\027b" })
    T.contains(esc_json, "\\u0001")
    T.contains(esc_json, "\\u001b")

    -- CSV quoting when fields contain commas/quotes
    tm:record_tick(
      { now = 1, in_combat = true, player = { energy = 100, max_energy = 100, cp = 5, max_cp = 7, hp_pct = 100 } },
      { action_id = 'test,"comma"', spell_id = 1, reason_code = "R,1", eval_time_us = 10 },
      {}
    )
    local csv = tm:export_csv()
    T.contains(csv, '"test,""comma"""', "CSV must quote and escape embedded commas/quotes")

    -- Leaving combat resets last_energy so pull #2 tick #1 doesn't falsely count overcap
    tm:record_tick(
      { now = 2, in_combat = false, player = { energy = 100, max_energy = 100, cp = 0, max_cp = 7, hp_pct = 100 } },
      { action_id = "wait", spell_id = 0, reason_code = "OOC", eval_time_us = 5 },
      {}
    )
    tm:record_tick(
      { now = 10, in_combat = true, player = { energy = 100, max_energy = 100, cp = 0, max_cp = 7, hp_pct = 100 } },
      { action_id = "mutilate", spell_id = 1329, reason_code = "BUILD", eval_time_us = 5 },
      {}
    )
    T.eq(tm:summary().energy_overcap_events, 0, "First tick of new combat pull must not inherit previous pull's last_energy")
  end)

  -- AUDIT-17: UI state consistency (profile switch must NOT be clobbered on next sync; kb_cooldowns & rot_mode must work)
  T.test("AUDIT-17: UI profile switch pushes to menu elements; kb_cooldowns & rot_mode sync bidirectionally", function()
    local orig_core = _G.core
    local function make_cb(init)
      local st = init == true
      return {
        get_state = function() return st end,
        set = function(_, v) st = v == true end,
        set_state = function(_, v) st = v == true end,
        render = function() end,
      }
    end
    local function make_sl(init)
      local val = init
      return {
        get = function() return val end,
        set = function(_, v) val = v end,
        render = function() end,
      }
    end
    local function make_kb(init_toggle)
      local tog = init_toggle == true
      return {
        get_key_code = function() return 999 end,
        get_toggle_state = function() return tog end,
        set_toggle_state = function(_, v) tog = v == true end,
        render = function() end,
      }
    end
    local function make_combo(init_idx)
      local idx = init_idx
      return {
        get = function() return idx end,
        set = function(_, v) idx = v end,
        render = function() end,
      }
    end

    local created_els = {}
    _G.core = {
      menu = {
        tree_node = function() return { render = function() end } end,
        checkbox = function(def, id) local e = make_cb(def); created_els[id] = e; return e end,
        slider_int = function(_mn, _mx, def, id) local e = make_sl(def); created_els[id] = e; return e end,
        keybind = function(_k, def, id) local e = make_kb(def); created_els[id] = e; return e end,
        combobox = function(def, id) local e = make_combo(def); created_els[id] = e; return e end,
      },
      register_on_render_menu_callback = function() end,
      register_on_render_callback = function() end,
    }

    local adapter = MockAdapter.new({ now = 100 })
    local rt = RuntimeManager.new(adapter)
    local ui_ctrl = AstroUI.install(rt)

    -- 1) Apply Training Dummy profile (sets encounter.enabled=false, minTtdMajorCdSec=1)
    Config.apply_profile(rt.config, "training_dummy")
    if ui_ctrl.push_to_menu then ui_ctrl.push_to_menu() end
    -- Next frame sync MUST preserve profile values rather than clobbering them back to Raid defaults!
    ui_ctrl.sync()
    T.eq(rt.config.encounter.enabled, false, "Profile switch to training_dummy must survive next ui_ctrl.sync()")
    T.eq(rt.config.rotation.minTtdMajorCdSec, 1, "Slider minTtdMajorCdSec=1 must survive next ui_ctrl.sync()")

    -- 2) Toggling kb_cooldowns OFF must disable cooldowns
    created_els["sdps_kb_cooldowns"]:set_toggle_state(false)
    ui_ctrl.sync()
    T.eq(rt.config.rotation.useCooldowns, false, "Toggling kb_cooldowns must control cfg.rotation.useCooldowns")

    -- 3) Changing combo_rot_mode must update cfg.rotation.mode
    created_els["sdps_rot_mode"]:set(2) -- 1=auto, 2=single_target, 3=aoe (1-based Sylvanas combobox)
    ui_ctrl.sync()
    T.eq(rt.config.rotation.mode, "single_target", "combo_rot_mode must sync to cfg.rotation.mode")

    _G.core = orig_core
  end)

  -- AUDIT-19 & AUDIT-21: Action-scoped APL tokens, allowPooling=false, and LoS check
  T.test("AUDIT-19/21: Assassination respects allowPooling=false, LoS gate, and action-scoped APL refreshable", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true,
      powers = { [3] = 50, [4] = 5 }, max_powers = { [3] = 100, [4] = 7 },
      buffs = {
        { buff_id = 32645, expire_time = 105, duration = 6, count = 1 }, -- Envenom 5s left (would pool if allowPooling=true)
        { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
        { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 },
        { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
      },
    })
    local boss = MockAdapter.make_unit({
      name = "Boss", hostile = true, is_boss = true, pos = { x = 2, y = 0, z = 0 }, ttd = 90,
      debuffs = {
        { buff_id = 703, expire_time = 114, duration = 18, count = 1 },
        { buff_id = 1943, expire_time = 122, duration = 24, count = 1 },
        { buff_id = 457129, expire_time = 150, duration = 60, count = 2 },
      },
    })
    player._target = boss

    -- allowPooling = false must spend Envenom rather than pooling
    local adapter1 = MockAdapter.new({
      now = 100, player = player, objects = { player, boss },
      learned = MockAdapter.default_assa_learned(),
      cooldowns = { [360194] = 60, [385627] = 30, [1856] = 90, [5938] = 10 },
    })
    local rt1 = RuntimeManager.new(adapter1, { rotation = { allowPooling = false } })
    local rec1 = rt1:tick()
    T.neq(rec1.action_id, "pool_energy", "allowPooling=false must NOT recommend pool_energy")
    T.eq(rec1.spell_id, 32645)

    -- Out of LoS must NOT recommend melee attack through a wall
    local adapter2 = MockAdapter.new({
      now = 100, player = player, objects = { player, boss }, los = false,
      learned = MockAdapter.default_assa_learned(),
    })
    local rt2 = RuntimeManager.new(adapter2)
    local rec2 = rt2:tick()
    T.eq(rec2.reason_code, "ASSA_OUT_OF_LOS", "Target out of LoS must emit ASSA_OUT_OF_LOS wait")
  end)

  -- AUDIT-19b: DefensiveEngine Feint HP% fallback when health_prediction absent
  T.test("AUDIT-19b: DefensiveEngine Feint degrades to HP% threshold when health_prediction absent", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true, hp = 68000, max_hp = 100000,
      powers = { [3] = 80, [4] = 0 }, max_powers = { [3] = 100, [4] = 7 },
    })
    local adapter = MockAdapter.new({
      now = 100, player = player, learned = MockAdapter.default_assa_learned(),
    })
    adapter:degrade("health_prediction")
    local cs = CombatState.new(adapter)
    local de = Defensive.new(adapter)
    local cfg = Config.new()
    local rec = de:evaluate(cs:capture(cfg), { flags = {} }, cfg, cs)
    T.ok(rec ~= nil and rec.action_id == "feint", "Feint must degrade to HP% fallback (68% <= 75%) when health_prediction is absent")
  end)

  -- AUDIT-20: API contract scan on core/api_adapter.lua for explicitly forbidden APIs
  T.test("AUDIT-20: core/api_adapter.lua never calls documented absent Sylvanas APIs", function()
    local fh = assert(io.open("core/api_adapter.lua", "r"))
    local src = fh:read("*a")
    fh:close()
    local code = src:gsub("%-%-%[%[.-%]%]", ""):gsub("%-%-[^\n]*", "")
    local forbidden = {
      "get_all_players",
      "get_all_enemies",
      "get_aura_by_id",
      "register_on_combat_log_callback",
      "get_instance_info",
    }
    for _, fn_name in ipairs(forbidden) do
      T.eq(code:find(fn_name, 1, true), nil, "api_adapter.lua must never call forbidden API " .. fn_name)
    end
  end)

  -- AUDIT-10b: Channel cast start/end time and ms-clock normalization in TargetEval
  T.test("AUDIT-10b: TargetEval reads channel start/end times and normalizes ms cast timestamps", function()
    local player = MockAdapter.make_unit({ is_player = true, in_combat = true })
    local chan = MockAdapter.make_unit({
      name = "Channeler", hostile = true, pos = { x = 3, y = 0, z = 0 },
      is_channeling = true, interruptable = true, cast_spell_id = 481215,
    })
    chan.get_active_channel_cast_start_time = function() return 1800000 end
    chan.get_active_channel_cast_end_time = function() return 1804000 end
    local adapter = MockAdapter.new({ now = 100, player = player, objects = { player, chan } })
    adapter.game_time_ms = function() return 1802000 end
    local cs = CombatState.new(adapter)
    local te = TargetEval.new(adapter)
    local snap = cs:capture(Config.new())
    local res = te:evaluate(snap, Config.new())
    T.eq(#res.enemies, 1)
    local e = res.enemies[1]
    T.ok(e.cast_end > e.cast_start, "Channel start/end times must be extracted")
    T.ok(math.abs((e.cast_end - snap.now) - 2.0) < 0.2, "ms cast_end 1804000 vs game_time_ms 1802000 must normalize to now+2.0s, got " .. tostring(e.cast_end - snap.now))
  end)

  -- AUDIT-15b: Long-session memory bounds for TargetEval._hp_history and CombatState._empowered_dots
  T.test("AUDIT-15b: TargetEval._hp_history and CombatState._empowered_dots prune stale units over long sessions", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true,
      buffs = { { buff_id = 1784, expire_time = 200, duration = 0, count = 1 } },
    })
    local adapter = MockAdapter.new({ now = 100, player = player, objects = { player } })
    local cs = CombatState.new(adapter)
    local te = TargetEval.new(adapter)
    local cfg = Config.new()

    -- Sight 120 transient mobs at t=100
    for i = 1, 120 do
      local m = MockAdapter.make_unit({ name = "Add" .. i, hostile = true, pos = { x = 2, y = 0, z = 0 }, hp = 50000, max_hp = 100000 })
      adapter:set_objects({ player, m })
      local snap = cs:capture(cfg)
      te:evaluate(snap, cfg)
      cs:on_spell_cast(703, player, m)
    end

    -- Advance time by 90s with no old mobs present -> stale caches MUST be pruned
    adapter:set_time(190)
    adapter:set_objects({ player })
    local snap2 = cs:capture(cfg)
    te:evaluate(snap2, cfg)

    local hp_count = 0
    for _ in pairs(te._hp_history) do hp_count = hp_count + 1 end
    local dot_count = 0
    for _ in pairs(cs._empowered_dots) do dot_count = dot_count + 1 end
    T.eq(hp_count, 0, "Stale TargetEval._hp_history entries must be pruned after TTL (got " .. hp_count .. ")")
    T.eq(dot_count, 0, "Stale CombatState._empowered_dots entries must be pruned after TTL (got " .. dot_count .. ")")
  end)

  -- AUDIT-19c: Action-scoped APL tokens (rupture checks rupture's remains/refreshable, not garrote's)
  T.test("AUDIT-19c: Action-scoped APL tokens (remains/refreshable) resolve against current action's DoT", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true,
      powers = { [3] = 80, [4] = 7 }, max_powers = { [3] = 100, [4] = 7 },
      buffs = {
        { buff_id = 32645, expire_time = 104, duration = 6, count = 1 },
        { buff_id = 2823, expire_time = 3000, duration = 3600, count = 1 },
        { buff_id = 381664, expire_time = 3000, duration = 3600, count = 1 },
        { buff_id = 381637, expire_time = 3000, duration = 3600, count = 1 },
      },
    })
    -- Garrote is refreshable (2s left) & on CD, while Rupture has 22s left (NOT refreshable!)
    local boss = MockAdapter.make_unit({
      name = "Boss", hostile = true, is_boss = true, pos = { x = 2, y = 0, z = 0 }, ttd = 90,
      debuffs = {
        { buff_id = 703, expire_time = 102, duration = 18, count = 1 },
        { buff_id = 1943, expire_time = 122, duration = 24, count = 1 },
        { buff_id = 457129, expire_time = 150, duration = 60, count = 2 },
      },
    })
    player._target = boss
    local adapter = MockAdapter.new({
      now = 100, player = player, objects = { player, boss },
      learned = MockAdapter.default_assa_learned(),
      cooldowns = { [360194] = 60, [385627] = 30, [1856] = 90, [703] = 4, [5938] = 10 },
    })
    local rt = RuntimeManager.new(adapter)
    local rec = rt:tick()
    T.ok(rec.apl_parity ~= nil)
    T.neq(rec.apl_parity.action, "rupture", "APL rupture line must NOT fire when Garrote is refreshable (2s) but Rupture has 22s remaining")
  end)

  -- AUDIT-14: Recommend-mode player defensive cast activates lockout; tickThrottle handles clock reset
  T.test("AUDIT-14: Recommend-mode player defensive cast engages DefensiveEngine lockout & tickThrottle handles clock reset", function()
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true, hp = 50000, max_hp = 100000,
      powers = { [3] = 80, [4] = 2 }, max_powers = { [3] = 100, [4] = 7 },
    })
    local adapter = MockAdapter.new({
      now = 100, player = player, objects = { player },
      learned = MockAdapter.default_assa_learned(),
    })
    adapter:set_incoming(25000, 0, 25000)
    local rt = RuntimeManager.new(adapter, { runtime = { executionMode = "recommend", tickThrottleMs = 100 } })
    rt:tick()
    -- Player manually casts Cloak of Shadows (31224) at t=100
    rt:on_spell_cast(31224, player, player)
    -- At t=100.5 (within 1.25s lockout), even with physical spike & Cloak on CD, DefensiveEngine must honor lockout
    adapter:set_cooldown(31224, 60)
    adapter:set_incoming(30000, 30000, 0)
    adapter:set_time(100.5)
    local def_rec = rt.defensive:evaluate(rt.combat_state:capture(rt.config), { flags = {} }, rt.config, rt.combat_state)
    T.eq(def_rec, nil, "Manual defensive cast via on_spell_cast must engage DefensiveEngine lockout")

    -- Clock jumps backward (e.g. t=10) -> tickThrottleMs must NOT freeze evaluation
    adapter:set_time(10.0)
    rt.config.runtime.enabled = true
    local snap_prev = rt.last_snap
    rt:tick()
    T.eq(rt.last_snap.now, 10.0, "Backward clock jump must not permanently freeze throttled tick()")
  end)

  -- AUDIT-21b: Movement facing awareness & ResourcePred mana projection
  T.test("AUDIT-21b: Movement computes is_facing when trackFacing=true and ResourcePred forecasts mana", function()
    local Movement = require("engine/movement")
    local ResPred  = require("engine/resource_pred")
    local player = MockAdapter.make_unit({
      is_player = true, in_combat = true,
      pos = { x = 0, y = 0, z = 0 },
      powers = { [0] = 50000, [3] = 80, [4] = 2 },
      max_powers = { [0] = 100000, [3] = 100, [4] = 7 },
    })
    -- Player faces +X (direction {1,0,0}); target is directly behind at (-3, 0, 0)
    local behind_mob = MockAdapter.make_unit({ name = "Behind", hostile = true, pos = { x = -3, y = 0, z = 0 } })
    player._target = behind_mob
    local adapter = MockAdapter.new({ now = 100, player = player, objects = { player, behind_mob } })
    local cs = CombatState.new(adapter)
    local te = TargetEval.new(adapter)
    local mv = Movement.new(adapter)
    local rp = ResPred.new()
    local cfg = Config.new()
    local snap = cs:capture(cfg)
    local tgts = te:evaluate(snap, cfg)
    local mres = mv:evaluate(snap, tgts, cfg)
    T.eq(mres.is_facing, false, "Target at (-3,0,0) when facing (+1,0,0) must report is_facing == false")

    local pred = rp:predict(snap, tgts, cfg, { mana_regen_per_sec = 2000 })
    T.eq(pred.mana, 50000)
    T.eq(pred.horizons[5].projected_mana, 60000, "5s mana horizon must project 50000 + 5*2000 = 60000")
  end)
end)
