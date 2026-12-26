--[[ SylvanasHealingSuite — drawing/encounter_bridge.lua
     Translates DBM / BigWigs / LittleWigs addon timers and compiled encounter
     definitions into renderable visual_events.
     HONESTY GUARANTEE: Timer-only alerts with no verified world coordinates
     strictly emit screen-space timeline/banner markers (space = "screen",
     position_known = false, pos = nil). Zero fabricated coordinates; zero regexes;
     zero cast calls.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Geom = require("drawing/geometry")
local Schema = require("drawing/encounter_schema")

local M = {}

local SEVERITY_RANK = {
  low = 1,
  medium = 2,
  high = 3,
  critical = 4,
}

local DEFAULT_ROLE_BY_SEVERITY = {
  low = "info",
  medium = "warning",
  high = "danger",
  critical = "danger",
}

local function compare_events(a, b)
  if a.remaining_sec ~= b.remaining_sec then
    return a.remaining_sec < b.remaining_sec
  end
  local sa = SEVERITY_RANK[a.severity] or 0
  local sb = SEVERITY_RANK[b.severity] or 0
  if sa ~= sb then
    return sa > sb
  end
  return tostring(a.label) < tostring(b.label)
end

local function has_finite_pos(p)
  if type(p) ~= "table" and type(p) ~= "userdata" and type(p) ~= "cdata" then
    return false
  end
  local ok_x, x = pcall(function() return p.x end)
  local ok_y, y = pcall(function() return p.y end)
  local ok_z, z = pcall(function() return p.z end)
  if not (ok_x and ok_y and Geom.is_finite(x) and Geom.is_finite(y)) then
    return false
  end
  if ok_z and z ~= nil and not Geom.is_finite(z) then
    return false
  end
  return true
end

local function safe_num(v, fallback)
  if Geom.is_finite(v) then
    return v
  end
  return fallback
end

local function extract_remaining(timer, now)
  if type(timer) ~= "table" then
    return nil
  end
  local r = timer.remaining_sec
  if r == nil then r = timer.remaining end
  if r == nil then r = timer.eta_sec end
  if r == nil then r = timer.time_left end
  if r == nil then r = timer.sec end
  if r ~= nil and Geom.is_finite(r) then
    return r
  end
  local exp = timer.expires_at
  if exp == nil then exp = timer.end_time end
  if Geom.is_finite(exp) and Geom.is_finite(now) then
    return exp - now
  end
  local d = timer.duration
  if d ~= nil and Geom.is_finite(d) then
    return d
  end
  return nil
end

local function extract_text(timer)
  local s = timer.text
  if s == nil then s = timer.msg end
  if s == nil then s = timer.name end
  if s == nil then s = timer.label end
  if s == nil then return "" end
  return tostring(s)
end

local function normalize_timers(timers)
  local out = {}
  if type(timers) ~= "table" then
    return out
  end
  if #timers > 0 then
    for i = 1, #timers do
      if type(timers[i]) == "table" then
        out[#out + 1] = timers[i]
      end
    end
    return out
  end
  -- Map form (e.g., active_timers[id] = timer).
  local keys = {}
  for k, v in pairs(timers) do
    if type(v) == "table" then
      keys[#keys + 1] = k
    end
  end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for i = 1, #keys do
    out[#out + 1] = timers[keys[i]]
  end
  return out
end

local function entry_in_scope(entry, enc_id, inst_key)
  if enc_id ~= nil and entry.encounter_id == enc_id then
    return true
  end
  if inst_key ~= nil and entry.instance_name ~= nil and string.lower(entry.instance_name) == inst_key then
    return true
  end
  if inst_key ~= nil and entry.encounter and entry.encounter.name ~= nil
      and string.lower(entry.encounter.name) == inst_key then
    return true
  end
  return false
end

local function has_scope_match(library, enc_id, inst_key)
  if not library then return false end
  if enc_id ~= nil and library.by_id and library.by_id[enc_id] ~= nil then
    return true
  end
  if inst_key ~= nil and library.by_instance_name and library.by_instance_name[inst_key] ~= nil then
    return true
  end
  return false
end

local function is_entry_allowed(entry, allow_experimental, allow_low_conf)
  local m = entry.mechanic
  if m.experimental == true and not allow_experimental then
    return false, true
  end
  local conf = safe_num(m.confidence, 0)
  if conf < 0.5 and not allow_low_conf then
    return false, true
  end
  return true, false
end

local function match_mechanic(timer, text_lower, library, enc_id, inst_key, allow_experimental, allow_low_conf)
  if type(library) ~= "table" then
    return nil, false -- (entry, matched_but_filtered)
  end
  local scoped = has_scope_match(library, enc_id, inst_key)
  local saw_filtered = false

  -- 1. Exact spell_id match (only when positive finite integer).
  local sid = timer.spell_id
  if Geom.is_finite(sid) and sid > 0 and sid == math.floor(sid) and type(library.by_spell_id) == "table" then
    local list = library.by_spell_id[sid]
    if type(list) == "table" then
      for i = 1, #list do
        local entry = list[i]
        if (not scoped) or entry_in_scope(entry, enc_id, inst_key) then
          local ok, filtered = is_entry_allowed(entry, allow_experimental, allow_low_conf)
          if ok then
            return entry, false
          elseif filtered then
            saw_filtered = true
          end
        end
      end
    end
  end

  -- 2. Plain lowercase substring match (longest keyword first, zero regex/pattern).
  if text_lower ~= "" and type(library.keyword_index) == "table" then
    local idx = library.keyword_index
    for i = 1, #idx do
      local rec = idx[i]
      local entry = rec.entry
      if (not scoped) or entry_in_scope(entry, enc_id, inst_key) then
        if string.find(text_lower, rec.keyword, 1, true) ~= nil then
          local ok, filtered = is_entry_allowed(entry, allow_experimental, allow_low_conf)
          if ok then
            return entry, false
          elseif filtered then
            saw_filtered = true
          end
        end
      end
    end
    -- If scoped search missed, check if an out-of-scope experimental/low-confidence
    -- entry explicitly owns this keyword so filtered PTR cues do not leak as raw alerts.
    if scoped and not saw_filtered then
      for i = 1, #idx do
        local rec = idx[i]
        local entry = rec.entry
        if string.find(text_lower, rec.keyword, 1, true) ~= nil then
          local m = entry.mechanic
          if (m.experimental == true and not allow_experimental)
              or (safe_num(m.confidence, 0) < 0.5 and not allow_low_conf) then
            saw_filtered = true
            break
          end
        end
      end
    end
  end

  return nil, saw_filtered
end

local function visual_role_default(vis, severity)
  if vis and type(vis.role) == "string" and vis.role ~= "" then
    return vis.role
  end
  if vis and vis.kind == "dispel_alert" then
    return "dispel"
  end
  if vis and vis.kind == "heal_check" then
    return "warning"
  end
  return DEFAULT_ROLE_BY_SEVERITY[severity] or "info"
end

--- Build and compile default Midnight S2 (+ optional S3 PTR) encounter libraries.
function M.build_default_library(opts)
  opts = opts or {}
  local combined = {}
  local load_errors = {}

  local ok_s2, s2 = pcall(require, "data/encounters_midnight_s2")
  if ok_s2 and type(s2) == "table" then
    local raw_s2 = s2.encounters or s2
    for i = 1, #raw_s2 do
      combined[#combined + 1] = raw_s2[i]
    end
  elseif not ok_s2 then
    load_errors[#load_errors + 1] = "s2 load failed: " .. tostring(s2)
  end

  if opts.include_s3 ~= false then
    local ok_s3, s3 = pcall(require, "data/encounters_midnight_s3_ptr")
    if ok_s3 and type(s3) == "table" then
      local raw_s3 = s3.encounters or s3
      for i = 1, #raw_s3 do
        combined[#combined + 1] = raw_s3[i]
      end
    elseif not ok_s3 then
      load_errors[#load_errors + 1] = "s3_ptr load failed: " .. tostring(s3)
    end
  end

  local lib, errs = Schema.compile_library(combined)
  for i = 1, #load_errors do
    errs[#errs + 1] = load_errors[i]
  end
  return lib, errs
end

--- Translate DBM / BigWigs / LittleWigs timers into renderable `visual_events`.
--- Timers without verified world positions strictly emit `space = "screen"`,
--- `position_known = false`, `pos = nil`.
function M.translate(timers, library, cfg, now, opts)
  opts = opts or {}
  local drawing_cfg = (type(cfg) == "table" and type(cfg.drawing) == "table") and cfg.drawing or cfg or {}
  local allow_experimental = drawing_cfg.showExperimental == true
  local allow_low_conf = drawing_cfg.showLowConfidence == true
  local duration_scale = safe_num(drawing_cfg.durationScale, 1.0)
  if duration_scale <= 0 then duration_scale = 1.0 end
  local horizon_sec = safe_num(opts.horizon_sec, 30.0) * duration_scale

  local enc_id = opts.encounter_id
  local inst_key = nil
  if type(opts.instance_name) == "string" and opts.instance_name ~= "" then
    inst_key = string.lower(opts.instance_name)
  end

  local list = normalize_timers(timers)
  local events = {}

  for i = 1, #list do
    local timer = list[i]
    local rem = extract_remaining(timer, now)
    if rem ~= nil and rem >= -0.25 and rem <= horizon_sec then
      local rem_clamped = rem > 0 and rem or 0
      local raw_text = extract_text(timer)
      local text_lower = string.lower(raw_text)
      local source = tostring(timer.source or "addon_timer")
      local total_dur = safe_num(timer.total_duration or timer.max_duration or timer.duration, math.max(rem_clamped, 1.0))
      if total_dur <= 0 then total_dur = math.max(rem_clamped, 1.0) end

      local timer_has_verified_world = (timer.position_known == true)
        and (timer.position_verified ~= false)
        and has_finite_pos(timer.pos)

      local matched, was_filtered = match_mechanic(
        timer, text_lower, library, enc_id, inst_key, allow_experimental, allow_low_conf
      )

      if matched then
        local mech = matched.mechanic
        local enc = matched.encounter
        local conf = safe_num(mech.confidence, 0.5)
        local sev = mech.severity or "medium"
        local is_exp = (mech.experimental == true)
        local label = raw_text ~= "" and raw_text or mech.name

        local visuals = mech.visuals
        local emitted_for_timer = false
        if type(visuals) == "table" then
          for v_idx = 1, #visuals do
            local vis = visuals[v_idx]
            local kind = vis.kind or vis.type or "screen_banner"
            local space = "screen"
            local pos = nil
            local pos_known = false

            -- Honesty rule: never fabricate world coords for timer-only alerts.
            if vis.space == "world" and timer_has_verified_world then
              space = "world"
              pos = Geom.V3(timer.pos.x, timer.pos.y, timer.pos.z or 0)
              pos_known = true
            elseif vis.space == "world" and vis.position_verified == true and has_finite_pos(vis.pos) then
              space = "world"
              pos = Geom.V3(vis.pos.x, vis.pos.y, vis.pos.z or 0)
              pos_known = true
            else
              -- Downgrade unpositioned world specs strictly to screen-space.
              space = "screen"
              pos = nil
              pos_known = false
              if kind == "circle" or kind == "ring" or kind == "line"
                  or kind == "arc" or kind == "cone" or kind == "polygon"
                  or kind == "world_marker" or kind == "range_indicator" then
                kind = "screen_banner"
              end
            end

            events[#events + 1] = {
              id = tostring(timer.id or timer.key or (enc.encounter_id .. ":" .. i .. ":" .. v_idx)),
              encounter_id = enc.encounter_id,
              encounter_name = enc.name,
              instance_name = enc.instance_name or enc.name,
              season = enc.season,
              spell_id = mech.spell_id,
              source = source,
              matched = true,
              kind = kind,
              space = space,
              position_known = pos_known,
              pos = pos,
              yaw = Geom.is_finite(timer.yaw) and timer.yaw or (Geom.is_finite(vis.yaw) and vis.yaw or 0),
              radius = vis.radius,
              inner_r = vis.inner_r,
              outer_r = vis.outer_r,
              length = vis.length,
              width_rad = vis.width_rad,
              arc_rad = vis.arc_rad,
              verts = vis.verts,
              label = vis.label or label,
              mechanic_name = mech.name,
              description = mech.description,
              remaining_sec = rem_clamped,
              duration = safe_num(vis.duration or mech.duration, total_dur),
              severity = sev,
              role = visual_role_default(vis, sev),
              confidence = conf,
              low_confidence = conf < 0.5,
              experimental = is_exp,
              data_source = mech.data_source,
              version_compat = mech.version_compat,
              confirmation = timer.confirmation or (timer.corroborated and "confirmed" or "inferred"),
              corroborated_by = timer.corroborated_by,
              scope = timer.scope or vis.scope or mech.scope,
              exboss_source = timer.exboss_source,
              damage_pattern = timer.damage_pattern or vis.damage_pattern or mech.damage_pattern,
              stack_spread_mode = timer.stack_spread_mode or vis.stack_spread_mode or ((vis.role == "stack" or vis.role == "spread") and vis.role or nil),
            }
            emitted_for_timer = true
          end
        end

        if not emitted_for_timer then
          events[#events + 1] = {
            id = tostring(timer.id or timer.key or (enc.encounter_id .. ":" .. i)),
            encounter_id = enc.encounter_id,
            encounter_name = enc.name,
            season = enc.season,
            spell_id = mech.spell_id,
            source = source,
            matched = true,
            kind = "screen_banner",
            space = "screen",
            position_known = false,
            pos = nil,
            label = label,
            mechanic_name = mech.name,
            description = mech.description,
            remaining_sec = rem_clamped,
            duration = total_dur,
            severity = sev,
            role = DEFAULT_ROLE_BY_SEVERITY[sev] or "info",
            confidence = conf,
            low_confidence = conf < 0.5,
            experimental = is_exp,
            data_source = mech.data_source,
            version_compat = mech.version_compat,
            confirmation = timer.confirmation or (timer.corroborated and "confirmed" or "inferred"),
            corroborated_by = timer.corroborated_by,
            scope = timer.scope or mech.scope,
            exboss_source = timer.exboss_source,
            damage_pattern = timer.damage_pattern or mech.damage_pattern,
            stack_spread_mode = timer.stack_spread_mode,
          }
        end
      elseif not was_filtered then
        -- Unmatched raw addon timer: emit honestly as screen-space only (never invent coords).
        local space = "screen"
        local pos = nil
        local pos_known = false
        local kind = "screen_banner"
        if timer_has_verified_world then
          space = "world"
          pos = Geom.V3(timer.pos.x, timer.pos.y, timer.pos.z or 0)
          pos_known = true
          kind = "world_marker"
        end
        local conf = safe_num(timer.confidence, 0.5)
        local is_exp = timer.experimental == true
        local allow_raw = (not is_exp or allow_experimental) and (conf >= 0.5 or allow_low_conf)
        if allow_raw then
          events[#events + 1] = {
            id = tostring(timer.id or timer.key or ("raw:" .. i)),
            encounter_id = enc_id,
            season = nil,
            spell_id = (Geom.is_finite(timer.spell_id) and timer.spell_id > 0) and timer.spell_id or nil,
            source = source,
            matched = false,
            kind = kind,
            space = space,
            position_known = pos_known,
            pos = pos,
            label = raw_text ~= "" and raw_text or "Upcoming Mechanic",
            mechanic_name = raw_text ~= "" and raw_text or "Upcoming Mechanic",
            description = "Addon timer alert (no verified world coordinates).",
            remaining_sec = rem_clamped,
            duration = total_dur,
            severity = timer.severity or "medium",
            role = timer.role or "info",
            confidence = conf,
            low_confidence = conf < 0.5,
            experimental = is_exp,
            data_source = "addon_timer_raw",
            version_compat = "live",
            confirmation = timer.confirmation or (timer.corroborated and "confirmed" or "uncertain"),
            corroborated_by = timer.corroborated_by,
            scope = timer.scope,
            exboss_source = timer.exboss_source,
            damage_pattern = timer.damage_pattern,
            stack_spread_mode = timer.stack_spread_mode,
          }
        end
      end
    end
  end

  -- Deterministic priority order: soonest first, highest severity first, alphabetical tie-break.
  table.sort(events, compare_events)

  return events
end

--- Create a stateful EncounterBridge wrapping a compiled encounter library.
function M.new(library, opts)
  opts = opts or {}
  local compiled = library
  if compiled == nil and opts.load_defaults ~= false then
    compiled = M.build_default_library({ include_s3 = opts.include_s3 ~= false })
  elseif type(compiled) == "table" and compiled.keyword_index == nil then
    compiled = Schema.compile_library(compiled)
  end

  local bridge = {
    _library = compiled,
  }

  function bridge:set_library(lib)
    if type(lib) == "table" and lib.keyword_index == nil then
      self._library = Schema.compile_library(lib)
    else
      self._library = lib
    end
  end

  function bridge:get_library()
    return self._library
  end

  function bridge:translate(timers, cfg, now, call_opts)
    return M.translate(timers, self._library, cfg, now, call_opts)
  end

  return bridge
end

return M
