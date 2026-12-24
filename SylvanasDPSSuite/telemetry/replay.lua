--[[ SylvanasDPSSuite — telemetry/replay.lua
     Simulation and Offline Deterministic Replay Engine:
       - Captures/accepts frame-by-frame world scenarios
       - Safely serializes/deserializes pure-data Lua recordings (zero load/loadstring)
       - Replays scenarios or deserialized snapshot records through the real Brain + MockAdapter
       - Verifies strict deep structural determinism across the full
         recommendation payload (excluding wall-clock eval_time_us). ]]

local Util = require("core/util")

local M = {}

local function safe_unit_name(u)
  if type(u) == "table" and type(u.get_name) == "function" then
    local ok, n = pcall(u.get_name, u)
    if ok and n ~= nil then return tostring(n) end
  end
  return ""
end

local function deep_equal(a, b, path)
  if a == b then return true end
  local ta, tb = type(a), type(b)
  if ta ~= tb then
    return false, string.format("%s type mismatch (%s vs %s)", path, ta, tb)
  end
  if ta == "number" then
    if math.abs(a - b) < 1e-9 then return true end
    return false, string.format("%s mismatch (%s vs %s)", path, tostring(a), tostring(b))
  end
  if ta ~= "table" then
    return false, string.format("%s mismatch (%s vs %s)", path, tostring(a), tostring(b))
  end
  local checked = {}
  for k, va in pairs(a) do
    checked[k] = true
    local ok, why = deep_equal(va, b[k], path .. "." .. tostring(k))
    if not ok then return false, why end
  end
  for k, vb in pairs(b) do
    if not checked[k] then
      return false, string.format("%s.%s extra key (%s)", path, tostring(k), tostring(vb))
    end
  end
  return true
end

local function build_trace_entry(i, t_val, rec)
  local target_name = (rec and rec.target_name) or (rec and safe_unit_name(rec.target)) or ""
  return {
    frame = i,
    t = t_val,
    action_id = rec and rec.action_id or "none",
    spell_id = rec and rec.spell_id or 0,
    spell_name = rec and rec.spell_name or "",
    category = rec and rec.category or "",
    target_name = target_name,
    reason_code = rec and rec.reason_code or "",
    reason = rec and rec.reason or "",
    confidence = rec and rec.confidence or 0,
    off_gcd = rec and (rec.off_gcd == true) or false,
    hero_tree = rec and rec.hero_tree or "",
    tier_set = Util.deep_copy(rec and rec.tier_set or nil),
    override_count = rec and rec.encounter_overrides and #rec.encounter_overrides or 0,
    encounter_overrides = Util.deep_copy(rec and rec.encounter_overrides or {}),
    alternatives_rejected = Util.deep_copy(rec and rec.alternatives_rejected or {}),
    unsupported_expressions = Util.deep_copy(rec and rec.unsupported_expressions or {}),
    apl_parity = Util.deep_copy(rec and rec.apl_parity or nil),
    context_summary = Util.deep_copy(rec and rec.context_summary or nil),
  }
end

local function apply_recorded_snapshot(adapter, runtime, rec_snap)
  if type(rec_snap) ~= "table" then return end
  if adapter.set_time and rec_snap.t ~= nil then
    adapter:set_time(rec_snap.t)
  end
  local p = adapter.get_local_player and adapter:get_local_player() or nil
  if type(p) == "table" and adapter.is_mock then
    local pt = adapter.power_types and adapter:power_types() or { MANA = 0, ENERGY = 3, COMBOPOINTS = 4 }
    if type(rec_snap.in_combat) == "boolean" then
      p._in_combat = rec_snap.in_combat
    end
    if type(rec_snap.is_moving) == "boolean" then
      p._moving = rec_snap.is_moving
    end
    if type(rec_snap.is_mounted) == "boolean" then
      p._mounted = rec_snap.is_mounted
    end
    if type(rec_snap.spec_id) == "number" then
      p._spec_id = rec_snap.spec_id
    end
    if type(p._powers) == "table" then
      if type(rec_snap.energy) == "number" then p._powers[pt.ENERGY] = rec_snap.energy end
      if type(rec_snap.cp) == "number" then p._powers[pt.COMBOPOINTS] = rec_snap.cp end
      if type(rec_snap.mana) == "number" then p._powers[pt.MANA] = rec_snap.mana end
    end
    if type(p._max_powers) == "table" then
      if type(rec_snap.max_energy) == "number" then p._max_powers[pt.ENERGY] = rec_snap.max_energy end
      if type(rec_snap.max_cp) == "number" then p._max_powers[pt.COMBOPOINTS] = rec_snap.max_cp end
      if type(rec_snap.max_mana) == "number" then p._max_powers[pt.MANA] = rec_snap.max_mana end
    end
    if type(rec_snap.max_hp) == "number" and rec_snap.max_hp > 0 then
      p._max_hp = rec_snap.max_hp
    end
    if type(rec_snap.hp) == "number" then
      p._hp = rec_snap.hp
    elseif type(rec_snap.hp_pct) == "number" and type(p._max_hp) == "number" and p._max_hp > 0 then
      p._hp = (p._max_hp * rec_snap.hp_pct) / 100
    end
    if type(rec_snap.buffs) == "table" then
      p._buffs = Util.deep_copy(rec_snap.buffs)
    end
    if type(rec_snap.debuffs) == "table" and type(p._target) == "table" then
      p._target._debuffs = Util.deep_copy(rec_snap.debuffs)
    end
  end
  if type(rec_snap.cooldowns) == "table" and adapter.set_cooldown then
    for sid, rem in pairs(rec_snap.cooldowns) do
      local num_sid = tonumber(sid)
      if num_sid then
        adapter:set_cooldown(num_sid, rem)
      else
        adapter:set_cooldown(sid, rem)
      end
    end
  end
  if type(rec_snap.encounter_events) == "table" and runtime and runtime.encounter then
    for j = 1, #rec_snap.encounter_events do
      local ev = rec_snap.encounter_events[j]
      if type(ev) == "table" then
        runtime.encounter:ingest_timer(ev.source or "replay", ev.key, ev.spell_id, ev.in_sec, ev.text)
      end
    end
  end
end

--- Replay a sequence of frames using a RuntimeManager factory or MockAdapter.
---@param frames table[] list of { t, apply, encounter_events }
---@param setup_fn fun(): table { adapter, runtime }
function M.replay_frames(frames, setup_fn)
  local env = setup_fn()
  local adapter = env.adapter
  local runtime = env.runtime
  local trace = {}

  for i = 1, #frames do
    local f = frames[i]
    if adapter.set_time and f.t ~= nil then
      adapter:set_time(f.t)
    end
    if type(f.apply) == "function" then
      f.apply(adapter, runtime)
    end
    if type(f.encounter_events) == "table" then
      for j = 1, #f.encounter_events do
        local ev = f.encounter_events[j]
        runtime.encounter:ingest_timer(ev.source or "replay", ev.key, ev.spell_id, ev.in_sec, ev.text)
      end
    end
    local rec = runtime:tick()
    trace[#trace + 1] = build_trace_entry(i, f.t or i, rec)
  end

  return {
    frames_replayed = #frames,
    trace = trace,
    telemetry_summary = runtime.telemetry:summary(),
    html_report = runtime.telemetry:export_html(),
    json_report = runtime.telemetry:export_json(),
    csv_report = runtime.telemetry:export_csv(),
  }
end

--- Deterministically replay deserialized pure-data snapshot records through the engine.
---@param records table[] array of recorded snapshot tables
---@param setup_fn fun(): table { adapter, runtime }
function M.replay_recorded_snapshots(records, setup_fn)
  if type(records) ~= "table" then
    return nil, "records must be a table"
  end
  local env = setup_fn()
  local adapter = env.adapter
  local runtime = env.runtime
  local trace = {}

  for i = 1, #records do
    local r = records[i]
    apply_recorded_snapshot(adapter, runtime, r)
    local rec = runtime:tick()
    local t_val = (type(r) == "table" and r.t ~= nil) and r.t or i
    trace[#trace + 1] = build_trace_entry(i, t_val, rec)
  end

  return {
    frames_replayed = #records,
    snapshots_replayed = #records,
    trace = trace,
    telemetry_summary = runtime.telemetry:summary(),
    html_report = runtime.telemetry:export_html(),
    json_report = runtime.telemetry:export_json(),
    csv_report = runtime.telemetry:export_csv(),
  }
end

--- Compare two replay traces for strict deep structural determinism across all captured fields.
function M.traces_equal(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then
    return false, "traces must be tables"
  end
  if #a ~= #b then
    return false, string.format("length mismatch: %d vs %d", #a, #b)
  end
  for i = 1, #a do
    local ok, why = deep_equal(a[i], b[i], string.format("frame[%d]", i))
    if not ok then
      return false, why
    end
  end
  return true
end

function M.serialize_recording(frames)
  return "return " .. Util.serialize_lua(frames) .. "\n"
end

--- Safely deserialize a Lua recording using pure-data parser (no load/loadstring).
function M.deserialize_recording(text, opts)
  if type(text) ~= "string" or text == "" then
    return nil, "empty recording text"
  end
  local parse_opts = opts
  if type(parse_opts) ~= "table" then
    parse_opts = { max_bytes = 1048576 }
  end
  local val, err = Util.parse_lua_data(text, parse_opts)
  if err or type(val) ~= "table" then
    return nil, err or "recording must deserialize to a table"
  end
  return val, nil
end

return M
