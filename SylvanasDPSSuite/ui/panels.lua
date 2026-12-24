--[[ SylvanasDPSSuite — ui/panels.lua
     Astro custom_panel renderers (strictly read-only toward combat state):
       - Dashboard (status, warning banner, spec, tier set, recommendation +
         target + confidence bar + reason, state, encounter, latency, dynamic
         aura uptime bars)
       - Diagnostics (API matrix, degraded capabilities, APL parity/unsupported
         expressions, encounter overrides, rejected alternatives, prediction
         comparisons, telemetry buffer fills/capacities, recent errors/warnings)
       - Profiles (Raid / M+ / Dummy / OpenWorld / Custom, profile import/export
         to scripts_data/SylvanasDPSSuite/profiles/exported_profile.lua,
         telemetry exports with strict return-value verification and inline status) ]]

local Config = require("core/config")
local Util   = require("core/util")

local M = {}

local PROFILE_EXPORT_DIR  = "SylvanasDPSSuite/profiles"
local PROFILE_EXPORT_PATH = "SylvanasDPSSuite/profiles/exported_profile.lua"

local PROFILE_STATUS = setmetatable({}, { __mode = "k" })

local function safe_require(p)
  local ok, mod = pcall(require, p)
  if ok then return mod end
  return nil
end

local vec2      = safe_require("common/geometry/vector_2")
local enums     = safe_require("common/enums")
local color_mod = safe_require("common/color")

local function V2(x, y)
  if vec2 and vec2.new then return vec2.new(x, y) end
  return { x = x, y = y }
end

local function make_color(r, g, b, a, fallback)
  if color_mod and color_mod.new then
    return color_mod.new(r, g, b, a)
  end
  return fallback
end

local function palette(rot)
  local c = (rot and rot.colors) or {}
  local primary   = c.text_primary
  local secondary = c.text_secondary
  local disabled  = c.text_disabled
  local accent1   = c.primary_accent
  local accent2   = c.secondary_accent
  local border    = c.border
  local sl_bg     = c.slider_bg
  local sl_fill   = c.slider_fill

  return {
    text_primary   = primary,
    text_secondary = secondary,
    text_disabled  = disabled,
    primary_accent = accent1,
    secondary_accent = accent2,
    border         = border,
    slider_bg      = sl_bg,
    slider_fill    = sl_fill,
    ok_text        = make_color(115, 220, 140, 255, accent2),
    ok_bg          = make_color(20, 52, 30, 215, sl_bg),
    ok_border      = make_color(75, 175, 105, 235, border),
    warn_text      = make_color(245, 190, 75, 255, accent2),
    warn_bg        = make_color(58, 42, 14, 215, sl_bg),
    warn_border    = make_color(215, 160, 45, 240, border),
    err_text       = make_color(245, 95, 90, 255, accent1),
    err_bg         = make_color(66, 22, 22, 225, sl_bg),
    err_border     = make_color(205, 62, 58, 245, border),
    bar_fill       = make_color(185, 50, 50, 230, sl_fill),
    aura_fill      = make_color(210, 165, 55, 220, accent2),
  }
end

local function FONT(rot)
  local fid = enums and enums.window_enums and enums.window_enums.font_id
  if not fid then return 0 end
  local s = (rot and rot.accessibility_scale) or 1.0
  if s >= 1.45 then return fid.FONT_MEDIUM or fid.FONT_NORMAL or fid.FONT_SMALL end
  if s >= 1.20 then return fid.FONT_NORMAL or fid.FONT_MEDIUM or fid.FONT_SMALL end
  return fid.FONT_SMALL
end

local function content_width(rot)
  if rot and rot.window and rot.window.get_size then
    local ok, sz = pcall(function() return rot.window:get_size() end)
    if ok and sz and type(sz.x) == "number" and sz.x > 120 then
      return math.max(320, sz.x - 28)
    end
  end
  return 540
end

local function draw_rect_filled(win, a, b, col, rounding)
  if win and win.render_rect_filled then
    win:render_rect_filled(a, b, col, rounding or 0)
  end
end

local function draw_rect(win, a, b, col, rounding, thickness)
  if win and win.render_rect then
    win:render_rect(a, b, col, rounding or 0, thickness or 1)
  end
end

local function line(rot, x, y, col, text)
  rot.window:render_text(FONT(rot), V2(x, y), col, tostring(text))
  return y + 16
end

local function wrap_text(s, max_chars, max_lines)
  local str = tostring(s or "")
  local limit = math.max(20, max_chars or 86)
  if #str <= limit then
    return { str }
  end
  local lines = {}
  local cur = ""
  for word in string.gmatch(str, "%S+") do
    local candidate = word
    if cur ~= "" then
      candidate = cur .. " " .. word
    end
    if #candidate > limit and cur ~= "" then
      lines[#lines + 1] = cur
      cur = word
    else
      cur = candidate
    end
  end
  if cur ~= "" then
    lines[#lines + 1] = cur
  end
  if max_lines and #lines > max_lines then
    local capped = {}
    for i = 1, max_lines do
      capped[i] = lines[i]
    end
    local last = capped[max_lines]
    if #last + 3 > limit then
      capped[max_lines] = last:sub(1, math.max(1, limit - 3)) .. "..."
    else
      capped[max_lines] = last .. "..."
    end
    return capped
  end
  return lines
end

local function wrapped_lines(rot, x, y, col, text, max_chars)
  local lines = wrap_text(text, max_chars or 86, 4)
  for i = 1, #lines do
    y = line(rot, x, y, col, lines[i])
  end
  return y
end

local function banner(rot, x, y, w, bg, border_col, text_col, text)
  local limit = math.max(40, math.floor((w - 16) / 6.8))
  local lines = wrap_text(text, limit, 3)
  local h = 10 + (#lines * 15)
  draw_rect_filled(rot.window, V2(x, y), V2(x + w, y + h), bg, 3)
  draw_rect(rot.window, V2(x, y), V2(x + w, y + h), border_col, 3, 1)
  local ty = y + 5
  for i = 1, #lines do
    rot.window:render_text(FONT(rot), V2(x + 8, ty), text_col, lines[i])
    ty = ty + 15
  end
  return y + h + 6
end

local function progress_bar(rot, pal, x, y, w, h, pct, fill_col, label)
  local clamped = Util.clamp(tonumber(pct) or 0, 0, 100)
  draw_rect_filled(rot.window, V2(x, y), V2(x + w, y + h), pal.slider_bg, 2)
  if clamped > 0 then
    local fill_w = math.max(2, math.floor((w * (clamped / 100)) + 0.5))
    if fill_w > w then fill_w = w end
    draw_rect_filled(rot.window, V2(x, y), V2(x + fill_w, y + h), fill_col, 2)
  end
  draw_rect(rot.window, V2(x, y), V2(x + w, y + h), pal.border, 2, 1)
  if label and label ~= "" then
    rot.window:render_text(FONT(rot), V2(x + 6, y + 1), pal.text_primary, label)
  end
  return y + h + 4
end

local function button(rot, pal, x, y, w, h, label, active)
  local a, b = V2(x, y), V2(x + w, y + h)
  local bg = pal.slider_bg
  if active then bg = pal.primary_accent end
  draw_rect_filled(rot.window, a, b, bg, 3)
  draw_rect(rot.window, a, b, pal.border, 3, 1)
  rot.window:render_text(FONT(rot), V2(x + 8, y + 4), pal.text_primary, label)
  if rot.window.is_rect_clicked and rot.window:is_rect_clicked(a, b) then
    return true
  end
  return false
end

local function format_aura_label(key)
  local s = tostring(key or ""):gsub("_+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if s == "" then return "Aura" end
  return (s:gsub("(%a)([%w']*)", function(first, rest)
    return first:upper() .. rest
  end))
end

local function format_tier_set(ts)
  if type(ts) == "string" then
    if ts == "" or ts == "none" then return "None" end
    return ts
  end
  if type(ts) ~= "table" then
    return "None"
  end
  local parts = {}
  if ts.mid1_4pc then
    parts[#parts + 1] = "MID1 4pc"
  elseif ts.mid1_2pc then
    parts[#parts + 1] = "MID1 2pc"
  end
  if ts.mid2_4pc then
    parts[#parts + 1] = "MID2 4pc"
  elseif ts.mid2_2pc then
    parts[#parts + 1] = "MID2 2pc"
  end
  local label = "None"
  if #parts > 0 then
    label = table.concat(parts, ", ")
  end
  local src = ts.source
  if type(src) == "string" and src ~= "" and not (label == "None" and src == "none") then
    return string.format("%s (%s)", label, src)
  end
  return label
end

local function get_degraded_list(runtime, rec)
  if runtime and type(runtime.degraded_capabilities) == "function" then
    local ok, list = pcall(runtime.degraded_capabilities, runtime)
    if ok and type(list) == "table" then
      return list
    end
  end
  if rec and type(rec.degraded_capabilities) == "table" then
    return rec.degraded_capabilities
  end
  return {}
end

local function summarize_degraded(list)
  local count = 0
  local has_critical = false
  local has_degraded = false
  local names = {}
  for i = 1, #list do
    local entry = list[i]
    count = count + 1
    if type(entry) == "table" then
      local sev = tostring(entry.severity or "degraded")
      if sev == "critical" then
        has_critical = true
      elseif sev ~= "optional" then
        has_degraded = true
      end
      if #names < 4 then
        names[#names + 1] = tostring(entry.capability or entry.name or "unknown")
      end
    else
      has_degraded = true
      if #names < 4 then
        names[#names + 1] = tostring(entry)
      end
    end
  end
  local suffix = ""
  if count > #names then
    suffix = string.format(" (+%d more)", count - #names)
  end
  return count, has_critical, has_degraded, table.concat(names, ", ") .. suffix
end

local function set_profile_status(runtime, level, text)
  if not runtime then return end
  PROFILE_STATUS[runtime] = { level = level, text = tostring(text or "") }
end

local function safe_log_info(runtime, msg)
  if runtime and runtime.adapter and type(runtime.adapter.log) == "function" then
    pcall(runtime.adapter.log, runtime.adapter, msg)
  end
end

local function safe_log_warn(runtime, msg)
  if runtime and runtime.adapter and type(runtime.adapter.log_warning) == "function" then
    pcall(runtime.adapter.log_warning, runtime.adapter, msg)
  end
end

function M.render_dashboard(rot, y0, runtime)
  if not (rot and rot.window and runtime) then return y0 end
  local pal = palette(rot)
  local x, y = 14, y0 + 6
  local w = content_width(rot)
  local rec = runtime.last_rec
  local cfg = runtime.config or {}
  local rt_cfg = cfg.runtime or {}
  local suite_disabled = (rt_cfg.enabled == false) or (rec ~= nil and rec.reason_code == "SUITE_DISABLED")
  local runtime_error = (rec ~= nil and rec.reason_code == "RUNTIME_ERROR")

  local sum = {
    ticks = 0, avg_eval_us = 0, p95_eval_us = 0, max_eval_us = 0, errors = 0,
    garrote_uptime_pct = 0, rupture_uptime_pct = 0, envenom_uptime_pct = 0,
    energy_overcap_events = 0, cp_overcap_events = 0, aura_uptimes_pct = {},
  }
  if runtime.telemetry and type(runtime.telemetry.summary) == "function" then
    local ok_s, s = pcall(runtime.telemetry.summary, runtime.telemetry)
    if ok_s and type(s) == "table" then sum = s end
  end

  local p_col = pal.text_primary
  local s_col = pal.text_secondary
  local a_col = pal.secondary_accent

  -- Runtime / Degraded capability warning banners
  if runtime_error then
    y = banner(rot, x, y, w, pal.err_bg, pal.err_border, pal.err_text,
      "RUNTIME ERROR: " .. tostring(rec.reason or "Evaluation tick failed"))
  elseif suite_disabled then
    y = banner(rot, x, y, w, pal.err_bg, pal.err_border, pal.err_text,
      "SUITE DISABLED: Recommendations halted (enable suite to resume)")
  end

  local degraded = get_degraded_list(runtime, rec)
  local deg_count, has_critical, has_degraded, deg_names = summarize_degraded(degraded)
  if deg_count > 0 then
    local bg, brd, fg = pal.warn_bg, pal.warn_border, pal.warn_text
    local tag = "OPTIONAL CAPABILITIES MISSING"
    if has_critical then
      bg, brd, fg = pal.err_bg, pal.err_border, pal.err_text
      tag = "CRITICAL DEGRADED"
    elseif has_degraded then
      tag = "DEGRADED CAPABILITIES"
    end
    y = banner(rot, x, y, w, bg, brd, fg,
      string.format("%s (%d): %s", tag, deg_count, deg_names))
  end

  local status_text = "ACTIVE"
  if suite_disabled then status_text = "DISABLED"
  elseif runtime_error then status_text = "ERROR" end

  y = line(rot, x, y, a_col, string.format("Suite Status: %s | Mode: %s | Profile: %s",
    status_text,
    tostring(rt_cfg.executionMode or "recommend"),
    tostring(cfg.activeProfile or "raid")))

  local spec_label = "None/Unsupported"
  local hero_label = "-"
  if rec and not suite_disabled and not runtime_error then
    spec_label = rec.spec_name or "None/Unsupported"
    hero_label = rec.hero_tree or "-"
  end
  y = line(rot, x, y, p_col, string.format("Specialization: %s (%s)",
    tostring(spec_label), tostring(hero_label)))
  y = line(rot, x, y, s_col, "Tier Set: " .. format_tier_set(rec and not suite_disabled and not runtime_error and rec.tier_set or nil))

  y = y + 6
  if suite_disabled or runtime_error then
    local code = "SUITE_DISABLED"
    local reason = "SylvanasDPSSuite is disabled"
    if runtime_error then
      code = "RUNTIME_ERROR"
      reason = tostring(rec.reason or "Tick failed")
    end
    y = line(rot, x, y, pal.err_text, string.format("Recommendation: Wait (%s)", code))
    y = wrapped_lines(rot, x, y, s_col, "Reasoning: " .. reason, 82)
  elseif rec then
    local target_label = rec.target_name
    if not target_label or target_label == "" then
      target_label = (rec.context_summary and rec.context_summary.primary_name) or "None"
    end
    local conf_pct = Util.clamp((tonumber(rec.confidence) or 0) * 100, 0, 100)
    y = line(rot, x, y, a_col, string.format("Recommendation: %s (ID %d | %s)",
      tostring(rec.spell_name or rec.action_id), rec.spell_id or 0, tostring(rec.category or "wait")))
    y = line(rot, x, y, p_col, string.format("Target: %s | Confidence: %.0f%%",
      tostring(target_label), conf_pct))
    local conf_fill = pal.bar_fill
    if conf_pct >= 80 then conf_fill = pal.ok_border
    elseif conf_pct < 50 then conf_fill = pal.warn_border end
    y = progress_bar(rot, pal, x, y, math.min(260, w), 14, conf_pct, conf_fill,
      string.format("Confidence %.0f%%", conf_pct))
    y = line(rot, x, y, p_col, "Reason Code: " .. tostring(rec.reason_code or "-"))
    y = wrapped_lines(rot, x, y, s_col, "Reasoning: " .. tostring(rec.reason or ""), 82)

    if rec.context_summary then
      local c = rec.context_summary
      local combat_txt = "OOC"
      if c.in_combat then combat_txt = "IN COMBAT" end
      local mode_txt = "Single-Target"
      if c.is_aoe then mode_txt = "AoE" end
      local melee_txt = "No"
      if c.in_melee then melee_txt = "Yes" end
      local stealth_txt = "No"
      if c.stealthed then stealth_txt = "Yes" end
      y = y + 4
      y = line(rot, x, y, p_col, string.format("Combat State: %s | Energy %d/%d | CP %d/%d | Mode: %s (%d tgts)",
        combat_txt,
        c.energy or 0, c.max_energy or 100, c.cp or 0, c.max_cp or 5,
        mode_txt, c.target_count or 0))
      y = line(rot, x, y, s_col, string.format("Primary Target: %s (TTD %.1fs) | Melee: %s | Stealth: %s",
        tostring(c.primary_name or "None"), c.primary_ttd or 0, melee_txt, stealth_txt))
    end
  else
    y = line(rot, x, y, s_col, "Waiting for first evaluation tick...")
  end

  y = y + 6
  local enc = runtime.last_ctx and runtime.last_ctx.encounter
  if enc then
    local inst_name = enc.instance_name
    if not inst_name or inst_name == "" then inst_name = "World" end
    y = line(rot, x, y, a_col, string.format("Encounter: %s (%s) | Active:%d Upcoming:%d",
      tostring(inst_name), tostring(enc.instance_kind or "open_world"),
      #(enc.active or {}), #(enc.upcoming or {})))
  end

  y = y + 6
  y = line(rot, x, y, p_col, string.format("Performance: Ticks=%d | Avg=%.1fus | p95=%.1fus | Max=%.1fus | Errors=%d",
    sum.ticks or 0, sum.avg_eval_us or 0, sum.p95_eval_us or 0, sum.max_eval_us or 0, sum.errors or 0))

  -- Dynamic aura uptime bars from telemetry.aura_uptimes_pct (graceful fallback when empty)
  local aura_keys = {}
  if type(sum.aura_uptimes_pct) == "table" then
    for k in pairs(sum.aura_uptimes_pct) do
      aura_keys[#aura_keys + 1] = k
    end
  end
  if #aura_keys > 0 then
    table.sort(aura_keys, function(a, b) return tostring(a) < tostring(b) end)
    y = y + 2
    y = line(rot, x, y, a_col, string.format("Aura Uptimes (Overcaps E:%d CP:%d):",
      sum.energy_overcap_events or 0, sum.cp_overcap_events or 0))
    local max_bars = math.min(#aura_keys, 10)
    local label_w = 132
    local bar_w = math.max(140, math.min(260, w - label_w - 16))
    for i = 1, max_bars do
      local k = aura_keys[i]
      local pct = Util.clamp(tonumber(sum.aura_uptimes_pct[k]) or 0, 0, 100)
      rot.window:render_text(FONT(rot), V2(x + 4, y + 1), s_col, format_aura_label(k))
      y = progress_bar(rot, pal, x + label_w, y, bar_w, 14, pct, pal.aura_fill,
        string.format("%.1f%%", pct))
    end
    if #aura_keys > max_bars then
      y = line(rot, x + 4, y, pal.text_disabled, string.format("(+%d more auras tracked)", #aura_keys - max_bars))
    end
  else
    y = line(rot, x, y, s_col, string.format("Uptimes: Garrote %.1f%% | Rupture %.1f%% | Envenom %.1f%% | Overcaps E:%d CP:%d",
      sum.garrote_uptime_pct or 0, sum.rupture_uptime_pct or 0, sum.envenom_uptime_pct or 0,
      sum.energy_overcap_events or 0, sum.cp_overcap_events or 0))
  end

  return y + 12
end

function M.render_diagnostics(rot, y0, runtime)
  if not (rot and rot.window and runtime) then return y0 end
  local pal = palette(rot)
  local x, y = 14, y0 + 6
  local rec = runtime.last_rec
  local cfg = runtime.config or {}
  local rot_cfg = cfg.rotation or {}
  local caps = {}
  if runtime.adapter and type(runtime.adapter.capabilities) == "function" then
    local ok_c, c = pcall(runtime.adapter.capabilities, runtime.adapter)
    if ok_c and type(c) == "table" then caps = c end
  end

  y = line(rot, x, y, pal.secondary_accent, "API Availability Matrix:")
  y = line(rot, x, y, pal.text_secondary, string.format(
    "  ObjMgr:%s  SpellBook:%s  IZI:%s  HealthPred:%s  DBM:%s  BigWigs:%s  FileIO:%s",
    tostring(caps.object_manager), tostring(caps.spell_book), tostring(caps.izi_sdk),
    tostring(caps.health_prediction), tostring(caps.dbm), tostring(caps.bigwigs), tostring(caps.file_io)))

  -- Degraded capabilities section
  local degraded = get_degraded_list(runtime, rec)
  y = y + 6
  y = line(rot, x, y, pal.secondary_accent, string.format("Degraded Capabilities (%d):", #degraded))
  if #degraded == 0 then
    y = line(rot, x, y, pal.ok_text, "  None (all probed capabilities healthy)")
  else
    local show_deg = math.min(#degraded, 8)
    for i = 1, show_deg do
      local d = degraded[i]
      if type(d) == "table" then
        local sev = tostring(d.severity or "degraded")
        local col = pal.text_secondary
        if sev == "critical" then col = pal.err_text
        elseif sev ~= "optional" then col = pal.warn_text end
        y = wrapped_lines(rot, x + 6, y, col, string.format("[%s] %s - %s | Impact: %s",
          string.upper(sev), tostring(d.capability or "unknown"),
          tostring(d.reason or "unavailable"), tostring(d.impact or "-")), 82)
      else
        y = line(rot, x + 6, y, pal.warn_text, "- " .. tostring(d))
      end
    end
    if #degraded > show_deg then
      y = line(rot, x + 6, y, pal.text_disabled, string.format("... +%d more degraded capabilities", #degraded - show_deg))
    end
  end

  -- APL parity & unsupported expressions (gated by cb_apl_diag / useAplDiagnostics)
  y = y + 6
  y = line(rot, x, y, pal.secondary_accent, "SimC APL Parity & Unsupported Expressions:")
  if rot_cfg.useAplDiagnostics == false then
    y = line(rot, x, y, pal.text_disabled, "  APL diagnostics paused (enable 'Show APL Diagnostics' above)")
  elseif rec then
    if rec.apl_parity then
      y = line(rot, x, y, pal.text_primary, string.format("  APL Match: [%s] %s",
        tostring(rec.apl_parity.list), tostring(rec.apl_parity.action)))
    else
      y = line(rot, x, y, pal.text_secondary, "  APL Match: none")
    end
    local unsup = rec.unsupported_expressions or {}
    y = line(rot, x, y, pal.text_secondary, string.format("  Unsupported SimC tokens: %d", #unsup))
    for i = 1, math.min(6, #unsup) do
      y = wrapped_lines(rot, x + 12, y, pal.text_disabled,
        string.format("- %s (%s)", tostring(unsup[i].expr or "?"), tostring(unsup[i].reason or "unsupported")), 78)
    end
  else
    y = line(rot, x, y, pal.text_secondary, "  No evaluation tick recorded yet")
  end

  if rec then
    y = y + 6
    local ovs = rec.encounter_overrides or {}
    y = line(rot, x, y, pal.secondary_accent, string.format("Active Encounter Overrides (%d):", #ovs))
    if #ovs == 0 then
      y = line(rot, x, y, pal.text_disabled, "  None")
    else
      for i = 1, math.min(5, #ovs) do
        y = wrapped_lines(rot, x + 6, y, pal.text_primary,
          string.format("[%s] %s", tostring(ovs[i].reason_code or "-"), tostring(ovs[i].message or "")), 80)
      end
    end

    y = y + 6
    local rej = rec.alternatives_rejected or {}
    y = line(rot, x, y, pal.secondary_accent, string.format("Rejected Alternatives (%d):", #rej))
    if #rej == 0 then
      y = line(rot, x, y, pal.text_disabled, "  None")
    else
      for i = 1, math.min(6, #rej) do
        y = wrapped_lines(rot, x + 6, y, pal.text_secondary, string.format("%s -> %s (%s)",
          tostring(rej[i].action_id or "?"), tostring(rej[i].reason_code or "-"), tostring(rej[i].reason or "")), 80)
      end
    end

    y = y + 6
    local comps = rec.prediction_comparisons or {}
    y = line(rot, x, y, pal.secondary_accent, string.format("Prediction Comparisons (%d):", #comps))
    if #comps == 0 then
      y = line(rot, x, y, pal.text_disabled, "  None")
    else
      for i = 1, math.min(5, #comps) do
        local c = comps[i]
        y = wrapped_lines(rot, x + 6, y, pal.text_primary, string.format("[%s] %s: %s vs %s (%s)",
          string.upper(tostring(c.recommended or "hold")),
          tostring(c.subject or "compare"),
          tostring(c.immediate_action or "now"),
          tostring(c.delayed_action or "delay"),
          tostring(c.reason_code or "-")), 80)
        if c.reason and c.reason ~= "" then
          y = wrapped_lines(rot, x + 12, y, pal.text_secondary, tostring(c.reason), 76)
        end
      end
    end
  end

  -- Telemetry buffer fills/capacities from telemetry:diagnostic_summary()
  y = y + 6
  y = line(rot, x, y, pal.secondary_accent, "Telemetry Buffers & Health:")
  local ds = nil
  if runtime.telemetry and type(runtime.telemetry.diagnostic_summary) == "function" then
    local ok_d, res = pcall(runtime.telemetry.diagnostic_summary, runtime.telemetry)
    if ok_d and type(res) == "table" then ds = res end
  end
  if ds and type(ds.buffers) == "table" then
    local b = ds.buffers
    local snaps = b.snapshots or { count = 0, capacity = 0 }
    local decs  = b.decisions or b.recommendations or { count = 0, capacity = 0 }
    local casts = b.casts or b.events or { count = 0, capacity = 0 }
    local errs_b= b.errors or { count = 0, capacity = 0 }
    local lats  = b.latencies or { count = 0, capacity = 0 }
    local lat   = ds.latency_us or { avg = 0, p95 = 0, max = 0 }
    local ovc   = ds.overcaps or { energy = ds.energy_overcap_events or 0, cp = ds.cp_overcap_events or 0 }
    local en_txt = "No"
    if ds.enabled then en_txt = "Yes" end
    y = line(rot, x, y, pal.text_secondary, string.format(
      "  Enabled: %s | Snapshots: %d/%d | Decisions: %d/%d | Casts: %d/%d",
      en_txt, snaps.count or 0, snaps.capacity or 0, decs.count or 0, decs.capacity or 0,
      casts.count or 0, casts.capacity or 0))
    y = line(rot, x, y, pal.text_secondary, string.format(
      "  Errors: %d/%d | Latencies: %d/%d | Ticks: %d (Combat: %d)",
      errs_b.count or 0, errs_b.capacity or 0, lats.count or 0, lats.capacity or 0,
      ds.ticks or 0, ds.in_combat_ticks or 0))
    y = line(rot, x, y, pal.text_disabled, string.format(
      "  Overcaps E:%d CP:%d | Missed:%d | Overrides:%d | Avg/p95/Max: %.1f/%.1f/%.1f us",
      ovc.energy or 0, ovc.cp or 0, ds.missed_opportunities or 0,
      ds.encounter_override_ticks or 0, lat.avg or 0, lat.p95 or 0, lat.max or 0))
  else
    y = line(rot, x, y, pal.text_disabled, "  diagnostic_summary() unavailable")
  end

  -- Recent errors & warnings
  local errs = {}
  if runtime.telemetry and type(runtime.telemetry.recent_errors) == "function" then
    local ok_e, res_e = pcall(runtime.telemetry.recent_errors, runtime.telemetry)
    if ok_e and type(res_e) == "table" then errs = res_e end
  end
  local warns = {}
  if runtime.telemetry and type(runtime.telemetry.recent_warnings) == "function" then
    local ok_w, res_w = pcall(runtime.telemetry.recent_warnings, runtime.telemetry)
    if ok_w and type(res_w) == "table" then
      for i = 1, #res_w do warns[#warns + 1] = res_w[i] end
    end
  end
  if runtime.persistence and runtime.persistence._last_error then
    warns[#warns + 1] = { t = 0, label = "Persistence", msg = tostring(runtime.persistence._last_error) }
  end
  if runtime.adapter and type(runtime.adapter._logs) == "table" then
    local logs = runtime.adapter._logs
    for i = #logs, 1, -1 do
      local entry = logs[i]
      if type(entry) == "table" and (entry.level == "warn" or entry.level == "err") then
        warns[#warns + 1] = { t = 0, label = entry.level, msg = tostring(entry.msg or "") }
        if #warns >= 5 then break end
      end
    end
  end

  y = y + 6
  y = line(rot, x, y, pal.secondary_accent, string.format("Recent Errors (%d) & Warnings (%d):", #errs, #warns))
  if #errs == 0 and #warns == 0 then
    y = line(rot, x, y, pal.text_disabled, "  None")
  else
    for i = math.max(1, #errs - 4), #errs do
      local e = errs[i]
      if e then
        y = wrapped_lines(rot, x + 6, y, pal.err_text,
          string.format("[%.1fs] %s: %s", e.t or 0, tostring(e.label or "error"), tostring(e.error or "")), 80)
      end
    end
    for i = 1, math.min(3, #warns) do
      local w_entry = warns[i]
      y = wrapped_lines(rot, x + 6, y, pal.warn_text,
        string.format("[%s] %s", tostring(w_entry.label or "warn"), tostring(w_entry.msg or w_entry.error or "")), 80)
    end
  end

  return y + 12
end

function M.render_profiles(rot, y0, runtime, on_profile_applied)
  if not (rot and rot.window and runtime) then return y0 end
  local pal = palette(rot)
  local x, y = 14, y0 + 6
  local w = content_width(rot)
  local cfg = runtime.config or {}

  y = line(rot, x, y, pal.secondary_accent, "Select Environment Profile (active: " .. tostring(cfg.activeProfile or "raid") .. "):")

  local order = { "raid", "mythic_plus", "training_dummy", "open_world", "custom" }
  local bx = x
  for i = 1, #order do
    local pid = order[i]
    local prof = Config.PROFILES[pid]
    if prof and button(rot, pal, bx, y, 100, 24, prof.label, cfg.activeProfile == pid) then
      local ok_p, perr = Config.apply_profile(cfg, pid)
      if ok_p then
        if runtime.persistence and type(runtime.persistence.mark_dirty) == "function" then
          runtime.persistence:mark_dirty()
        end
        if on_profile_applied then on_profile_applied() end
        set_profile_status(runtime, "ok", "Applied profile: " .. tostring(prof.label))
      else
        set_profile_status(runtime, "err", "Profile switch failed: " .. tostring(perr))
      end
    end
    bx = bx + 106
  end
  y = y + 34

  y = line(rot, x, y, pal.secondary_accent, "Profile Import / Export (scripts_data/" .. PROFILE_EXPORT_PATH .. "):")
  if button(rot, pal, x, y, 135, 24, "Export Profile", false) then
    local payload = "-- SylvanasDPSSuite exported profile\nreturn " .. Config.export_profile(cfg) .. "\n"
    local ok_call, ok_write = false, false
    if runtime.adapter and type(runtime.adapter.write_data_file) == "function" then
      ok_call, ok_write = pcall(runtime.adapter.write_data_file, runtime.adapter,
        PROFILE_EXPORT_PATH, payload, PROFILE_EXPORT_DIR)
    end
    if ok_call and ok_write == true then
      safe_log_info(runtime, "[SylvanasDPSSuite] Exported profile to scripts_data/" .. PROFILE_EXPORT_PATH)
      set_profile_status(runtime, "ok", "Exported profile to scripts_data/" .. PROFILE_EXPORT_PATH)
    else
      safe_log_warn(runtime, "[SylvanasDPSSuite] Profile export failed: " .. PROFILE_EXPORT_PATH .. " (file I/O unavailable or write failed)")
      set_profile_status(runtime, "err", "Profile export failed (file I/O unavailable or write error)")
    end
  end
  if button(rot, pal, x + 142, y, 135, 24, "Import Profile", false) then
    local ok_read, raw = false, nil
    if runtime.adapter and type(runtime.adapter.read_data_file) == "function" then
      ok_read, raw = pcall(runtime.adapter.read_data_file, runtime.adapter, PROFILE_EXPORT_PATH)
    end
    if not ok_read or type(raw) ~= "string" or raw == "" then
      safe_log_warn(runtime, "[SylvanasDPSSuite] Profile import failed: " .. PROFILE_EXPORT_PATH .. " missing or unreadable")
      set_profile_status(runtime, "err", "Profile import failed: file missing or unreadable")
    else
      local ok_imp, ierr = Config.import_profile(cfg, raw)
      if ok_imp then
        if runtime.persistence and type(runtime.persistence.mark_dirty) == "function" then
          runtime.persistence:mark_dirty()
        end
        if on_profile_applied then on_profile_applied() end
        safe_log_info(runtime, "[SylvanasDPSSuite] Imported profile from scripts_data/" .. PROFILE_EXPORT_PATH)
        set_profile_status(runtime, "ok", "Imported profile from scripts_data/" .. PROFILE_EXPORT_PATH)
      else
        safe_log_warn(runtime, "[SylvanasDPSSuite] Profile import rejected: " .. tostring(ierr))
        set_profile_status(runtime, "err", "Profile import rejected: " .. tostring(ierr))
      end
    end
  end
  if button(rot, pal, x + 284, y, 145, 24, "Reset Telemetry", false) then
    if runtime.telemetry and type(runtime.telemetry.reset) == "function" then
      runtime.telemetry:reset()
      set_profile_status(runtime, "ok", "Telemetry buffers reset")
    else
      set_profile_status(runtime, "err", "Telemetry reset unavailable")
    end
  end
  y = y + 34

  y = line(rot, x, y, pal.secondary_accent, "Telemetry & Combat Audit Export (scripts_data/SylvanasDPSSuite/reports/):")
  local function do_report_export(filename, export_method)
    if not (runtime.persistence and type(runtime.persistence.export_report) == "function"
        and runtime.telemetry and type(runtime.telemetry[export_method]) == "function") then
      safe_log_warn(runtime, "[SylvanasDPSSuite] Export failed: " .. filename .. " (exporter unavailable)")
      set_profile_status(runtime, "err", "Export failed: " .. filename .. " (exporter unavailable)")
      return
    end
    local ok_gen, content = pcall(runtime.telemetry[export_method], runtime.telemetry)
    if not ok_gen or type(content) ~= "string" then
      safe_log_warn(runtime, "[SylvanasDPSSuite] Export failed: " .. filename .. " (serialization error)")
      set_profile_status(runtime, "err", "Export failed: " .. filename .. " (serialization error)")
      return
    end
    local ok_call, ok_exp = pcall(runtime.persistence.export_report, runtime.persistence, filename, content)
    if ok_call and ok_exp == true then
      safe_log_info(runtime, "[SylvanasDPSSuite] Exported " .. filename)
      set_profile_status(runtime, "ok", "Exported " .. filename)
    else
      safe_log_warn(runtime, "[SylvanasDPSSuite] Export failed: " .. filename .. " (file I/O unavailable)")
      set_profile_status(runtime, "err", "Export failed: " .. filename .. " (file I/O unavailable)")
    end
  end

  if button(rot, pal, x, y, 125, 24, "Export JSON", false) then
    do_report_export("combat_audit.json", "export_json")
  end
  if button(rot, pal, x + 132, y, 125, 24, "Export CSV", false) then
    do_report_export("combat_snapshots.csv", "export_csv")
  end
  if button(rot, pal, x + 264, y, 145, 24, "Export HTML Report", false) then
    do_report_export("combat_audit.html", "export_html")
  end
  y = y + 34

  local st = PROFILE_STATUS[runtime]
  if st and st.text ~= "" then
    if st.level == "ok" then
      y = banner(rot, x, y, w, pal.ok_bg, pal.ok_border, pal.ok_text, st.text)
    else
      y = banner(rot, x, y, w, pal.err_bg, pal.err_border, pal.err_text, st.text)
    end
  end

  return y + 12
end

return M
