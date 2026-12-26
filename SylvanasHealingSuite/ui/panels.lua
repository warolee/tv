--[[ SylvanasHealingSuite — ui/panels.lua
     Mistweaver Monk (Jade/Emerald) Astro custom_panel renderers covering all
     13 requested diagnostic, planning, configuration, and telemetry views.
     Strictly read-only toward combat/group state, zero cast APIs, zero
     hardcoded Mistweaver spell IDs (ADR-005), nil-safe headless execution,
     strict I/O & validation error honesty, and zero stale recommendations
     on RUNTIME_ERROR or SUITE_DISABLED.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Config          = require("core/config")
local Util            = require("core/util")
local APICapabilities = require("core/api_capabilities")

local M = {}

local PROFILE_EXPORT_DIR  = "SylvanasHealingSuite/profiles"
local PROFILE_EXPORT_FILE = "exported_profile.lua"
local PROFILE_EXPORT_PATH = PROFILE_EXPORT_DIR .. "/" .. PROFILE_EXPORT_FILE

local PROFILE_STATUS   = setmetatable({}, { __mode = "k" })
local TELEMETRY_STATUS = setmetatable({}, { __mode = "k" })

local function safe_require(p)
  local loaded = (type(package) == "table" and type(package.loaded) == "table") and package.loaded or nil
  local prev = loaded and loaded[p] or nil
  local ok, mod = pcall(require, p)
  if ok then
    return mod
  end
  if loaded and prev == nil and loaded[p] ~= nil then
    loaded[p] = nil
  end
  return nil
end

local vec2      = safe_require("common/geometry/vector_2")
local enums     = safe_require("common/enums")
local color_mod    = safe_require("common/color")
local Palette      = safe_require("drawing/palette")
local Geom         = safe_require("drawing/geometry")
local ExecutionAPI = safe_require("execution/execution_api")

local function V2(x, y)
  if vec2 and type(vec2.new) == "function" then
    return vec2.new(x, y)
  end
  return { x = x, y = y }
end

local function make_color(r, g, b, a, fallback)
  if color_mod and type(color_mod.new) == "function" then
    return color_mod.new(r, g, b, a)
  end
  if fallback ~= nil then
    return fallback
  end
  return { r = r, g = g, b = b, a = a }
end

--- Mistweaver Jade/Emerald accent palette layered cleanly over Astro window colors.
local function palette(rot)
  local c = (rot and rot.colors) or {}
  local primary   = c.text_primary
  local secondary = c.text_secondary
  local disabled  = c.text_disabled
  local border    = c.border
  local sl_bg     = c.slider_bg
  local sl_fill   = c.slider_fill

  return {
    text_primary   = make_color(238, 248, 243, 255, primary),
    text_secondary = make_color(184, 208, 198, 255, secondary),
    text_disabled  = make_color(120, 140, 132, 255, disabled),
    jade_accent    = make_color(48, 214, 150, 255, c.primary_accent),
    jade_soft      = make_color(84, 198, 156, 255, c.secondary_accent),
    jade_bg        = make_color(16, 44, 34, 220, sl_bg),
    jade_border    = make_color(46, 172, 122, 240, border),
    card_bg        = make_color(18, 26, 24, 205, sl_bg),
    card_border    = make_color(44, 118, 92, 200, border),
    slider_bg      = make_color(26, 36, 32, 220, sl_bg),
    slider_fill    = make_color(42, 186, 130, 235, sl_fill),
    mana_fill      = make_color(64, 168, 242, 235, sl_fill),
    cyan_text      = make_color(112, 215, 250, 255, secondary),
    ptr_text       = make_color(210, 150, 255, 255, secondary),
    ptr_bg         = make_color(46, 26, 62, 220, sl_bg),
    ptr_border     = make_color(168, 102, 225, 240, border),
    ok_text        = make_color(104, 232, 158, 255, primary),
    ok_bg          = make_color(18, 52, 36, 220, sl_bg),
    ok_border      = make_color(62, 192, 128, 240, border),
    warn_text      = make_color(248, 198, 76, 255, secondary),
    warn_bg        = make_color(58, 44, 14, 220, sl_bg),
    warn_border    = make_color(220, 168, 48, 240, border),
    err_text       = make_color(248, 96, 92, 255, primary),
    err_bg         = make_color(66, 22, 24, 225, sl_bg),
    err_border     = make_color(212, 64, 62, 245, border),
    border         = make_color(46, 128, 98, 220, border),
  }
end

local function FONT(rot)
  local fid = enums and enums.window_enums and enums.window_enums.font_id
  if not fid then
    return 0
  end
  local s = (rot and rot.accessibility_scale) or 1.0
  if s >= 1.45 then
    return fid.FONT_MEDIUM or fid.FONT_NORMAL or fid.FONT_SMALL or 0
  end
  if s >= 1.20 then
    return fid.FONT_NORMAL or fid.FONT_MEDIUM or fid.FONT_SMALL or 0
  end
  return fid.FONT_SMALL or 0
end

local function content_width(rot)
  if rot and rot.window and type(rot.window.get_size) == "function" then
    local ok, sz = pcall(function() return rot.window:get_size() end)
    if ok and type(sz) == "table" and type(sz.x) == "number" and sz.x > 160 then
      return math.max(360, sz.x - 28)
    end
  end
  return 660
end

local function is_expanded(cfg)
  return type(cfg) == "table" and type(cfg.ui) == "table" and cfg.ui.mode == "expanded"
end

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function fmt_pct(v)
  if not is_finite(v) then
    return "n/a"
  end
  return string.format("%.1f%%", v)
end

local function fmt_sec(v)
  if not is_finite(v) then
    return "n/a"
  end
  if v >= 60 then
    return string.format("%dm%02ds", math.floor(v / 60), math.floor(v % 60 + 0.5))
  end
  return string.format("%.1fs", v)
end

local function fmt_us(v)
  if not is_finite(v) then
    return "0.0"
  end
  if v >= 1000 then
    return string.format("%.2fms", v / 1000)
  end
  return string.format("%.1fus", v)
end

local function draw_rect_filled(win, a, b, col, rounding)
  if win and type(win.render_rect_filled) == "function" then
    win:render_rect_filled(a, b, col, rounding or 0)
  end
end

local function draw_rect(win, a, b, col, rounding, thickness)
  if win and type(win.render_rect) == "function" then
    win:render_rect(a, b, col, rounding or 0, thickness or 1)
  end
end

local function render_text(rot, x, y, col, text)
  if rot and rot.window and type(rot.window.render_text) == "function" then
    rot.window:render_text(FONT(rot), V2(x, y), col, tostring(text))
  end
end

local function line(rot, x, y, col, text)
  render_text(rot, x, y, col, text)
  return y + 15
end

local function section_header(rot, pal, x, y, w, title, badge_text, badge_col)
  draw_rect_filled(rot.window, V2(x, y), V2(x + w, y + 20), pal.jade_bg, 2)
  draw_rect_filled(rot.window, V2(x, y), V2(x + 3, y + 20), pal.jade_accent, 0)
  draw_rect(rot.window, V2(x, y), V2(x + w, y + 20), pal.card_border, 2, 1)
  render_text(rot, x + 9, y + 3, pal.jade_accent, tostring(title))
  if badge_text and badge_text ~= "" then
    local bw = math.min(w - 140, (#badge_text * 7) + 12)
    if bw > 20 then
      render_text(rot, x + w - bw, y + 3, badge_col or pal.text_secondary, badge_text)
    end
  end
  return y + 25
end

local function wrap_text(s, max_chars, max_lines)
  local str = tostring(s or "")
  local limit = math.max(20, max_chars or 88)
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
      capped[max_lines] = string.sub(last, 1, math.max(1, limit - 3)) .. "..."
    else
      capped[max_lines] = last .. "..."
    end
    return capped
  end
  return lines
end

local function wrapped_lines(rot, x, y, col, text, max_chars, max_lines)
  local lines = wrap_text(text, max_chars or 88, max_lines or 4)
  for i = 1, #lines do
    y = line(rot, x, y, col, lines[i])
  end
  return y
end

local function banner(rot, x, y, w, bg, border_col, text_col, text)
  local limit = math.max(36, math.floor((w - 18) / 6.7))
  local lines = wrap_text(text, limit, 3)
  local h = 8 + (#lines * 15)
  draw_rect_filled(rot.window, V2(x, y), V2(x + w, y + h), bg, 3)
  draw_rect(rot.window, V2(x, y), V2(x + w, y + h), border_col, 3, 1)
  local ty = y + 4
  for i = 1, #lines do
    render_text(rot, x + 8, ty, text_col, lines[i])
    ty = ty + 15
  end
  return y + h + 5
end

local function progress_bar(rot, pal, x, y, w, h, pct, fill_col, label)
  local clamped = Util.clamp(Util.safe_num(pct, 0), 0, 100)
  draw_rect_filled(rot.window, V2(x, y), V2(x + w, y + h), pal.slider_bg, 2)
  if clamped > 0 then
    local fill_w = math.max(2, math.floor((w * (clamped / 100)) + 0.5))
    if fill_w > w then
      fill_w = w
    end
    draw_rect_filled(rot.window, V2(x, y), V2(x + fill_w, y + h), fill_col, 2)
  end
  draw_rect(rot.window, V2(x, y), V2(x + w, y + h), pal.card_border, 2, 1)
  if label and label ~= "" then
    render_text(rot, x + 5, y + 1, pal.text_primary, label)
  end
  return y + h + 4
end

local function button(rot, pal, x, y, w, h, label, active)
  local a, b = V2(x, y), V2(x + w, y + h)
  local bg = pal.slider_bg
  local brd = pal.card_border
  if active then
    bg = pal.jade_bg
    brd = pal.jade_accent
  end
  draw_rect_filled(rot.window, a, b, bg, 3)
  draw_rect(rot.window, a, b, brd, 3, 1)
  render_text(rot, x + 8, y + 4, active and pal.jade_accent or pal.text_primary, label)
  if rot.window and type(rot.window.is_mouse_hovering_rect_block_movement) == "function" then
    pcall(function() rot.window:is_mouse_hovering_rect_block_movement(a, b) end)
  end
  if rot.window and type(rot.window.is_rect_clicked) == "function" then
    local ok, clicked = pcall(function() return rot.window:is_rect_clicked(a, b) == true end)
    if ok then
      return clicked
    end
  end
  return false
end

local function safe_call_method(obj, method, ...)
  if obj == nil or type(obj[method]) ~= "function" then
    return false, nil
  end
  return pcall(obj[method], obj, ...)
end

local function get_analysis(runtime)
  if type(runtime) == "table" and type(runtime.last_analysis) == "table" then
    return runtime.last_analysis
  end
  return {}
end

local function get_rec(runtime)
  if type(runtime) == "table" and type(runtime.last_rec) == "table" then
    return runtime.last_rec
  end
  local a = get_analysis(runtime)
  if type(a.rec) == "table" then
    return a.rec
  end
  return nil
end

local function get_spec_diag(runtime)
  local a = get_analysis(runtime)
  if type(a.spec_diag) == "table" then
    return a.spec_diag
  end
  return nil
end

local function get_runtime_flags(runtime)
  local cfg = (type(runtime) == "table" and type(runtime.config) == "table") and runtime.config or {}
  local rt_cfg = (type(cfg.runtime) == "table") and cfg.runtime or {}
  local rec = get_rec(runtime)
  local suite_disabled = (rt_cfg.enabled == false) or (rec ~= nil and rec.reason_code == "SUITE_DISABLED")
  local runtime_err_msg = (type(runtime) == "table" and runtime.last_err ~= nil and tostring(runtime.last_err) ~= "")
    and tostring(runtime.last_err) or nil
  local runtime_error = (rec ~= nil and rec.reason_code == "RUNTIME_ERROR") or (runtime_err_msg ~= nil)
  if runtime_error and runtime_err_msg == nil and rec ~= nil then
    runtime_err_msg = tostring(rec.reason or "Evaluation tick failed")
  end
  return suite_disabled, runtime_error, runtime_err_msg, rec, cfg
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
  if runtime and runtime.adapter and type(runtime.adapter.degraded_capabilities) == "function" then
    local ok, list = pcall(runtime.adapter.degraded_capabilities, runtime.adapter)
    if ok and type(list) == "table" then
      return list
    end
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

local function season_badge(cfg, spec_diag)
  local s3 = Config.is_season3_active(cfg) or (type(spec_diag) == "table" and spec_diag.season3_active == true)
  if s3 then
    return "S3 PTR 12.2.0 [EXP]", true
  end
  return "S2 LIVE 12.1.7", false
end

local function profile_label(cfg)
  local ap = (type(cfg) == "table" and cfg.activeProfile) or "mythic_plus"
  local pm = (type(cfg) == "table" and cfg.profileMode) or "auto"
  local short = (ap == "raid") and "Raid" or "M+"
  return short .. " (" .. tostring(pm) .. ")"
end

local function set_status(map, runtime, level, text)
  if type(runtime) == "table" then
    map[runtime] = { level = level, text = tostring(text or "") }
  end
end

local function safe_log(runtime, level, msg)
  if not (runtime and runtime.adapter) then
    return
  end
  if level == "warn" and type(runtime.adapter.log_warning) == "function" then
    pcall(runtime.adapter.log_warning, runtime.adapter, msg)
  elseif type(runtime.adapter.log) == "function" then
    pcall(runtime.adapter.log, runtime.adapter, msg)
  end
end

local function confidence_color(pal, pct)
  if pct >= 75 then
    return pal.ok_border
  end
  if pct >= 50 then
    return pal.warn_border
  end
  return pal.err_border
end

local function hp_color(pal, pct)
  if pct >= 75 then
    return pal.jade_accent
  end
  if pct >= 45 then
    return pal.warn_border
  end
  return pal.err_border
end

local function role_tag(role)
  if role == "tank" then return "[T]" end
  if role == "healer" then return "[H]" end
  if role == "dps" then return "[D]" end
  return "[?]"
end

--- Expose latest inline status banners for smoke testing & UI verification.
function M.get_profile_status(runtime)
  if type(runtime) ~= "table" then return nil end
  return PROFILE_STATUS[runtime]
end

function M.get_telemetry_status(runtime)
  if type(runtime) ~= "table" then return nil end
  return TELEMETRY_STATUS[runtime]
end

--- Strict telemetry export helper (shared by button handler & tests).
function M.export_telemetry_report(runtime, filename, export_method)
  if type(runtime) ~= "table" then
    return false, "runtime unavailable"
  end
  if not (runtime.persistence and type(runtime.persistence.export_report) == "function") then
    safe_log(runtime, "warn", "[SylvanasHealingSuite] Export failed: " .. tostring(filename) .. " (persistence unavailable)")
    set_status(TELEMETRY_STATUS, runtime, "err", "Export failed: " .. tostring(filename) .. " (persistence unavailable)")
    return false, "persistence unavailable"
  end
  if not (runtime.telemetry and type(runtime.telemetry[export_method]) == "function") then
    safe_log(runtime, "warn", "[SylvanasHealingSuite] Export failed: " .. tostring(filename) .. " (exporter unavailable)")
    set_status(TELEMETRY_STATUS, runtime, "err", "Export failed: " .. tostring(filename) .. " (exporter unavailable)")
    return false, "exporter unavailable"
  end
  local ok_gen, content = pcall(runtime.telemetry[export_method], runtime.telemetry)
  if not ok_gen or type(content) ~= "string" then
    safe_log(runtime, "warn", "[SylvanasHealingSuite] Export failed: " .. tostring(filename) .. " (serialization error)")
    set_status(TELEMETRY_STATUS, runtime, "err", "Export failed: " .. tostring(filename) .. " (serialization error)")
    return false, "serialization error"
  end
  local ok_call, ok_exp, exp_err = pcall(runtime.persistence.export_report, runtime.persistence, filename, content)
  if ok_call and ok_exp == true then
    safe_log(runtime, "info", "[SylvanasHealingSuite] Exported reports/" .. tostring(filename))
    set_status(TELEMETRY_STATUS, runtime, "ok", "Exported SylvanasHealingSuite/reports/" .. tostring(filename))
    return true, nil
  end
  local reason = tostring((ok_call and exp_err) or (not ok_call and ok_exp) or "write_data_file failed")
  safe_log(runtime, "warn", "[SylvanasHealingSuite] Export failed: " .. tostring(filename) .. " (" .. reason .. ")")
  set_status(TELEMETRY_STATUS, runtime, "err", "Export failed: " .. tostring(filename) .. " (" .. reason .. ")")
  return false, reason
end

--- Strict profile export helper targeting SylvanasHealingSuite/profiles/exported_profile.lua.
function M.export_profile(runtime)
  if type(runtime) ~= "table" or type(runtime.config) ~= "table" then
    return false, "config unavailable"
  end
  local payload = "-- SylvanasHealingSuite exported profile\nreturn " .. Config.export_profile(runtime.config) .. "\n"
  local ok_call, ok_res, err = false, false, nil
  if runtime.persistence and type(runtime.persistence.export_profile_file) == "function" then
    ok_call, ok_res, err = pcall(runtime.persistence.export_profile_file, runtime.persistence, PROFILE_EXPORT_PATH, payload)
  elseif runtime.adapter and type(runtime.adapter.write_data_file) == "function" then
    ok_call, ok_res, err = pcall(runtime.adapter.write_data_file, runtime.adapter, PROFILE_EXPORT_PATH, payload, PROFILE_EXPORT_DIR)
  else
    err = "file I/O unavailable"
  end
  if ok_call and ok_res == true then
    safe_log(runtime, "info", "[SylvanasHealingSuite] Exported profile to scripts_data/" .. PROFILE_EXPORT_PATH)
    set_status(PROFILE_STATUS, runtime, "ok", "Exported profile to scripts_data/" .. PROFILE_EXPORT_PATH)
    return true, nil
  end
  local reason = tostring((ok_call and err) or (not ok_call and ok_res) or "file I/O failed")
  safe_log(runtime, "warn", "[SylvanasHealingSuite] Profile export failed: " .. reason)
  set_status(PROFILE_STATUS, runtime, "err", "Profile export failed: " .. reason)
  return false, reason
end

--- Strict profile import helper targeting SylvanasHealingSuite/profiles/exported_profile.lua.
function M.import_profile(runtime, on_profile_applied)
  if type(runtime) ~= "table" or type(runtime.config) ~= "table" then
    return false, "config unavailable"
  end
  local ok_imp, ierr = false, nil
  if runtime.persistence and type(runtime.persistence.import_profile_file) == "function" then
    local ok_call, res, err = pcall(runtime.persistence.import_profile_file, runtime.persistence, PROFILE_EXPORT_PATH)
    if ok_call and res == true then
      ok_imp = true
    else
      ierr = (ok_call and err) or (not ok_call and res) or "import failed"
    end
  elseif runtime.adapter and type(runtime.adapter.read_data_file) == "function" then
    local ok_read, raw = pcall(runtime.adapter.read_data_file, runtime.adapter, PROFILE_EXPORT_PATH)
    if not ok_read or type(raw) ~= "string" or raw == "" then
      ierr = "file missing or unreadable"
    else
      local ok_cfg, cfg_err = Config.import_profile(runtime.config, raw)
      if ok_cfg == true then
        ok_imp = true
      else
        ierr = cfg_err or "validation rejected"
      end
    end
  else
    ierr = "file I/O unavailable"
  end

  if ok_imp then
    if runtime.persistence and type(runtime.persistence.mark_dirty) == "function" then
      pcall(runtime.persistence.mark_dirty, runtime.persistence)
    end
    if type(on_profile_applied) == "function" then
      pcall(on_profile_applied)
    end
    safe_log(runtime, "info", "[SylvanasHealingSuite] Imported profile from scripts_data/" .. PROFILE_EXPORT_PATH)
    set_status(PROFILE_STATUS, runtime, "ok", "Imported profile from scripts_data/" .. PROFILE_EXPORT_PATH)
    return true, nil
  end
  local reason = tostring(ierr or "validation failed")
  safe_log(runtime, "warn", "[SylvanasHealingSuite] Profile import failed: " .. reason)
  set_status(PROFILE_STATUS, runtime, "err", "Profile import failed: " .. reason)
  return false, reason
end

--- Safe profile switch helper (prefers runtime:apply_profile when available).
function M.apply_profile(runtime, profile_name, on_profile_applied)
  if type(runtime) ~= "table" or type(runtime.config) ~= "table" then
    return false, "config unavailable"
  end
  local ok_p, perr = false, nil
  if type(runtime.apply_profile) == "function" then
    local ok_call, res, err = pcall(runtime.apply_profile, runtime, profile_name)
    if ok_call and res == true then
      ok_p = true
    else
      perr = (ok_call and err) or (not ok_call and res) or "apply_profile rejected"
    end
  else
    ok_p, perr = Config.apply_profile(runtime.config, profile_name)
  end
  if ok_p == true then
    if runtime.persistence and type(runtime.persistence.mark_dirty) == "function" then
      pcall(runtime.persistence.mark_dirty, runtime.persistence)
    end
    if type(on_profile_applied) == "function" then
      pcall(on_profile_applied)
    end
    local prof = Config.PROFILES[profile_name]
    local lbl = (prof and prof.label) or tostring(profile_name)
    set_status(PROFILE_STATUS, runtime, "ok", "Applied profile: " .. lbl)
    return true, nil
  end
  set_status(PROFILE_STATUS, runtime, "err", "Profile switch failed: " .. tostring(perr))
  return false, tostring(perr)
end

-- ============================================================================
-- 1. HEALING OVERVIEW
-- ============================================================================
function M.render_healing_overview(rot, y0, runtime)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local suite_disabled, runtime_error, err_msg, rec, cfg = get_runtime_flags(runtime)
  local spec_diag = get_spec_diag(runtime)
  local ui_cfg = (type(cfg.ui) == "table") and cfg.ui or {}
  local expanded = is_expanded(cfg)
  local s_badge, is_s3 = season_badge(cfg, spec_diag)

  local exec_cfg = (type(cfg.execution) == "table") and cfg.execution or {}
  local is_manual_only = (exec_cfg.enabled ~= true) or (exec_cfg.mode == "manual")
  local badge_txt = is_manual_only and "MANUAL CONTROL ONLY" or ("EXEC: " .. string.upper(tostring(exec_cfg.mode or "manual")))
  y = section_header(rot, pal, x, y, w, "1. Healing Overview",
    badge_txt, is_manual_only and pal.jade_soft or pal.warn_text)

  if runtime_error then
    y = banner(rot, x, y, w, pal.err_bg, pal.err_border, pal.err_text,
      "RUNTIME ERROR: " .. tostring(err_msg or "Evaluation tick failed"))
  elseif suite_disabled then
    y = banner(rot, x, y, w, pal.warn_bg, pal.warn_border, pal.warn_text,
      "SUITE DISABLED: Analysis paused (stale recommendations suppressed)")
  end

  local degraded = get_degraded_list(runtime, rec)
  local deg_count, has_critical, has_degraded, deg_names = summarize_degraded(degraded)
  if deg_count > 0 then
    local bg, brd, fg = pal.warn_bg, pal.warn_border, pal.warn_text
    local tag = "OPTIONAL MISSING"
    if has_critical then
      bg, brd, fg = pal.err_bg, pal.err_border, pal.err_text
      tag = "CRITICAL DEGRADED"
    elseif has_degraded then
      tag = "DEGRADED"
    end
    y = banner(rot, x, y, w, bg, brd, fg,
      string.format("%s (%d): %s", tag, deg_count, deg_names))
  end

  local status_txt = "ACTIVE"
  local status_col = pal.ok_text
  if runtime_error then
    status_txt = "RUNTIME_ERROR"
    status_col = pal.err_text
  elseif suite_disabled then
    status_txt = "SUITE_DISABLED"
    status_col = pal.warn_text
  end

  y = line(rot, x, y, status_col, string.format(
    "Status: %s | Profile: %s | Season: %s | View: %s",
    status_txt, profile_label(cfg), s_badge, expanded and "Expanded" or "Compact"))

  -- Execution Engine summary line
  local last_exec = (type(runtime) == "table" and type(runtime.last_execution) == "table") and runtime.last_execution or nil
  local exec_diag = nil
  if type(runtime) == "table" and type(runtime.execution_engine) == "table"
      and type(runtime.execution_engine.get_diagnostics) == "function" then
    local ok_ed, ed = pcall(runtime.execution_engine.get_diagnostics, runtime.execution_engine)
    if ok_ed and type(ed) == "table" then
      exec_diag = ed
    end
  end
  local ex_mode = tostring(exec_cfg.mode or "manual")
  local ex_backend = tostring((last_exec and last_exec.backend) or exec_cfg.backend or "auto")
  local ex_status = tostring((last_exec and last_exec.status) or (exec_cfg.enabled and "idle" or "disabled"))
  local ex_paused = (exec_cfg.paused == true) or (exec_diag and exec_diag.paused == true)
  local ex_reason = tostring((last_exec and last_exec.reason_code) or "-")
  local ex_disp = exec_diag and Util.safe_num(exec_diag.executed or exec_diag.dispatched, 0) or 0
  local ex_blk = exec_diag and Util.safe_num(exec_diag.rejected or exec_diag.blocked, 0) or 0
  y = line(rot, x, y, ex_paused and pal.warn_text or pal.text_secondary, string.format(
    "Exec: %s/%s | status=%s | paused=%s | last=%s (exec:%d rej:%d)",
    ex_mode, ex_backend, ex_status, tostring(ex_paused == true), ex_reason, ex_disp, ex_blk))

  if runtime_error or suite_disabled then
    local code = runtime_error and "RUNTIME_ERROR" or "SUITE_DISABLED"
    local msg = runtime_error and "Recommendation cleared after error to prevent stale advice."
      or "Enable Suite Analysis to resume advisory recommendations."
    y = y + 3
    y = line(rot, x, y, runtime_error and pal.err_text or pal.warn_text,
      "Advisory: None (" .. code .. ")")
    y = wrapped_lines(rot, x, y, pal.text_secondary, msg, math.floor(w / 6.8), 2)
    if is_s3 then
      y = line(rot, x, y, pal.ptr_text, "Season 3 PTR experimental overlay selected.")
    end
    return y + 8
  end

  if rec then
    local action = tostring((rec.spell_name and rec.spell_name ~= "" and rec.spell_name) or rec.action_id or "none")
    local tgt = tostring((rec.target_name and rec.target_name ~= "" and rec.target_name) or "Group/Self")
    local cat = tostring(rec.category or "advisory")
    local rcode = tostring(rec.reason_code or "-")

    y = y + 3
    y = line(rot, x, y, pal.jade_accent, string.format("Primary Recommendation: %s [%s]", action, cat))
    y = line(rot, x, y, pal.text_primary, string.format("Target: %s | Code: %s | Manual: %s",
      tgt, rcode, tostring(rec.manual_control ~= false)))

    if ui_cfg.showConfidence ~= false then
      local conf_pct = Util.clamp(Util.safe_num(rec.confidence, 0) * 100, 0, 100)
      local unc_pct = Util.clamp(Util.safe_num(rec.uncertainty, 1 - (conf_pct / 100)) * 100, 0, 100)
      local band = tostring(rec.confidence_band or "unknown")
      y = progress_bar(rot, pal, x, y, math.min(300, w), 14, conf_pct,
        confidence_color(pal, conf_pct),
        string.format("Confidence %.0f%% (%s) | Uncertainty ±%.0f%%", conf_pct, band, unc_pct))
      if type(rec.unknown_factors) == "table" and #rec.unknown_factors > 0 then
        local unk = {}
        local cap = expanded and #rec.unknown_factors or math.min(3, #rec.unknown_factors)
        for i = 1, cap do
          unk[i] = tostring(rec.unknown_factors[i])
        end
        local extra = (#rec.unknown_factors > cap) and string.format(" (+%d)", #rec.unknown_factors - cap) or ""
        y = wrapped_lines(rot, x, y, pal.text_disabled,
          "Unknown factors: " .. table.concat(unk, ", ") .. extra, math.floor(w / 6.8), 2)
      end
    end

    if ui_cfg.showExplanations ~= false and rec.reason and rec.reason ~= "" then
      y = wrapped_lines(rot, x, y, pal.text_secondary, "Why: " .. tostring(rec.reason),
        math.floor(w / 6.8), expanded and 4 or 2)
    end

    if expanded then
      if type(rec.encounter_overrides) == "table" and #rec.encounter_overrides > 0 then
        y = wrapped_lines(rot, x, y, pal.warn_text,
          "Encounter Overrides: " .. table.concat(rec.encounter_overrides, ", "),
          math.floor(w / 6.8), 2)
      end
      if type(rec.alternatives_rejected) == "table" and #rec.alternatives_rejected > 0 then
        y = line(rot, x, y, pal.text_disabled, "Top Rejected Alternatives:")
        local n_rej = math.min(2, #rec.alternatives_rejected)
        for i = 1, n_rej do
          local r = rec.alternatives_rejected[i]
          if type(r) == "table" then
            y = line(rot, x + 8, y, pal.text_disabled, string.format("- %s (%s)",
              tostring(r.action_id or r.spell_name or "?"), tostring(r.reason or "filtered")))
          end
        end
      end
    end
  else
    y = line(rot, x, y, pal.text_secondary, "Waiting for first evaluation tick...")
  end

  if spec_diag and type(spec_diag.warnings) == "table" and #spec_diag.warnings > 0 then
    y = banner(rot, x, y, w, pal.warn_bg, pal.warn_border, pal.warn_text,
      tostring(spec_diag.warnings[1]))
  end

  return y + 8
end

-- ============================================================================
-- 2. GROUP HEALTH
-- ============================================================================
function M.render_group_health(rot, y0, runtime)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local analysis = get_analysis(runtime)
  local health = type(analysis.health) == "table" and analysis.health or nil
  local roster = type(analysis.roster) == "table" and analysis.roster or nil
  local cfg = (type(runtime) == "table" and type(runtime.config) == "table") and runtime.config or {}
  local expanded = is_expanded(cfg)

  local size = (roster and Util.safe_num(roster.size, 0)) or (health and Util.safe_num(health.alive_count, 0)) or 0
  local mode_tag = (size > 5) and string.format("RAID %dp", size) or string.format("PARTY %dp", size)
  y = section_header(rot, pal, x, y, w, "2. Group Health", mode_tag, pal.jade_soft)

  if not health and not roster then
    y = line(rot, x, y, pal.text_disabled, "No group health data recorded yet.")
    return y + 8
  end

  -- Honest API provenance line
  local sub_src = (roster and roster.subgroup_source) or "unknown"
  local conn_src = (roster and roster.connection_source) or "unknown"
  local inc_h = (roster and roster.has_incoming_heals == true) and "native" or "unavailable"
  local abs_h = (roster and roster.has_heal_absorbs == true) and "native" or "unavailable"
  y = line(rot, x, y, pal.text_disabled, string.format(
    "Provenance: subgroup=%s | conn=%s | inc_heals=%s | heal_absorbs=%s",
    tostring(sub_src), tostring(conn_src), inc_h, abs_h))

  if health then
    local ic = type(health.injured_counts) == "table" and health.injured_counts or {}
    y = line(rot, x, y, pal.text_primary, string.format(
      "Alive: %d | Mean HP: %s | Min HP: %s | Injured <90/<80/<65/<50/<35: %d/%d/%d/%d/%d",
      health.alive_count or 0, fmt_pct(health.mean_hp_pct), fmt_pct(health.min_hp_pct),
      ic[90] or 0, ic[80] or 0, ic[65] or 0, ic[50] or 0, ic[35] or 0))

    local ts = type(health.tank_survivability) == "table" and health.tank_survivability or nil
    if ts and ts.has_tank then
      local rcol = pal.ok_text
      if ts.risk_level == "critical" then rcol = pal.err_text
      elseif ts.risk_level == "high" or ts.risk_level == "elevated" then rcol = pal.warn_text end
      local surv_txt = (ts.survival_sec ~= nil) and fmt_sec(ts.survival_sec) or "stable/n/a"
      y = line(rot, x, y, rcol, string.format(
        "Tank Survivability: %s | HP %s (EHP %s) | Risk: %s | Survival: %s",
        tostring(ts.name or "Tank"), fmt_pct(ts.hp_pct), fmt_pct(ts.effective_hp_pct),
        tostring(ts.risk_level or "low"), surv_txt))
    else
      y = line(rot, x, y, pal.text_secondary, "Tank Survivability: no tank detected in roster")
    end

    if type(health.group_spike) == "table" and health.group_spike.active then
      y = banner(rot, x, y, w, pal.warn_bg, pal.warn_border, pal.warn_text,
        string.format("GROUP SPIKE [%s]: %d losing HP (%.0f%%)",
          string.upper(tostring(health.group_spike.severity or "active")),
          health.group_spike.losing_count or 0,
          Util.safe_num(health.group_spike.fraction_losing, 0) * 100))
    end
  end

  local members = (roster and type(roster.members) == "table") and roster.members or {}
  if size > 5 and health and type(health.subgroup_health) == "table" then
    -- 40p Raid subgroup grid (4 cols x 2 rows)
    y = y + 3
    local ws = health.worst_subgroup
    local worst_g = (type(ws) == "table") and ws.subgroup or ws
    y = line(rot, x, y, pal.jade_soft, string.format(
      "Subgroup Grid (source: %s | worst: G%s deficit %s):",
      tostring(sub_src), tostring(worst_g or "-"),
      fmt_pct(health.worst_subgroup_deficit_pct)))
    local cols = 4
    local gap = 8
    local cell_w = math.max(90, math.floor((w - (gap * (cols - 1))) / cols))
    local cell_h = 34
    for g = 1, 8 do
      local sg = health.subgroup_health[g]
      if type(sg) == "table" then
        local col_i = (g - 1) % cols
        local row_i = math.floor((g - 1) / cols)
        local gx = x + col_i * (cell_w + gap)
        local gy = y + row_i * (cell_h + 6)
        local is_worst = (worst_g == g and (sg.size or 0) > 0)
        draw_rect_filled(rot.window, V2(gx, gy), V2(gx + cell_w, gy + cell_h), pal.card_bg, 2)
        draw_rect(rot.window, V2(gx, gy), V2(gx + cell_w, gy + cell_h),
          is_worst and pal.warn_border or pal.card_border, 2, 1)
        if (sg.size or 0) > 0 then
          render_text(rot, gx + 4, gy + 2, is_worst and pal.warn_text or pal.text_primary,
            string.format("G%d (%d/%d) <50:%d HoT:%d", g, sg.alive_count or 0, sg.size or 0,
              sg.below_50 or 0, sg.hot_covered or 0))
          progress_bar(rot, pal, gx + 4, gy + 17, cell_w - 8, 12,
            Util.safe_num(sg.mean_hp_pct, 100), hp_color(pal, Util.safe_num(sg.mean_hp_pct, 100)),
            string.format("avg %s | min %s", fmt_pct(sg.mean_hp_pct), fmt_pct(sg.min_hp_pct)))
        else
          render_text(rot, gx + 4, gy + 9, pal.text_disabled, string.format("G%d (empty)", g))
        end
      end
    end
    y = y + (2 * (cell_h + 6)) + 2

    if expanded and health and type(health.most_injured) == "table" and #health.most_injured > 0 then
      y = line(rot, x, y, pal.text_secondary, "Lowest HP Raid Members:")
      local show_n = math.min(5, #health.most_injured)
      for i = 1, show_n do
        local mi = health.most_injured[i]
        if type(mi) == "table" then
          local tag = (mi.connected == false) and " [DC]" or ((mi.in_range == false) and " [OOR]" or "")
          y = line(rot, x + 8, y, pal.text_secondary, string.format(
            "%s %s — %s%s", role_tag(mi.role), tostring(mi.name or mi.key or "?"),
            fmt_pct(mi.hp_pct), tag))
        end
      end
    end
  elseif #members > 0 then
    -- 5p Party member rows
    y = y + 3
    local max_rows = expanded and math.min(#members, 10) or math.min(#members, 5)
    local label_w = 165
    local bar_w = math.max(120, math.min(260, w - label_w - 170))
    for i = 1, max_rows do
      local m = members[i]
      if type(m) == "table" then
        local status = ""
        if m.dead or m.ghost then status = " [DEAD]"
        elseif m.connected == false then status = " [DC]"
        elseif m.in_los == false then status = " [!LOS]"
        elseif m.in_range == false then status = " [OOR]" end
        local name_lbl = string.format("%s %s%s", role_tag(m.role), tostring(m.name or m.key or "?"), status)
        render_text(rot, x + 2, y + 1, pal.text_primary, name_lbl)
        local hp_val = Util.safe_num(m.hp_pct, 0)
        progress_bar(rot, pal, x + label_w, y, bar_w, 13, hp_val, hp_color(pal, hp_val), fmt_pct(hp_val))
        local hot_txt = string.format("HoT:%d  Shld:%.0f", m.hot_count or 0, Util.safe_num(m.shield, 0))
        render_text(rot, x + label_w + bar_w + 8, y + 1, pal.text_disabled, hot_txt)
        y = y + 16
      end
    end
  end

  return y + 8
end

-- ============================================================================
-- 3. RENEWING MIST / HoT COVERAGE
-- ============================================================================
function M.render_hot_coverage(rot, y0, runtime)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local analysis = get_analysis(runtime)
  local health = type(analysis.health) == "table" and analysis.health or nil
  local spec_diag = get_spec_diag(runtime)
  local rm = (spec_diag and type(spec_diag.rm_coverage) == "table") and spec_diag.rm_coverage or nil
  local viv = (spec_diag and type(spec_diag.vivify_cleave_value) == "table") and spec_diag.vivify_cleave_value or nil
  local em = (spec_diag and type(spec_diag.enveloping_mist_state) == "table") and spec_diag.enveloping_mist_state or nil
  local ef = (spec_diag and type(spec_diag.essence_font) == "table") and spec_diag.essence_font or nil

  y = section_header(rot, pal, x, y, w, "3. Renewing Mist / HoT Coverage",
    rm and string.format("%d/%d TARGET", rm.count or 0, rm.target_count or 0) or nil,
    pal.jade_soft)

  if rm then
    local cov_pct = Util.safe_num(rm.pct, 0)
    local cap_tag = rm.capping_charges and " [CHARGES CAPPING!]" or ""
    y = progress_bar(rot, pal, x, y, math.min(340, w), 14, cov_pct, pal.jade_accent,
      string.format("RM Coverage: %s (%d/%d alive, target %d)",
        fmt_pct(cov_pct), rm.count or 0, rm.total_alive or 0, rm.target_count or 0))
    y = line(rot, x, y, rm.capping_charges and pal.warn_text or pal.text_primary, string.format(
      "Charges: %d/%d (CD %s)%s | Expiring <4s: %d | Deficit: %d",
      rm.charges or 0, rm.max_charges or 2, fmt_sec(rm.cooldown_rem or 0), cap_tag,
      rm.expiring_soon_count or 0, rm.deficit_count or 0))
    y = line(rot, x, y, pal.text_secondary, "Best Jump / Spread Target: " ..
      tostring(rm.best_target_name or "None (coverage full)"))
  elseif health and type(health.hot_coverage) == "table" then
    local hc = health.hot_coverage
    y = progress_bar(rot, pal, x, y, math.min(340, w), 14, Util.safe_num(hc.hot_coverage_pct, 0), pal.jade_accent,
      string.format("HoT Coverage: %s (%d/%d alive)", fmt_pct(hc.hot_coverage_pct), hc.hot_covered_count or 0, hc.alive_count or 0))
    y = line(rot, x, y, pal.text_secondary, string.format("Expiring soon: %d | Spec diagnostics unavailable",
      hc.expiring_soon_count or 0))
  else
    y = line(rot, x, y, pal.text_disabled, "No HoT coverage data recorded yet.")
  end

  if viv then
    local viv_tags = {}
    if viv.vivacious_ready then viv_tags[#viv_tags + 1] = "Vivacious INSTANT" end
    if viv.zen_pulse_ready then viv_tags[#viv_tags + 1] = "Zen Pulse READY" end
    local tag_s = (#viv_tags > 0) and (" [" .. table.concat(viv_tags, ", ") .. "]") or ""
    y = line(rot, x, y, pal.text_secondary, string.format(
      "Vivify Cleave: %d injured RM (~%d hit) | Best: %s%s",
      viv.rm_targets_injured or 0, viv.estimated_targets_hit or 1,
      tostring(viv.best_target_name or "None"), tag_s))
  end

  if em then
    y = line(rot, x, y, pal.text_secondary, string.format(
      "Enveloping Mist: active=%d | Amp: +%.0f%% | Best: %s%s%s",
      em.active_count or 0, Util.safe_num(em.amp_pct, 0),
      tostring(em.best_target_name or "None"),
      em.spiritfont_ready and " [Spiritfont READY]" or "",
      em.tft_instant_ready and " [TFT Instant]" or ""))
  end

  local ef_note = (ef and ef.note) or "Essence Font was removed in Patch 11.0.0 — non-applicable."
  y = wrapped_lines(rot, x, y, pal.text_disabled, "Note: " .. tostring(ef_note), math.floor(w / 6.8), 2)
  return y + 8
end

-- ============================================================================
-- 4. MANA FORECAST
-- ============================================================================
function M.render_mana_forecast(rot, y0, runtime)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local analysis = get_analysis(runtime)
  local mana = type(analysis.mana) == "table" and analysis.mana or nil
  local spec_diag = get_spec_diag(runtime)
  local cfg = (type(runtime) == "table" and type(runtime.config) == "table") and runtime.config or {}
  local mw_cfg = (type(cfg.specs) == "table" and type(cfg.specs.monk_mistweaver) == "table") and cfg.specs.monk_mistweaver or {}
  local expanded = is_expanded(cfg)

  y = section_header(rot, pal, x, y, w, "4. Mana Forecast",
    mana and fmt_pct(mana.mana_pct) or nil, pal.cyan_text)

  if mana then
    local mpct = Util.safe_num(mana.mana_pct, 0)
    local fill = pal.mana_fill
    if mana.below_reserve then fill = pal.err_border end
    y = progress_bar(rot, pal, x, y, math.min(340, w), 14, mpct, fill,
      string.format("Mana: %s (%.0f / %.0f) | Reserve: %.0f%%",
        fmt_pct(mpct), Util.safe_num(mana.mana, 0), Util.safe_num(mana.max_mana, 0),
        Util.safe_num(mana.reserve_pct, 20)))

    local burn_txt
    if mana.is_regenerating then
      burn_txt = "Regenerating"
    else
      burn_txt = string.format("%.2f%%/s (%.0f/s)",
        Util.safe_num(mana.net_pct_per_sec, 0), Util.safe_num(mana.net_mana_per_sec, 0))
    end
    local oom_txt = (mana.time_to_oom_sec ~= nil) and fmt_sec(mana.time_to_oom_sec)
      or (mana.is_regenerating and "Never (regen)" or "Unknown")
    local sus_val = mana.sustainable
    local sus_txt = (sus_val == true) and "Sustainable"
      or ((sus_val == false) and "UNSAFE BURN" or "Unknown (sampling)")
    local sus_col = (sus_val == false) and pal.err_text or ((sus_val == true) and pal.ok_text or pal.warn_text)
    y = line(rot, x, y, sus_col, string.format(
      "Burn: %s | Time-to-OOM: %s | Status: %s (n=%d)",
      burn_txt, oom_txt, sus_txt, mana.sample_count or 0))

    -- Projection bars for {1, 3, 5, 10, 30}s
    local horizons = { 1, 3, 5, 10, 30 }
    if type(cfg.prediction) == "table" and type(cfg.prediction.horizons) == "table" and #cfg.prediction.horizons > 0 then
      horizons = cfg.prediction.horizons
    end
    if type(mana.projections) == "table" then
      y = y + 2
      y = line(rot, x, y, pal.text_secondary, "Mana Projections:")
      local bar_w = math.max(120, math.min(260, w - 190))
      for i = 1, #horizons do
        local h = horizons[i]
        local p = mana.projections[h]
        if type(p) == "table" then
          local proj_pct = Util.safe_num(p.projected_with_regen_pct, Util.safe_num(p.projected_mana_pct, mpct))
          local bar_col = p.will_oom and pal.err_border or pal.mana_fill
          local oom_tag = p.will_oom and " [OOM!]" or ""
          render_text(rot, x + 4, y + 1, p.will_oom and pal.err_text or pal.text_secondary,
            string.format("+%ds", h))
          progress_bar(rot, pal, x + 46, y, bar_w, 12, proj_pct, bar_col,
            string.format("%s%s", fmt_pct(proj_pct), oom_tag))
          y = y + 15
        end
      end
    end
    if expanded and mana.regen_potential_mana and mana.regen_potential_mana > 0 then
      y = line(rot, x, y, pal.cyan_text, string.format(
        "Regen Potential: +%.0f mana (%s) — %s",
        mana.regen_potential_mana, fmt_pct(mana.regen_potential_pct),
        tostring(mana.regen_potential_label or "spec hook")))
    end
  else
    y = line(rot, x, y, pal.text_disabled, "No mana model data recorded yet.")
  end

  if spec_diag and type(spec_diag.mana_tea_efficiency) == "table" then
    local mt = spec_diag.mana_tea_efficiency
    local rec_tag = mt.recommend_drink and " [DRINK NOW]" or ""
    y = line(rot, x, y, mt.recommend_drink and pal.jade_accent or pal.text_secondary, string.format(
      "Mana Tea: %d/%d stacks | Channel %.1fs (%.2fs/tick) | Est. Return: ~%.0f mana%s",
      mt.stacks or 0, mt.threshold or 10, Util.safe_num(mt.channel_sec, 0),
      Util.safe_num(mt.tick_sec, 0.5), Util.safe_num(mt.estimated_mana_return, 0), rec_tag))
  end

  if spec_diag and type(spec_diag.soothing_mist_state) == "table" then
    local sm = spec_diag.soothing_mist_state
    local show_alert = (mw_cfg.vitalExpenditureAlert ~= false)
    if show_alert and (sm.vital_expenditure_active or (sm.warning and sm.warning ~= "")) then
      local msg = sm.warning or string.format(
        "VITAL EXPENDITURE ACTIVE: %.1fx mana cost (+%.0f%% heal bonus)",
        Util.safe_num(sm.mana_cost_mult, 3.0), Util.safe_num(sm.heal_bonus_pct, 0))
      y = banner(rot, x, y, w, pal.warn_bg, pal.warn_border, pal.warn_text, msg)
    end
  end

  return y + 8
end

-- ============================================================================
-- 5. COOLDOWN TIMELINE
-- ============================================================================
function M.render_cooldown_timeline(rot, y0, runtime)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local analysis = get_analysis(runtime)
  local cds = type(analysis.cooldowns) == "table" and analysis.cooldowns or nil
  local cfg = (type(runtime) == "table" and type(runtime.config) == "table") and runtime.config or {}
  local expanded = is_expanded(cfg)

  y = section_header(rot, pal, x, y, w, "5. Cooldown Timeline",
    cds and string.format("%d/%d READY", cds.available_count or 0, cds.learned_count or 0) or nil,
    pal.jade_soft)

  if not cds or type(cds.entries) ~= "table" or #cds.entries == 0 then
    y = line(rot, x, y, pal.text_disabled, "No watched cooldowns evaluated yet.")
    return y + 8
  end

  y = line(rot, x, y, pal.text_primary, string.format(
    "Watched: %d (Learned: %d) | Avg Util: %s | Total Drift/Waste: %s",
    cds.total_watched or #cds.entries, cds.learned_count or 0,
    fmt_pct(cds.avg_utilization_pct), fmt_sec(cds.total_drift_sec or 0)))

  local max_rows = expanded and math.min(#cds.entries, 16) or math.min(#cds.entries, 6)
  for i = 1, max_rows do
    local e = cds.entries[i]
    if type(e) == "table" then
      local state_txt = "UNLEARNED"
      local row_col = pal.text_disabled
      if e.learned then
        if e.available then
          state_txt = "READY"
          row_col = pal.ok_text
        else
          state_txt = "CD " .. fmt_sec(e.remaining_cd or 0)
          row_col = pal.text_secondary
        end
      end
      local align_txt = ""
      if e.window_eta ~= nil then
        if e.should_hold then
          align_txt = string.format(" | HOLD -> %s (%s)", tostring(e.window_name or "event"), fmt_sec(e.window_eta))
          row_col = pal.warn_text
        elseif e.ready_before_event then
          align_txt = string.format(" | OK %s (%s)", tostring(e.window_name or "event"), fmt_sec(e.window_eta))
        else
          align_txt = string.format(" | LATE %s (%s)", tostring(e.window_name or "event"), fmt_sec(e.window_eta))
        end
      end
      y = line(rot, x + 4, y, row_col, string.format(
        "%-22s [%s] ch:%d/%d util:%s drift:%s%s",
        tostring(e.name or e.spell_id), state_txt,
        e.charges or 0, e.max_charges or 1,
        fmt_pct(e.utilization_pct), fmt_sec(e.drift_sec or 0), align_txt))
    end
  end
  if #cds.entries > max_rows then
    y = line(rot, x + 4, y, pal.text_disabled,
      string.format("(+%d more cooldowns — switch to Expanded)", #cds.entries - max_rows))
  end

  return y + 8
end

-- ============================================================================
-- 6. ENCOUNTER INFORMATION
-- ============================================================================
function M.render_encounter_info(rot, y0, runtime)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local analysis = get_analysis(runtime)
  local enc = type(analysis.encounter) == "table" and analysis.encounter or nil
  local health = type(analysis.health) == "table" and analysis.health or nil
  local spec_diag = get_spec_diag(runtime)
  local cfg = (type(runtime) == "table" and type(runtime.config) == "table") and runtime.config or {}
  local expanded = is_expanded(cfg)
  local s_badge, is_s3 = season_badge(cfg, spec_diag)

  y = section_header(rot, pal, x, y, w, "6. Encounter Information",
    s_badge, is_s3 and pal.ptr_text or pal.jade_soft)

  local mw_cfg = (type(cfg.specs) == "table" and type(cfg.specs.monk_mistweaver) == "table") and cfg.specs.monk_mistweaver or {}
  local ts_label = (spec_diag and type(spec_diag.tier_set) == "table" and spec_diag.tier_set.active_label)
    or tostring(mw_cfg.tierSetOverride or "auto")

  if enc then
    local boss_txt = (enc.boss_name and enc.boss_name ~= "") and
      string.format("%s (%s)", enc.boss_name, fmt_pct(enc.boss_hp_pct)) or "None detected"
    y = line(rot, x, y, pal.text_primary, string.format(
      "Phase: %s (%s) | Boss: %s | Tier Set: %s",
      tostring(enc.phase or 1), tostring(enc.phase_reason or "initial"), boss_txt, tostring(ts_label)))

    -- Damage timeline
    local tl = type(enc.damage_timeline) == "table" and enc.damage_timeline or {}
    y = y + 2
    y = line(rot, x, y, pal.jade_soft, string.format("Damage Timeline (%d events):", #tl))
    if #tl == 0 then
      y = line(rot, x + 6, y, pal.text_disabled, "No active timers or casts (zero fabricated events).")
    else
      local show_tl = expanded and math.min(#tl, 10) or math.min(#tl, 5)
      for i = 1, show_tl do
        local ev = tl[i]
        if type(ev) == "table" then
          local ev_col = pal.text_secondary
          if ev.severity == "critical" then ev_col = pal.err_text
          elseif ev.severity == "high" then ev_col = pal.warn_text end
          y = line(rot, x + 6, y, ev_col, string.format(
            "[%s] %s — %s (%s | %s)",
            fmt_sec(ev.eta_sec), tostring(ev.name or "event"),
            tostring(ev.category or "unknown"), tostring(ev.severity or "low"),
            tostring(ev.source or "?")))
        end
      end
    end

    -- Interruptible casts
    local casts = type(enc.active_casts) == "table" and enc.active_casts or {}
    local interrupts = {}
    for i = 1, #casts do
      if type(casts[i]) == "table" and casts[i].interruptable == true then
        interrupts[#interrupts + 1] = casts[i]
      end
    end
    y = y + 2
    y = line(rot, x, y, #interrupts > 0 and pal.warn_text or pal.text_secondary,
      string.format("Interruptible Casts (%d / %d active):", #interrupts, #casts))
    if #interrupts > 0 then
      for i = 1, math.min(expanded and 6 or 3, #interrupts) do
        local c = interrupts[i]
        y = line(rot, x + 6, y, pal.warn_text, string.format(
          "%s casting %s (ends in %s)",
          tostring(c.unit_name or "Enemy"), tostring(c.name or "?"), fmt_sec(c.eta_sec)))
      end
    end
  else
    y = line(rot, x, y, pal.text_disabled, "Encounter state unavailable | Tier Set: " .. tostring(ts_label))
  end

  -- Encounter Intelligence summary
  local ei = (type(analysis.encounter_intel) == "table") and analysis.encounter_intel
    or ((enc and type(enc.intel) == "table") and enc.intel or nil)
  if ei ~= nil then
    local plan = (type(ei.cooldown_plan) == "table") and ei.cooldown_plan or {}
    local n_ramp, n_assign, n_gap, n_ovlp = 0, 0, 0, 0
    for i = 1, #plan do
      local s = plan[i]
      if type(s) == "table" then
        if s.status == "pre_ramp" then n_ramp = n_ramp + 1
        elseif s.status == "assigned" then n_assign = n_assign + 1
        elseif s.status == "gap_warning" then n_gap = n_gap + 1 end
        if s.overlap_warning == true then n_ovlp = n_ovlp + 1 end
      end
    end
    local boss_n = type(ei.boss_mechanics) == "table" and #ei.boss_mechanics or 0
    local trash_n = type(ei.trash_mechanics) == "table" and #ei.trash_mechanics or 0
    y = y + 2
    y = line(rot, x, y, pal.jade_soft, string.format(
      "Intel: Boss=%d Trash=%d | Dedup=%d (tot:%d) | Resched=%d Cancel=%d | History=%d",
      boss_n, trash_n,
      Util.safe_num(ei.deduped_count, 0), Util.safe_num(ei.total_deduped, 0),
      Util.safe_num(ei.total_rescheduled, 0), Util.safe_num(ei.total_cancelled, 0),
      Util.safe_num(ei.history_count, 0)))
    y = line(rot, x + 6, y, (n_gap > 0 or n_ovlp > 0) and pal.warn_text or pal.text_secondary, string.format(
      "CD Plan: pre_ramp=%d assigned=%d gap_warning=%d overlap=%d",
      n_ramp, n_assign, n_gap, n_ovlp))
  end

  -- Dangerous dispels
  local dq = (health and type(health.dispel_queue) == "table") and health.dispel_queue or {}
  y = y + 2
  y = line(rot, x, y, #dq > 0 and pal.cyan_text or pal.text_secondary,
    string.format("Dangerous Dispels Queue (%d):", #dq))
  if #dq == 0 then
    y = line(rot, x + 6, y, pal.text_disabled, "None pending.")
  else
    for i = 1, math.min(expanded and 8 or 4, #dq) do
      local d = dq[i]
      if type(d) == "table" then
        y = line(rot, x + 6, y, pal.cyan_text, string.format(
          "[P%.0f] %s (%s) on %s (%s HP)",
          Util.safe_num(d.priority, 0), tostring(d.debuff_name or d.spell_name or "Debuff"),
          tostring(d.dispel_type or d.debuff_type or d.type or "?"), tostring(d.target_name or d.name or d.key or "?"),
          fmt_pct(d.hp_pct)))
      end
    end
  end

  return y + 8
end

-- ============================================================================
-- 7. HEALING EFFICIENCY (Observed-Delta Honest Estimate)
-- ============================================================================
function M.render_healing_efficiency(rot, y0, runtime)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local analysis = get_analysis(runtime)
  local health = type(analysis.health) == "table" and analysis.health or nil
  local eff = (health and type(health.healing_efficiency) == "table") and health.healing_efficiency or nil

  y = section_header(rot, pal, x, y, w, "7. Healing Efficiency",
    "OBSERVED-DELTA ESTIMATE", pal.warn_text)

  y = banner(rot, x, y, w, pal.warn_bg, pal.warn_border, pal.warn_text,
    "Estimate only (observed HP delta after recent casts) — NOT exact combat-log healing/overheal totals.")

  if eff then
    local eff_pct = Util.safe_num(eff.efficiency_pct, 100)
    y = progress_bar(rot, pal, x, y, math.min(320, w), 14, eff_pct, pal.jade_accent,
      string.format("Est. Efficiency: %s | Est. Overheal: %s",
        fmt_pct(eff_pct), fmt_pct(eff.estimated_overheal_pct)))
    y = line(rot, x, y, pal.text_primary, string.format(
      "Observed Effective HP: %.0f | Est. Overheal HP: %.0f | Samples: %d | Capped Events: %d",
      Util.safe_num(eff.observed_effective_hp, 0), Util.safe_num(eff.estimated_overheal_hp, 0),
      eff.sample_count or 0, eff.capped_events or 0))
  else
    y = line(rot, x, y, pal.text_disabled, "No observed-delta efficiency samples recorded yet.")
  end

  if health then
    y = line(rot, x, y, pal.text_secondary, string.format(
      "Absorb Shields Total: %.0f across %d covered allies (incoming heals/heal absorbs unavailable via API)",
      Util.safe_num(health.total_shield, 0), health.shield_covered_count or 0))
  end

  return y + 8
end

-- ============================================================================
-- 8. FISTWEAVING STATISTICS
-- ============================================================================
function M.render_fistweaving_stats(rot, y0, runtime)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local cfg = (type(runtime) == "table" and type(runtime.config) == "table") and runtime.config or {}
  local ui_cfg = (type(cfg.ui) == "table") and cfg.ui or {}
  local spec_diag = get_spec_diag(runtime)
  local is_s3 = Config.is_season3_active(cfg) or (type(spec_diag) == "table" and spec_diag.season3_active == true)

  y = section_header(rot, pal, x, y, w, "8. Fistweaving Statistics",
    is_s3 and "S3 PTR SCALING" or "S2 LIVE", is_s3 and pal.ptr_text or pal.jade_soft)

  if ui_cfg.showFistweavingStats == false then
    y = line(rot, x, y, pal.text_disabled, "Paused (enable 'Show Fistweaving Stats' to display).")
    return y + 8
  end

  local fw = (spec_diag and type(spec_diag.fistweaving) == "table") and spec_diag.fistweaving or nil
  if not fw then
    y = line(rot, x, y, pal.text_disabled, "No Mistweaver fistweaving diagnostics available.")
    return y + 8
  end

  -- Optional telemetry uptimes (never fabricated)
  local tel_sum = nil
  if runtime and runtime.telemetry and type(runtime.telemetry.summary) == "function" then
    local ok_s, s = pcall(runtime.telemetry.summary, runtime.telemetry)
    if ok_s and type(s) == "table" then
      tel_sum = s
    end
  end
  local auras = (tel_sum and type(tel_sum.aura_uptimes_pct) == "table") and tel_sum.aura_uptimes_pct or {}
  local last_a = (type(runtime) == "table" and type(runtime.last_analysis) == "table") and runtime.last_analysis or nil
  local combat = last_a and last_a.combat or nil
  local prof_rep = last_a and last_a.profile_report or nil
  local melee_up = (tel_sum and tel_sum.melee_uptime_pct)
    or (combat and combat.melee_uptime_pct)
    or (prof_rep and prof_rep.melee_uptime_pct)
    or nil
  local jft_up = auras["Jadefire Teachings"] or auras.jadefire_teachings or auras[388026]
  local at_up = auras["Ancient Teachings"] or auras.ancient_teachings or auras[388023]

  y = line(rot, x, y, pal.text_primary, string.format(
    "Enabled: %s | Melee: %s (Uptime: %s) | RWK Range: %s | Enemies: %d",
    fw.enabled and "Yes" or "No", fw.in_melee and "Yes" or "No",
    melee_up and fmt_pct(melee_up) or "tracking",
    fw.in_rwk_range and "Yes" or "No", fw.enemy_count or 0))

  y = line(rot, x, y, pal.jade_soft, string.format(
    "Jadefire Teachings: %s (rem %s | up %s) | Ancient Teachings: %s (rem %s | up %s)",
    fw.jadefire_teachings_active and "ACTIVE" or "off", fmt_sec(fw.jadefire_teachings_rem or 0),
    jft_up and fmt_pct(jft_up) or "n/a",
    fw.ancient_teachings_active and "ACTIVE" or "off", fmt_sec(fw.ancient_teachings_rem or 0),
    at_up and fmt_pct(at_up) or "n/a"))

  y = line(rot, x, y, pal.text_secondary, string.format(
    "Transfer Est.: RSK/RWK/BoK %.0f%% dmg->heal | SCK %.0f%% (WotC: %s) | TotM Stacks: %d",
    Util.safe_num(fw.transfer_pct, 0), Util.safe_num(fw.sck_transfer_pct, 0),
    fw.way_of_the_crane and "Yes" or "No", fw.totm_stacks or 0))

  local rsk_s = fw.rsk_ready and "READY" or fmt_sec(fw.rsk_cd_rem or 0)
  local rwk_s = fw.rwk_learned and (fw.rwk_ready and "READY" or fmt_sec(fw.rwk_cd_rem or 0)) or "untalented"
  local bok_s = fw.bok_ready and "READY" or fmt_sec(fw.bok_cd_rem or 0)
  y = line(rot, x, y, pal.text_secondary, string.format(
    "Kicks: RSK [%s] | RWK [%s] | BoK [%s] | Stomp [%s]",
    rsk_s, rwk_s, bok_s, fw.jadefire_stomp_ready and "READY" or fmt_sec(fw.jadefire_stomp_cd_rem or 0)))

  if fw.mid2_4pc_proc_active then
    y = banner(rot, x, y, w, pal.ok_bg, pal.ok_border, pal.ok_text,
      string.format("MID2_4PC FREE PROC ACTIVE (%s remaining): zero-mana no-CD RSK/RWK!",
        fmt_sec(fw.mid2_4pc_proc_rem or 0)))
  else
    y = line(rot, x, y, pal.text_disabled, "MID2_4PC Free Proc: inactive")
  end

  if is_s3 then
    local vc = (type(spec_diag.void_cocoon) == "table") and spec_diag.void_cocoon or {}
    y = banner(rot, x, y, w, pal.ptr_bg, pal.ptr_border, pal.ptr_text,
      string.format("MID3 Void Cocoon [PTR]: %s | Active Count: %d | Est. Shield SP: %.0f | 4pc TFT CDR: %.0fs",
        vc.active and "ACTIVE" or "inactive",
        Util.safe_num(vc.active_on_roster_count, Util.safe_num(vc.count, 0)),
        Util.safe_num(vc.absorb_sp_coeff, Util.safe_num(vc.sp_coeff or vc.shield_sp_coeff, 0)),
        Util.safe_num(vc.tft_cdr_sec, 0)))
  elseif is_expanded(cfg) then
    y = line(rot, x, y, pal.text_disabled, "MID3 Void Cocoon: inactive (Season 2 Live mode)")
  end

  return y + 8
end

-- ============================================================================
-- 9. API DIAGNOSTICS
-- ============================================================================
function M.render_api_diagnostics(rot, y0, runtime)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local cfg = (type(runtime) == "table" and type(runtime.config) == "table") and runtime.config or {}
  local ui_cfg = (type(cfg.ui) == "table") and cfg.ui or {}
  local expanded = is_expanded(cfg)

  local counts = APICapabilities.summary_counts()
  y = section_header(rot, pal, x, y, w, "9. API Diagnostics",
    string.format("%d CATALOGED", counts.total or 0), pal.jade_soft)

  if ui_cfg.showApiDiagnostics == false then
    y = line(rot, x, y, pal.text_disabled, "Paused (enable 'Show API Diagnostics' to display).")
    return y + 8
  end

  y = line(rot, x, y, pal.text_primary, string.format(
    "Doc: %d | Ver.Offline: %d | Ver.Live: %d | Opt: %d | Inf: %d | Unavail: %d | Pending: %d",
    counts.documented or 0, counts.verified_offline or 0, counts.verified_live or 0,
    counts.optional or 0, counts.inferred or 0, counts.unavailable or 0,
    counts.pending_live_validation or 0))
  y = line(rot, x, y, pal.text_disabled,
    "Clock/Aura Units: ms/sec auto-normalized (pending live check) | Live Verification: 0 (offline mocks never count as live)")

  -- Live degraded capabilities
  local rec = get_rec(runtime)
  local degraded = get_degraded_list(runtime, rec)
  y = y + 2
  y = line(rot, x, y, pal.jade_soft, string.format("Live Degraded Capabilities (%d):", #degraded))
  if #degraded == 0 then
    y = line(rot, x + 6, y, pal.ok_text, "None (all probed capabilities healthy).")
  else
    local show_d = expanded and math.min(#degraded, 10) or math.min(#degraded, 4)
    for i = 1, show_d do
      local d = degraded[i]
      if type(d) == "table" then
        local sev = tostring(d.severity or "degraded")
        local col = (sev == "critical") and pal.err_text or ((sev == "optional") and pal.text_disabled or pal.warn_text)
        y = wrapped_lines(rot, x + 6, y, col, string.format("[%s] %s — %s",
          string.upper(sev), tostring(d.capability or "unknown"), tostring(d.reason or "unavailable")),
          math.floor(w / 6.8), 2)
      else
        y = line(rot, x + 6, y, pal.warn_text, "- " .. tostring(d))
      end
    end
  end

  -- Pending live validation & unavailable catalog entries
  local pending = APICapabilities.by_status("pending_live_validation")
  y = y + 2
  y = line(rot, x, y, pal.warn_text, string.format("Pending Live Validation (%d):", #pending))
  local show_p = expanded and math.min(#pending, 10) or math.min(#pending, 4)
  for i = 1, show_p do
    y = line(rot, x + 6, y, pal.text_secondary, "- " .. tostring(pending[i].key))
  end

  local unavail = APICapabilities.by_status("unavailable")
  y = y + 2
  y = line(rot, x, y, pal.text_secondary, string.format("Unavailable / Policy-Disabled (%d):", #unavail))
  local show_u = expanded and math.min(#unavail, 14) or math.min(#unavail, 5)
  for i = 1, show_u do
    local u = unavail[i]
    local tag = (u.disabled_reason ~= nil) and (" [" .. tostring(u.disabled_reason) .. "]") or ""
    y = line(rot, x + 6, y, pal.text_disabled, "- " .. tostring(u.key) .. tag)
  end

  if ExecutionAPI and type(ExecutionAPI.summary_counts) == "function" then
    local ec = ExecutionAPI.summary_counts()
    y = y + 4
    y = line(rot, x, y, pal.jade_soft, string.format("Execution API Catalog (%d entries, verified_live=%d):",
      ec.total or 0, ec.verified_live or 0))
    y = line(rot, x + 6, y, pal.text_secondary, string.format(
      "Doc: %d | Ver.Offline: %d | Opt: %d | Inf: %d | Unavail: %d | Pending: %d",
      ec.documented or 0, ec.verified_offline or 0, ec.optional or 0,
      ec.inferred or 0, ec.unavailable or 0, ec.pending_live_validation or 0))
  end

  return y + 8
end

-- ============================================================================
-- 10. PERFORMANCE MONITORING (Analysis vs Drawing Separate)
-- ============================================================================
local function pick_bucket(prof, candidates)
  if not (prof and type(prof.summary) == "function") then
    return nil, nil
  end
  for i = 1, #candidates do
    local name = candidates[i]
    local ok, s = pcall(prof.summary, prof, name)
    if ok and type(s) == "table" and (s.count or 0) > 0 then
      return name, s
    end
  end
  return candidates[1], { count = 0, min = 0, median = 0, mean = 0, p95 = 0, p99 = 0, max = 0 }
end

function M.render_performance_monitor(rot, y0, runtime)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local cfg = (type(runtime) == "table" and type(runtime.config) == "table") and runtime.config or {}
  local ui_cfg = (type(cfg.ui) == "table") and cfg.ui or {}
  local expanded = is_expanded(cfg)

  y = section_header(rot, pal, x, y, w, "10. Performance Monitoring", "ANALYSIS / DRAW", pal.jade_soft)

  if ui_cfg.showPerfMonitor == false then
    y = line(rot, x, y, pal.text_disabled, "Paused (enable 'Show Perf Monitor' to display).")
    return y + 8
  end

  local prof = (type(runtime) == "table") and runtime.profiler or nil
  local a_name, a_sum = pick_bucket(prof, { "analysis", "tick_analysis", "total" })
  local d_name, d_sum = pick_bucket(prof, { "draw", "tick_draw", "render" })

  if a_sum then
    y = line(rot, x, y, pal.jade_accent, string.format(
      "Analysis (%s, n=%d): med=%s | mean=%s | p95=%s | p99=%s | max=%s",
      tostring(a_name), a_sum.count or 0, fmt_us(a_sum.median), fmt_us(a_sum.mean),
      fmt_us(a_sum.p95), fmt_us(a_sum.p99), fmt_us(a_sum.max)))
  else
    y = line(rot, x, y, pal.text_disabled, "Analysis profiler: unavailable")
  end

  if d_sum then
    y = line(rot, x, y, pal.cyan_text, string.format(
      "Drawing (%s, n=%d): med=%s | mean=%s | p95=%s | p99=%s | max=%s",
      tostring(d_name), d_sum.count or 0, fmt_us(d_sum.median), fmt_us(d_sum.mean),
      fmt_us(d_sum.p95), fmt_us(d_sum.p99), fmt_us(d_sum.max)))
  else
    y = line(rot, x, y, pal.text_disabled, "Drawing profiler: unavailable")
  end

  local de = (type(runtime) == "table") and runtime.draw_engine or nil
  local ds = (de and type(de.stats) == "table") and de.stats or nil
  if ds then
    local fails = ds.draw_failures or 0
    y = line(rot, x, y, fails > 0 and pal.err_text or pal.text_secondary, string.format(
      "Draw Engine: frames=%d | drawn=%d | dropped_cap=%d | draw_failures=%d | last=%s | trunc=%s",
      ds.frames or 0, ds.primitives_drawn or 0, ds.primitives_dropped_cap or 0,
      fails, fmt_us(ds.last_render_us or 0), tostring(ds.truncated == true)))
  end

  if expanded and prof and type(prof.all_summaries) == "function" then
    local ok_all, all = pcall(prof.all_summaries, prof)
    if ok_all and type(all) == "table" then
      local keys = Util.table_keys_sorted(all)
      for i = 1, math.min(8, #keys) do
        local k = keys[i]
        local s = all[k]
        if type(s) == "table" and k ~= a_name and k ~= d_name then
          y = line(rot, x + 6, y, pal.text_disabled, string.format(
            "  %s (n=%d): med=%s p95=%s max=%s",
            k, s.count or 0, fmt_us(s.median), fmt_us(s.p95), fmt_us(s.max)))
        end
      end
    end
  end

  return y + 8
end

-- ============================================================================
-- 11. TELEMETRY & REPLAY
-- ============================================================================
function M.render_telemetry_replay(rot, y0, runtime)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local cfg = (type(runtime) == "table" and type(runtime.config) == "table") and runtime.config or {}
  local tel_cfg = (type(cfg.telemetry) == "table") and cfg.telemetry or {}

  y = section_header(rot, pal, x, y, w, "11. Telemetry & Replay",
    (tel_cfg.enabled ~= false) and "RECORDING" or "PAUSED",
    (tel_cfg.enabled ~= false) and pal.ok_text or pal.warn_text)

  local ds = nil
  local sum = nil
  if runtime and runtime.telemetry then
    local ok_d, d = safe_call_method(runtime.telemetry, "diagnostic_summary")
    if ok_d and type(d) == "table" then ds = d end
    local ok_s, s = safe_call_method(runtime.telemetry, "summary")
    if ok_s and type(s) == "table" then sum = s end
  end

  if ds and type(ds.buffers) == "table" then
    local b = ds.buffers
    local snaps = b.snapshots or { count = 0, capacity = tel_cfg.maxSnapshots or 0 }
    local recs  = b.recommendations or b.decisions or { count = 0, capacity = tel_cfg.maxRecommendations or 0 }
    local evs   = b.events or { count = 0, capacity = tel_cfg.maxEvents or 0 }
    local casts = b.casts or { count = 0, capacity = tel_cfg.maxCasts or 0 }
    local api_f = b.api_failures or { count = 0, capacity = tel_cfg.maxApiFailures or 0 }
    local drw_f = b.draw_failures or { count = 0, capacity = tel_cfg.maxDrawFailures or 0 }
    local err_cnt = (api_f.count or 0) + (drw_f.count or 0)
    local err_cap = (api_f.capacity or 0) + (drw_f.capacity or 0)
    local deaths_buf = b.deaths
    local deaths_cnt = (type(deaths_buf) == "table" and deaths_buf.count)
      or ds.deaths_count or ds.deaths or (sum and sum.deaths_count) or 0
    local deaths_cap = (type(deaths_buf) == "table" and deaths_buf.capacity) or (tel_cfg.maxDeaths or 50)
    local s_ticks = ds.sampled_ticks or (sum and sum.sampled_ticks) or 0
    local t_ticks = ds.total_ticks_seen or (sum and sum.total_ticks_seen) or s_ticks

    y = line(rot, x, y, pal.text_primary, string.format(
      "Snapshots: %d/%d | Recs: %d/%d | Events: %d/%d | Casts: %d/%d",
      snaps.count or 0, snaps.capacity or 0, recs.count or 0, recs.capacity or 0,
      evs.count or 0, evs.capacity or 0, casts.count or 0, casts.capacity or 0))
    y = line(rot, x, y, pal.text_secondary, string.format(
      "Deaths: %d/%d (10s lookback) | Errors: %d/%d (API %d, Draw %d) | Ticks: %d/%d",
      deaths_cnt, deaths_cap, err_cnt, err_cap, api_f.count or 0, drw_f.count or 0, s_ticks, t_ticks))
  elseif sum then
    local s_ticks = sum.sampled_ticks or sum.total_ticks_seen or 0
    local t_ticks = sum.total_ticks_seen or s_ticks
    local total_errs = (sum.api_failures_total or sum.api_failure_count or 0)
      + (sum.draw_failures_total or sum.draw_failure_count or 0)
    y = line(rot, x, y, pal.text_secondary, string.format(
      "Ticks: %d/%d | Deaths: %d | Errors: %d",
      s_ticks, t_ticks, sum.deaths_count or sum.deaths or 0, total_errs))
  else
    y = line(rot, x, y, pal.text_disabled, "Telemetry diagnostics unavailable (wire RuntimeManager / Telemetry).")
  end

  y = y + 3
  if button(rot, pal, x, y, 108, 22, "Export JSON", false) then
    M.export_telemetry_report(runtime, "healing_audit.json", "export_json")
  end
  if button(rot, pal, x + 114, y, 104, 22, "Export CSV", false) then
    M.export_telemetry_report(runtime, "healing_snapshots.csv", "export_csv")
  end
  if button(rot, pal, x + 224, y, 112, 22, "Export HTML", false) then
    M.export_telemetry_report(runtime, "healing_audit.html", "export_html")
  end
  if button(rot, pal, x + 342, y, 122, 22, "Reset Telemetry", false) then
    if runtime and runtime.telemetry and type(runtime.telemetry.reset) == "function" then
      local ok_r, rerr = pcall(runtime.telemetry.reset, runtime.telemetry)
      if ok_r then
        set_status(TELEMETRY_STATUS, runtime, "ok", "Telemetry buffers reset.")
      else
        set_status(TELEMETRY_STATUS, runtime, "err", "Telemetry reset failed: " .. tostring(rerr))
      end
    else
      set_status(TELEMETRY_STATUS, runtime, "err", "Telemetry reset unavailable.")
    end
  end
  y = y + 28

  local st = type(runtime) == "table" and TELEMETRY_STATUS[runtime] or nil
  if st and st.text ~= "" then
    if st.level == "ok" then
      y = banner(rot, x, y, w, pal.ok_bg, pal.ok_border, pal.ok_text, st.text)
    else
      y = banner(rot, x, y, w, pal.err_bg, pal.err_border, pal.err_text, st.text)
    end
  end

  return y + 8
end

-- ============================================================================
-- 12. CONFIGURATION PROFILES
-- ============================================================================
function M.render_profiles(rot, y0, runtime, on_profile_applied)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local cfg = (type(runtime) == "table" and type(runtime.config) == "table") and runtime.config or {}
  local s_badge, is_s3 = season_badge(cfg, get_spec_diag(runtime))

  y = section_header(rot, pal, x, y, w, "12. Configuration Profiles",
    profile_label(cfg), pal.jade_soft)

  y = line(rot, x, y, is_s3 and pal.ptr_text or pal.text_secondary,
    string.format("Active Profile: %s | Mode: %s | Season: %s",
      tostring(cfg.activeProfile or "mythic_plus"), tostring(cfg.profileMode or "auto"), s_badge))

  y = y + 3
  if button(rot, pal, x, y, 136, 22, "Mythic+ Preset", cfg.activeProfile == "mythic_plus") then
    M.apply_profile(runtime, "mythic_plus", on_profile_applied)
  end
  if button(rot, pal, x + 144, y, 124, 22, "Raid Preset", cfg.activeProfile == "raid") then
    M.apply_profile(runtime, "raid", on_profile_applied)
  end
  y = y + 30

  y = line(rot, x, y, pal.jade_soft, "Profile I/O (scripts_data/" .. PROFILE_EXPORT_PATH .. "):")
  if button(rot, pal, x, y, 130, 22, "Export Profile", false) then
    M.export_profile(runtime)
  end
  if button(rot, pal, x + 138, y, 130, 22, "Import Profile", false) then
    M.import_profile(runtime, on_profile_applied)
  end
  y = y + 28

  local st = type(runtime) == "table" and PROFILE_STATUS[runtime] or nil
  if st and st.text ~= "" then
    if st.level == "ok" then
      y = banner(rot, x, y, w, pal.ok_bg, pal.ok_border, pal.ok_text, st.text)
    else
      y = banner(rot, x, y, w, pal.err_bg, pal.err_border, pal.err_text, st.text)
    end
  end

  return y + 8
end

-- ============================================================================
-- 13. ENCOUNTER DRAWING SETTINGS SUMMARY
-- ============================================================================
function M.render_drawing_summary(rot, y0, runtime)
  if not (rot and rot.window) then return y0 or 0 end
  local pal = palette(rot)
  local x, y = 14, (y0 or 0) + 4
  local w = content_width(rot)
  local cfg = (type(runtime) == "table" and type(runtime.config) == "table") and runtime.config or {}
  local dcfg = (type(cfg.drawing) == "table") and cfg.drawing or {}
  local preset_name = tostring(dcfg.preset or "default")
  local visual_preset = tostring(dcfg.visualPreset or "custom")
  local opacity = Util.clamp(Util.safe_num(dcfg.opacity, 0.85), 0, 1)
  local thickness = Util.safe_num(dcfg.thickness, 1.5)
  local hz = math.floor(Util.safe_num(dcfg.updateFrequencyHz, 30))

  y = section_header(rot, pal, x, y, w, "13. Encounter Drawing Summary",
    (dcfg.enabled ~= false) and "ENABLED" or "DISABLED",
    (dcfg.enabled ~= false) and pal.ok_text or pal.warn_text)

  y = line(rot, x, y, pal.text_primary, string.format(
    "Palette: %s | Visual Preset: %s | Opacity: %.0f%% | Scale: %.2fx | Thick: %.2f | %dHz | Cap: %d",
    preset_name, visual_preset, opacity * 100, Util.safe_num(dcfg.scale, 1.0),
    thickness, hz, math.floor(Util.safe_num(dcfg.maxPrimitivesPerFrame, 128))))

  y = line(rot, x, y, pal.text_secondary, string.format(
    "Layers: World=%s Screen=%s Range=%s Melee=%s TL=%s CD=%s Mana=%s HP=%s Grp=%s HoT=%s Prot=%s Disp=%s SS=%s Dev=%s",
    (dcfg.showWorldMarkers ~= false) and "on" or "off",
    (dcfg.showScreenMarkers ~= false) and "on" or "off",
    (dcfg.showRangeIndicators ~= false) and "on" or "off",
    (dcfg.showMeleeRange ~= false) and "on" or "off",
    (dcfg.showTimeline ~= false) and "on" or "off",
    (dcfg.showCooldownTimeline == true) and "on" or "off",
    (dcfg.showManaForecast == true) and "on" or "off",
    (dcfg.showHealthForecast == true) and "on" or "off",
    (dcfg.showGroupPositions == true) and "on" or "off",
    (dcfg.showHotCoverage ~= false) and "on" or "off",
    (dcfg.showProtectionIndicators ~= false) and "on" or "off",
    (dcfg.showDispelMarkers ~= false) and "on" or "off",
    (dcfg.showStackSpread ~= false) and "on" or "off",
    (dcfg.showDeveloperOverlay == true) and "on" or "off"))

  -- Display-list & trig-cache stats
  local de = (type(runtime) == "table") and runtime.draw_engine or nil
  local dstats = (de and type(de.stats) == "table") and de.stats or {}
  local tc = (Geom and type(Geom.trig_cache_stats) == "function") and Geom.trig_cache_stats() or nil
  y = line(rot, x, y, pal.cyan_text, string.format(
    "Display List: size=%d rebuilt=%d replayed=%d | Trig Cache: %d/%d (hits:%d miss:%d)",
    Util.safe_num(dstats.display_list_size, 0),
    Util.safe_num(dstats.rebuilt_frames, 0),
    Util.safe_num(dstats.replayed_frames, 0),
    tc and Util.safe_num(tc.entries, 0) or 0,
    tc and Util.safe_num(tc.max_entries, 16) or 16,
    tc and Util.safe_num(tc.hits, 0) or 0,
    tc and Util.safe_num(tc.misses, 0) or 0))

  -- Semantic color swatch preview
  local roles = { "danger", "warning", "info", "soak", "spread", "stack", "dispel", "hot_covered", "hot_expiring", "hot_missing", "protection", "experimental" }
  local resolved = (Palette and type(Palette.resolve) == "function") and Palette.resolve(preset_name, opacity, dcfg.colorOverrides) or nil
  if resolved then
    y = y + 2
    y = line(rot, x, y, pal.jade_soft, "Active Preset Swatches:")
    local sw_w = math.max(36, math.floor((w - 10 * 4) / #roles))
    for i = 1, #roles do
      local role = roles[i]
      local rgba = resolved.get(role)
      local col = make_color(rgba.r, rgba.g, rgba.b, rgba.a, pal.jade_accent)
      local sx = x + (i - 1) * (sw_w + 4)
      draw_rect_filled(rot.window, V2(sx, y), V2(sx + sw_w, y + 14), col, 2)
      draw_rect(rot.window, V2(sx, y), V2(sx + sw_w, y + 14), pal.card_border, 2, 1)
    end
    y = y + 18
  end

  -- Recent draw errors
  local errs = {}
  if de and type(de.get_recent_errors) == "function" then
    local ok_e, res_e = pcall(de.get_recent_errors, de)
    if ok_e and type(res_e) == "table" then
      errs = res_e
    end
  end
  local fails = (de and type(de.stats) == "table" and de.stats.draw_failures) or 0
  y = line(rot, x, y, (fails > 0 or #errs > 0) and pal.err_text or pal.ok_text,
    string.format("Recent Draw Errors (%d, total failures=%d):", #errs, fails))
  if #errs == 0 then
    y = line(rot, x + 6, y, pal.text_disabled, "None.")
  else
    local start_i = math.max(1, #errs - 3)
    for i = start_i, #errs do
      local e = errs[i]
      if type(e) == "table" then
        y = wrapped_lines(rot, x + 6, y, pal.err_text,
          string.format("[%.1fs] %s: %s", Util.safe_num(e.t, 0), tostring(e.fn or "draw"), tostring(e.err or "")),
          math.floor(w / 6.8), 2)
      end
    end
  end

  return y + 8
end

return M
