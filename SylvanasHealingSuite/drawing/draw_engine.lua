--[[ SylvanasHealingSuite — drawing/draw_engine.lua
     Top-level pcall-isolated rendering coordinator for encounter visualizations,
     30s damage timeline overlay, group positioning/range/LoS markers, HoT coverage
     overlays (spec-agnostic, zero hardcoded spell IDs), and self range rings.
     Zero exceptions can escape `render()`; strict `maxPrimitivesPerFrame` cap;
     strictly informational only (zero cast calls).
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")
local Geom = require("drawing/geometry")
local Palette = require("drawing/palette")
local Primitives = require("drawing/primitives")
local Bridge = require("drawing/encounter_bridge")

local M = {}

local MAX_RECENT_ERRORS = 64
local TIMELINE_HORIZON_SEC = 30.0
local DEFAULT_HOT_EXPIRING_SEC = 4.0

local DEFAULT_DRAWING_CFG = {
  enabled = true,
  preset = "default",
  opacity = 0.85,
  scale = 1.0,
  durationScale = 1.0,
  maxPrimitivesPerFrame = 128,
  showWorldMarkers = true,
  showScreenMarkers = true,
  showRangeIndicators = true,
  showTimeline = true,
  showGroupPositions = false,
  showHotCoverage = true,
  showExperimental = false,
  showLowConfidence = false,
}

local function clamp(x, lo, hi, fallback)
  if not Geom.is_finite(x) then
    return fallback
  end
  if x < lo then return lo end
  if x > hi then return hi end
  return x
end

local function resolve_drawing_cfg(cfg)
  local src = (type(cfg) == "table" and type(cfg.drawing) == "table") and cfg.drawing or {}
  local out = {}
  for k, v in pairs(DEFAULT_DRAWING_CFG) do
    if src[k] ~= nil then
      out[k] = src[k]
    else
      out[k] = v
    end
  end
  out.enabled = out.enabled == true
  out.opacity = clamp(out.opacity, 0, 1, DEFAULT_DRAWING_CFG.opacity)
  out.scale = clamp(out.scale, 0.25, 4.0, DEFAULT_DRAWING_CFG.scale)
  out.durationScale = clamp(out.durationScale, 0.1, 5.0, DEFAULT_DRAWING_CFG.durationScale)
  out.maxPrimitivesPerFrame = math.floor(clamp(out.maxPrimitivesPerFrame, 0, 4096, DEFAULT_DRAWING_CFG.maxPrimitivesPerFrame))
  return out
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
  end
  return timers, encounter_id, instance_name
end

local function decorate_label(ev)
  local parts = {}
  if ev.experimental == true then
    parts[#parts + 1] = "[EXP]"
  end
  if ev.low_confidence == true or (Geom.is_finite(ev.confidence) and ev.confidence < 0.5) then
    parts[#parts + 1] = "[LOW]"
  end
  parts[#parts + 1] = tostring(ev.label or ev.mechanic_name or "Alert")
  return table.concat(parts, " ")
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

--- Render a single encounter visual event in world or screen space.
local function render_event_world(g, ev, pal, scale, p_opts)
  local col = pick_event_color(pal, ev)
  local lbl = decorate_label(ev)
  local kind = ev.kind
  if kind == "circle" then
    Primitives.circle(g, ev.pos, ev.radius or (4.0 * scale), col, {
      stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error,
      filled = true, fill_alpha_mult = 0.25, thickness = 2.0 * scale,
    })
  elseif kind == "ring" then
    Primitives.ring(g, ev.pos, ev.inner_r or 2.0, ev.outer_r or ev.radius or 6.0, col, {
      stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error,
      thickness = 2.0 * scale,
    })
  elseif kind == "arc" then
    Primitives.arc(g, ev.pos, ev.yaw or 0, ev.arc_rad or (math.pi * 0.5), ev.radius or 6.0, col, {
      stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error,
      thickness = 2.0 * scale,
    })
  elseif kind == "cone" then
    Primitives.cone(g, ev.pos, ev.yaw or 0, ev.length or 12.0, ev.width_rad or (math.pi * 0.5), col, {
      stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error,
      filled = true, fill_alpha_mult = 0.22, thickness = 2.0 * scale,
    })
  elseif kind == "line" then
    local b = Geom.advance(ev.pos, ev.yaw or 0, ev.length or 16.0)
    Primitives.line(g, ev.pos, b, col, {
      stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error,
      thickness = 2.5 * scale,
    })
  elseif kind == "polygon" and type(ev.verts) == "table" then
    Primitives.polygon(g, ev.verts, col, {
      stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error,
      filled = true, fill_alpha_mult = 0.20, thickness = 2.0 * scale,
    })
  elseif kind == "countdown_timer" then
    Primitives.countdown_timer(g, lbl, ev.remaining_sec or 0, ev.pos, col, {
      stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error,
      duration = ev.duration, radius = 2.0 * scale, size = math.floor(14 * scale),
    })
  elseif kind == "text" then
    Primitives.text(g, lbl, ev.pos, col, {
      stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error,
      size = math.floor(15 * scale),
    })
  else
    Primitives.world_marker(g, ev.pos, lbl, col, {
      stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error,
      radius = 1.5 * scale, height = 3.5 * scale, text_color = pal.get("text"),
      size = math.floor(14 * scale),
    })
  end
end

--- Render horizontal 30s encounter damage timeline overlay in 2D screen space.
local function render_timeline(g, events, pal, sw, sh, scale, p_opts)
  local bar_w = math.floor(clamp(360 * scale, 180, sw * 0.7, 360))
  local bar_h = math.floor(clamp(22 * scale, 14, 48, 22))
  local x0 = math.floor((sw - bar_w) * 0.5)
  local y0 = math.floor(clamp(78 * scale, 36, sh * 0.3, 78))

  local bg_col = pal.get("timeline_bg")
  local bar_col = pal.get("timeline_bar")
  local text_col = pal.get("text")
  local font_sz = math.floor(clamp(12 * scale, 10, 24, 12))

  Primitives.rect_2d_filled(g, Geom.V2(x0, y0), bar_w, bar_h, bg_col, {
    stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error, rounding = 3,
  })
  Primitives.rect_2d(g, Geom.V2(x0, y0), bar_w, bar_h, bar_col, {
    stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error, thickness = 1.5, rounding = 3,
  })
  Primitives.text_2d(g, "Timeline (30s)", Geom.V2(x0, y0 - font_sz - 3), text_col, {
    stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error, size = font_sz,
  })

  -- Tick marks at 0s, 10s, 20s, 30s
  for sec = 10, 20, 10 do
    local tx = x0 + (sec / TIMELINE_HORIZON_SEC) * bar_w
    Primitives.line_2d(g, Geom.V2(tx, y0), Geom.V2(tx, y0 + bar_h), bar_col, {
      stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error,
      thickness = 1.0, alpha_mult = 0.45,
    })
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
      Primitives.line_2d(g, Geom.V2(mx, y0 - 2), Geom.V2(mx, y0 + bar_h + 2), col, {
        stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error, thickness = 2.5,
      })
      local tag = string.format("%s %.0fs", decorate_label(ev), rem)
      local ty = y0 + bar_h + 4 + (shown % 2) * (font_sz + 2)
      Primitives.text_2d(g, tag, Geom.V2(mx - 4, ty), col, {
        stats = p_opts.stats, budget = p_opts.budget, on_error = p_opts.on_error, size = math.max(10, font_sz - 1),
      })
      shown = shown + 1
    end
  end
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
    stats = {
      frames = 0,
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

  function engine:set_library(compiled_lib)
    self._bridge:set_library(compiled_lib)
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
    self.stats.primitives_drawn = 0
    self.stats.primitives_dropped_cap = 0
    self.stats.draw_failures = 0
    self.stats.last_error = nil
    self.stats.last_render_us = 0
    self.stats.truncated = false
    self._recent_errors:clear()
  end

  --- Clear transient active-frame flags (safe on death, zoning, spec swap, or unload).
  function engine:clear()
    self.stats.truncated = false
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
      local dcfg = resolve_drawing_cfg(cfg)
      self.stats.frames = self.stats.frames + 1

      if not dcfg.enabled then
        self.stats.truncated = false
        return {
          ok = true,
          disabled = true,
          truncated = false,
          events_count = 0,
          stats = self:get_stats(),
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
          stats = self:get_stats(),
        }
      end

      local ok_g, g = pcall(self._adapter.get_graphics, self._adapter)
      if not ok_g then
        self.stats.draw_failures = self.stats.draw_failures + 1
        record_error(now, "adapter.get_graphics", g)
        return {
          ok = false,
          err = tostring(g),
          truncated = false,
          events_count = 0,
          stats = self:get_stats(),
        }
      end
      if g == nil then
        self.stats.truncated = false
        return {
          ok = true,
          disabled = false,
          truncated = false,
          events_count = 0,
          stats = self:get_stats(),
        }
      end

      local pal = Palette.resolve(dcfg.preset, dcfg.opacity)
      local sw, sh = read_screen_size(self._adapter)
      local scale = dcfg.scale
      local frame_stats = Primitives.new_stats()
      local budget = {
        remaining = dcfg.maxPrimitivesPerFrame,
        used = 0,
        dropped = 0,
        truncated = false,
      }
      local p_opts = {
        stats = frame_stats,
        budget = budget,
        on_error = function(fn_name, err_msg)
          record_error(now, fn_name, err_msg)
        end,
      }

      -- Gather & filter visual events via EncounterBridge.
      local events = {}
      if type(ctx) == "table" and type(ctx.visual_events) == "table" then
        for i = 1, #ctx.visual_events do
          local ev = ctx.visual_events[i]
          if type(ev) == "table" then
            local allow_exp = (ev.experimental ~= true) or dcfg.showExperimental
            local conf = Geom.is_finite(ev.confidence) and ev.confidence or 1.0
            local allow_low = (conf >= 0.5) or dcfg.showLowConfidence
            if allow_exp and allow_low then
              events[#events + 1] = ev
            end
          end
        end
      else
        local timers, enc_id, inst_name = extract_encounter_inputs(ctx)
        if timers ~= nil then
          events = self._bridge:translate(timers, { drawing = dcfg }, now, {
            encounter_id = enc_id,
            instance_name = inst_name,
            horizon_sec = TIMELINE_HORIZON_SEC,
          })
        end
      end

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
            render_event_world(g, ev, pal, scale, p_opts)
          end
        elseif dcfg.showScreenMarkers then
          if screen_idx < 6 then
            local col = pick_event_color(pal, ev)
            local lbl = decorate_label(ev)
            local pos2d = Geom.V2(screen_x, screen_y + screen_idx * math.floor(22 * scale))
            if ev.remaining_sec ~= nil then
              lbl = string.format("%s (%.1fs)", lbl, math.max(0, ev.remaining_sec))
            end
            Primitives.screen_marker(g, pos2d, lbl, col, {
              stats = frame_stats,
              budget = budget,
              on_error = p_opts.on_error,
              radius = math.floor(6 * scale),
              size = math.floor(13 * scale),
              text_color = pal.get("text"),
            })
            screen_idx = screen_idx + 1
          end
        end
      end

      -- Layer 2: 30s encounter damage timeline overlay.
      if dcfg.showTimeline and budget.remaining > 0 then
        render_timeline(g, events, pal, sw, sh, scale, p_opts)
      end

      local members = extract_roster_members(ctx)

      -- Layer 3: Group positioning / range / LoS display.
      if dcfg.showGroupPositions and budget.remaining > 0 then
        for i = 1, #members do
          if budget.remaining <= 0 then
            budget.truncated = true
            break
          end
          local m = members[i]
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
            Primitives.circle(g, m.pos, 1.1 * scale, col, {
              stats = frame_stats,
              budget = budget,
              on_error = p_opts.on_error,
              thickness = 1.6 * scale,
            })
            Primitives.text(g, tag, Geom.V3(m.pos.x, m.pos.y, (m.pos.z or 0) + 2.0), col, {
              stats = frame_stats,
              budget = budget,
              on_error = p_opts.on_error,
              size = math.floor(12 * scale),
            })
          end
        end
      end

      -- Layer 4: HoT / dispel coverage overlay (spec-agnostic; zero hardcoded spell IDs).
      if dcfg.showHotCoverage and budget.remaining > 0 then
        for i = 1, #members do
          if budget.remaining <= 0 then
            budget.truncated = true
            break
          end
          local m = members[i]
          if type(m) == "table" and not m.dead and not m.ghost and m.pos ~= nil then
            if has_dispellable(m) then
              Primitives.world_marker(g, m.pos, "DISP", pal.get("dispel"), {
                stats = frame_stats,
                budget = budget,
                on_error = p_opts.on_error,
                radius = 1.3 * scale,
                height = 2.6 * scale,
                size = math.floor(12 * scale),
              })
            else
              local hs = hot_status(m)
              if hs == "expiring" then
                Primitives.circle(g, m.pos, 1.4 * scale, pal.get("hot_expiring"), {
                  stats = frame_stats,
                  budget = budget,
                  on_error = p_opts.on_error,
                  thickness = 2.0 * scale,
                })
              elseif hs == "missing" then
                Primitives.circle(g, m.pos, 1.4 * scale, pal.get("hot_missing"), {
                  stats = frame_stats,
                  budget = budget,
                  on_error = p_opts.on_error,
                  thickness = 1.8 * scale,
                })
              elseif hs == "covered" then
                Primitives.circle(g, m.pos, 1.2 * scale, pal.get("hot_covered"), {
                  stats = frame_stats,
                  budget = budget,
                  on_error = p_opts.on_error,
                  thickness = 1.4 * scale,
                  alpha_mult = 0.7,
                })
              end
            end
          end
        end
      end

      -- Layer 5: Self healing & melee range indicator rings.
      if dcfg.showRangeIndicators and budget.remaining > 0 then
        local self_pos = read_player_pos(self._adapter, ctx, members)
        if self_pos ~= nil then
          local rt = (type(cfg) == "table" and type(cfg.runtime) == "table") and cfg.runtime or {}
          local heal_r = clamp((type(ctx) == "table" and ctx.healing_range) or rt.healingRange, 1, 120, 40)
          local melee_r = clamp((type(ctx) == "table" and ctx.melee_range) or rt.meleeRange, 1, 30, 6.5)
          Primitives.range_indicator(g, self_pos, heal_r, pal.get("range_ok"), {
            stats = frame_stats,
            budget = budget,
            on_error = p_opts.on_error,
            thickness = 1.2 * scale,
            alpha_mult = 0.5,
          })
          if budget.remaining > 0 then
            Primitives.range_indicator(g, self_pos, melee_r, pal.get("info"), {
              stats = frame_stats,
              budget = budget,
              on_error = p_opts.on_error,
              thickness = 1.2 * scale,
              alpha_mult = 0.45,
            })
          end
        end
      end

      self.stats.primitives_drawn = self.stats.primitives_drawn + (frame_stats.drawn or 0)
      self.stats.primitives_dropped_cap = self.stats.primitives_dropped_cap + (budget.dropped or 0)
      self.stats.draw_failures = self.stats.draw_failures + (frame_stats.failed or 0)
      self.stats.truncated = (budget.truncated == true)

      return {
        ok = true,
        disabled = false,
        truncated = self.stats.truncated,
        events_count = #events,
        frame_drawn = frame_stats.drawn or 0,
        frame_dropped = budget.dropped or 0,
        frame_failures = frame_stats.failed or 0,
        stats = self:get_stats(),
      }
    end)

    local t_end = read_now_us(self._adapter)
    local elapsed = t_end - t_start
    if Geom.is_finite(elapsed) and elapsed >= 0 then
      self.stats.last_render_us = elapsed
    end

    if not ok_frame then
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
