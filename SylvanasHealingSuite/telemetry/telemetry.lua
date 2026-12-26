--[[ SylvanasHealingSuite — telemetry/telemetry.lua
     Bounded-memory combat & performance telemetry recorder with configurable
     sampling rate, immediate zero-allocation skip when disabled, automatic
     observed-delta tracking (healing/damage/absorb/aura/phase), unit death
     transition capture with preceding deathLookbackSec event window, dynamic
     sorted aura uptime map, pure diagnostic summaries, and bounded RFC 8259
     JSON, RFC 4180 CSV, and HTML-escaped post-combat audit report exports.
     Strictly informational / manual-control only (zero cast APIs).
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")
local Config = require("core/config")

local M = {}

local MAX_LATENCY_CAP = 512
local MAX_TRACKED_AURAS = 64
local MAX_PREV_MEMBERS = 64
local MAX_DEATH_WINDOW_EVENTS = 40
local HOT_COVERAGE_SHIFT_THRESHOLD = 10.0
local MAX_VALID_DT_SEC = 30.0
local MAX_TEXT_LEN = 240

M.MAX_LATENCY_SAMPLES = MAX_LATENCY_CAP
M.MAX_TRACKED_AURAS = MAX_TRACKED_AURAS
M.MAX_PREV_MEMBERS = MAX_PREV_MEMBERS

local CSV_HEADER = "t,in_combat,profile,season,group_hp_pct,min_hp_pct,shield,mana_pct,hot_cov_pct,action,spell_id,reason_code,confidence,uncertainty,analysis_us,draw_us"

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function clear_table(t)
  for k in pairs(t) do
    t[k] = nil
  end
  return t
end

local function clamp_int(v, lo, hi, fallback)
  local n = Util.safe_num(v, fallback)
  n = math.floor(n)
  if n < lo then return lo end
  if hi ~= nil and n > hi then return hi end
  return n
end

local function trunc_str(v, max_len)
  if v == nil then
    return ""
  end
  local s = tostring(v)
  local cap = max_len or MAX_TEXT_LEN
  if #s > cap then
    return string.sub(s, 1, cap)
  end
  return s
end

local function read_tel_cfg(cfg)
  local defaults = Config.default_config().telemetry
  local src = defaults
  if type(cfg) == "table" then
    if type(cfg.telemetry) == "table" then
      src = cfg.telemetry
    elseif cfg.maxSnapshots ~= nil or cfg.sampleEveryTicks ~= nil or cfg.deathLookbackSec ~= nil then
      src = cfg
    end
  end
  local enabled = true
  if src.enabled == false then
    enabled = false
  end
  return {
    enabled = enabled,
    sampleEveryTicks = clamp_int(src.sampleEveryTicks, 1, 10000, defaults.sampleEveryTicks),
    maxSnapshots = clamp_int(src.maxSnapshots, 1, 10000, defaults.maxSnapshots),
    maxRecommendations = clamp_int(src.maxRecommendations, 1, 10000, defaults.maxRecommendations),
    maxExecutions = clamp_int(src.maxExecutions, 1, 10000, defaults.maxExecutions or 300),
    maxEncounterHistory = clamp_int(src.maxEncounterHistory, 1, 500, defaults.maxEncounterHistory or 24),
    maxEvents = clamp_int(src.maxEvents, 1, 10000, defaults.maxEvents),
    maxCasts = clamp_int(src.maxCasts, 1, 10000, defaults.maxCasts),
    maxDeaths = clamp_int(src.maxDeaths, 1, 1000, defaults.maxDeaths),
    deathLookbackSec = math.max(0, Util.safe_num(src.deathLookbackSec, defaults.deathLookbackSec)),
    maxApiFailures = clamp_int(src.maxApiFailures, 1, 5000, defaults.maxApiFailures),
    maxDrawFailures = clamp_int(src.maxDrawFailures, 1, 5000, defaults.maxDrawFailures),
    maxLatencies = clamp_int(src.maxLatencies, 1, MAX_LATENCY_CAP, MAX_LATENCY_CAP),
  }
end

local function resolve_aura_label(sid, raw_aura, spell_names)
  if type(raw_aura) == "table" and type(raw_aura.name) == "string" and raw_aura.name ~= "" then
    return raw_aura.name
  end
  if type(spell_names) == "table" and sid ~= nil and type(spell_names[sid]) == "string" and spell_names[sid] ~= "" then
    return spell_names[sid]
  end
  if sid ~= nil then
    return "Spell_" .. tostring(sid)
  end
  return ""
end

local function extract_spell_names(active_spec)
  if type(active_spec) ~= "table" then
    return nil
  end
  if type(active_spec.spell_registry) == "table" and type(active_spec.spell_registry.NAMES) == "table" then
    return active_spec.spell_registry.NAMES
  end
  return nil
end

local function extract_watched_aura_set(active_spec)
  if type(active_spec) ~= "table" or type(active_spec.telemetry_auras) ~= "table" then
    return nil
  end
  local set = {}
  local raw = active_spec.telemetry_auras
  local n = #raw
  if n > 0 then
    for i = 1, n do
      local id = raw[i]
      if type(id) == "number" and id > 0 then
        set[id] = true
      end
    end
  end
  for k, v in pairs(raw) do
    if type(k) == "number" and k > 0 and v then
      set[k] = true
    end
  end
  if next(set) == nil then
    return nil
  end
  return set
end

local function make_buf_stat(buf)
  return {
    count = buf:count(),
    capacity = buf:capacity(),
  }
end

local function record_latency_sample(buf, raw_us)
  if not is_finite(raw_us) or raw_us < 0 then
    return false
  end
  buf:push(raw_us)
  return true
end

local function collect_lookback_events(events_buf, death_t, lookback_sec)
  local all = events_buf:to_array()
  local cutoff = death_t - math.max(0, Util.safe_num(lookback_sec, 10.0))
  local matched = {}
  for i = 1, #all do
    local ev = all[i]
    if type(ev) == "table" and is_finite(ev.t) and ev.t >= cutoff and ev.t <= death_t then
      matched[#matched + 1] = ev
    end
  end
  local start_idx = 1
  if #matched > MAX_DEATH_WINDOW_EVENTS then
    start_idx = #matched - MAX_DEATH_WINDOW_EVENTS + 1
  end
  local out = {}
  for i = start_idx, #matched do
    local ev = matched[i]
    out[#out + 1] = {
      t = ev.t,
      kind = ev.kind,
      unit = ev.unit,
      amount = ev.amount,
      detail = ev.detail,
    }
  end
  return Util.json_array(out)
end

local function compute_sorted_aura_uptimes(aura_sec, total_sec)
  local names = Util.table_keys_sorted(aura_sec)
  local map = {}
  local list = {}
  for i = 1, #names do
    local name = names[i]
    local sec = Util.safe_num(aura_sec[name], 0)
    local pct = 0
    if total_sec > 0 then
      pct = Util.round(Util.clamp((sec / total_sec) * 100, 0, 100), 2)
    end
    map[name] = pct
    list[#list + 1] = {
      name = name,
      uptime_sec = Util.round(sec, 3),
      uptime_pct = pct,
    }
  end
  return map, Util.json_array(list)
end

local function fmt_pct(v)
  return string.format("%.1f%%", Util.safe_num(v, 0))
end

local function fmt_us_ms(us)
  local u = Util.safe_num(us, 0)
  return string.format("%.1f us (%.3f ms)", u, u * 0.001)
end

local function build_latency_table_rows(label, stats)
  local esc = Util.html_escape
  return string.format(
    "<tr><td>%s</td><td>%d</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>",
    esc(label),
    clamp_int(stats.count, 0, nil, 0),
    esc(fmt_us_ms(stats.min)),
    esc(fmt_us_ms(stats.median)),
    esc(fmt_us_ms(stats.mean)),
    esc(fmt_us_ms(stats.p95)),
    esc(fmt_us_ms(stats.p99)),
    esc(fmt_us_ms(stats.max))
  )
end

--- Create a new bounded Telemetry instance configured from `cfg.telemetry`.
function M.new(cfg, opts)
  opts = (type(opts) == "table") and opts or {}
  local tcfg = read_tel_cfg(cfg)

  local inst = {
    _cfg = tcfg,
    _enabled = tcfg.enabled,
    _sample_every = tcfg.sampleEveryTicks,
    _death_lookback_sec = tcfg.deathLookbackSec,
    _label = trunc_str(opts.label or "", 120),

    -- Bounded ring buffers
    snapshots = Util.new_ring_buffer(tcfg.maxSnapshots),
    recommendations = Util.new_ring_buffer(tcfg.maxRecommendations),
    executions = Util.new_ring_buffer(tcfg.maxExecutions),
    encounter_history = Util.new_ring_buffer(tcfg.maxEncounterHistory),
    events = Util.new_ring_buffer(tcfg.maxEvents),
    casts = Util.new_ring_buffer(tcfg.maxCasts),
    deaths = Util.new_ring_buffer(tcfg.maxDeaths),
    api_failures = Util.new_ring_buffer(tcfg.maxApiFailures),
    draw_failures = Util.new_ring_buffer(tcfg.maxDrawFailures),
    analysis_latencies = Util.new_ring_buffer(tcfg.maxLatencies),
    draw_latencies = Util.new_ring_buffer(tcfg.maxLatencies),

    -- Internal tracking state (bounded)
    _total_ticks_seen = 0,
    _sampled_ticks = 0,
    _skipped_ticks = 0,
    _last_t = nil,
    _duration_sec = 0,
    _encounter_name = "",
    _last_profile = "",
    _last_season = "",
    _last_phase = nil,
    _phase_transitions = 0,
    _last_hot_cov_pct = nil,
    _last_hot_covered_count = nil,
    _last_in_combat = false,
    _last_mana_pct = nil,
    _last_mana_raw = nil,
    _mana_start_pct = nil,
    _mana_end_pct = nil,
    _mana_spent_pct = 0,
    _mana_gained_pct = 0,
    _mana_spent_raw = 0,
    _mana_gained_raw = 0,
    _last_burn_rate_pct = nil,
    _last_burn_rate_raw = nil,
    _last_cd_util_pct = 0,
    _last_cd_uses_total = 0,
    _last_overheal_pct = 0,
    _last_efficiency_pct = 100,
    _sum_group_hp_pct = 0,
    _sum_hot_cov_pct = 0,
    _sum_confidence = 0,
    _sum_uncertainty = 0,
    _rec_samples = 0,
    _min_hp_seen = nil,
    _observed_healing_total = 0,
    _observed_damage_total = 0,
    _absorb_delta_total = 0,

    -- Lifetime counters (monotonic integers, zero allocation)
    _events_total = 0,
    _casts_total = 0,
    _deaths_total = 0,
    _api_failures_total = 0,
    _draw_failures_total = 0,
    _snapshots_total = 0,
    _recommendations_total = 0,
    _executions_total = 0,
    _executions_dispatched = 0,
    _executions_blocked = 0,
    _encounter_history_total = 0,

    -- Bounded maps
    _prev_members = {},
    _prev_member_count = 0,
    _prev_self_dead = false,
    _aura_uptime_sec = {},
    _aura_count = 0,
    _aura_total_sec = 0,
    _prev_player_auras = {},
    _prev_cd_uses = {},
    _prev_cd_count = 0,
    _seen_auras_scratch = {},
    _last_seen_api_faults = 0,
    _last_seen_draw_faults = 0,
  }

  local function is_effectively_enabled(runtime_cfg)
    if not inst._enabled then
      return false
    end
    if type(runtime_cfg) == "table" and type(runtime_cfg.telemetry) == "table" and runtime_cfg.telemetry.enabled == false then
      return false
    end
    return true
  end

  local function push_event(t_val, kind, unit_name, amount, detail)
    inst._events_total = inst._events_total + 1
    inst.events:push({
      t = t_val,
      kind = trunc_str(kind, 40),
      unit = trunc_str(unit_name, 80),
      amount = is_finite(amount) and Util.round(amount, 2) or 0,
      detail = trunc_str(detail, 180),
    })
  end

  local function record_death_internal(t_val, key, name, role, is_self, hp_before, shield_before, reason)
    local lookback = inst._death_lookback_sec
    local window_events = collect_lookback_events(inst.events, t_val, lookback)
    inst._deaths_total = inst._deaths_total + 1
    inst.deaths:push({
      t = t_val,
      key = trunc_str(key, 80),
      name = trunc_str(name, 80),
      role = trunc_str(role or "unknown", 24),
      is_self = is_self == true,
      hp_pct_before = is_finite(hp_before) and Util.round(hp_before, 2) or 0,
      shield_before = is_finite(shield_before) and Util.round(shield_before, 1) or 0,
      cause_hint = trunc_str(reason or "observed_death_transition", 120),
      lookback_sec = lookback,
      events = window_events,
    })
  end

  local function track_prev_member(key, hp, max_hp, hp_pct, shield, dead, role, name, is_self, t_val)
    local prev = inst._prev_members[key]
    if prev == nil then
      if inst._prev_member_count >= MAX_PREV_MEMBERS then
        -- Evict oldest entry deterministically
        local drop_k = nil
        local oldest = math.huge
        for k, p in pairs(inst._prev_members) do
          if p.t < oldest or (p.t == oldest and tostring(k) < tostring(drop_k)) then
            drop_k = k
            oldest = p.t
          end
        end
        if drop_k ~= nil then
          inst._prev_members[drop_k] = nil
          inst._prev_member_count = math.max(0, inst._prev_member_count - 1)
        end
      end
      prev = {
        hp = hp,
        max_hp = max_hp,
        hp_pct = hp_pct,
        shield = shield,
        dead = dead,
        t = t_val,
      }
      inst._prev_members[key] = prev
      inst._prev_member_count = inst._prev_member_count + 1
      if dead then
        push_event(t_val, "death", name, 0, "observed dead on first sample")
        record_death_internal(t_val, key, name, role, is_self, hp_pct, shield, "observed_dead_initial")
      end
      return
    end

    local dhp = hp - prev.hp
    local dshield = shield - prev.shield

    if not prev.dead and not dead then
      if dhp > 1 then
        inst._observed_healing_total = inst._observed_healing_total + dhp
        push_event(t_val, "heal_delta", name, dhp, string.format("+%.0f HP", dhp))
      elseif dhp < -1 then
        local dmg = -dhp
        inst._observed_damage_total = inst._observed_damage_total + dmg
        push_event(t_val, "damage_delta", name, dmg, string.format("-%.0f HP", dmg))
      end
    elseif not prev.dead and dead then
      if dhp < -1 then
        local dmg = -dhp
        inst._observed_damage_total = inst._observed_damage_total + dmg
        push_event(t_val, "damage_delta", name, dmg, string.format("-%.0f HP (fatal)", dmg))
      end
      push_event(t_val, "death", name, prev.hp, string.format("died from %.1f%% HP", prev.hp_pct))
      record_death_internal(t_val, key, name, role, is_self, prev.hp_pct, prev.shield, "observed_death_transition")
    elseif prev.dead and not dead then
      push_event(t_val, "resurrect", name, hp, string.format("alive at %.1f%% HP", hp_pct))
    end

    if math.abs(dshield) > 1 then
      inst._absorb_delta_total = inst._absorb_delta_total + math.abs(dshield)
      local sign = (dshield > 0) and "+" or ""
      push_event(t_val, "absorb_delta", name, dshield, string.format("shield %s%.0f", sign, dshield))
    end

    prev.hp = hp
    prev.max_hp = max_hp
    prev.hp_pct = hp_pct
    prev.shield = shield
    prev.dead = dead
    prev.t = t_val
  end

  local function prune_stale_prev_members(now_t)
    if inst._prev_member_count <= 40 then
      return
    end
    for k, p in pairs(inst._prev_members) do
      if now_t < p.t or (now_t - p.t) > 60.0 then
        inst._prev_members[k] = nil
        inst._prev_member_count = math.max(0, inst._prev_member_count - 1)
      end
    end
  end

  local function add_aura_uptime(label, dt)
    if label == "" or dt <= 0 then
      return
    end
    local cur = inst._aura_uptime_sec[label]
    if cur ~= nil then
      inst._aura_uptime_sec[label] = cur + dt
      return
    end
    if inst._aura_count >= MAX_TRACKED_AURAS then
      return
    end
    inst._aura_uptime_sec[label] = dt
    inst._aura_count = inst._aura_count + 1
  end

  local function scan_active_auras(combat, members, active_spec, dt, t_val)
    local spell_names = extract_spell_names(active_spec)
    local watched = extract_watched_aura_set(active_spec)
    local seen = inst._seen_auras_scratch
    clear_table(seen)

    -- Track player buffs
    local p_buffs = (type(combat) == "table" and type(combat.buffs) == "table") and combat.buffs or nil
    if p_buffs ~= nil then
      for sid, aura in pairs(p_buffs) do
        local num_sid = (type(sid) == "number") and sid or ((type(aura) == "table") and aura.spell_id or nil)
        if num_sid == nil or watched == nil or watched[num_sid] then
          local label = resolve_aura_label(num_sid, aura, spell_names)
          if label ~= "" then
            seen[label] = true
            if inst._prev_player_auras[label] ~= true then
              push_event(t_val, "aura_gain", combat.name or "player", 1, label)
            end
          end
        end
      end
      for label in pairs(inst._prev_player_auras) do
        if not seen[label] then
          push_event(t_val, "aura_loss", combat.name or "player", 0, label)
        end
      end
      clear_table(inst._prev_player_auras)
      for label in pairs(seen) do
        inst._prev_player_auras[label] = true
      end
    end

    -- Track group HoT / watched auras
    if type(members) == "table" then
      for i = 1, #members do
        local m = members[i]
        if type(m) == "table" and not m.dead and not m.ghost then
          if type(m.hots) == "table" then
            for sid, aura in pairs(m.hots) do
              local num_sid = (type(sid) == "number") and sid or ((type(aura) == "table") and aura.spell_id or nil)
              local label = resolve_aura_label(num_sid, aura, spell_names)
              if label ~= "" then
                seen[label] = true
              end
            end
          end
          if type(m.absorbs) == "table" then
            for sid, aura in pairs(m.absorbs) do
              local num_sid = (type(sid) == "number") and sid or ((type(aura) == "table") and aura.spell_id or nil)
              local label = resolve_aura_label(num_sid, aura, spell_names)
              if label ~= "" then
                seen[label] = true
              end
            end
          end
          if watched ~= nil and type(m.buffs) == "table" then
            for sid, aura in pairs(m.buffs) do
              if type(sid) == "number" and watched[sid] then
                local label = resolve_aura_label(sid, aura, spell_names)
                if label ~= "" then
                  seen[label] = true
                end
              end
            end
          end
        end
      end
    end

    if dt > 0 then
      inst._aura_total_sec = inst._aura_total_sec + dt
      for label in pairs(seen) do
        add_aura_uptime(label, dt)
      end
    end
  end

  local function track_cooldowns(cooldowns, t_val)
    if type(cooldowns) ~= "table" then
      return
    end
    if is_finite(cooldowns.avg_utilization_pct) then
      inst._last_cd_util_pct = Util.clamp(cooldowns.avg_utilization_pct, 0, 100)
    end
    local entries = cooldowns.entries
    if type(entries) ~= "table" then
      return
    end
    local uses_total = 0
    for i = 1, #entries do
      local e = entries[i]
      if type(e) == "table" and type(e.spell_id) == "number" then
        local sid = e.spell_id
        local used = math.max(0, math.floor(Util.safe_num(e.times_used, 0)))
        uses_total = uses_total + used
        local prev = inst._prev_cd_uses[sid]
        if prev == nil then
          if inst._prev_cd_count < 64 then
            inst._prev_cd_uses[sid] = used
            inst._prev_cd_count = inst._prev_cd_count + 1
          end
          if used > 0 then
            inst._casts_total = inst._casts_total + used
            inst.casts:push({
              t = t_val,
              spell_id = sid,
              spell_name = trunc_str(e.name or ("Spell_" .. tostring(sid)), 80),
              target_name = "",
              source = "cooldown_delta",
            })
            push_event(t_val, "cd_used", e.name or ("Spell_" .. tostring(sid)), used, string.format("CD used (%d)", used))
          end
        elseif used > prev then
          local delta = used - prev
          inst._prev_cd_uses[sid] = used
          inst._casts_total = inst._casts_total + delta
          inst.casts:push({
            t = t_val,
            spell_id = sid,
            spell_name = trunc_str(e.name or ("Spell_" .. tostring(sid)), 80),
            target_name = "",
            source = "cooldown_delta",
          })
          push_event(t_val, "cd_used", e.name or ("Spell_" .. tostring(sid)), delta, string.format("CD used (total %d)", used))
        elseif used < prev then
          -- Combat reset cleared CD counters
          inst._prev_cd_uses[sid] = used
        end
      end
    end
    inst._last_cd_uses_total = uses_total
  end

  function inst:is_enabled(runtime_cfg)
    return is_effectively_enabled(runtime_cfg)
  end

  function inst:set_enabled(flag)
    self._enabled = (flag == true)
  end

  function inst:set_sample_rate(n)
    self._sample_every = clamp_int(n, 1, 10000, 1)
    self._cfg.sampleEveryTicks = self._sample_every
  end

  function inst:set_label(label)
    self._label = trunc_str(label, 120)
  end

  function inst:record_event(kind, data_or_detail, t_val)
    if not self._enabled then
      return false
    end
    local ts = is_finite(t_val) and t_val or (self._last_t or 0)
    if type(data_or_detail) == "table" then
      push_event(ts, kind, data_or_detail.unit or data_or_detail.name or "", data_or_detail.amount or 0, data_or_detail.detail or data_or_detail.message or "")
    else
      push_event(ts, kind, "", 0, data_or_detail or "")
    end
    return true
  end

  function inst:record_cast(spell_id, spell_name, target_name, t_val, source)
    if not self._enabled then
      return false
    end
    local ts = is_finite(t_val) and t_val or (self._last_t or 0)
    self._casts_total = self._casts_total + 1
    self.casts:push({
      t = ts,
      spell_id = clamp_int(spell_id, 0, nil, 0),
      spell_name = trunc_str(spell_name or ("Spell_" .. tostring(spell_id or 0)), 80),
      target_name = trunc_str(target_name or "", 80),
      source = trunc_str(source or "observed_cast", 40),
    })
    return true
  end

  function inst:on_spell_cast(spell_id, caster, target, t_val, spell_name)
    if not self._enabled then
      return false
    end
    local target_name = ""
    if type(target) == "string" then
      target_name = target
    elseif type(target) == "table" then
      if type(target.name) == "string" then
        target_name = target.name
      elseif type(target.get_name) == "function" then
        local ok, n = pcall(target.get_name, target)
        if ok and type(n) == "string" then
          target_name = n
        end
      end
    end
    local src = (caster == "player" or caster == nil) and "player_cast" or "unit_cast"
    return self:record_cast(spell_id, spell_name, target_name, t_val, src)
  end

  function inst:record_death(member_or_info, t_val)
    if not self._enabled then
      return false
    end
    local info = (type(member_or_info) == "table") and member_or_info or {}
    local ts = is_finite(t_val) and t_val or (self._last_t or 0)
    local key = info.key or info.name or "unknown"
    local name = info.name or key
    local role = info.role or "unknown"
    local is_self = info.is_self == true
    local hp_before = Util.safe_num(info.hp_pct_before or info.hp_pct, 0)
    local shield_before = Util.safe_num(info.shield_before or info.shield, 0)
    local reason = info.cause_hint or info.reason or "explicit_death_record"
    push_event(ts, "death", name, hp_before, reason)
    record_death_internal(ts, key, name, role, is_self, hp_before, shield_before, reason)
    return true
  end

  function inst:record_api_failure(source, err, t_val, detail)
    if not self._enabled then
      return false
    end
    local ts = is_finite(t_val) and t_val or (self._last_t or 0)
    self._api_failures_total = self._api_failures_total + 1
    self.api_failures:push({
      t = ts,
      source = trunc_str(source or "api", 80),
      error = trunc_str(err or "unknown error", 200),
      detail = trunc_str(detail or "", 160),
    })
    return true
  end

  function inst:record_draw_failure(source, err, t_val, detail)
    if not self._enabled then
      return false
    end
    local ts = is_finite(t_val) and t_val or (self._last_t or 0)
    self._draw_failures_total = self._draw_failures_total + 1
    self.draw_failures:push({
      t = ts,
      source = trunc_str(source or "draw", 80),
      error = trunc_str(err or "unknown error", 200),
      detail = trunc_str(detail or "", 160),
    })
    return true
  end

  function inst:record_latency(kind, elapsed_us)
    if not self._enabled then
      return false
    end
    if kind == "analysis" then
      return record_latency_sample(self.analysis_latencies, elapsed_us)
    elseif kind == "draw" then
      return record_latency_sample(self.draw_latencies, elapsed_us)
    end
    return false
  end

  function inst:record_execution(exec_res)
    if not self._enabled or type(exec_res) ~= "table" then
      return false
    end
    local ts = is_finite(exec_res.t) and exec_res.t or (is_finite(exec_res.at) and exec_res.at or (self._last_t or 0))
    local dispatched = (exec_res.executed == true) or (exec_res.dispatched == true)
    local status = trunc_str(exec_res.status or "unknown", 32)
    local rcode = trunc_str(exec_res.reason_code or "", 64)
    self._executions_total = self._executions_total + 1
    if dispatched then
      self._executions_dispatched = self._executions_dispatched + 1
    elseif status == "rejected" or status == "blocked" or status == "failed" or status == "paused" then
      self._executions_blocked = self._executions_blocked + 1
    end
    self.executions:push({
      t = Util.round(ts, 3),
      status = status,
      mode = trunc_str(exec_res.mode or "manual", 24),
      backend = trunc_str(exec_res.backend or "", 32),
      reason_code = rcode,
      spell_id = clamp_int(exec_res.spell_id, 0, nil, 0),
      target_key = trunc_str(exec_res.target_key or "", 80),
      dispatched = dispatched,
      paused = (exec_res.paused == true) or (rcode == "REJECT_PAUSED"),
      gate = trunc_str(exec_res.gate or "", 40),
    })
    return true
  end

  function inst:record_encounter_history(summary)
    if not self._enabled or type(summary) ~= "table" then
      return false
    end
    self._encounter_history_total = self._encounter_history_total + 1
    self.encounter_history:push({
      encounter_id = clamp_int(summary.encounter_id, 0, nil, 0),
      encounter_name = trunc_str(summary.encounter_name or "", 80),
      instance_name = trunc_str(summary.instance_name or "", 80),
      started_at = is_finite(summary.started_at) and Util.round(summary.started_at, 2) or 0,
      ended_at = is_finite(summary.ended_at) and Util.round(summary.ended_at, 2) or 0,
      duration_sec = is_finite(summary.duration_sec) and Util.round(summary.duration_sec, 2) or 0,
      peak_events = clamp_int(summary.peak_events, 0, nil, 0),
      total_deduped = clamp_int(summary.total_deduped, 0, nil, 0),
      total_rescheduled = clamp_int(summary.total_rescheduled, 0, nil, 0),
      total_cancelled = clamp_int(summary.total_cancelled, 0, nil, 0),
      total_gaps = clamp_int(summary.total_gaps, 0, nil, 0),
      phases_seen = clamp_int(summary.phases_seen, 0, nil, 0),
    })
    return true
  end

  --- Record one runtime tick snapshot. Immediately returns false with zero
  --- allocations when disabled or skipped by `sampleEveryTicks`.
  function inst:record(payload)
    if not self._enabled then
      return false
    end
    if type(payload) ~= "table" then
      return false
    end
    local rcfg = payload.cfg or payload.config
    if type(rcfg) == "table" and type(rcfg.telemetry) == "table" and rcfg.telemetry.enabled == false then
      return false
    end

    self._total_ticks_seen = self._total_ticks_seen + 1
    if self._sample_every > 1 and ((self._total_ticks_seen - 1) % self._sample_every) ~= 0 then
      self._skipped_ticks = self._skipped_ticks + 1
      return false
    end

    local combat = payload.combat
    local roster = payload.roster or payload.group
    local health = payload.health
    local mana = payload.mana
    local cooldowns = payload.cooldowns
    local encounter = payload.encounter
    local prediction = payload.prediction
    local rec = payload.recommendation or payload.rec
    local active_spec = payload.active_spec

    local t_val = payload.t
    if not is_finite(t_val) then
      if type(combat) == "table" and is_finite(combat.now) then
        t_val = combat.now
      elseif type(roster) == "table" and is_finite(roster.updated_at) then
        t_val = roster.updated_at
      elseif self._last_t ~= nil then
        t_val = self._last_t
      else
        t_val = 0
      end
    end

    local dt = 0
    if self._last_t ~= nil then
      if t_val >= self._last_t then
        local raw_dt = t_val - self._last_t
        if raw_dt <= MAX_VALID_DT_SEC then
          dt = raw_dt
          self._duration_sec = self._duration_sec + dt
        end
      else
        -- Backward clock jump: reset previous delta trackers cleanly
        clear_table(self._prev_members)
        self._prev_member_count = 0
      end
    end
    self._last_t = t_val
    self._sampled_ticks = self._sampled_ticks + 1

    local in_combat = (type(combat) == "table" and combat.in_combat == true) or (payload.in_combat == true)
    if in_combat ~= self._last_in_combat then
      push_event(t_val, in_combat and "combat_start" or "combat_end", "", 0, in_combat and "entered combat" or "left combat")
      self._last_in_combat = in_combat
    end

    local profile_name = ""
    local season_mode = ""
    if type(rcfg) == "table" then
      if type(rcfg.activeProfile) == "string" then
        profile_name = rcfg.activeProfile
      end
      if type(rcfg.seasonMode) == "string" then
        season_mode = rcfg.seasonMode
      end
    end
    if type(rec) == "table" then
      if season_mode == "" and type(rec.season_mode) == "string" then
        season_mode = rec.season_mode
      elseif season_mode == "" and type(rec.mistweaver_diag) == "table" and type(rec.mistweaver_diag.season_mode) == "string" then
        season_mode = rec.mistweaver_diag.season_mode
      end
    end
    if profile_name ~= "" then self._last_profile = profile_name end
    if season_mode ~= "" then self._last_season = season_mode end

    -- Group health aggregates
    local group_hp_pct = 100
    if type(health) == "table" and is_finite(health.mean_hp_pct) then
      group_hp_pct = health.mean_hp_pct
    elseif type(roster) == "table" and is_finite(roster.avg_hp_pct) then
      group_hp_pct = roster.avg_hp_pct
    elseif is_finite(payload.group_hp_pct) then
      group_hp_pct = payload.group_hp_pct
    end

    local min_hp_pct = group_hp_pct
    if type(health) == "table" and is_finite(health.min_hp_pct) then
      min_hp_pct = health.min_hp_pct
    elseif type(roster) == "table" and is_finite(roster.lowest_hp_pct) then
      min_hp_pct = roster.lowest_hp_pct
    elseif is_finite(payload.min_hp_pct) then
      min_hp_pct = payload.min_hp_pct
    end

    local total_shield = 0
    if type(health) == "table" and is_finite(health.total_shield) then
      total_shield = health.total_shield
    elseif is_finite(payload.shield) then
      total_shield = payload.shield
    end

    local hot_cov_pct = 0
    local hot_covered_count = nil
    if type(health) == "table" and is_finite(health.hot_coverage_pct) then
      hot_cov_pct = health.hot_coverage_pct
      if is_finite(health.hot_covered_count) then
        hot_covered_count = health.hot_covered_count
      end
    elseif is_finite(payload.hot_cov_pct) then
      hot_cov_pct = payload.hot_cov_pct
    end

    if type(health) == "table" and type(health.healing_efficiency) == "table" then
      local he = health.healing_efficiency
      if is_finite(he.estimated_overheal_pct) then
        self._last_overheal_pct = he.estimated_overheal_pct
      end
      if is_finite(he.efficiency_pct) then
        self._last_efficiency_pct = he.efficiency_pct
      end
    end

    self._sum_group_hp_pct = self._sum_group_hp_pct + group_hp_pct
    self._sum_hot_cov_pct = self._sum_hot_cov_pct + hot_cov_pct
    if self._min_hp_seen == nil or min_hp_pct < self._min_hp_seen then
      self._min_hp_seen = min_hp_pct
    end

    -- HoT coverage shift events
    if self._last_hot_cov_pct ~= nil then
      local shift = hot_cov_pct - self._last_hot_cov_pct
      if math.abs(shift) >= HOT_COVERAGE_SHIFT_THRESHOLD then
        push_event(t_val, "aura_coverage", "group", shift, string.format("HoT coverage %.1f%% -> %.1f%%", self._last_hot_cov_pct, hot_cov_pct))
      end
    end
    self._last_hot_cov_pct = hot_cov_pct
    self._last_hot_covered_count = hot_covered_count

    -- Mana tracking
    local mana_pct = 0
    local mana_raw = nil
    if type(mana) == "table" then
      if is_finite(mana.mana_pct) then mana_pct = mana.mana_pct end
      if is_finite(mana.mana) then mana_raw = mana.mana end
      if is_finite(mana.net_pct_per_sec) then self._last_burn_rate_pct = mana.net_pct_per_sec end
      if is_finite(mana.net_mana_per_sec) then self._last_burn_rate_raw = mana.net_mana_per_sec end
    elseif type(combat) == "table" then
      if is_finite(combat.mana_pct) then mana_pct = combat.mana_pct end
      if is_finite(combat.mana) then mana_raw = combat.mana end
    elseif is_finite(payload.mana_pct) then
      mana_pct = payload.mana_pct
    end

    if self._mana_start_pct == nil then
      self._mana_start_pct = mana_pct
    end
    self._mana_end_pct = mana_pct
    if self._last_mana_pct ~= nil then
      local dm = mana_pct - self._last_mana_pct
      if dm < -0.01 then
        self._mana_spent_pct = self._mana_spent_pct + (-dm)
      elseif dm > 0.01 then
        self._mana_gained_pct = self._mana_gained_pct + dm
      end
    end
    self._last_mana_pct = mana_pct
    if mana_raw ~= nil then
      if self._last_mana_raw ~= nil then
        local dmr = mana_raw - self._last_mana_raw
        if dmr < -1 then
          self._mana_spent_raw = self._mana_spent_raw + (-dmr)
        elseif dmr > 1 then
          self._mana_gained_raw = self._mana_gained_raw + dmr
        end
      end
      self._last_mana_raw = mana_raw
    end

    -- Encounter phase tracking
    if type(encounter) == "table" then
      if type(encounter.encounter_name) == "string" and encounter.encounter_name ~= "" then
        self._encounter_name = encounter.encounter_name
      end
      if encounter.phase ~= nil then
        if self._last_phase ~= nil and encounter.phase ~= self._last_phase then
          self._phase_transitions = self._phase_transitions + 1
          push_event(t_val, "phase_change", "encounter", tonumber(encounter.phase) or 0,
            string.format("phase %s -> %s (%s)", tostring(self._last_phase), tostring(encounter.phase), tostring(encounter.phase_reason or "")))
        end
        self._last_phase = encounter.phase
      end
      if is_finite(encounter.fault_count) and encounter.fault_count > self._last_seen_api_faults then
        local new_faults = encounter.fault_count - self._last_seen_api_faults
        self._last_seen_api_faults = encounter.fault_count
        self:record_api_failure("encounter_state", "enemy read fault(s): " .. tostring(new_faults), t_val)
      end
    end

    -- Per-member observed deltas & automatic death detection (BEFORE recording snapshot)
    local members = (type(roster) == "table" and type(roster.members) == "table") and roster.members or nil
    if members ~= nil then
      prune_stale_prev_members(t_val)
      for i = 1, #members do
        local m = members[i]
        if type(m) == "table" then
          local key = m.key or m.name or ("Member" .. tostring(i))
          local name = m.name or key
          local hp = math.max(0, Util.safe_num(m.hp, 0))
          local max_hp = math.max(0, Util.safe_num(m.max_hp, 0))
          local hp_pct = Util.clamp(Util.safe_num(m.hp_pct, (max_hp > 0) and (hp / max_hp * 100) or 100), 0, 100)
          local shield = math.max(0, Util.safe_num(m.shield, 0))
          local dead = (m.dead == true) or (m.ghost == true)
          track_prev_member(key, hp, max_hp, hp_pct, shield, dead, m.role, name, m.is_self == true, t_val)
        end
      end
    elseif type(combat) == "table" then
      local self_dead = (combat.dead == true) or (combat.ghost == true)
      if self_dead and not self._prev_self_dead then
        push_event(t_val, "death", combat.name or "player", 0, "local player died")
        record_death_internal(t_val, combat.name or "player", combat.name or "player", "healer", true, combat.hp_pct or 0, combat.shield or 0, "local_player_death")
      end
      self._prev_self_dead = self_dead
    end

    -- Dynamic aura uptime tracking
    scan_active_auras(combat, members, active_spec, dt, t_val)

    -- Cooldown utilization & CD usage events
    track_cooldowns(cooldowns, t_val)

    -- Latency tracking (analysis vs draw separated; never push bogus 0 when omitted)
    local analysis_us = is_finite(payload.analysis_us) and payload.analysis_us or nil
    if analysis_us == nil and type(rec) == "table" and is_finite(rec.eval_time_us) then
      analysis_us = rec.eval_time_us
    end
    local draw_us = is_finite(payload.draw_us) and payload.draw_us or nil
    if analysis_us ~= nil then
      record_latency_sample(self.analysis_latencies, analysis_us)
    end
    if draw_us ~= nil then
      record_latency_sample(self.draw_latencies, draw_us)
    end

    -- Inline API / draw failures if provided
    if type(payload.api_failures) == "table" then
      for i = 1, #payload.api_failures do
        local f = payload.api_failures[i]
        if type(f) == "table" then
          self:record_api_failure(f.source, f.error or f.err, f.t or t_val, f.detail)
        else
          self:record_api_failure("api", tostring(f), t_val)
        end
      end
    end
    if type(payload.draw_failures) == "table" then
      for i = 1, #payload.draw_failures do
        local f = payload.draw_failures[i]
        if type(f) == "table" then
          self:record_draw_failure(f.source or f.fn, f.error or f.err, f.t or t_val, f.detail)
        else
          self:record_draw_failure("draw", tostring(f), t_val)
        end
      end
    end
    if type(payload.draw_stats) == "table" and is_finite(payload.draw_stats.draw_failures) then
      if payload.draw_stats.draw_failures > self._last_seen_draw_faults then
        local df_delta = payload.draw_stats.draw_failures - self._last_seen_draw_faults
        self._last_seen_draw_faults = payload.draw_stats.draw_failures
        self:record_draw_failure("draw_engine", tostring(payload.draw_stats.last_error or ("draw failures +" .. tostring(df_delta))), t_val)
      end
    end

    -- Recommendation capture
    local action = ""
    local spell_id = 0
    local reason_code = ""
    local confidence = 0
    local uncertainty = 0
    if type(rec) == "table" then
      action = trunc_str(rec.action_id or "none", 64)
      spell_id = clamp_int(rec.spell_id, 0, nil, 0)
      reason_code = trunc_str(rec.reason_code or "", 64)
      confidence = Util.clamp(Util.safe_num(rec.confidence, 0), 0, 1)
      uncertainty = Util.clamp(Util.safe_num(rec.uncertainty, 1 - confidence), 0, 1)
      self._sum_confidence = self._sum_confidence + confidence
      self._sum_uncertainty = self._sum_uncertainty + uncertainty
      self._rec_samples = self._rec_samples + 1
      self._recommendations_total = self._recommendations_total + 1
      self.recommendations:push({
        t = t_val,
        action_id = action,
        spell_id = spell_id,
        spell_name = trunc_str(rec.spell_name or "", 80),
        category = trunc_str(rec.category or "", 40),
        target_name = trunc_str(rec.target_name or "", 80),
        reason_code = reason_code,
        reason = trunc_str(rec.reason or "", 200),
        confidence = Util.round(confidence, 4),
        uncertainty = Util.round(uncertainty, 4),
        confidence_band = trunc_str(rec.confidence_band or "", 24),
        manual_control = true,
      })
    elseif type(prediction) == "table" and type(prediction.primary) == "table" then
      confidence = Util.clamp(Util.safe_num(prediction.primary.confidence, 0), 0, 1)
      uncertainty = Util.clamp(Util.safe_num(prediction.primary.uncertainty, 1 - confidence), 0, 1)
    end

    -- Snapshot record
    self._snapshots_total = self._snapshots_total + 1
    self.snapshots:push({
      t = Util.round(t_val, 3),
      in_combat = in_combat,
      profile = profile_name,
      season = season_mode,
      group_hp_pct = Util.round(group_hp_pct, 2),
      min_hp_pct = Util.round(min_hp_pct, 2),
      shield = Util.round(total_shield, 1),
      mana_pct = Util.round(mana_pct, 2),
      hot_cov_pct = Util.round(hot_cov_pct, 2),
      action = action,
      spell_id = spell_id,
      reason_code = reason_code,
      confidence = Util.round(confidence, 4),
      uncertainty = Util.round(uncertainty, 4),
      analysis_us = Util.round(analysis_us or 0, 2),
      draw_us = Util.round(draw_us or 0, 2),
      phase = encounter and encounter.phase or nil,
    })

    return true
  end

  --- Pure zero-side-effect diagnostic summary of buffer fills, capacities,
  --- error/death/failure counts, and latency percentiles.
  function inst:diagnostic_summary()
    local a_pct = Util.percentiles(self.analysis_latencies:to_array())
    local d_pct = Util.percentiles(self.draw_latencies:to_array())
    return {
      enabled = self._enabled,
      sample_every_ticks = self._sample_every,
      death_lookback_sec = self._death_lookback_sec,
      total_ticks_seen = self._total_ticks_seen,
      sampled_ticks = self._sampled_ticks,
      skipped_ticks = self._skipped_ticks,
      buffers = {
        snapshots = make_buf_stat(self.snapshots),
        recommendations = make_buf_stat(self.recommendations),
        executions = make_buf_stat(self.executions),
        encounter_history = make_buf_stat(self.encounter_history),
        events = make_buf_stat(self.events),
        casts = make_buf_stat(self.casts),
        deaths = make_buf_stat(self.deaths),
        api_failures = make_buf_stat(self.api_failures),
        draw_failures = make_buf_stat(self.draw_failures),
        analysis_latencies = make_buf_stat(self.analysis_latencies),
        draw_latencies = make_buf_stat(self.draw_latencies),
      },
      counts = {
        snapshots = self.snapshots:count(),
        recommendations = self.recommendations:count(),
        executions = self.executions:count(),
        encounter_history = self.encounter_history:count(),
        events = self.events:count(),
        casts = self.casts:count(),
        deaths = self.deaths:count(),
        api_failures = self.api_failures:count(),
        draw_failures = self.draw_failures:count(),
        total_snapshots = self._snapshots_total,
        total_recommendations = self._recommendations_total,
        total_executions = self._executions_total,
        total_executions_dispatched = self._executions_dispatched,
        total_executions_blocked = self._executions_blocked,
        total_encounter_history = self._encounter_history_total,
        total_events = self._events_total,
        total_casts = self._casts_total,
        total_deaths = self._deaths_total,
        total_api_failures = self._api_failures_total,
        total_draw_failures = self._draw_failures_total,
      },
      death_count = self.deaths:count(),
      api_failure_count = self.api_failures:count(),
      draw_failure_count = self.draw_failures:count(),
      tracked_auras_count = self._aura_count,
      tracked_members_count = self._prev_member_count,
      analysis_percentiles = a_pct,
      draw_percentiles = d_pct,
    }
  end

  --- Aggregate post-combat / session summary.
  function inst:summary()
    local a_pct = Util.percentiles(self.analysis_latencies:to_array())
    local d_pct = Util.percentiles(self.draw_latencies:to_array())
    local aura_map, aura_list = compute_sorted_aura_uptimes(self._aura_uptime_sec, self._aura_total_sec)
    local sc = self._sampled_ticks
    local mean_hp = (sc > 0) and (self._sum_group_hp_pct / sc) or 0
    local mean_hot = (sc > 0) and (self._sum_hot_cov_pct / sc) or 0
    local avg_conf = (self._rec_samples > 0) and (self._sum_confidence / self._rec_samples) or 0
    local avg_unc = (self._rec_samples > 0) and (self._sum_uncertainty / self._rec_samples) or 0
    local mana_start = self._mana_start_pct or 0
    local mana_end = self._mana_end_pct or 0
    local burn_pct_s = 0
    local burn_raw_s = 0
    if self._duration_sec > 0.001 then
      burn_pct_s = self._mana_spent_pct / self._duration_sec
      burn_raw_s = self._mana_spent_raw / self._duration_sec
    elseif self._last_burn_rate_pct ~= nil then
      burn_pct_s = self._last_burn_rate_pct
      burn_raw_s = self._last_burn_rate_raw or 0
    end

    return {
      suite = Config.SUITE_NAME,
      version = Config.SUITE_VERSION,
      manual_control = true,
      enabled = self._enabled,
      label = self._label,
      encounter_name = self._encounter_name,
      profile = self._last_profile,
      season_mode = self._last_season,
      duration_sec = Util.round(self._duration_sec, 3),
      sample_count = self.snapshots:count(),
      sampled_ticks = sc,
      total_ticks_seen = self._total_ticks_seen,
      skipped_ticks = self._skipped_ticks,
      mean_group_hp_pct = Util.round(mean_hp, 2),
      min_hp_pct = Util.round(self._min_hp_seen or 0, 2),
      hot_coverage_pct = Util.round(mean_hot, 2),
      overheal_est_pct = Util.round(self._last_overheal_pct, 2),
      efficiency_pct = Util.round(self._last_efficiency_pct, 2),
      observed_healing_total = Util.round(self._observed_healing_total, 1),
      observed_damage_total = Util.round(self._observed_damage_total, 1),
      absorb_delta_total = Util.round(self._absorb_delta_total, 1),
      mana_start_pct = Util.round(mana_start, 2),
      mana_end_pct = Util.round(mana_end, 2),
      mana_burn_per_sec = Util.round(burn_pct_s, 4),
      mana_burn_raw_per_sec = Util.round(burn_raw_s, 2),
      mana_spent_pct = Util.round(self._mana_spent_pct, 2),
      mana_gained_pct = Util.round(self._mana_gained_pct, 2),
      cd_utilization_pct = Util.round(self._last_cd_util_pct, 2),
      cd_uses_total = self._last_cd_uses_total,
      avg_confidence = Util.round(avg_conf, 4),
      avg_uncertainty = Util.round(avg_unc, 4),
      phase_transitions = self._phase_transitions,
      last_phase = self._last_phase,
      aura_uptimes_pct = aura_map,
      aura_uptimes_sorted = aura_list,
      death_count = self.deaths:count(),
      deaths_total = self._deaths_total,
      cast_count = self.casts:count(),
      casts_total = self._casts_total,
      event_count = self.events:count(),
      events_total = self._events_total,
      executions_total = self._executions_total,
      executions_dispatched = self._executions_dispatched,
      executions_blocked = self._executions_blocked,
      encounter_history_count = self.encounter_history:count(),
      api_failure_count = self.api_failures:count(),
      api_failures_total = self._api_failures_total,
      draw_failure_count = self.draw_failures:count(),
      draw_failures_total = self._draw_failures_total,
      analysis_percentiles = a_pct,
      draw_percentiles = d_pct,
      analysis_p95_us = Util.round(a_pct.p95, 2),
      draw_p95_us = Util.round(d_pct.p95, 2),
      measurement_notes = Util.json_array({
        "healing/damage/absorb/overheal metrics are observed HP/shield deltas (no exact combat log)",
        "manual_control=true enforced; zero automated cast calls",
      }),
    }
  end

  --- Export bounded RFC 8259 JSON payload using Util.encode_json and Util.json_array.
  function inst:export_json()
    local deaths_arr = self.deaths:to_array()
    for i = 1, #deaths_arr do
      local d = deaths_arr[i]
      if type(d) == "table" then
        d.events = Util.json_array(d.events or {})
      end
    end
    local payload = {
      suite = Config.SUITE_NAME,
      version = Config.SUITE_VERSION,
      manual_control = true,
      summary = self:summary(),
      diagnostics = self:diagnostic_summary(),
      snapshots = Util.json_array(self.snapshots:to_array()),
      recommendations = Util.json_array(self.recommendations:to_array()),
      executions = Util.json_array(self.executions:to_array()),
      encounter_history = Util.json_array(self.encounter_history:to_array()),
      events = Util.json_array(self.events:to_array()),
      casts = Util.json_array(self.casts:to_array()),
      deaths = Util.json_array(deaths_arr),
      api_failures = Util.json_array(self.api_failures:to_array()),
      draw_failures = Util.json_array(self.draw_failures:to_array()),
    }
    return Util.encode_json(payload)
  end

  --- Export bounded RFC 4180 CSV snapshot table.
  function inst:export_csv()
    local rows = { CSV_HEADER }
    local snaps = self.snapshots:to_array()
    local esc = Util.csv_escape
    for i = 1, #snaps do
      local s = snaps[i]
      rows[#rows + 1] = table.concat({
        esc(Util.fmt_num(s.t)),
        esc(s.in_combat and "true" or "false"),
        esc(s.profile),
        esc(s.season),
        esc(Util.fmt_num(s.group_hp_pct)),
        esc(Util.fmt_num(s.min_hp_pct)),
        esc(Util.fmt_num(s.shield)),
        esc(Util.fmt_num(s.mana_pct)),
        esc(Util.fmt_num(s.hot_cov_pct)),
        esc(s.action),
        esc(Util.fmt_num(s.spell_id)),
        esc(s.reason_code),
        esc(Util.fmt_num(s.confidence)),
        esc(Util.fmt_num(s.uncertainty)),
        esc(Util.fmt_num(s.analysis_us)),
        esc(Util.fmt_num(s.draw_us)),
      }, ",")
    end
    return table.concat(rows, "\n")
  end

  --- Export self-contained HTML-escaped post-combat audit report.
  function inst:export_html()
    local esc = Util.html_escape
    local sum = self:summary()
    local parts = {}
    local function push(s)
      parts[#parts + 1] = s
    end

    local title = Config.SUITE_NAME .. " — Post-Combat Audit Report"
    if sum.encounter_name ~= "" then
      title = title .. " (" .. sum.encounter_name .. ")"
    end

    push("<!DOCTYPE html>")
    push('<html lang="en"><head><meta charset="utf-8">')
    push("<title>" .. esc(title) .. "</title>")
    push("<style>")
    push("body{font-family:system-ui,-apple-system,sans-serif;background:#111827;color:#f3f4f6;margin:0;padding:24px;line-height:1.4}")
    push("h1,h2{margin:0 0 12px 0;color:#e5e7eb}h2{margin-top:24px;font-size:1.15rem;border-bottom:1px solid #374151;padding-bottom:6px}")
    push(".meta{color:#9ca3af;font-size:0.9rem;margin-bottom:18px}")
    push(".grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(190px,1fr));gap:12px;margin-bottom:16px}")
    push(".card{background:#1f2937;border:1px solid #374151;border-radius:8px;padding:12px}")
    push(".card .k{color:#9ca3af;font-size:0.8rem}.card .v{font-size:1.2rem;font-weight:600;color:#f9fafb;margin-top:4px}")
    push(".bar{background:#374151;height:6px;border-radius:4px;overflow:hidden;margin-top:6px}.bar>div{background:#10b981;height:100%}")
    push("table{width:100%;border-collapse:collapse;background:#1f2937;border:1px solid #374151;border-radius:8px;overflow:hidden;margin-top:8px;font-size:0.88rem}")
    push("th,td{padding:8px 10px;border-bottom:1px solid #374151;text-align:left;vertical-align:top}")
    push("th{background:#111827;color:#d1d5db;font-weight:600}.muted{color:#9ca3af}.warn{color:#f59e0b}.err{color:#ef4444}")
    push("ul.ev{margin:4px 0 0 16px;padding:0;font-size:0.82rem;color:#d1d5db}")
    push("footer{margin-top:28px;color:#9ca3af;font-size:0.8rem;border-top:1px solid #374151;padding-top:10px}")
    push("</style></head><body>")

    push("<h1>" .. esc(title) .. "</h1>")
    push(string.format(
      '<div class="meta">Version: %s | Profile: %s | Season: %s | Duration: %.1fs | Samples: %d/%d | Manual Control Only: true</div>',
      esc(sum.version),
      esc(sum.profile ~= "" and sum.profile or "unspecified"),
      esc(sum.season_mode ~= "" and sum.season_mode or "unspecified"),
      sum.duration_sec,
      sum.sampled_ticks,
      sum.total_ticks_seen
    ))

    -- Overview KPI cards
    push('<div class="grid">')
    local kpis = {
      { "Mean Group HP", fmt_pct(sum.mean_group_hp_pct) },
      { "Lowest HP Seen", fmt_pct(sum.min_hp_pct) },
      { "HoT Coverage", fmt_pct(sum.hot_coverage_pct) },
      { "Mana Start / End", fmt_pct(sum.mana_start_pct) .. " -> " .. fmt_pct(sum.mana_end_pct) },
      { "Mana Burn", string.format("%.2f%%/s", sum.mana_burn_per_sec) },
      { "CD Utilization", fmt_pct(sum.cd_utilization_pct) },
      { "Deaths", tostring(sum.deaths_total) },
      { "API / Draw Failures", tostring(sum.api_failures_total) .. " / " .. tostring(sum.draw_failures_total) },
      { "Exec Dispatched / Blocked", tostring(sum.executions_dispatched) .. " / " .. tostring(sum.executions_blocked) },
      { "Encounter History", tostring(sum.encounter_history_count) },
    }
    for i = 1, #kpis do
      push(string.format('<div class="card"><div class="k">%s</div><div class="v">%s</div></div>',
        esc(kpis[i][1]), esc(kpis[i][2])))
    end
    push("</div>")

    -- Dynamic sorted aura uptime cards
    push("<h2>Aura Uptimes</h2>")
    local auras = sum.aura_uptimes_sorted
    if #auras == 0 then
      push('<p class="muted">No aura uptime samples recorded.</p>')
    else
      push('<div class="grid">')
      for i = 1, #auras do
        local a = auras[i]
        local w = Util.clamp(a.uptime_pct, 0, 100)
        push(string.format(
          '<div class="card"><div class="k">%s</div><div class="v">%s</div><div class="muted">%.2fs</div><div class="bar"><div style="width:%.1f%%"></div></div></div>',
          esc(a.name), esc(fmt_pct(a.uptime_pct)), a.uptime_sec, w
        ))
      end
      push("</div>")
    end

    -- Latency percentiles card
    push("<h2>Runtime Latency Percentiles</h2>")
    push('<div class="card"><table><thead><tr><th>Stage</th><th>Samples</th><th>Min</th><th>Median</th><th>Mean</th><th>p95</th><th>p99</th><th>Max</th></tr></thead><tbody>')
    push(build_latency_table_rows("Analysis", sum.analysis_percentiles))
    push(build_latency_table_rows("Drawing", sum.draw_percentiles))
    push("</tbody></table></div>")

    -- Deaths & preceding events table
    push(string.format("<h2>Deaths &amp; Preceding %.0fs Event Window (%d)</h2>", self._death_lookback_sec, self.deaths:count()))
    local deaths_arr = self.deaths:to_array()
    if #deaths_arr == 0 then
      push('<p class="muted">No player deaths observed.</p>')
    else
      push("<table><thead><tr><th>Time</th><th>Unit</th><th>Role</th><th>HP Before</th><th>Shield</th><th>Cause Hint</th><th>Preceding Events</th></tr></thead><tbody>")
      for i = 1, #deaths_arr do
        local d = deaths_arr[i]
        local ev_html = '<span class="muted">none</span>'
        if type(d.events) == "table" and #d.events > 0 then
          local items = {}
          for j = 1, #d.events do
            local ev = d.events[j]
            items[#items + 1] = string.format("<li>[%.2fs] <strong>%s</strong> %s %s</li>",
              Util.safe_num(ev.t, 0), esc(ev.kind), esc(ev.unit), esc(ev.detail))
          end
          ev_html = '<ul class="ev">' .. table.concat(items, "") .. "</ul>"
        end
        push(string.format(
          "<tr><td>%.2fs</td><td>%s</td><td>%s</td><td>%s</td><td>%.0f</td><td>%s</td><td>%s</td></tr>",
          Util.safe_num(d.t, 0),
          esc(d.name),
          esc(d.role),
          esc(fmt_pct(d.hp_pct_before)),
          Util.safe_num(d.shield_before, 0),
          esc(d.cause_hint),
          ev_html
        ))
      end
      push("</tbody></table>")
    end

    -- API / Draw failures table
    local api_arr = self.api_failures:to_array()
    local draw_arr = self.draw_failures:to_array()
    push(string.format("<h2>API &amp; Draw Failures (%d API / %d Draw)</h2>", #api_arr, #draw_arr))
    if #api_arr == 0 and #draw_arr == 0 then
      push('<p class="muted">Zero API or draw failures recorded.</p>')
    else
      push("<table><thead><tr><th>Type</th><th>Time</th><th>Source</th><th>Error</th><th>Detail</th></tr></thead><tbody>")
      for i = 1, #api_arr do
        local f = api_arr[i]
        push(string.format(
          '<tr><td class="warn">API</td><td>%.2fs</td><td>%s</td><td>%s</td><td>%s</td></tr>',
          Util.safe_num(f.t, 0), esc(f.source), esc(f.error), esc(f.detail)
        ))
      end
      for i = 1, #draw_arr do
        local f = draw_arr[i]
        push(string.format(
          '<tr><td class="err">Draw</td><td>%.2fs</td><td>%s</td><td>%s</td><td>%s</td></tr>',
          Util.safe_num(f.t, 0), esc(f.source), esc(f.error), esc(f.detail)
        ))
      end
      push("</tbody></table>")
    end

    -- Execution Decisions table
    local exec_arr = self.executions:to_array()
    push(string.format("<h2>Execution Decisions (%d recorded / %d total)</h2>", #exec_arr, self._executions_total))
    if #exec_arr == 0 then
      push('<p class="muted">No execution evaluations recorded.</p>')
    else
      push("<table><thead><tr><th>Time</th><th>Status</th><th>Mode</th><th>Backend</th><th>Spell</th><th>Target</th><th>Reason</th></tr></thead><tbody>")
      for i = 1, #exec_arr do
        local ex = exec_arr[i]
        push(string.format(
          "<tr><td>%.2fs</td><td>%s</td><td>%s</td><td>%s</td><td>%d</td><td>%s</td><td>%s</td></tr>",
          Util.safe_num(ex.t, 0), esc(ex.status), esc(ex.mode), esc(ex.backend),
          clamp_int(ex.spell_id, 0, nil, 0), esc(ex.target_key), esc(ex.reason_code)
        ))
      end
      push("</tbody></table>")
    end

    -- Encounter History table
    local hist_arr = self.encounter_history:to_array()
    push(string.format("<h2>Encounter History (%d)</h2>", #hist_arr))
    if #hist_arr == 0 then
      push('<p class="muted">No completed encounters archived.</p>')
    else
      push("<table><thead><tr><th>Encounter</th><th>Instance</th><th>Duration</th><th>Peak Ev</th><th>Dedup</th><th>Resched</th><th>Cancel</th><th>Gaps</th></tr></thead><tbody>")
      for i = 1, #hist_arr do
        local h = hist_arr[i]
        push(string.format(
          "<tr><td>%s</td><td>%s</td><td>%.1fs</td><td>%d</td><td>%d</td><td>%d</td><td>%d</td><td>%d</td></tr>",
          esc(h.encounter_name), esc(h.instance_name), Util.safe_num(h.duration_sec, 0),
          clamp_int(h.peak_events, 0, nil, 0), clamp_int(h.total_deduped, 0, nil, 0),
          clamp_int(h.total_rescheduled, 0, nil, 0), clamp_int(h.total_cancelled, 0, nil, 0),
          clamp_int(h.total_gaps, 0, nil, 0)
        ))
      end
      push("</tbody></table>")
    end

    -- Recommendations timeline
    local recs = self.recommendations:to_array()
    push(string.format("<h2>Recommendations Timeline (%d)</h2>", #recs))
    if #recs == 0 then
      push('<p class="muted">No recommendations recorded.</p>')
    else
      push("<table><thead><tr><th>Time</th><th>Action</th><th>Spell</th><th>Target</th><th>Reason Code</th><th>Conf</th><th>Unc</th><th>Explanation</th></tr></thead><tbody>")
      for i = 1, #recs do
        local r = recs[i]
        push(string.format(
          "<tr><td>%.2fs</td><td>%s</td><td>%s (%d)</td><td>%s</td><td>%s</td><td>%.2f</td><td>%.2f</td><td>%s</td></tr>",
          Util.safe_num(r.t, 0),
          esc(r.action_id),
          esc(r.spell_name),
          clamp_int(r.spell_id, 0, nil, 0),
          esc(r.target_name),
          esc(r.reason_code),
          Util.safe_num(r.confidence, 0),
          Util.safe_num(r.uncertainty, 0),
          esc(r.reason)
        ))
      end
      push("</tbody></table>")
    end

    push("<footer>")
    push(esc(Config.SUITE_NAME .. " " .. Config.SUITE_VERSION .. " | Observed-delta telemetry (exact combat log unavailable) | Manual-control / informational only."))
    push("</footer></body></html>")
    return table.concat(parts, "\n")
  end

  --- Clear all ring buffers and transient counters while preserving caps & config.
  function inst:reset()
    self.snapshots:clear()
    self.recommendations:clear()
    self.executions:clear()
    self.encounter_history:clear()
    self.events:clear()
    self.casts:clear()
    self.deaths:clear()
    self.api_failures:clear()
    self.draw_failures:clear()
    self.analysis_latencies:clear()
    self.draw_latencies:clear()

    self._total_ticks_seen = 0
    self._sampled_ticks = 0
    self._skipped_ticks = 0
    self._last_t = nil
    self._duration_sec = 0
    self._encounter_name = ""
    self._last_profile = ""
    self._last_season = ""
    self._last_phase = nil
    self._phase_transitions = 0
    self._last_hot_cov_pct = nil
    self._last_hot_covered_count = nil
    self._last_in_combat = false
    self._last_mana_pct = nil
    self._last_mana_raw = nil
    self._mana_start_pct = nil
    self._mana_end_pct = nil
    self._mana_spent_pct = 0
    self._mana_gained_pct = 0
    self._mana_spent_raw = 0
    self._mana_gained_raw = 0
    self._last_burn_rate_pct = nil
    self._last_burn_rate_raw = nil
    self._last_cd_util_pct = 0
    self._last_cd_uses_total = 0
    self._last_overheal_pct = 0
    self._last_efficiency_pct = 100
    self._sum_group_hp_pct = 0
    self._sum_hot_cov_pct = 0
    self._sum_confidence = 0
    self._sum_uncertainty = 0
    self._rec_samples = 0
    self._min_hp_seen = nil
    self._observed_healing_total = 0
    self._observed_damage_total = 0
    self._absorb_delta_total = 0

    self._events_total = 0
    self._casts_total = 0
    self._deaths_total = 0
    self._api_failures_total = 0
    self._draw_failures_total = 0
    self._snapshots_total = 0
    self._recommendations_total = 0
    self._executions_total = 0
    self._executions_dispatched = 0
    self._executions_blocked = 0
    self._encounter_history_total = 0

    clear_table(self._prev_members)
    self._prev_member_count = 0
    self._prev_self_dead = false
    clear_table(self._aura_uptime_sec)
    self._aura_count = 0
    self._aura_total_sec = 0
    clear_table(self._prev_player_auras)
    clear_table(self._prev_cd_uses)
    self._prev_cd_count = 0
    clear_table(self._seen_auras_scratch)
    self._last_seen_api_faults = 0
    self._last_seen_draw_faults = 0
  end

  return inst
end

return M
