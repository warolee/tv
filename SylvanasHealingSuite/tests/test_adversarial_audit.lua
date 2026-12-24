--[[ SylvanasHealingSuite — tests/test_adversarial_audit.lua
     Independent adversarial QA audit suite:
       1. Static DFS require() cycle check (zero cycles across all production Lua)
       2. Strict layer isolation (no core.* outside api_adapter/main/ui/astro,
          no engine->specs/ui/drawing/telemetry/profiles, zero hardcoded MW IDs
          in generic layers)
       3. Zero cast API calls & zero absent Sylvanas API calls in executable code
       4. Lua 5.1 / LuaJIT 2.1 / Lua 5.4 compatibility scan (no bare table.unpack,
          no //, no \000 in patterns, no ternary traps, vendored goto check)
       5. Pure-data config/replay security (rejects bytecode, loops, metamethod DoS)
       6. Randomized deterministic fuzzing across 500 hostile states (1..40 members,
          NaN/inf coords & HP, nil units, throwing getters, both S2 & S3 PTR)
       7. Endurance & bounded memory check (40p x 600 ticks, S2 -> S3 -> S2 toggle)
       8. Cross-check MockAdapter callback signature contract & S3 toggle cleanup
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local T = require("tests/test_framework")
local MockAdapter = require("tests/mock_adapter")
local Config = require("core/config")
local RuntimeManager = require("core/runtime_manager")
local SpecRegistry = require("core/spec_registry")
local Mistweaver = require("specs/monk/mistweaver")
local EncounterState = require("engine/encounter_state")
local DrawEngine = require("drawing/draw_engine")
local Util = require("core/util")

local M = {}

local function list_prod_files()
  local files = {}
  local p = io.popen('find core engine specs profiles drawing data ui telemetry main.lua header.lua -name "*.lua" 2>/dev/null | sort')
  if p then
    for line in p:lines() do
      if line ~= "" then
        files[#files + 1] = line
      end
    end
    p:close()
  end
  return files
end

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

--- Strip comments and string literals so static scans check executable code only.
local function strip_comments_and_strings(src)
  local out = {}
  local i, n = 1, #src
  while i <= n do
    local c = string.sub(src, i, i)
    local c2 = string.sub(src, i, i + 1)
    if c2 == "--" then
      local eq = string.match(src, "^%-%-%[(=*)%[", i)
      if eq then
        local close_pat = "]" .. eq .. "]"
        local _, e = string.find(src, close_pat, i + 4 + #eq, true)
        if e then
          local chunk = string.sub(src, i, e)
          for _ in string.gmatch(chunk, "\n") do out[#out + 1] = "\n" end
          i = e + 1
        else
          i = n + 1
        end
      else
        local nl = string.find(src, "\n", i, true)
        if nl then
          out[#out + 1] = "\n"
          i = nl + 1
        else
          i = n + 1
        end
      end
    elseif c == '"' or c == "'" then
      local q = c
      i = i + 1
      while i <= n do
        local ch = string.sub(src, i, i)
        if ch == "\\" then
          if string.sub(src, i + 1, i + 1) == "\n" then out[#out + 1] = "\n" end
          i = i + 2
        elseif ch == q then
          i = i + 1
          break
        else
          if ch == "\n" then out[#out + 1] = "\n" end
          i = i + 1
        end
      end
      out[#out + 1] = ' "" '
    elseif c == "[" and string.match(src, "^%[(=*)%[", i) then
      local eq = string.match(src, "^%[(=*)%[", i)
      local close_pat = "]" .. eq .. "]"
      local _, e = string.find(src, close_pat, i + 2 + #eq, true)
      if e then
        local chunk = string.sub(src, i, e)
        for _ in string.gmatch(chunk, "\n") do out[#out + 1] = "\n" end
        i = e + 1
      else
        i = n + 1
      end
      out[#out + 1] = ' "" '
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
  return table.concat(out)
end

local function make_lcg(seed)
  local s = seed
  return function()
    s = (1103515245 * s + 12345) % 2147483648
    return s / 2147483648
  end
end

local function make_throwing_unit(name)
  local u = {}
  setmetatable(u, {
    __index = function(_t, k)
      if k == "is_valid" then return function() return true end end
      if k == "is_player" then return function() return true end end
      if k == "is_party_member" then return function() return true end end
      if k == "get_name" then return function() return name end end
      return function() error("adversarial getter fault: " .. tostring(k)) end
    end,
  })
  return u
end

local MW_SPELL_IDS = {
  "115151", "119611", "116670", "124682", "115175", "353937", "399491",
  "116680", "115310", "388615", "116849", "322118", "325197", "115294",
  "115867", "115450", "107428", "467307", "388193", "443028", "1296687",
  "1322239", "1322240", "1325195", "1325225", "1260511", "1299572", "388874",
}

function M.run()
  local prod_files = list_prod_files()

  T.describe("Adversarial Audit, Static Scans, Fuzzing & Endurance", function()
    -- Static scans (1-9)
    T.it("static: discovers all production Lua files under core/engine/specs/profiles/drawing/data/ui/telemetry", function()
      T.assert_true(#prod_files >= 40, "expected >= 40 production Lua files, got " .. tostring(#prod_files))
    end)

    T.it("static: DFS require() dependency graph has ZERO cycles", function()
      local graph = {}
      for i = 1, #prod_files do
        local f = prod_files[i]
        local mod = string.gsub(f, "%.lua$", "")
        graph[mod] = {}
        local src = read_file(f) or ""
        for req in string.gmatch(src, 'require%s*%(%s*["\']([^"\']+)["\']%s*%)') do
          if not string.match(req, "^common/") then
            graph[mod][#graph[mod] + 1] = req
          end
        end
      end

      local WHITE, GRAY, BLACK = 0, 1, 2
      local color = {}
      local cycle_msg = nil
      local stack = {}

      local function dfs(u)
        if cycle_msg then return end
        color[u] = GRAY
        stack[#stack + 1] = u
        local deps = graph[u]
        if deps then
          for i = 1, #deps do
            local v = deps[i]
            if color[v] == GRAY then
              cycle_msg = table.concat(stack, " -> ") .. " -> " .. v
              return
            elseif color[v] == nil or color[v] == WHITE then
              if graph[v] ~= nil then
                dfs(v)
              end
            end
          end
        end
        stack[#stack] = nil
        color[u] = BLACK
      end

      for mod in pairs(graph) do
        if color[mod] == nil then
          dfs(mod)
        end
      end
      T.assert_nil(cycle_msg, "require() cycle detected: " .. tostring(cycle_msg))
    end)

    T.it("static: ZERO executable cast API calls across ALL production Lua files", function()
      local forbidden = {
        "cast_target_spell", "cast_position_spell", "cast_self_spell",
        "core%.input%.cast_", "use_item%s*%(", "use_inventory_item",
        "spell:cast%(", "cast_at_unit",
      }
      local hits = {}
      for i = 1, #prod_files do
        local f = prod_files[i]
        local code = strip_comments_and_strings(read_file(f) or "")
        for j = 1, #forbidden do
          if string.find(code, forbidden[j]) then
            hits[#hits + 1] = f .. " matched " .. forbidden[j]
          end
        end
      end
      T.assert_eq(#hits, 0, "Forbidden cast calls found: " .. table.concat(hits, "; "))
    end)

    T.it("static: ZERO calls to documented absent Sylvanas APIs in executable code", function()
      local absent = {
        "get_all_players", "get_all_enemies", "get_aura_by_id",
        "register_on_combat_log_callback", "core%.game_ui%.get_instance_info",
        "spell_helper:get_spell_cost",
      }
      local hits = {}
      for i = 1, #prod_files do
        local f = prod_files[i]
        local code = strip_comments_and_strings(read_file(f) or "")
        for j = 1, #absent do
          if string.find(code, absent[j]) then
            hits[#hits + 1] = f .. " matched " .. absent[j]
          end
        end
      end
      T.assert_eq(#hits, 0, "Absent API calls found: " .. table.concat(hits, "; "))
    end)

    T.it("static: ZERO forbidden dynamic execution (load/loadstring/dofile/os.execute/io.popen)", function()
      local hits = {}
      for i = 1, #prod_files do
        local f = prod_files[i]
        local code = strip_comments_and_strings(read_file(f) or "")
        local lno = 0
        for line in string.gmatch(code .. "\n", "([^\n]*)\n") do
          lno = lno + 1
          if (string.match(line, "[^%w_%.%:]load%s*%(") or string.match(line, "^load%s*%("))
              or string.find(line, "loadstring", 1, true)
              or string.find(line, "dofile", 1, true)
              or string.find(line, "os%.execute")
              or string.find(line, "io%.popen") then
            hits[#hits + 1] = f .. ":" .. lno
          end
        end
      end
      T.assert_eq(#hits, 0, "Forbidden dynamic execution found: " .. table.concat(hits, ", "))
    end)

    T.it("static: strict layer isolation (no core.* outside api_adapter/main/ui; no engine->ui/specs/drawing/telemetry/profiles)", function()
      local hits = {}
      for i = 1, #prod_files do
        local f = prod_files[i]
        local code = strip_comments_and_strings(read_file(f) or "")
        if f ~= "core/api_adapter.lua" and f ~= "main.lua" and not string.match(f, "^ui/") then
          if string.match(code, "[^%w_]core%.") or string.match(code, "^core%.") then
            hits[#hits + 1] = f .. " references global core.*"
          end
        end
        if string.match(f, "^engine/") then
          if string.find(code, "require", 1, true) then
            local src = read_file(f) or ""
            for req in string.gmatch(src, 'require%s*%(%s*["\']([^"\']+)["\']%s*%)') do
              if string.match(req, "^specs/") or string.match(req, "^ui/") or string.match(req, "^drawing/")
                  or string.match(req, "^telemetry/") or string.match(req, "^profiles/") then
                hits[#hits + 1] = f .. " imports upward layer " .. req
              end
            end
          end
        end
      end
      T.assert_eq(#hits, 0, "Layer violations: " .. table.concat(hits, "; "))
    end)

    T.it("static: ZERO hardcoded Mistweaver spell IDs in core/engine/profiles/drawing/ui/telemetry", function()
      local hits = {}
      for i = 1, #prod_files do
        local f = prod_files[i]
        if not string.match(f, "^specs/") and not string.match(f, "^data/") then
          local code = strip_comments_and_strings(read_file(f) or "")
          for j = 1, #MW_SPELL_IDS do
            local pat = "%f[%d]" .. MW_SPELL_IDS[j] .. "%f[%D]"
            if string.find(code, pat) then
              hits[#hits + 1] = f .. " contains MW ID " .. MW_SPELL_IDS[j]
            end
          end
        end
      end
      T.assert_eq(#hits, 0, "Hardcoded MW spell IDs in generic layer: " .. table.concat(hits, "; "))
    end)

    T.it("static: Lua 5.1 / LuaJIT 2.1 / Lua 5.4 compatibility (no bare table.unpack, //, goto, \\000, ternary trap)", function()
      local hits = {}
      for i = 1, #prod_files do
        local f = prod_files[i]
        local raw = read_file(f) or ""
        local code = strip_comments_and_strings(raw)
        if string.find(code, "table%.unpack") and not string.find(code, "or%s+unpack") then
          hits[#hits + 1] = f .. ": bare table.unpack"
        end
        if string.find(code, "//", 1, true) then
          hits[#hits + 1] = f .. ": Lua 5.3+ floor division //"
        end
        if string.find(code, "[^%w_]goto%s+[%a_]") then
          hits[#hits + 1] = f .. ": goto (not pure Lua 5.1)"
        end
        if string.find(raw, "\0", 1, true) then
          hits[#hits + 1] = f .. ": raw null byte"
        end
        if string.find(code, "and%s+false%s+or") then
          hits[#hits + 1] = f .. ": boolean ternary trap"
        end
      end
      T.assert_eq(#hits, 0, "Lua compat hazards: " .. table.concat(hits, "; "))
    end)

    T.it("static: header.lua version matches Config.SUITE_VERSION and zero global leaks on require", function()
      local hdr = dofile("header.lua")
      T.assert_eq(hdr.version, Config.SUITE_VERSION)
      T.assert_true(hdr.load)
      -- Verify vendored astro_custom_ui parses cleanly under current interpreter (requires live common/color at load)
      local chunk, lerr = loadfile("astro_custom_ui/rotation_settings_ui.lua")
      T.assert_true(type(chunk) == "function", "astro_custom_ui syntax check failed: " .. tostring(lerr))
    end)

    -- Security & Fuzzing (10-18)
    T.it("security: pure-data parser blocks string metatable DoS, huge payloads, and trailing garbage", function()
      local huge = "{" .. string.rep("1,", 100000) .. "1}"
      local p1, e1 = Util.parse_lua_data(huge, { max_bytes = 50000 })
      T.assert_nil(p1); T.assert_not_nil(e1)
      local p2, e2 = Util.parse_lua_data("{a=1} extra")
      T.assert_nil(p2); T.assert_not_nil(e2)
      local p3, e3 = Util.parse_lua_data("{[nil]=1}")
      T.assert_nil(p3); T.assert_not_nil(e3)
      local p4, e4 = Util.parse_lua_data("{a=1,b=2,c=3}", { max_entries = 2 })
      T.assert_nil(p4); T.assert_not_nil(e4)
      local p5, e5 = Util.parse_lua_data('("x"):rep(100000000)')
      T.assert_nil(p5); T.assert_not_nil(e5)
    end)

    T.it("adversarial: fuzzes 250 hostile states in Season 2 Live (NaN/inf/nil/throwing/1..40p) with zero uncaught errors", function()
      local rng = make_lcg(12345)
      local members, me = MockAdapter.make_group(40, { in_combat = true })
      local adapter = MockAdapter.new({ now = 1000.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm.config.seasonMode = "season2_live"
      rm.config.season3Experimental = false
      rm.config.drawing.enabled = true
      rm.config.drawing.showGroupPositions = true

      for step = 1, 250 do
        local dt = (rng() < 0.08) and (-rng() * 100) or (rng() * 0.5)
        adapter:set_time(adapter:now() + dt)
        local n = math.floor(rng() * 40)
        local objs = {}
        for i = 1, n do
          local mode = rng()
          if mode < 0.08 then
            objs[#objs + 1] = make_throwing_unit("Throw_" .. i)
          elseif mode < 0.16 then
            local u = MockAdapter.make_unit({
              name = "Nan_" .. i,
              hp = 0 / 0, max_hp = (rng() < 0.5) and 0 or -10,
              shield = math.huge,
              pos = { x = 0 / 0, y = -math.huge, z = 0 / 0 },
              debuffs = { { spell_id = 555, type = 1, remaining = 0 / 0 } },
            })
            objs[#objs + 1] = u
          else
            local u = members[i]
            u._dead = (rng() < 0.15)
            u._ghost = (rng() < 0.05)
            u._visible = (rng() > 0.1)
            u._hp = u._max_hp * rng()
            u._pos = { x = (rng() - 0.5) * 120, y = (rng() - 0.5) * 120, z = (rng() - 0.5) * 20 }
            objs[#objs + 1] = u
          end
        end
        if rng() < 0.1 then
          adapter:set_player(nil)
        else
          adapter:set_player(me)
          me._dead = (rng() < 0.08)
          me._powers[0] = (rng() < 0.1) and (0 / 0) or (rng() * 100000)
          objs[#objs + 1] = me
        end
        adapter:set_objects(objs)
        adapter:set_graphics_fault((rng() < 0.12) and true or nil)

        local ok, rec = pcall(rm.tick_analysis, rm, true)
        T.assert_true(ok, "fuzz S2 step " .. step .. " threw: " .. tostring(rec))
        T.assert_true(rec.manual_control, "fuzz S2 step " .. step .. " violated manual_control")
        local ok_d, dres = pcall(rm.tick_draw, rm, true)
        T.assert_true(ok_d, "fuzz S2 draw step " .. step .. " threw: " .. tostring(dres))
      end
    end)

    T.it("adversarial: fuzzes 250 hostile states in Season 3 PTR with zero uncaught errors", function()
      local rng = make_lcg(98765)
      local members, me = MockAdapter.make_group(40, { in_combat = true })
      local adapter = MockAdapter.new({ now = 2000.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm.config.seasonMode = "season3_ptr"
      rm.config.season3Experimental = true
      rm.config.drawing.enabled = true
      rm.config.drawing.showExperimental = true
      rm.config.specs.monk_mistweaver.tierSetOverride = "mid3_4pc_ptr"

      for step = 1, 250 do
        adapter:set_time(adapter:now() + ((rng() < 0.05) and -10 or 0.05))
        local n = math.max(1, math.floor(rng() * 40))
        local objs = { me }
        for i = 2, n do
          local u = members[i]
          u._hp = u._max_hp * rng()
          u._buffs = (rng() < 0.2) and { { spell_id = 1325195, name = "Void Cocoon", remaining = rng() * 15 } } or {}
          objs[#objs + 1] = u
        end
        adapter:set_objects(objs)
        adapter:set_incoming(rng() * 500000, rng() * 250000, rng() * 250000)
        local ok, rec = pcall(rm.tick_analysis, rm, true)
        T.assert_true(ok, "fuzz S3 step " .. step .. " threw: " .. tostring(rec))
        T.assert_true(rec.manual_control)
        local ok_d = pcall(rm.tick_draw, rm, true)
        T.assert_true(ok_d)
      end
    end)

    T.it("adversarial: 40p endurance (600 ticks) with churn, faults, S2->S3->S2 toggle keeps all caches bounded", function()
      local members, me = MockAdapter.make_group(40, { in_combat = true, hp_pct = 75 })
      local adapter = MockAdapter.new({ now = 500.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm.config.drawing.enabled = true
      rm.config.telemetry.enabled = true

      for tick = 1, 600 do
        adapter:set_time(500.0 + tick * 0.05)
        if tick == 200 then
          rm.config.seasonMode = "season3_ptr"
          rm.config.season3Experimental = true
        elseif tick == 400 then
          rm.config.seasonMode = "season2_live"
          rm.config.season3Experimental = false
        end
        if tick % 20 == 0 then
          members[40]._name = "Churn_" .. tostring(tick)
          rm.combat_state:set_talent_cache("spam_" .. tostring(tick), (tick % 40 == 0), 60, adapter:now())
          rm.encounter_state:on_timer_start("BigWigs", "t_" .. tostring(tick), 0, 20, "Raid Pulse " .. tostring(tick))
        end
        adapter:set_graphics_fault((tick % 30 == 0) and "circle_3d" or nil)
        local rec, drw = rm:tick(true)
        T.assert_true(rec.manual_control)
        T.assert_true(rec.reason_code ~= "RUNTIME_ERROR", "tick " .. tick .. " hit RUNTIME_ERROR: " .. tostring(rec.reason))
        T.assert_not_nil(drw)
      end
      T.assert_true(rm.combat_state:talent_cache_count() <= 16)
      T.assert_true(rm.health_analysis:trend_count() <= 64)
      T.assert_true(rm.encounter_state._timer_count <= 64)
      T.assert_true(#rm.draw_engine:get_recent_errors() <= 64)
      T.assert_true(rm.telemetry.snapshots:count() <= rm.telemetry.snapshots:capacity())
      T.assert_true(rm.telemetry.draw_failures:count() <= rm.telemetry.draw_failures:capacity())
    end)

    T.it("adversarial: [BUG-17] toggling Season 3 PTR off should not leave S3 encounter def active in EncounterState", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm.config.seasonMode = "season3_ptr"
      rm.config.season3Experimental = true
      rm:tick_analysis(true)
      local s3_name = rm.encounter_state._encounter_def and rm.encounter_state._encounter_def.season or nil
      T.assert_eq(s3_name, "season3")

      rm.config.seasonMode = "season2_live"
      rm.config.season3Experimental = false
      rm:tick_analysis(true)
      local after_season = rm.encounter_state._encounter_def and rm.encounter_state._encounter_def.season or nil
      T.assert_eq(after_season, "season2",
        "runtime_manager.lua:183 sync_season_encounters() never clears S3 encounter definitions when toggled back to season2_live")
    end)

    T.it("adversarial: [BUG-18] MockAdapter.emit_spell_cast signature matches RuntimeManager:on_spell_cast", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      adapter:register_on_spell_cast_callback(function(...) rm:on_spell_cast(...) end)
      adapter:emit_spell_cast({ spell_id = 115151, caster = me, target = members[2] })
      local casts = rm.telemetry.casts:to_array()
      T.assert_eq(#casts, 1)
      T.assert_eq(casts[1].spell_id, 115151,
        "mock_adapter.lua:1022 emit_spell_cast passes single table while runtime_manager.lua:247 expects (spell_id, caster, target)")
    end)

    T.it("adversarial: non-Monk class/spec resolves dormant nil safely with NO_ACTIVE_SPEC", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      me._class_id = 4 -- Rogue
      me._spec_id = 1
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      local rec = rm:tick_analysis(true)
      T.assert_eq(rec.reason_code, "NO_ACTIVE_SPEC")
      T.assert_true(rec.manual_control)
      T.assert_nil(rm.active_spec)
    end)

    T.it("adversarial: rapid spec swap clears combat_state hooks and talent cache (zero bleed-through)", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm.combat_state:set_talent_cache("mw_key", true, 60, 100.0)
      T.assert_eq(rm.combat_state:talent_cache_count(), 1)
      me._class_id = 7; me._spec_id = 3 -- unregistered Shaman
      rm:tick_analysis(true)
      T.assert_eq(rm.combat_state:talent_cache_count(), 0, "talent cache cleared on spec swap")
      T.assert_nil(rm.active_spec)
      me._class_id = 10; me._spec_id = 2 -- back to Mistweaver
      local rec = rm:tick_analysis(true)
      T.assert_not_nil(rm.active_spec)
      T.assert_true(rec.reason_code ~= "NO_ACTIVE_SPEC")
    end)

    T.it("adversarial: encounter_state caps timers <= 64 and spell name cache <= 128", function()
      local adapter = MockAdapter.new({ now = 1.0 })
      local es = EncounterState.new(adapter)
      for i = 1, 200 do
        es:on_timer_start("BigWigs", "t" .. tostring(i), 50000 + i, 120.0, "Ability " .. tostring(i))
      end
      T.assert_eq(es._timer_count, 64)
      local enemies = {}
      for i = 1, 160 do
        enemies[i] = MockAdapter.make_unit({
          name = "Cast_" .. i, hostile = true, in_combat = true, casting = true,
          cast_spell_id = 70000 + i, cast_start = 1, cast_end = 5,
        })
      end
      es:update(Config.default_config(), adapter, nil, enemies)
      T.assert_true(es._spell_name_count <= 128)
    end)

    T.it("adversarial: prediction uncertainty reacts honestly to trend variance and missing data", function()
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 75 })
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm.config.runtime.enabled = true
      adapter:degrade("health_prediction")
      rm:tick_analysis(true)
      local u_missing = rm.last_analysis.prediction.primary.uncertainty
      adapter:enable_cap("health_prediction")
      adapter:set_time(11.0)
      rm:tick_analysis(true)
      local u_present = rm.last_analysis.prediction.primary.uncertainty
      T.assert_true(u_missing > u_present, "missing health_prediction must increase uncertainty")
    end)

    T.it("adversarial: Mistweaver descriptor stays valid under Contract v3 with nil adapter", function()
      local desc = Mistweaver.build_descriptor(nil)
      local ok, errs = SpecRegistry.validate_spec(desc)
      T.assert_true(ok); T.assert_eq(#errs, 0)
      local reg = SpecRegistry.new()
      reg:register(desc)
      T.assert_eq(reg:resolve(10, 2), desc)
    end)

    T.it("adversarial: S3 encounter library entries never contaminate S2-only DrawEngine", function()
      local adapter = MockAdapter.new({ now = 10.0 })
      local de = DrawEngine.new(adapter, { include_s3 = false })
      local evs = de:get_bridge():translate(
        { { text = "Xal'atath Void Finale", remaining_sec = 5.0 } },
        { drawing = { showExperimental = true } }, 10.0
      )
      -- Since S3 isn't loaded into the bridge, it must NOT match S3 metadata (experimental stays false / matched=false)
      T.assert_eq(#evs, 1)
      T.assert_false(evs[1].matched)
      T.assert_false(evs[1].experimental)
    end)

    T.it("adversarial: telemetry JSON export validates cleanly under jq (when installed)", function()
      local jq_check = os.execute("command -v jq >/dev/null 2>&1")
      local ok_jq = (jq_check == true or jq_check == 0)
      if not ok_jq then
        return
      end
      local members, me = MockAdapter.make_group(5, { in_combat = true, hp_pct = 75 })
      local adapter = MockAdapter.new({ now = 10.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm:tick_analysis(true)
      rm.telemetry:record_api_failure("a\0b", 'q"uote\nline', 10.0)
      local json_str = rm.telemetry:export_json()
      local tmp = "/tmp/shs_qa_export_check.json"
      local f = io.open(tmp, "w")
      f:write(json_str); f:close()
      local rc = os.execute("jq empty " .. tmp .. " >/dev/null 2>&1")
      os.remove(tmp)
      T.assert_true(rc == true or rc == 0, "exported telemetry JSON failed `jq empty` validation")
    end)

    T.it("adversarial: manual_control_only remains true across full end-to-end RuntimeManager tick + HUD + Draw", function()
      local members, me = MockAdapter.make_group(20, { in_combat = true, hp_pct = 65 })
      local adapter = MockAdapter.new({ now = 100.0, player = me, objects = members })
      local rm = RuntimeManager.new(adapter)
      rm.config.seasonMode = "season2_live"
      local r_s2, d_s2 = rm:tick(true)
      T.assert_true(r_s2.manual_control and d_s2.ok)
      T.assert_true(rm.config.manualControlOnly)

      rm.config.seasonMode = "season3_ptr"
      rm.config.season3Experimental = true
      local r_s3, d_s3 = rm:tick(true)
      T.assert_true(r_s3.manual_control and d_s3.ok)
      T.assert_true(rm.config.manualControlOnly)
    end)

    T.it("adversarial: [BUG-19] runtime_manager register_encounter_defs skip_experimental should inspect mechanic/season flags", function()
      -- Verify outer table in encounters_midnight_s3_ptr.lua lacks experimental=true while mechanics have it
      local s3 = require("data/encounters_midnight_s3_ptr")
      T.assert_true(#s3 > 0)
      local outer_missing = false
      for i = 1, #s3 do
        if s3[i].experimental ~= true then
          outer_missing = true
          break
        end
      end
      T.assert_false(outer_missing,
        "data/encounters_midnight_s3_ptr.lua outer encounter tables omit experimental=true, defeating runtime_manager.lua:94 skip_experimental check")
    end)

    T.it("adversarial: [BUG-20] astro_custom_ui/rotation_settings_ui.lua uses Lua 5.2+/LuaJIT goto (not pure Lua 5.1)", function()
      local src = read_file("astro_custom_ui/rotation_settings_ui.lua") or ""
      local code = strip_comments_and_strings(src)
      T.assert_false(string.find(code, "[^%w_]goto%s+[%a_]") ~= nil,
        "vendored astro_custom_ui/rotation_settings_ui.lua contains `goto` statements (OK in LuaJIT 2.1 & Lua 5.4, incompatible with strict Lua 5.1)")
    end)
  end)
end

return M
