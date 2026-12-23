--[[ SylvanasDPSSuite — telemetry/replay.lua
     Simulation and Offline Deterministic Replay Engine:
       - Captures/accepts frame-by-frame world scenarios
       - Replays scenarios through the real Brain + MockAdapter
       - Verifies deterministic parity across runs and outputs audit summaries. ]]

local Util = require("core/util")

local M = {}

--- Replay a sequence of frames using a RuntimeManager factory or MockAdapter.
---@param frames table[] list of { t, state_patch_fn, encounter_events }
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
    trace[#trace + 1] = {
      frame = i,
      t = f.t or i,
      action_id = rec and rec.action_id or "none",
      spell_id = rec and rec.spell_id or 0,
      reason_code = rec and rec.reason_code or "",
      reason = rec and rec.reason or "",
      override_count = rec and rec.encounter_overrides and #rec.encounter_overrides or 0,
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

--- Compare two replay traces for strict determinism.
function M.traces_equal(a, b)
  if #a ~= #b then
    return false, string.format("length mismatch: %d vs %d", #a, #b)
  end
  for i = 1, #a do
    if a[i].action_id ~= b[i].action_id or a[i].reason_code ~= b[i].reason_code or a[i].spell_id ~= b[i].spell_id then
      return false, string.format("mismatch at frame %d: %s/%s vs %s/%s",
        i, tostring(a[i].action_id), tostring(a[i].reason_code),
        tostring(b[i].action_id), tostring(b[i].reason_code))
    end
  end
  return true
end

function M.serialize_recording(frames)
  return "return " .. Util.serialize_lua(frames) .. "\n"
end

return M
