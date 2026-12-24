--[[ SylvanasDPSSuite — ui/panels.lua
     Astro custom_panel renderers for:
       - Dashboard (status, spec, recommendation + reason, state, encounter, latency)
       - Diagnostics (evaluated conditions, rejected alternatives, overrides, APIs, errors)
       - Profiles (Raid / M+ / Dummy / OpenWorld / Custom, telemetry exports) ]]

local Config = require("core/config")

local M = {}

local vec2, enums
do
  local ok1, v = pcall(require, "common/geometry/vector_2"); vec2 = ok1 and v or nil
  local ok2, e = pcall(require, "common/enums");             enums = ok2 and e or nil
end

local function V2(x, y)
  if vec2 and vec2.new then return vec2.new(x, y) end
  return { x = x, y = y }
end

local function FONT(rot)
  local fid = enums and enums.window_enums and enums.window_enums.font_id
  if not fid then return 0 end
  local s = (rot and rot.accessibility_scale) or 1.0
  if s >= 1.45 then return fid.FONT_MEDIUM or fid.FONT_NORMAL or fid.FONT_SMALL end
  if s >= 1.20 then return fid.FONT_NORMAL or fid.FONT_MEDIUM or fid.FONT_SMALL end
  return fid.FONT_SMALL
end

local function line(rot, x, y, col, text)
  rot.window:render_text(FONT(rot), V2(x, y), col, tostring(text))
  return y + 16
end

local function button(rot, x, y, w, h, label, active)
  local a, b = V2(x, y), V2(x + w, y + h)
  local bg = active and rot.colors.primary_accent or rot.colors.slider_bg
  rot.window:render_rect_filled(a, b, bg, 3)
  rot.window:render_rect(a, b, rot.colors.border, 1, 1)
  rot.window:render_text(FONT(rot), V2(x + 8, y + 4), rot.colors.text_primary, label)
  if rot.window.is_rect_clicked and rot.window:is_rect_clicked(a, b) then
    return true
  end
  return false
end

function M.render_dashboard(rot, y0, runtime)
  if not (rot and rot.window) then return y0 end
  local x, y = 14, y0 + 6
  local rec = runtime.last_rec
  local sum = runtime.telemetry:summary()
  local cfg = runtime.config

  local p_col = rot.colors.text_primary
  local s_col = rot.colors.text_secondary
  local a_col = rot.colors.secondary_accent

  y = line(rot, x, y, a_col, string.format("Suite Status: %s | Mode: %s | Profile: %s",
    cfg.runtime.enabled and "ACTIVE" or "DISABLED",
    tostring(cfg.runtime.executionMode),
    tostring(cfg.activeProfile)))
  y = line(rot, x, y, p_col, string.format("Specialization: %s (%s)",
    (rec and rec.spec_name) or "None/Unsupported",
    (rec and rec.hero_tree) or "-"))

  y = y + 6
  if rec then
    y = line(rot, x, y, a_col, string.format("Recommendation: %s (ID %d | %s | Conf %.0f%%)",
      tostring(rec.spell_name or rec.action_id), rec.spell_id or 0,
      tostring(rec.category), (rec.confidence or 0) * 100))
    y = line(rot, x, y, p_col, "Reason Code: " .. tostring(rec.reason_code))
    y = line(rot, x, y, s_col, "Reasoning: " .. tostring(rec.reason))

    if rec.context_summary then
      local c = rec.context_summary
      y = y + 4
      y = line(rot, x, y, p_col, string.format("Combat State: %s | Energy %d/%d | CP %d/%d | Mode: %s (%d tgts)",
        c.in_combat and "IN COMBAT" or "OOC",
        c.energy or 0, c.max_energy or 100, c.cp or 0, c.max_cp or 5,
        c.is_aoe and "AoE" or "Single-Target", c.target_count or 0))
      y = line(rot, x, y, s_col, string.format("Primary Target: %s (TTD %.1fs) | Melee: %s | Stealth: %s",
        tostring(c.primary_name), c.primary_ttd or 0,
        c.in_melee and "Yes" or "No", c.stealthed and "Yes" or "No"))
    end
  else
    y = line(rot, x, y, s_col, "Waiting for first evaluation tick...")
  end

  y = y + 6
  local enc = runtime.last_ctx and runtime.last_ctx.encounter
  if enc then
    y = line(rot, x, y, a_col, string.format("Encounter: %s (%s) | Active:%d Upcoming:%d",
      enc.instance_name ~= "" and enc.instance_name or "World",
      tostring(enc.instance_kind), #(enc.active or {}), #(enc.upcoming or {})))
  end

  y = y + 6
  y = line(rot, x, y, p_col, string.format("Performance: Ticks=%d | Avg=%.1fus | p95=%.1fus | Max=%.1fus | Errors=%d",
    sum.ticks, sum.avg_eval_us, sum.p95_eval_us, sum.max_eval_us, sum.errors))
  y = line(rot, x, y, s_col, string.format("Uptimes: Garrote %.1f%% | Rupture %.1f%% | Envenom %.1f%% | Overcaps E:%d CP:%d",
    sum.garrote_uptime_pct, sum.rupture_uptime_pct, sum.envenom_uptime_pct,
    sum.energy_overcap_events, sum.cp_overcap_events))

  return y + 12
end

function M.render_diagnostics(rot, y0, runtime)
  if not (rot and rot.window) then return y0 end
  local x, y = 14, y0 + 6
  local rec = runtime.last_rec
  local caps = runtime.adapter:capabilities()

  y = line(rot, x, y, rot.colors.secondary_accent, "API Availability Matrix:")
  y = line(rot, x, y, rot.colors.text_secondary, string.format(
    "  ObjMgr:%s  SpellBook:%s  IZI:%s  HealthPred:%s  DBM:%s  BigWigs:%s  FileIO:%s",
    tostring(caps.object_manager), tostring(caps.spell_book), tostring(caps.izi_sdk),
    tostring(caps.health_prediction), tostring(caps.dbm), tostring(caps.bigwigs), tostring(caps.file_io)))

  y = y + 6
  if rec then
    y = line(rot, x, y, rot.colors.secondary_accent, "SimC APL Parity & Unsupported Expressions:")
    if rec.apl_parity then
      y = line(rot, x, y, rot.colors.text_primary, string.format("  APL Match: [%s] %s",
        tostring(rec.apl_parity.list), tostring(rec.apl_parity.action)))
    else
      y = line(rot, x, y, rot.colors.text_secondary, "  APL Match: none")
    end
    local unsup = rec.unsupported_expressions or {}
    y = line(rot, x, y, rot.colors.text_secondary, string.format("  Unsupported SimC tokens: %d", #unsup))
    for i = 1, math.min(4, #unsup) do
      y = line(rot, x, y, rot.colors.text_disabled, string.format("    - %s (%s)", unsup[i].expr, unsup[i].reason))
    end

    y = y + 6
    local ovs = rec.encounter_overrides or {}
    y = line(rot, x, y, rot.colors.secondary_accent, string.format("Active Encounter Overrides (%d):", #ovs))
    for i = 1, math.min(4, #ovs) do
      y = line(rot, x, y, rot.colors.text_primary, string.format("  [%s] %s", tostring(ovs[i].reason_code), tostring(ovs[i].message)))
    end

    y = y + 6
    local rej = rec.alternatives_rejected or {}
    y = line(rot, x, y, rot.colors.secondary_accent, string.format("Rejected Alternatives (%d):", #rej))
    for i = 1, math.min(5, #rej) do
      y = line(rot, x, y, rot.colors.text_secondary, string.format("  %s -> %s (%s)",
        tostring(rej[i].action_id), tostring(rej[i].reason_code), tostring(rej[i].reason)))
    end
  end

  local errs = runtime.telemetry:recent_errors()
  y = y + 6
  y = line(rot, x, y, rot.colors.secondary_accent, string.format("Recent Errors (%d):", #errs))
  for i = math.max(1, #errs - 3), #errs do
    if errs[i] then
      y = line(rot, x, y, rot.colors.text_disabled, string.format("  [%.1fs] %s: %s", errs[i].t or 0, errs[i].label, errs[i].error))
    end
  end

  return y + 12
end

function M.render_profiles(rot, y0, runtime, on_profile_applied)
  if not (rot and rot.window) then return y0 end
  local x, y = 14, y0 + 6
  y = line(rot, x, y, rot.colors.secondary_accent, "Select Environment Profile (active: " .. tostring(runtime.config.activeProfile) .. "):")

  local order = { "raid", "mythic_plus", "training_dummy", "open_world", "custom" }
  local bx = x
  for i = 1, #order do
    local pid = order[i]
    local prof = Config.PROFILES[pid]
    if button(rot, bx, y, 96, 24, prof.label, runtime.config.activeProfile == pid) then
      Config.apply_profile(runtime.config, pid)
      runtime.persistence:mark_dirty()
      if on_profile_applied then on_profile_applied() end
    end
    bx = bx + 102
  end
  y = y + 34

  y = line(rot, x, y, rot.colors.secondary_accent, "Telemetry & Combat Audit Export (scripts_data/SylvanasDPSSuite/reports/):")
  if button(rot, x, y, 125, 24, "Export JSON", false) then
    if runtime.persistence:export_report("combat_audit.json", runtime.telemetry:export_json()) then
      runtime.adapter:log("[SylvanasDPSSuite] Exported combat_audit.json")
    else
      runtime.adapter:log_warning("[SylvanasDPSSuite] Export failed: combat_audit.json (file I/O unavailable)")
    end
  end
  if button(rot, x + 132, y, 125, 24, "Export CSV", false) then
    if runtime.persistence:export_report("combat_snapshots.csv", runtime.telemetry:export_csv()) then
      runtime.adapter:log("[SylvanasDPSSuite] Exported combat_snapshots.csv")
    else
      runtime.adapter:log_warning("[SylvanasDPSSuite] Export failed: combat_snapshots.csv (file I/O unavailable)")
    end
  end
  if button(rot, x + 264, y, 145, 24, "Export HTML Report", false) then
    if runtime.persistence:export_report("combat_audit.html", runtime.telemetry:export_html()) then
      runtime.adapter:log("[SylvanasDPSSuite] Exported combat_audit.html")
    else
      runtime.adapter:log_warning("[SylvanasDPSSuite] Export failed: combat_audit.html (file I/O unavailable)")
    end
  end
  y = y + 32

  if button(rot, x, y, 150, 24, "Reset Telemetry", false) then
    runtime.telemetry:reset()
  end

  return y + 36
end

return M
