--[[ SylvanasDPSSuite — telemetry/replay.lua
     Simulation and Offline Deterministic Replay Engine:
       - Captures/accepts frame-by-frame world scenarios
       - Replays scenarios through the real Brain + MockAdapter
       - Verifies strict deep structural determinism across the full
         recommendation payload (excluding wall-clock eval_time_us). ]]

local Util = require("core/util")

local M = {}

local function safe_unit_name(u)
  if type(u) == "table" and type(u.get_name) == "function" then
    local ok, n = pcall(function() return u:get_name() end)
    if ok and n then return tostring(n) end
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
    local target_name = (rec and rec.target_name) or (rec and safe_unit_name(rec.target)) or ""
    trace[#trace + 1] = {
      frame = i,
      t = f.t or i,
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
      override_count = rec and rec.encounter_overrides and #rec.encounter_overrides or 0,
      encounter_overrides = Util.deep_copy(rec and rec.encounter_overrides or {}),
      alternatives_rejected = Util.deep_copy(rec and rec.alternatives_rejected or {}),
      unsupported_expressions = Util.deep_copy(rec and rec.unsupported_expressions or {}),
      apl_parity = Util.deep_copy(rec and rec.apl_parity or nil),
      context_summary = Util.deep_copy(rec and rec.context_summary or nil),
    }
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

return M
