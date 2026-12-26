--[[ SylvanasHealingSuite — drawing/draw_engine.lua
     Top-level pcall-isolated Adaptive Visualization Engine coordinating:
       - Seven visualization presets (drawing/presets.lua)
       - Five colorblind palettes + user RGBA overrides (drawing/palette.lua)
       - All 17 overlay elements (world + screen-space anti-fabrication fallback)
       - Developer diagnostic overlay (API, trig cache, display list, confidence)
       - Bounded display-list command cache (max 512) replayed every frame
         on immediate-mode callbacks without flicker
       - Pooled scratch tables and Raid-scalable prioritized member filtering
     Zero exceptions can escape `render()`; strict `maxPrimitivesPerFrame` cap;
     strictly spec-agnostic and informational only (zero cast calls).
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")
local Geom = require("drawing/geometry")
local Palette = require("drawing/palette")
local Presets = require("drawing/presets")
local Primitives = require("drawing/primitives")
local Bridge = require("drawing/encounter_bridge")

local M = {}

local MAX_RECENT_ERRORS = 64
local MAX_DISPLAY_LIST = 512
local RAID_SCALABLE_MEMBER_CAP = 12
local TIMELINE_HORIZON_SEC = 30.0
local DEFAULT_HOT_EXPIRING_SEC = 4.0

local DRAW_METHODS = {
  "circle_3d",
  "circle_3d_filled",
  "circle_3d_percentage",
  "line_3d",
  "rect_3d",
  "triangle_3d_filled",
  "text_3d",
  "text_2d",
  "line_2d",
  "rect_2d",
  "rect_2d_filled",
  "circle_2d",
  "circle_2d_filled",
  "triangle_2d_filled",
}

local D_CFG_KEYS = {
  "enabled",
  "visualPreset",
  "preset",
  "opacity",
  "scale",
  "thickness",
  "durationScale",
  "updateFrequencyHz",
  "maxPrimitivesPerFrame",
  "showWorldMarkers",
  "showScreenMarkers",
  "showRangeIndicators",
  "showMeleeRange",
  "showTimeline",
  "showCooldownTimeline",
  "showManaForecast",
  "showHealthForecast",
  "showGroupPositions",
  "showHotCoverage",
  "showProtectionIndicators",
  "showDispelMarkers",
  "showStackSpread",
  "showDeveloperOverlay",
  "showExperimental",
  "showLowConfidence",
  "criticalOnly",
  "majorOnly",
  "raidScalable",
}

local function clamp(x, lo, hi, fallback)
  if not Geom.is_finite(x) then
    return fallback
  end
  if x < lo then return lo end
  if x > hi then return hi end
  return x
end

local function clear_array(t)
  for i = #t, 1, -1 do
    t[i] = nil
  end
end

local function clear_table(t)
  for k in pairs(t) do
    t[k] = nil
  end
end

local function dcfg_matches(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then
    return false
  end
  for i = 1, #D_CFG_KEYS do
    local k = D_CFG_KEYS[i]
    if a[k] ~= b[k] then
      return false
    end
  end
  local oa = a.colorOverrides
  local ob = b.colorOverrides
  if oa == ob then
    return true
  end
  local a_empty = (type(oa) ~= "table" or next(oa) == nil)
  local b_empty = (type(ob) ~= "table" or next(ob) == nil)
  if a_empty and b_empty then
    return true
  end
  return false
end

local function copy_dcfg(dst, src)
  for i = 1, #D_CFG_KEYS do
    local k = D_CFG_KEYS[i]
    dst[k] = src[k]
  end
  dst.colorOverrides = src.colorOverrides
end

local function extract_roster_members(ctx)
  if type(ctx) ~= "table" then
    return {}
  end
  local r = ctx.roster or ctx.group or ctx.group_state
  if type(r) == "table" then
    if type(r.roster) == "table" and type(r.roster.members) == "table" then
      return r.roster.members
    end
    if type(r.members) == "table" then
      return r.members
    end
    if #r > 0 then
      return r
    end
  end
  if type(ctx.members) == "table" then
    return ctx.members
  end
  return {}
end

local function extract_encounter_inputs(ctx)
  local timers = nil
  local encounter_id = nil
  local instance_name = nil
  if type(ctx) == "table" then
    encounter_id = ctx.encounter_id
    instance_name = ctx.instance_name
    if type(ctx.instance) == "table" and instance_name == nil then
      instance_name = ctx.instance.instance_name or ctx.instance.map_name
    end
    local enc = ctx.encounter or ctx.encounter_state
    if type(enc) == "table" then
      if encounter_id == nil then encounter_id = enc.encounter_id or enc.boss_id end
      if instance_name == nil then instance_name = enc.instance_name or enc.zone_name end
      timers = enc.timers or enc.active_timers
    end
    if timers == nil then
      timers = ctx.timers or ctx.encounter_timers
    end
    if timers == nil and type(ctx.encounter_intel) == "table" then
      local u = ctx.encounter_intel.unified_events
      if type(u) == "table" and #u > 0 then
        timers = u
      end
    end
  end
  return timers, encounter_id, instance_name
end

local function decorate_label(ev)
  local prefix = nil
  if ev.experimental == true and (ev.low_confidence == true or (Geom.is_finite(ev.confidence) and ev.confidence < 0.5)) then
    prefix = "[EXP] [LOW] "
  elseif ev.experimental == true then
    prefix = "[EXP] "
  elseif ev.low_confidence == true or (Geom.is_finite(ev.confidence) and ev.confidence < 0.5) then
    prefix = "[LOW] "
  elseif ev.confirmation == "uncertain" then
    prefix = "[?] "
  end
  local base = tostring(ev.label or ev.mechanic_name or "Alert")
  if prefix ~= nil then
    return prefix .. base
  end
  return base
end

local function pick_event_color(pal, ev)
  if ev.experimental == true then
    return pal.get("experimental")
  end
  if ev.low_confidence == true or (Geom.is_finite(ev.confidence) and ev.confidence < 0.5) then
    return pal.get("low_confidence")
  end
  local role = ev.role or "info"
  if ev.severity == "critical" and role == "info" then
    role = "danger"
  end
  return pal.get(role)
end

local function hot_status(member)
  local has_hot = member.hot_covered == true or (Geom.is_finite(member.hot_count) and member.hot_count > 0)
  local min_rem = nil
  if (member.hot_count == nil or member.hot_count > 0)
      and Geom.is_finite(member.hot_min_remaining)
      and member.hot_min_remaining > 0 then
    min_rem = member.hot_min_remaining
    has_hot = true
  end
  local hots = member.hots
  if type(hots) == "table" then
    for _, aura in pairs(hots) do
      if type(aura) == "table" then
        has_hot = true
        local rem = aura.remaining_sec
        if rem == nil then rem = aura.remaining end
        if rem == nil then rem = aura.rem end
        if rem == nil then rem = aura.duration_left end
        if Geom.is_finite(rem) then
          if min_rem == nil or rem < min_rem then
            min_rem = rem
          end
        end
      elseif aura == true then
        has_hot = true
      end
    end
  end
  if member.hot_expiring == true then
    return "expiring"
  end
  if has_hot and min_rem ~= nil and min_rem <= DEFAULT_HOT_EXPIRING_SEC then
    return "expiring"
  end
  if has_hot then
    return "covered"
  end
  if member.hot_missing == true or (Geom.is_finite(member.hp_pct) and member.hp_pct < 95) then
    return "missing"
  end
  return "none"
end

local function has_dispellable(member)
  local d = member.dispellable_debuffs
  return type(d) == "table" and #d > 0
end

local function has_protection(member, prot_keys)
  if member.has_protection == true then
    return true
  end
  if type(member.external_absorbs) == "table" and #member.external_absorbs > 0 then
    return true
  end
  if prot_keys ~= nil then
    if member.key ~= nil and prot_keys[member.key] then
      return true
    end
    if member.name ~= nil and prot_keys[member.name] then
      return true
    end
  end
  return false
end

local function event_allowed_by_preset(ev, dcfg)
  if dcfg.criticalOnly then
    return ev.severity == "critical" or ev.role == "dispel" or ev.stack_spread_mode ~= nil
  end
  if dcfg.majorOnly then
    return ev.severity == "critical" or ev.severity == "high" or ev.scope ~= "trash"
  end
  return true
end

local function read_player_pos(adapter, ctx, members)
  if type(ctx) == "table" and ctx.player_pos ~= nil then
    return ctx.player_pos
  end
  for i = 1, #members do
    local m = members[i]
    if type(m) == "table" and m.is_self == true and m.pos ~= nil then
      return m.pos
    end
  end
  if adapter and type(adapter.get_local_player) == "function" then
    local ok_p, lp = pcall(adapter.get_local_player, adapter)
    if ok_p and lp ~= nil then
      local pos = Util.safe_method(lp, "get_position", nil)
      if pos ~= nil then
        return pos
      end
    end
  end
  return nil
end

local function read_screen_size(adapter)
  if adapter and type(adapter.get_screen_size) == "function" then
    local ok, sz = pcall(adapter.get_screen_size, adapter)
    if ok and type(sz) == "table" and Geom.is_finite(sz.x) and Geom.is_finite(sz.y) and sz.x > 0 and sz.y > 0 then
      return sz.x, sz.y
    end
  end
  return 1920, 1080
end

local function read_now(adapter, ctx)
  if type(ctx) == "table" and Geom.is_finite(ctx.now) then
    return ctx.now
  end
  if adapter and type(adapter.now) == "function" then
    local ok, t = pcall(adapter.now, adapter)
    if ok and Geom.is_finite(t) then
      return t
    end
  end
  return 0
end

local function read_now_us(adapter)
  if adapter and type(adapter.now_us) == "function" then
    local ok, t = pcall(adapter.now_us, adapter)
    if ok and Geom.is_finite(t) then
      return t
    end
  end
  if type(os) == "table" and type(os.clock) == "function" then
    return os.clock() * 1e6
  end
  return 0
end

local function set_opts(opts, thickness, t_scale, size, alpha_mult, filled, fill_alpha, extra_duration, space, radius, height, text_color, rounding, label_inside, border)
  opts.thickness = thickness
  opts.thickness_scale = t_scale
  opts.size = size
  opts.alpha_mult = alpha_mult
  opts.filled = filled
  opts.fill_alpha_mult = fill_alpha
  opts.duration = extra_duration
  opts.space = space
  opts.radius = radius
  opts.height = height
  opts.text_color = text_color
  opts.rounding = rounding
  opts.label_inside = label_inside
  opts.border = border
  opts.screen_pos = nil
  opts.position_known = nil
  opts.border_color = nil
  opts.bg_color = nil
  opts.width = nil
  opts.head_len = nil
  opts.spread_rad = nil
  opts.x = nil
  opts.y = nil
  return opts
end

local function render_event_world(g, ev, pal, scale, t_scale, p_opts, dcfg)
  local col = pick_event_color(pal, ev)
  local lbl = decorate_label(ev)
  local kind = ev.kind
  local ss_mode = ev.stack_spread_mode
  if ss_mode == nil and (kind == "stack" or kind == "spread" or ev.role == "stack" or ev.role == "spread") then
    ss_mode = (kind == "spread" or ev.role == "spread") and "spread" or "stack"
  end

  if ss_mode ~= nil then
    if not dcfg.showStackSpread then
      return false
    end
    set_opts(p_opts, 2.2 * scale, t_scale, math.floor(14 * scale), nil, false, nil, nil, "world", nil, 2.2 * scale, pal.get("text"))
    p_opts.position_known = true
    Primitives.stack_spread_indicator(g, ev.pos, ss_mode, ev.radius or (5.0 * scale), lbl, col, p_opts)
    return true
  end

  if kind == "circle" then
    set_opts(p_opts, 2.0 * scale, t_scale, nil, nil, true, 0.25)
    Primitives.circle(g, ev.pos, ev.radius or (4.0 * scale), col, p_opts)
  elseif kind == "ring" then
    set_opts(p_opts, 2.0 * scale, t_scale)
    Primitives.ring(g, ev.pos, ev.inner_r or 2.0, ev.outer_r or ev.radius or 6.0, col, p_opts)
  elseif kind == "arc" then
    set_opts(p_opts, 2.0 * scale, t_scale)
    Primitives.arc(g, ev.pos, ev.yaw or 0, ev.arc_rad or (math.pi * 0.5), ev.radius or 6.0, col, p_opts)
  elseif kind == "cone" then
    set_opts(p_opts, 2.0 * scale, t_scale, nil, nil, true, 0.22)
    Primitives.cone(g, ev.pos, ev.yaw or 0, ev.length or 12.0, ev.width_rad or (math.pi * 0.5), col, p_opts)
  elseif kind == "directional_line" then
    local b = ev.to_pos or Geom.advance(ev.pos, ev.yaw or 0, ev.length or 16.0)
    set_opts(p_opts, 2.5 * scale, t_scale)
    p_opts.head_len = 1.6 * scale
    Primitives.directional_line(g, ev.pos, b, col, p_opts)
  elseif kind == "line" then
    local b = ev.to_pos or Geom.advance(ev.pos, ev.yaw or 0, ev.length or 16.0)
    set_opts(p_opts, 2.5 * scale, t_scale)
    Primitives.line(g, ev.pos, b, col, p_opts)
  elseif kind == "polygon" and type(ev.verts) == "table" then
    set_opts(p_opts, 2.0 * scale, t_scale, nil, nil, true, 0.20)
    Primitives.polygon(g, ev.verts, col, p_opts)
  elseif kind == "countdown_timer" then
    set_opts(p_opts, 2.5 * scale, t_scale, math.floor(14 * scale), nil, false, nil, ev.duration, nil, 2.0 * scale, 2.0 * scale)
    Primitives.countdown_timer(g, lbl, ev.remaining_sec or 0, ev.pos, col, p_opts)
  elseif kind == "text" then
    set_opts(p_opts, nil, t_scale, math.floor(15 * scale))
    Primitives.text(g, lbl, ev.pos, col, p_opts)
  else
    set_opts(p_opts, 2.0 * scale, t_scale, math.floor(14 * scale), nil, false, nil, nil, nil, 1.5 * scale, 3.5 * scale, pal.get("text"))
    Primitives.world_marker(g, ev.pos, lbl, col, p_opts)
  end
  return true
end

local function render_timeline(g, events, pal, sw, sh, scale, t_scale, p_opts)
  local bar_w = math.floor(clamp(360 * scale, 180, sw * 0.7, 360))
  local bar_h = math.floor(clamp(22 * scale, 14, 48, 22))
  local x0 = math.floor((sw - bar_w) * 0.5)
  local y0 = math.floor(clamp(78 * scale, 36, sh * 0.3, 78))

  local bg_col = pal.get("timeline_bg")
  local bar_col = pal.get("timeline_bar")
  local text_col = pal.get("text")
  local font_sz = math.floor(clamp(12 * scale, 10, 24, 12))

  set_opts(p_opts, 1.5, t_scale, font_sz, nil, false, nil, nil, nil, nil, nil, nil, 3)
  Primitives.rect_2d_filled(g, Geom.V2(x0, y0), bar_w, bar_h, bg_col, p_opts)
  Primitives.rect_2d(g, Geom.V2(x0, y0), bar_w, bar_h, bar_col, p_opts)
  Primitives.text_2d(g, "Timeline (30s)", Geom.V2(x0, y0 - font_sz - 3), text_col, p_opts)

  for sec = 10, 20, 10 do
    local tx = x0 + (sec / TIMELINE_HORIZON_SEC) * bar_w
    set_opts(p_opts, 1.0, t_scale, font_sz, 0.45)
    Primitives.line_2d(g, Geom.V2(tx, y0), Geom.V2(tx, y0 + bar_h), bar_col, p_opts)
  end

  local max_markers = 12
  local shown = 0
  for i = 1, #events do
    if shown >= max_markers or (p_opts.budget and p_opts.budget.remaining <= 0) then
      break
    end
    local ev = events[i]
    local rem = clamp(ev.remaining_sec, 0, TIMELINE_HORIZON_SEC, TIMELINE_HORIZON_SEC + 1)
    if rem <= TIMELINE_HORIZON_SEC then
      local frac = rem / TIMELINE_HORIZON_SEC
      local mx = x0 + frac * bar_w
      local col = pick_event_color(pal, ev)
      set_opts(p_opts, 2.5, t_scale, math.max(10, font_sz - 1))
      Primitives.line_2d(g, Geom.V2(mx, y0 - 2), Geom.V2(mx, y0 + bar_h + 2), col, p_opts)
      local tag = string.format("%s %.0fs", decorate_label(ev), rem)
      local ty = y0 + bar_h + 4 + (shown % 2) * (font_sz + 2)
      Primitives.text_2d(g, tag, Geom.V2(mx - 4, ty), col, p_opts)
      shown = shown + 1
    end
  end
end

local function render_cooldown_timeline(g, ctx, pal, sw, sh, scale, t_scale, p_opts)
  local bar_w = math.floor(clamp(320 * scale, 160, sw * 0.45, 320))
  local bar_h = math.floor(clamp(16 * scale, 12, 30, 16))
  local x0 = math.floor(clamp(36 * scale, 12, sw * 0.25, 36))
  local y0 = math.floor(clamp(sh - 170 * scale, sh * 0.45, sh - 60, sh - 170))
  local font_sz = math.floor(clamp(11 * scale, 9, 20, 11))
  local bg_col = pal.get("timeline_bg")
  local cd_col = pal.get("cooldown")
  local warn_col = pal.get("warning")
  local danger_col = pal.get("danger")
  local text_col = pal.get("text")

  set_opts(p_opts, 1.2, t_scale, font_sz, nil, false, nil, nil, nil, nil, nil, text_col, 2)
  Primitives.rect_2d_filled(g, Geom.V2(x0, y0), bar_w, bar_h, bg_col, p_opts)
  Primitives.rect_2d(g, Geom.V2(x0, y0), bar_w, bar_h, cd_col, p_opts)
  Primitives.text_2d(g, "CD Plan (30s)", Geom.V2(x0, y0 - font_sz - 2), text_col, p_opts)

  local plan = (type(ctx.encounter_intel) == "table" and ctx.encounter_intel.cooldown_plan)
    or (type(ctx.encounter) == "table" and ctx.encounter.cooldown_plan)
    or nil
  local shown = 0
  if type(plan) == "table" and #plan > 0 then
    for i = 1, #plan do
      if shown >= 8 or (p_opts.budget and p_opts.budget.remaining <= 0) then break end
      local slot = plan[i]
      if type(slot) == "table" and Geom.is_finite(slot.eta_sec) and slot.eta_sec <= TIMELINE_HORIZON_SEC then
        local mx = x0 + clamp(slot.eta_sec / TIMELINE_HORIZON_SEC, 0, 1, 0) * bar_w
        local col = cd_col
        local tag = slot.assigned_spell_name or slot.event_name or "CD"
        if slot.status == "gap_warning" then
          col = danger_col
          tag = "GAP:" .. tostring(slot.event_name or "?")
        elseif slot.status == "pre_ramp" then
          col = warn_col
          tag = "RAMP:" .. tostring(tag)
        end
        set_opts(p_opts, 2.0, t_scale, math.max(9, font_sz - 1))
        Primitives.line_2d(g, Geom.V2(mx, y0 - 2), Geom.V2(mx, y0 + bar_h + 2), col, p_opts)
        Primitives.text_2d(g, tag, Geom.V2(mx, y0 + bar_h + 2 + (shown % 2) * (font_sz + 1)), col, p_opts)
        shown = shown + 1
      end
    end
  elseif type(ctx.cooldowns) == "table" and type(ctx.cooldowns.entries) == "table" then
    local entries = ctx.cooldowns.entries
    for i = 1, #entries do
      if shown >= 8 or (p_opts.budget and p_opts.budget.remaining <= 0) then break end
      local cd = entries[i]
      if type(cd) == "table" and cd.learned ~= false then
        local rem = (cd.ready == true or (cd.charges or 0) > 0) and 0 or Util.safe_num(cd.remaining, 999)
        if rem <= TIMELINE_HORIZON_SEC then
          local mx = x0 + clamp(rem / TIMELINE_HORIZON_SEC, 0, 1, 0) * bar_w
          local col = (rem <= 0) and pal.get("range_ok") or cd_col
          set_opts(p_opts, 2.0, t_scale, math.max(9, font_sz - 1))
          Primitives.line_2d(g, Geom.V2(mx, y0 - 2), Geom.V2(mx, y0 + bar_h + 2), col, p_opts)
          Primitives.text_2d(g, tostring(cd.name or "CD"), Geom.V2(mx, y0 + bar_h + 2 + (shown % 2) * (font_sz + 1)), col, p_opts)
          shown = shown + 1
        end
      end
    end
  end
end

local function render_forecasts(g, ctx, dcfg, pal, sw, sh, scale, t_scale, p_opts)
  local bar_w = math.floor(clamp(220 * scale, 120, sw * 0.3, 220))
  local bar_h = math.floor(clamp(14 * scale, 10, 26, 14))
  local x0 = math.floor(clamp(36 * scale, 12, sw * 0.25, 36))
  local y_base = math.floor(clamp(sh - 108 * scale, sh * 0.55, sh - 40, sh - 108))
  local font_sz = math.floor(clamp(11 * scale, 9, 18, 11))
  local bg_col = pal.get("timeline_bg")
  local text_col = pal.get("text")

  if dcfg.showManaForecast and type(ctx.mana) == "table" and p_opts.budget.remaining > 0 then
    local raw_pct = ctx.mana.mana_pct
    if raw_pct == nil then raw_pct = ctx.mana.pct end
    local pct = clamp(raw_pct, 0, 100, 0)
    local proj = nil
    local pred_bh = (type(ctx.prediction) == "table" and type(ctx.prediction.by_horizon) == "table") and ctx.prediction.by_horizon or nil
    if pred_bh and type(pred_bh[30]) == "table" and Geom.is_finite(pred_bh[30].projected_mana_pct) then
      proj = pred_bh[30].projected_mana_pct
    elseif type(ctx.mana.projections) == "table" and type(ctx.mana.projections[30]) == "table" and Geom.is_finite(ctx.mana.projections[30].projected_mana_pct) then
      proj = ctx.mana.projections[30].projected_mana_pct
    elseif Geom.is_finite(ctx.mana.projected_end_mana_pct) then
      proj = ctx.mana.projected_end_mana_pct
    elseif type(ctx.prediction) == "table" and type(ctx.prediction.mana) == "table" then
      local h30 = ctx.prediction.mana[30] or ctx.prediction.mana["30"]
      if type(h30) == "table" and Geom.is_finite(h30.predicted_pct) then
        proj = h30.predicted_pct
      elseif Geom.is_finite(ctx.prediction.mana.oom_eta_sec) then
        proj = ctx.prediction.mana.oom_eta_sec
      end
    end
    local lbl = proj ~= nil and string.format("Mana %.0f%% (30s: %.0f%%)", pct, proj) or string.format("Mana %.0f%%", pct)
    local col = (pct < 25) and pal.get("warning") or pal.get("mana")
    set_opts(p_opts, 1.0, t_scale, font_sz, nil, false, nil, nil, nil, nil, nil, text_col, 2, false, true)
    Primitives.progress_bar_2d(g, Geom.V2(x0, y_base), bar_w, bar_h, pct / 100, col, bg_col, lbl, p_opts)
    y_base = y_base + bar_h + font_sz + 8
  end

  if dcfg.showHealthForecast and type(ctx.health) == "table" and p_opts.budget.remaining > 0 then
    local raw_avg = ctx.health.mean_hp_pct
    if raw_avg == nil then raw_avg = ctx.health.avg_hp_pct end
    if raw_avg == nil then raw_avg = ctx.health.group_avg_hp_pct end
    local avg_pct = clamp(raw_avg, 0, 100, 100)
    local lowest_pred = nil
    local pred_bh = (type(ctx.prediction) == "table" and type(ctx.prediction.by_horizon) == "table") and ctx.prediction.by_horizon or nil
    if pred_bh and type(pred_bh[3]) == "table" and Geom.is_finite(pred_bh[3].projected_group_hp_pct) then
      lowest_pred = pred_bh[3].projected_group_hp_pct
    elseif pred_bh and type(pred_bh[5]) == "table" and Geom.is_finite(pred_bh[5].projected_group_hp_pct) then
      lowest_pred = pred_bh[5].projected_group_hp_pct
    elseif type(ctx.prediction) == "table" and type(ctx.prediction.primary) == "table" and Geom.is_finite(ctx.prediction.primary.projected_group_hp_pct) then
      lowest_pred = ctx.prediction.primary.projected_group_hp_pct
    elseif type(ctx.prediction) == "table" and type(ctx.prediction.health) == "table" then
      local h3 = ctx.prediction.health[3] or ctx.prediction.health["3"] or ctx.prediction.health[5]
      if type(h3) == "table" and Geom.is_finite(h3.predicted_avg_pct) then
        lowest_pred = h3.predicted_avg_pct
      end
    end
    local lbl = lowest_pred ~= nil and string.format("Group HP %.0f%% (3s: %.0f%%)", avg_pct, lowest_pred) or string.format("Group HP %.0f%%", avg_pct)
    local col = (avg_pct < 55) and pal.get("danger") or ((avg_pct < 80) and pal.get("warning") or pal.get("health"))
    set_opts(p_opts, 1.0, t_scale, font_sz, nil, false, nil, nil, nil, nil, nil, text_col, 2, false, true)
    Primitives.progress_bar_2d(g, Geom.V2(x0, y_base), bar_w, bar_h, avg_pct / 100, col, bg_col, lbl, p_opts)
  end
end

local function render_developer_overlay(g, engine, ctx, dcfg, pal, sw, sh, scale, t_scale, p_opts)
  local font_sz = math.floor(clamp(11 * scale, 9, 18, 11))
  local x0 = math.floor(clamp(sw - 340 * scale, sw * 0.5, sw - 180, sw - 340))
  local y0 = math.floor(clamp(28 * scale, 12, sh * 0.25, 28))
  local text_col = pal.get("text")
  local bg_col = pal.get("timeline_bg")
  local tc = Geom.trig_cache_stats()
  local ei = type(ctx.encounter_intel) == "table" and ctx.encounter_intel or nil
  local ex = type(ctx.execution) == "table" and ctx.execution or nil

  local line1 = string.format("DEV Preset:%s DL:%d (reb:%d rep:%d) %.0fus",
    tostring(dcfg.visualPreset), engine._cmd_count, engine.stats.rebuilt_frames,
    engine.stats.replayed_frames, engine.stats.last_render_us)
  local line2 = string.format("Trig %d/%d h:%d m:%d | Events:%d",
    tc.entries, tc.max_entries, tc.hits, tc.misses, #engine._events_buf)
  local line3 = string.format("EI dedup:%d gap:%d rs:%d cn:%d | Exec:%s",
    ei and (ei.total_deduped or 0) or 0,
    ei and (ei.cooldown_gaps_count or 0) or 0,
    ei and (ei.total_rescheduled or 0) or 0,
    ei and (ei.total_cancelled or 0) or 0,
    ex and tostring(ex.status or ex.mode or "idle") or "off")

  local box_w = math.floor(clamp(320 * scale, 200, sw * 0.45, 320))
  local box_h = (font_sz + 4) * 3 + 8
  set_opts(p_opts, 1.0, t_scale, font_sz, nil, false, nil, nil, nil, nil, nil, text_col, 3)
  Primitives.rect_2d_filled(g, Geom.V2(x0 - 6, y0 - 4), box_w, box_h, bg_col, p_opts)
  Primitives.rect_2d(g, Geom.V2(x0 - 6, y0 - 4), box_w, box_h, pal.get("info"), p_opts)
  Primitives.text_2d(g, line1, Geom.V2(x0, y0), text_col, p_opts)
  Primitives.text_2d(g, line2, Geom.V2(x0, y0 + font_sz + 4), text_col, p_opts)
  Primitives.text_2d(g, line3, Geom.V2(x0, y0 + (font_sz + 4) * 2), text_col, p_opts)
end

local function make_recording_proxy(engine)
  local proxy = {}
  local function bind_method(name)
    proxy[name] = function(a1, a2, a3, a4, a5, a6)
      local real_g = engine._cur_real_g
      local fn = real_g and real_g[name]
      if type(fn) ~= "function" then
        error("missing graphics method: " .. name)
      end
      local ok, err = pcall(fn, a1, a2, a3, a4, a5, a6)
      if not ok then
        error(err, 0)
      end
      if engine._cmd_count < MAX_DISPLAY_LIST then
        local idx = engine._cmd_count + 1
        engine._cmd_count = idx
        local slot = engine._cmd_pool[idx]
        if slot == nil then
          slot = {}
          engine._cmd_pool[idx] = slot
        end
        slot.name = name
        slot.a1 = a1
        slot.a2 = a2
        slot.a3 = a3
        slot.a4 = a4
        slot.a5 = a5
        slot.a6 = a6
      end
    end
  end
  for i = 1, #DRAW_METHODS do
    bind_method(DRAW_METHODS[i])
  end
  proxy.w2s = function(pos)
    local real_g = engine._cur_real_g
    if real_g and type(real_g.w2s) == "function" then
      return real_g.w2s(pos)
    end
    return nil
  end
  return proxy
end

--- Create a new DrawEngine bound to `adapter` (never touches global `core`).
function M.new(adapter, opts)
  opts = opts or {}
  local bridge = opts.bridge or Bridge.new(opts.library, { include_s3 = opts.include_s3 ~= false })
  local err_ring = Util.new_ring_buffer(MAX_RECENT_ERRORS)

  local engine = {
    _adapter = adapter,
    _bridge = bridge,
    _recent_errors = err_ring,
    _dcfg = {},
    _dl_dcfg = {},
    _events_buf = {},
    _member_order = {},
    _member_scores = {},
    _prot_keys = {},
    _frame_stats = Primitives.new_stats(),
    _budget = { remaining = 0, used = 0, dropped = 0, truncated = false },
    _p_opts = {},
    _cmd_pool = {},
    _cmd_count = 0,
    _dl_valid = false,
    _dl_built_at = -1,
    _dl_state_rev = nil,
    _dl_timers = nil,
    _dl_visual_events = nil,
    _dl_roster = nil,
    _dl_members_count = 0,
    _dl_player_pos = nil,
    _dl_pal = nil,
    _dl_real_g = nil,
    _dl_px = nil,
    _dl_py = nil,
    _dl_pz = nil,
    _dl_ev_in_n = 0,
    _dl_tm_in_n = 0,
    _dl_sw = 0,
    _dl_sh = 0,
    _dl_events_count = 0,
    _dl_dropped = 0,
    _dl_truncated = false,
    _dl_has_errors = false,
    _cur_now = 0,
    _cur_real_g = nil,
    _proxy_g = nil,
    _proxy_source_g = nil,
    stats = {
      frames = 0,
      rebuilt_frames = 0,
      replayed_frames = 0,
      display_list_size = 0,
      active_visual_preset = "custom",
      primitives_drawn = 0,
      primitives_dropped_cap = 0,
      draw_failures = 0,
      last_error = nil,
      last_render_us = 0,
      truncated = false,
    },
  }

  local function record_error(now, fn_name, err_msg)
    local msg = tostring(fn_name) .. ": " .. tostring(err_msg)
    engine.stats.last_error = msg
    err_ring:push({
      t = now,
      fn = tostring(fn_name),
      err = tostring(err_msg),
    })
  end

  engine._p_opts.stats = engine._frame_stats
  engine._p_opts.budget = engine._budget
  engine._p_opts.on_error = function(fn_name, err_msg)
    record_error(engine._cur_now, fn_name, err_msg)
  end

  local raw_proxy = make_recording_proxy(engine)
  local function prepare_proxy(real_g)
    for i = 1, #DRAW_METHODS do
      local m = DRAW_METHODS[i]
      if type(real_g[m]) == "function" then
        engine._proxy_g[m] = raw_proxy[m]
      else
        engine._proxy_g[m] = nil
      end
    end
    if type(real_g.w2s) == "function" then
      engine._proxy_g.w2s = raw_proxy.w2s
    else
      engine._proxy_g.w2s = nil
    end
    engine._proxy_source_g = real_g
  end
  engine._proxy_g = {}

  local function compare_members(idx_a, idx_b)
    local sa = engine._member_scores[idx_a] or 0
    local sb = engine._member_scores[idx_b] or 0
    if sa ~= sb then
      return sa > sb
    end
    return idx_a < idx_b
  end

  function engine:set_library(compiled_lib)
    self._bridge:set_library(compiled_lib)
    self._dl_valid = false
  end

  function engine:get_bridge()
    return self._bridge
  end

  function engine:get_stats()
    return Util.shallow_copy(self.stats)
  end

  function engine:get_recent_errors()
    return self._recent_errors:to_array()
  end

  function engine:reset_stats()
    self.stats.frames = 0
    self.stats.rebuilt_frames = 0
    self.stats.replayed_frames = 0
    self.stats.display_list_size = 0
    self.stats.active_visual_preset = "custom"
    self.stats.primitives_drawn = 0
    self.stats.primitives_dropped_cap = 0
    self.stats.draw_failures = 0
    self.stats.last_error = nil
    self.stats.last_render_us = 0
    self.stats.truncated = false
    self._recent_errors:clear()
  end

  --- Clear transient active-frame flags and invalidate cached display list.
  function engine:clear()
    self.stats.truncated = false
    self.stats.display_list_size = 0
    self._dl_valid = false
    self._cmd_count = 0
    self._cleared = true
  end

  --- Execute one fault-isolated render frame. Never throws exceptions.
  function engine:render(ctx, cfg)
    local ok_ts, t_start = pcall(read_now_us, self._adapter)
    if not ok_ts or not Geom.is_finite(t_start) then
      t_start = 0
    end
    local now = 0
    local ok_frame, result = pcall(function()
      now = read_now(self._adapter, ctx)
      self._cur_now = now
      local dcfg = Presets.resolve(type(cfg) == "table" and cfg.drawing or nil, self._dcfg)
      self.stats.frames = self.stats.frames + 1
      self.stats.active_visual_preset = dcfg.visualPreset

      if not dcfg.enabled then
        self.stats.truncated = false
        self._dl_valid = false
        self._cmd_count = 0
        self.stats.display_list_size = 0
        return {
          ok = true,
          disabled = true,
          truncated = false,
          events_count = 0,
          replayed = false,
          visual_preset = dcfg.visualPreset,
        }
      end

      if not self._adapter or type(self._adapter.get_graphics) ~= "function" then
        self.stats.draw_failures = self.stats.draw_failures + 1
        record_error(now, "adapter.get_graphics", "missing adapter or get_graphics")
        return {
          ok = false,
          err = "missing adapter or get_graphics",
          truncated = false,
          events_count = 0,
        }
      end

      local ok_g, real_g = pcall(self._adapter.get_graphics, self._adapter)
      if not ok_g then
        self.stats.draw_failures = self.stats.draw_failures + 1
        record_error(now, "adapter.get_graphics", real_g)
        return {
          ok = false,
          err = tostring(real_g),
          truncated = false,
          events_count = 0,
        }
      end
      if real_g == nil then
        self.stats.truncated = false
        return {
          ok = true,
          disabled = false,
          truncated = false,
          events_count = 0,
          replayed = false,
        }
      end

      local sw, sh = read_screen_size(self._adapter)
      local members = extract_roster_members(ctx)
      local timers = nil
      local enc_id, inst_name = nil, nil
      local visual_events = (type(ctx) == "table" and type(ctx.visual_events) == "table") and ctx.visual_events or nil
      if visual_events == nil then
        timers, enc_id, inst_name = extract_encounter_inputs(ctx)
      end
      local pal = Palette.resolve(dcfg.preset, dcfg.opacity, dcfg.colorOverrides)
      local ctx_rev = type(ctx) == "table" and ctx.state_rev or nil
      local ctx_ppos = type(ctx) == "table" and ctx.player_pos or nil
      local px, py, pz = nil, nil, nil
      if ctx_ppos ~= nil then
        px, py, pz = Geom.xyz(ctx_ppos)
      end
      local ev_in_n = visual_events and #visual_events or 0
      local tm_in_n = type(timers) == "table" and #timers or 0
      local ctx_roster = type(ctx) == "table" and ctx.roster or nil
      local min_interval = 1.0 / math.max(5, dcfg.updateFrequencyHz or 30)
      local dt = now - self._dl_built_at

      local can_replay = self._dl_valid
        and (not self._dl_has_errors)
        and (self._cmd_count > 0)
        and (dt >= 0) and (dt < min_interval)
        and (self._dl_state_rev == ctx_rev)
        and (self._dl_real_g == real_g)
        and (self._dl_pal == pal)
        and (self._dl_sw == sw) and (self._dl_sh == sh)
        and (self._dl_members_count == #members)
        and (self._dl_roster == ctx_roster)
        and (self._dl_timers == timers)
        and (self._dl_tm_in_n == tm_in_n)
        and (self._dl_visual_events == visual_events)
        and (self._dl_ev_in_n == ev_in_n)
        and (self._dl_player_pos == ctx_ppos)
        and (self._dl_px == px) and (self._dl_py == py) and (self._dl_pz == pz)
        and dcfg_matches(dcfg, self._dl_dcfg)

      if can_replay then
        local drawn = 0
        local failed = 0
        for i = 1, self._cmd_count do
          local slot = self._cmd_pool[i]
          local fn = real_g[slot.name]
          if type(fn) == "function" then
            local ok_r, err_r = pcall(fn, slot.a1, slot.a2, slot.a3, slot.a4, slot.a5, slot.a6)
            if ok_r then
              drawn = drawn + 1
            else
              failed = failed + 1
              record_error(now, slot.name, err_r)
            end
          end
        end
        if failed > 0 then
          self._dl_valid = false
          self._dl_has_errors = true
        end
        self.stats.replayed_frames = self.stats.replayed_frames + 1
        self.stats.primitives_drawn = self.stats.primitives_drawn + drawn
        self.stats.primitives_dropped_cap = self.stats.primitives_dropped_cap + self._dl_dropped
        self.stats.draw_failures = self.stats.draw_failures + failed
        self.stats.truncated = self._dl_truncated
        self.stats.display_list_size = self._cmd_count
        return {
          ok = true,
          disabled = false,
          replayed = true,
          visual_preset = dcfg.visualPreset,
          truncated = self._dl_truncated,
          events_count = self._dl_events_count,
          frame_drawn = drawn,
          frame_dropped = self._dl_dropped,
          frame_failures = failed,
        }
      end

      -- Full rebuild into bounded display-list cache while executing immediately.
      self._cur_real_g = real_g
      prepare_proxy(real_g)
      self._cmd_count = 0
      local g = self._proxy_g

      local scale = dcfg.scale
      local t_scale = clamp((dcfg.thickness or 1.5) / 1.5, 0.25, 4.0, 1.0)

      local frame_stats = self._frame_stats
      frame_stats.drawn = 0
      frame_stats.failed = 0
      frame_stats.last_error = nil

      local budget = self._budget
      budget.remaining = dcfg.maxPrimitivesPerFrame
      budget.used = 0
      budget.dropped = 0
      budget.truncated = false

      local p_opts = self._p_opts

      -- Gather & filter visual events via EncounterBridge.
      local events = self._events_buf
      clear_array(events)
      if visual_events ~= nil then
        for i = 1, #visual_events do
          local ev = visual_events[i]
          if type(ev) == "table" then
            local allow_exp = (ev.experimental ~= true) or dcfg.showExperimental
            local conf = Geom.is_finite(ev.confidence) and ev.confidence or 1.0
            local allow_low = (conf >= 0.5) or dcfg.showLowConfidence
            if allow_exp and allow_low and event_allowed_by_preset(ev, dcfg) then
              events[#events + 1] = ev
            end
          end
        end
      elseif timers ~= nil then
        local translated = self._bridge:translate(timers, { drawing = dcfg }, now, {
          encounter_id = enc_id,
          instance_name = inst_name,
          horizon_sec = TIMELINE_HORIZON_SEC,
        })
        for i = 1, #translated do
          local ev = translated[i]
          if event_allowed_by_preset(ev, dcfg) then
            events[#events + 1] = ev
          end
        end
      end

      -- Build optional spec protection lookup (spec-agnostic).
      local prot_keys = self._prot_keys
      clear_table(prot_keys)
      local has_spec_prot = false
      local spec_diag = type(ctx) == "table" and ctx.spec_diag or nil
      if type(spec_diag) == "table" and type(spec_diag.protection_targets) == "table" then
        local pt = spec_diag.protection_targets
        for i = 1, #pt do
          local entry = pt[i]
          if type(entry) == "table" then
            if entry.key ~= nil then prot_keys[entry.key] = true; has_spec_prot = true end
            if entry.name ~= nil then prot_keys[entry.name] = true; has_spec_prot = true end
          end
        end
      end
      local pk_ref = has_spec_prot and prot_keys or nil

      -- Layer 1: Encounter world & screen visuals.
      local screen_y = math.floor(145 * scale)
      local screen_x = math.floor(sw * 0.5 - 120 * scale)
      local screen_idx = 0
      for i = 1, #events do
        if budget.remaining <= 0 then
          budget.truncated = true
          break
        end
        local ev = events[i]
        if ev.space == "world" and ev.position_known == true and ev.pos ~= nil then
          if dcfg.showWorldMarkers then
            render_event_world(g, ev, pal, scale, t_scale, p_opts, dcfg)
          end
        elseif dcfg.showScreenMarkers then
          if screen_idx < 6 then
            local col = pick_event_color(pal, ev)
            local lbl = decorate_label(ev)
            local pos2d = Geom.V2(screen_x, screen_y + screen_idx * math.floor(22 * scale))
            if ev.remaining_sec ~= nil then
              lbl = string.format("%s (%.1fs)", lbl, math.max(0, ev.remaining_sec))
            end
            local ss_mode = ev.stack_spread_mode
            if ss_mode == nil and (ev.kind == "stack" or ev.kind == "spread" or ev.role == "stack" or ev.role == "spread") then
              ss_mode = (ev.kind == "spread" or ev.role == "spread") and "spread" or "stack"
            end
            if ss_mode ~= nil and dcfg.showStackSpread then
              set_opts(p_opts, 1.5 * scale, t_scale, math.floor(13 * scale), nil, false, 0.8, nil, "screen", math.floor(6 * scale), nil, pal.get("text"))
              p_opts.screen_pos = pos2d
              p_opts.position_known = false
              Primitives.stack_spread_indicator(g, nil, ss_mode, 0, lbl, col, p_opts)
            else
              set_opts(p_opts, 1.5 * scale, t_scale, math.floor(13 * scale), nil, false, 0.8, nil, nil, math.floor(6 * scale), nil, pal.get("text"))
              Primitives.screen_marker(g, pos2d, lbl, col, p_opts)
            end
            screen_idx = screen_idx + 1
          end
        end
      end

      -- Layer 2: 30s encounter damage timeline overlay.
      if dcfg.showTimeline and budget.remaining > 0 then
        render_timeline(g, events, pal, sw, sh, scale, t_scale, p_opts)
      end

      -- Build prioritized member order when Raid-scalable mode caps busy raids.
      local order = self._member_order
      local scores = self._member_scores
      clear_array(order)
      clear_table(scores)
      local use_order = #members
      for i = 1, #members do
        order[i] = i
      end
      if dcfg.raidScalable and #members > 10 then
        for i = 1, #members do
          local m = members[i]
          local sc = 0
          if type(m) == "table" and not m.dead and not m.ghost and m.pos ~= nil then
            if has_dispellable(m) then sc = sc + 100 end
            if has_protection(m, pk_ref) then sc = sc + 90 end
            if Geom.is_finite(m.hp_pct) and m.hp_pct < 45 then sc = sc + 80 end
            if m.in_los == false or m.in_range == false then sc = sc + 70 end
            local hs = hot_status(m)
            if hs == "expiring" then sc = sc + 60
            elseif hs == "missing" then sc = sc + 30 end
            if m.role == "tank" then sc = sc + 50
            elseif m.role == "healer" then sc = sc + 20 end
          end
          scores[i] = sc
        end
        table.sort(order, compare_members)
        if use_order > RAID_SCALABLE_MEMBER_CAP then
          use_order = RAID_SCALABLE_MEMBER_CAP
        end
      end

      -- Layer 3: Group positioning / range / LoS display.
      if dcfg.showGroupPositions and budget.remaining > 0 then
        for oi = 1, use_order do
          if budget.remaining <= 0 then
            budget.truncated = true
            break
          end
          local m = members[order[oi]]
          if type(m) == "table" and not m.dead and not m.ghost and m.pos ~= nil then
            local role_key = "dps"
            if m.role == "tank" then role_key = "tank"
            elseif m.role == "healer" then role_key = "healer" end
            local col = pal.get(role_key)
            local tag = string.upper(string.sub(role_key, 1, 1))
            if m.in_los == false then
              col = pal.get("range_out")
              tag = tag .. " !LOS"
            elseif m.in_range == false then
              col = pal.get("range_out")
              tag = tag .. " !RNG"
            end
            set_opts(p_opts, 1.6 * scale, t_scale, math.floor(12 * scale), nil, false)
            Primitives.circle(g, m.pos, 1.1 * scale, col, p_opts)
            Primitives.text(g, tag, Geom.V3(m.pos.x, m.pos.y, (m.pos.z or 0) + 2.0), col, p_opts)
          end
        end
      end

      -- Layer 4: Dispel, Protection, and HoT coverage overlays (spec-agnostic).
      local need_member_scan = (dcfg.showHotCoverage or dcfg.showDispelMarkers or dcfg.showProtectionIndicators)
      local any_dispellable_drawn = false
      if need_member_scan and budget.remaining > 0 then
        for oi = 1, use_order do
          if budget.remaining <= 0 then
            budget.truncated = true
            break
          end
          local m = members[order[oi]]
          if type(m) == "table" and not m.dead and not m.ghost and m.pos ~= nil then
            if dcfg.showDispelMarkers and has_dispellable(m) then
              set_opts(p_opts, 2.0 * scale, t_scale, math.floor(12 * scale), nil, false, nil, nil, nil, 1.3 * scale, 2.6 * scale, pal.get("dispel"))
              Primitives.world_marker(g, m.pos, "DISP", pal.get("dispel"), p_opts)
              any_dispellable_drawn = true
            end
            if dcfg.showProtectionIndicators and budget.remaining > 0 and has_protection(m, pk_ref) then
              set_opts(p_opts, 2.2 * scale, t_scale, math.floor(11 * scale), 0.9, false)
              Primitives.ring(g, m.pos, 1.25 * scale, 1.65 * scale, pal.get("protection"), p_opts)
              Primitives.text(g, "PROT", Geom.V3(m.pos.x, m.pos.y, (m.pos.z or 0) + 2.8), pal.get("protection"), p_opts)
            end
            if dcfg.showHotCoverage and budget.remaining > 0 and (not has_dispellable(m) or not dcfg.showDispelMarkers) then
              local hs = hot_status(m)
              if hs == "expiring" then
                set_opts(p_opts, 2.0 * scale, t_scale, math.floor(10 * scale), nil, false)
                Primitives.circle(g, m.pos, 1.4 * scale, pal.get("hot_expiring"), p_opts)
                Primitives.text(g, "EXP", Geom.V3(m.pos.x, m.pos.y, (m.pos.z or 0) + 1.4), pal.get("hot_expiring"), p_opts)
              elseif hs == "missing" then
                set_opts(p_opts, 1.8 * scale, t_scale, nil, nil, false)
                Primitives.circle(g, m.pos, 1.4 * scale, pal.get("hot_missing"), p_opts)
              elseif hs == "covered" then
                set_opts(p_opts, 1.4 * scale, t_scale, nil, 0.7, false)
                Primitives.circle(g, m.pos, 1.2 * scale, pal.get("hot_covered"), p_opts)
              end
            end
          end
        end
      end

      -- Screen-space fallback dispel alert when dispels exist without positioned targets.
      if dcfg.showDispelMarkers and not any_dispellable_drawn and budget.remaining > 0 then
        local dc = (type(ctx) == "table" and type(ctx.roster) == "table" and ctx.roster.dispellable_count)
          or (type(spec_diag) == "table" and type(spec_diag.dispel_candidates) == "table" and #spec_diag.dispel_candidates)
          or 0
        if dc > 0 then
          set_opts(p_opts, 1.5 * scale, t_scale, math.floor(13 * scale), nil, false, 0.85, nil, nil, math.floor(6 * scale), nil, pal.get("text"))
          Primitives.screen_marker(g, Geom.V2(screen_x, screen_y + screen_idx * math.floor(22 * scale)), "DISPEL (" .. tostring(dc) .. ")", pal.get("dispel"), p_opts)
        end
      end

      -- Layer 5: Self healing & melee range indicator rings.
      if dcfg.showRangeIndicators and budget.remaining > 0 then
        local self_pos = read_player_pos(self._adapter, ctx, members)
        if self_pos ~= nil then
          local rt = (type(cfg) == "table" and type(cfg.runtime) == "table") and cfg.runtime or {}
          local heal_r = clamp((type(ctx) == "table" and ctx.healing_range) or rt.healingRange, 1, 120, 40)
          set_opts(p_opts, 1.2 * scale, t_scale, nil, 0.5, false)
          Primitives.range_indicator(g, self_pos, heal_r, pal.get("range_ok"), p_opts)
          if dcfg.showMeleeRange and budget.remaining > 0 then
            local melee_r = clamp((type(ctx) == "table" and ctx.melee_range) or rt.meleeRange, 1, 30, 6.5)
            set_opts(p_opts, 1.2 * scale, t_scale, nil, 0.45, false)
            Primitives.range_indicator(g, self_pos, melee_r, pal.get("info"), p_opts)
          end
        end
      end

      -- Layer 6: Cooldown timeline, Mana/Health forecasts, and Developer overlay.
      if dcfg.showCooldownTimeline and budget.remaining > 0 then
        render_cooldown_timeline(g, ctx, pal, sw, sh, scale, t_scale, p_opts)
      end
      if (dcfg.showManaForecast or dcfg.showHealthForecast) and budget.remaining > 0 then
        render_forecasts(g, ctx, dcfg, pal, sw, sh, scale, t_scale, p_opts)
      end
      if dcfg.showDeveloperOverlay and budget.remaining > 0 then
        render_developer_overlay(g, self, ctx, dcfg, pal, sw, sh, scale, t_scale, p_opts)
      end

      self.stats.rebuilt_frames = self.stats.rebuilt_frames + 1
      self.stats.primitives_drawn = self.stats.primitives_drawn + (frame_stats.drawn or 0)
      self.stats.primitives_dropped_cap = self.stats.primitives_dropped_cap + (budget.dropped or 0)
      self.stats.draw_failures = self.stats.draw_failures + (frame_stats.failed or 0)
      self.stats.truncated = (budget.truncated == true)
      self.stats.display_list_size = self._cmd_count

      -- Snapshot cache key for immediate-mode replay.
      copy_dcfg(self._dl_dcfg, dcfg)
      self._dl_valid = (frame_stats.failed == 0)
      self._dl_has_errors = (frame_stats.failed or 0) > 0
      self._dl_built_at = now
      self._dl_state_rev = ctx_rev
      self._dl_real_g = real_g
      self._dl_pal = pal
      self._dl_timers = timers
      self._dl_tm_in_n = tm_in_n
      self._dl_visual_events = visual_events
      self._dl_ev_in_n = ev_in_n
      self._dl_roster = ctx_roster
      self._dl_members_count = #members
      self._dl_player_pos = ctx_ppos
      self._dl_px = px
      self._dl_py = py
      self._dl_pz = pz
      self._dl_sw = sw
      self._dl_sh = sh
      self._dl_events_count = #events
      self._dl_dropped = budget.dropped or 0
      self._dl_truncated = self.stats.truncated

      self._cur_real_g = nil

      return {
        ok = true,
        disabled = false,
        replayed = false,
        visual_preset = dcfg.visualPreset,
        truncated = self.stats.truncated,
        events_count = #events,
        frame_drawn = frame_stats.drawn or 0,
        frame_dropped = budget.dropped or 0,
        frame_failures = frame_stats.failed or 0,
      }
    end)

    self._cur_real_g = nil

    local t_end = read_now_us(self._adapter)
    local elapsed = t_end - t_start
    if Geom.is_finite(elapsed) and elapsed >= 0 then
      self.stats.last_render_us = elapsed
    end

    if not ok_frame then
      self._dl_valid = false
      self.stats.draw_failures = self.stats.draw_failures + 1
      record_error(now, "draw_engine.render", result)
      return {
        ok = false,
        err = tostring(result),
        truncated = false,
        events_count = 0,
        stats = self:get_stats(),
      }
    end
    result.stats = self:get_stats()
    return result
  end

  return engine
end

return M
