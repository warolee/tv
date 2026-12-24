--[[ SylvanasHealingSuite — telemetry/comparison.lua
     Historical encounter comparison engine comparing two telemetry summary()
     reports (or decoded JSON export payloads) across throughput, survival,
     HoT coverage, mana economy, cooldown utilization, safety/failure counts,
     latency p95, and confidence. Never fabricates missing fields and honestly
     flags non-comparable durations, sample counts, profiles, or encounters.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")

local M = {}

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function unwrap_report(r)
  if type(r) ~= "table" then
    return nil
  end
  if type(r.summary) == "table" and r.mean_group_hp_pct == nil and r.duration_sec == nil then
    return r.summary
  end
  return r
end

local function read_first_num(tbl, keys)
  if type(tbl) ~= "table" then
    return nil
  end
  for i = 1, #keys do
    local k = keys[i]
    local v = tbl[k]
    if is_finite(v) then
      return v
    end
  end
  return nil
end

local function read_nested_p95(tbl, flat_key, nested_key)
  if type(tbl) ~= "table" then
    return nil
  end
  if is_finite(tbl[flat_key]) then
    return tbl[flat_key]
  end
  local sub = tbl[nested_key]
  if type(sub) == "table" and is_finite(sub.p95) then
    return sub.p95
  end
  return nil
end

local METRICS = {
  {
    name = "duration_sec",
    direction = "neutral",
    read = function(r) return read_first_num(r, { "duration_sec" }) end,
    unit = "s",
    min_delta = function() return 0.5 end,
    severity = "low",
  },
  {
    name = "mean_group_hp_pct",
    direction = "higher_better",
    read = function(r) return read_first_num(r, { "mean_group_hp_pct" }) end,
    unit = "%",
    min_delta = function() return 0.5 end,
    severity = "medium",
  },
  {
    name = "min_hp_pct",
    direction = "higher_better",
    read = function(r) return read_first_num(r, { "min_hp_pct" }) end,
    unit = "%",
    min_delta = function() return 0.5 end,
    severity = "high",
  },
  {
    name = "hot_coverage_pct",
    direction = "higher_better",
    read = function(r) return read_first_num(r, { "hot_coverage_pct" }) end,
    unit = "%",
    min_delta = function() return 1.0 end,
    severity = "medium",
  },
  {
    name = "overheal_est_pct",
    direction = "lower_better",
    read = function(r) return read_first_num(r, { "overheal_est_pct" }) end,
    unit = "%",
    min_delta = function() return 1.0 end,
    severity = "low",
  },
  {
    name = "mana_end_pct",
    direction = "higher_better",
    read = function(r) return read_first_num(r, { "mana_end_pct" }) end,
    unit = "%",
    min_delta = function() return 1.0 end,
    severity = "medium",
  },
  {
    name = "mana_burn_per_sec",
    direction = "lower_better",
    read = function(r) return read_first_num(r, { "mana_burn_per_sec" }) end,
    unit = "%/s",
    min_delta = function(va) return math.max(0.05, math.abs(va) * 0.02) end,
    severity = "medium",
  },
  {
    name = "cd_utilization_pct",
    direction = "higher_better",
    read = function(r) return read_first_num(r, { "cd_utilization_pct" }) end,
    unit = "%",
    min_delta = function() return 1.0 end,
    severity = "low",
  },
  {
    name = "deaths",
    direction = "lower_better",
    read = function(r) return read_first_num(r, { "deaths", "death_count", "deaths_total" }) end,
    unit = "",
    min_delta = function() return 0 end,
    severity = "critical",
  },
  {
    name = "api_failures",
    direction = "lower_better",
    read = function(r) return read_first_num(r, { "api_failures", "api_failure_count", "api_failures_total" }) end,
    unit = "",
    min_delta = function() return 0 end,
    severity = "high",
  },
  {
    name = "draw_failures",
    direction = "lower_better",
    read = function(r) return read_first_num(r, { "draw_failures", "draw_failure_count", "draw_failures_total" }) end,
    unit = "",
    min_delta = function() return 0 end,
    severity = "medium",
  },
  {
    name = "analysis_p95_us",
    direction = "lower_better",
    read = function(r) return read_nested_p95(r, "analysis_p95_us", "analysis_percentiles") end,
    unit = "us",
    min_delta = function(va) return math.max(10, math.abs(va) * 0.10) end,
    severity = "medium",
  },
  {
    name = "draw_p95_us",
    direction = "lower_better",
    read = function(r) return read_nested_p95(r, "draw_p95_us", "draw_percentiles") end,
    unit = "us",
    min_delta = function(va) return math.max(10, math.abs(va) * 0.10) end,
    severity = "medium",
  },
  {
    name = "avg_confidence",
    direction = "higher_better",
    read = function(r) return read_first_num(r, { "avg_confidence" }) end,
    unit = "",
    min_delta = function() return 0.01 end,
    severity = "low",
  },
}

local function pick_label(r, fallback)
  if type(r) == "table" then
    if type(r.label) == "string" and r.label ~= "" then
      return r.label
    end
    if type(r.encounter_name) == "string" and r.encounter_name ~= "" then
      return r.encounter_name
    end
  end
  return fallback
end

--- Compare two telemetry summary reports (B relative to A).
--- Never fabricates missing fields; flags comparability issues in `comparable` & `notes`.
function M.compare_encounters(report_a, report_b, opts)
  opts = (type(opts) == "table") and opts or {}
  local a = unwrap_report(report_a)
  local b = unwrap_report(report_b)

  local label_a = (type(opts.label_a) == "string" and opts.label_a ~= "") and opts.label_a or pick_label(a, "Report A")
  local label_b = (type(opts.label_b) == "string" and opts.label_b ~= "") and opts.label_b or pick_label(b, "Report B")

  local deltas = {}
  local regressions = {}
  local improvements = {}
  local notes = {}
  local comparable = true

  if a == nil or b == nil then
    comparable = false
    if a == nil then
      notes[#notes + 1] = "report_a is missing or not a table"
    end
    if b == nil then
      notes[#notes + 1] = "report_b is missing or not a table"
    end
    return {
      label_a = label_a,
      label_b = label_b,
      comparable = false,
      deltas = deltas,
      regressions = regressions,
      improvements = improvements,
      notes = notes,
      summary = {
        comparable = false,
        compared_metrics = 0,
        missing_metrics = #METRICS,
        regression_count = 0,
        improvement_count = 0,
      },
    }
  end

  -- Check duration comparability
  local dur_a = read_first_num(a, { "duration_sec" })
  local dur_b = read_first_num(b, { "duration_sec" })
  if dur_a ~= nil and dur_b ~= nil then
    if dur_a > 0 and dur_b > 0 then
      local ratio = math.max(dur_a, dur_b) / math.min(dur_a, dur_b)
      if ratio > 2.0 then
        comparable = false
        notes[#notes + 1] = string.format(
          "Durations differ widely (%.1fs vs %.1fs, %.2fx); rates and totals may not be directly comparable.",
          dur_a, dur_b, ratio
        )
      end
    elseif (dur_a == 0 and dur_b > 5) or (dur_b == 0 and dur_a > 5) then
      comparable = false
      notes[#notes + 1] = string.format(
        "One report has zero duration (%.1fs vs %.1fs); rate metrics may not be comparable.",
        dur_a, dur_b
      )
    end
  elseif dur_a ~= nil or dur_b ~= nil then
    notes[#notes + 1] = "duration_sec is missing in one report; cannot verify duration parity."
  end

  -- Check sample count comparability
  local sc_a = read_first_num(a, { "sample_count", "sampled_ticks" })
  local sc_b = read_first_num(b, { "sample_count", "sampled_ticks" })
  if sc_a ~= nil and sc_b ~= nil then
    if sc_a == 0 or sc_b == 0 then
      comparable = false
      notes[#notes + 1] = string.format(
        "Empty sample set detected (%d vs %d samples).",
        math.floor(sc_a), math.floor(sc_b)
      )
    else
      local ratio = math.max(sc_a, sc_b) / math.min(sc_a, sc_b)
      if ratio > 3.0 then
        comparable = false
        notes[#notes + 1] = string.format(
          "Sample counts differ widely (%d vs %d, %.2fx).",
          math.floor(sc_a), math.floor(sc_b), ratio
        )
      elseif sc_a < 10 or sc_b < 10 then
        notes[#notes + 1] = string.format(
          "Low sample count (%d vs %d); percentiles and averages may be noisy.",
          math.floor(sc_a), math.floor(sc_b)
        )
      end
    end
  end

  -- Check profile / season / encounter metadata
  if type(a.profile) == "string" and a.profile ~= "" and type(b.profile) == "string" and b.profile ~= "" and a.profile ~= b.profile then
    comparable = false
    notes[#notes + 1] = string.format("Different tuning profiles compared (%s vs %s).", a.profile, b.profile)
  end
  if type(a.season_mode) == "string" and a.season_mode ~= "" and type(b.season_mode) == "string" and b.season_mode ~= "" and a.season_mode ~= b.season_mode then
    notes[#notes + 1] = string.format("Different season modes compared (%s vs %s).", a.season_mode, b.season_mode)
  end
  if type(a.encounter_name) == "string" and a.encounter_name ~= "" and type(b.encounter_name) == "string" and b.encounter_name ~= "" and a.encounter_name ~= b.encounter_name then
    comparable = false
    notes[#notes + 1] = string.format("Different encounters compared (%s vs %s).", a.encounter_name, b.encounter_name)
  end

  -- Compare metrics strictly without fabricating missing values
  local compared_count = 0
  local missing_count = 0

  for i = 1, #METRICS do
    local spec = METRICS[i]
    local va = spec.read(a)
    local vb = spec.read(b)
    if va == nil or vb == nil then
      missing_count = missing_count + 1
      deltas[spec.name] = {
        a = va,
        b = vb,
        delta = nil,
        pct_change = nil,
        direction = spec.direction,
        available = false,
      }
      if va == nil and vb == nil then
        notes[#notes + 1] = string.format("Metric '%s' absent in both reports.", spec.name)
      elseif va == nil then
        notes[#notes + 1] = string.format("Metric '%s' absent in %s.", spec.name, label_a)
      else
        notes[#notes + 1] = string.format("Metric '%s' absent in %s.", spec.name, label_b)
      end
    else
      compared_count = compared_count + 1
      local delta = vb - va
      local pct_change = nil
      if math.abs(va) > 1e-9 then
        pct_change = Util.round((delta / math.abs(va)) * 100, 2)
      end
      local rounded_delta = Util.round(delta, 4)
      deltas[spec.name] = {
        a = Util.round(va, 4),
        b = Util.round(vb, 4),
        delta = rounded_delta,
        pct_change = pct_change,
        direction = spec.direction,
        available = true,
      }

      local thresh = spec.min_delta(va)
      if spec.direction == "higher_better" then
        if delta > thresh then
          improvements[#improvements + 1] = {
            metric = spec.name,
            a = Util.round(va, 4),
            b = Util.round(vb, 4),
            delta = rounded_delta,
            pct_change = pct_change,
            severity = spec.severity,
            message = string.format("%s improved: %s -> %s (+%s%s)",
              spec.name, Util.fmt_num(Util.round(va, 4)), Util.fmt_num(Util.round(vb, 4)),
              Util.fmt_num(rounded_delta), spec.unit),
          }
        elseif delta < -thresh then
          regressions[#regressions + 1] = {
            metric = spec.name,
            a = Util.round(va, 4),
            b = Util.round(vb, 4),
            delta = rounded_delta,
            pct_change = pct_change,
            severity = spec.severity,
            message = string.format("%s regressed: %s -> %s (%s%s)",
              spec.name, Util.fmt_num(Util.round(va, 4)), Util.fmt_num(Util.round(vb, 4)),
              Util.fmt_num(rounded_delta), spec.unit),
          }
        end
      elseif spec.direction == "lower_better" then
        if delta < -thresh then
          improvements[#improvements + 1] = {
            metric = spec.name,
            a = Util.round(va, 4),
            b = Util.round(vb, 4),
            delta = rounded_delta,
            pct_change = pct_change,
            severity = spec.severity,
            message = string.format("%s improved: %s -> %s (%s%s)",
              spec.name, Util.fmt_num(Util.round(va, 4)), Util.fmt_num(Util.round(vb, 4)),
              Util.fmt_num(rounded_delta), spec.unit),
          }
        elseif delta > thresh then
          regressions[#regressions + 1] = {
            metric = spec.name,
            a = Util.round(va, 4),
            b = Util.round(vb, 4),
            delta = rounded_delta,
            pct_change = pct_change,
            severity = spec.severity,
            message = string.format("%s regressed: %s -> %s (+%s%s)",
              spec.name, Util.fmt_num(Util.round(va, 4)), Util.fmt_num(Util.round(vb, 4)),
              Util.fmt_num(rounded_delta), spec.unit),
          }
        end
      end
    end
  end

  return {
    label_a = label_a,
    label_b = label_b,
    comparable = comparable,
    deltas = deltas,
    regressions = regressions,
    improvements = improvements,
    notes = notes,
    summary = {
      comparable = comparable,
      compared_metrics = compared_count,
      missing_metrics = missing_count,
      regression_count = #regressions,
      improvement_count = #improvements,
    },
  }
end

return M
