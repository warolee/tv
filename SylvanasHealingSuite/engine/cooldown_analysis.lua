--[[ SylvanasHealingSuite — engine/cooldown_analysis.lua
     Layer 5c: Specialization-independent cooldown evaluator.
     Reads spec-declared watched_cooldowns (table or function), tracks
     availability, remaining CD, charges/max charges, combat utilization %,
     ready-drift/waste seconds, and upcoming encounter damage-window alignment.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")

local M = {}

local MAX_WATCHED = 32
local DEFAULT_DRIFT_THRESHOLD_SEC = 3.0

local function clear_table(t)
  for k in pairs(t) do
    t[k] = nil
  end
  return t
end

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function is_pos_num(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge and v > 0
end

local function compare_entry(a, b)
  if a.category ~= b.category then
    return a.category < b.category
  end
  return a.spell_id < b.spell_id
end

local function invoke_watched_fn(fn, ctx)
  return fn(ctx)
end

local function normalize_watched_list(active_spec, ctx)
  local out = {}
  if type(active_spec) ~= "table" or active_spec.watched_cooldowns == nil then
    return out
  end
  local raw = active_spec.watched_cooldowns
  if type(raw) == "function" then
    local ok, res = pcall(invoke_watched_fn, raw, ctx)
    if not ok then
      return out
    end
    raw = res
  end
  if type(raw) ~= "table" then
    return out
  end

  local seen = {}
  local function push_item(sid, meta)
    if not is_pos_num(sid) or seen[sid] or #out >= MAX_WATCHED then
      return
    end
    seen[sid] = true
    local m = (type(meta) == "table") and meta or {}
    local name = (type(m.name) == "string") and m.name or ((type(meta) == "string") and meta or "")
    local category = (type(m.category) == "string" and m.category ~= "") and m.category or "healing"
    local align_with = (type(m.align_with) == "string" and m.align_with ~= "") and m.align_with or nil
    out[#out + 1] = {
      spell_id = sid,
      name = name,
      category = category,
      align_with = align_with,
      align_cat = align_with or ((category == "tank" or category == "external" or category == "defensive") and "tank_buster"
        or (category == "dispel") and "dispel"
        or (category == "raid" or category == "aoe" or category == "major" or category == "healing") and "raid_damage"
        or "any"),
      base_cooldown = math.max(0, Util.safe_num(m.cooldown or m.base_cooldown, 0)),
      drift_threshold_sec = math.max(0, Util.safe_num(m.drift_threshold_sec, DEFAULT_DRIFT_THRESHOLD_SEC)),
      hold_threshold_sec = (m.hold_threshold_sec ~= nil) and math.max(0, Util.safe_num(m.hold_threshold_sec, 0)) or nil,
    }
  end

  if #raw > 0 then
    for i = 1, #raw do
      local item = raw[i]
      if is_pos_num(item) then
        push_item(item, nil)
      elseif type(item) == "table" then
        local sid = item.spell_id
        if not is_pos_num(sid) then sid = item.id end
        push_item(sid, item)
      end
    end
  end
  for k, v in pairs(raw) do
    if is_pos_num(k) then
      push_item(k, v)
    end
  end

  if #out > 1 then
    table.sort(out, compare_entry)
  end
  return out
end

local function find_aligned_event(encounter, target_cat)
  if type(encounter) ~= "table" or type(encounter.damage_timeline) ~= "table" then
    return nil
  end
  local tl = encounter.damage_timeline
  if #tl == 0 then
    return nil
  end
  for i = 1, #tl do
    local ev = tl[i]
    if ev ~= nil and is_finite(ev.eta_sec) and ev.eta_sec >= 0 then
      if target_cat == "any" then
        if ev.severity == "critical" or ev.severity == "high" then
          return ev
        end
      elseif ev.category == target_cat then
        return ev
      end
    end
  end
  return nil
end

local function default_align_category(cd_cat)
  if cd_cat == "tank" or cd_cat == "external" or cd_cat == "defensive" then
    return "tank_buster"
  end
  if cd_cat == "dispel" then
    return "dispel"
  end
  if cd_cat == "raid" or cd_cat == "aoe" or cd_cat == "major" or cd_cat == "healing" then
    return "raid_damage"
  end
  return "any"
end

local WATCHED_CACHE_TTL_SEC = 2.0
local LEARNED_CACHE_TTL_SEC = 5.0

local function batch_read_watched(adapter, watched, w_n, learned_cache, name_cache,
    has_spell_fn, is_learned_fn, get_cd_fn, get_ch_fn, get_nm_fn,
    learn_s, cds_s, ch1_s, ch2_s, name_s)
  for i = 1, w_n do
    local w = watched[i]
    local sid = w.spell_id
    local cached_l = learned_cache[sid]
    if cached_l ~= nil then
      learn_s[i] = cached_l
    else
      local lv = false
      if has_spell_fn ~= nil then
        lv = (has_spell_fn(adapter, sid) == true)
      elseif is_learned_fn ~= nil then
        lv = (is_learned_fn(adapter, sid) == true)
      end
      learn_s[i] = lv
    end
    if get_cd_fn ~= nil then
      cds_s[i] = get_cd_fn(adapter, sid)
    else
      cds_s[i] = nil
    end
    if get_ch_fn ~= nil then
      local c1, c2 = get_ch_fn(adapter, sid)
      ch1_s[i] = c1
      ch2_s[i] = c2
    else
      ch1_s[i] = nil
      ch2_s[i] = nil
    end
    if w.name == "" then
      local cached_n = name_cache[sid]
      if cached_n ~= nil then
        name_s[i] = cached_n
      elseif get_nm_fn ~= nil then
        name_s[i] = get_nm_fn(adapter, sid)
      else
        name_s[i] = ""
      end
    else
      name_s[i] = w.name
    end
  end
end

function M.new()
  local inst = {
    _stats = {},
    _active_spec_id = nil,
    _last_now = nil,
    _last_in_combat = false,
    _combat_elapsed_sec = 0,
    _result = nil,
    _watched_cache = nil,
    _watched_cached_at = nil,
    _watched_spec_key = nil,
    _learned_cache = {},
    _learned_cached_at = nil,
    _learned_adapter = nil,
    _name_cache = {},
  }

  function inst:reset()
    clear_table(self._stats)
    self._last_now = nil
    self._last_in_combat = false
    self._combat_elapsed_sec = 0
    self._result = nil
    self._watched_cache = nil
    self._watched_cached_at = nil
    self._watched_spec_key = nil
    clear_table(self._learned_cache)
    self._learned_cached_at = nil
    self._learned_adapter = nil
    clear_table(self._name_cache)
  end

  function inst:on_combat_change(in_combat, _now)
    if in_combat then
      clear_table(self._stats)
      self._combat_elapsed_sec = 0
    end
    self._last_in_combat = (in_combat == true)
  end

  function inst:evaluate(combat, encounter, active_spec, cfg, adapter)
    local now = (type(combat) == "table" and is_finite(combat.now)) and combat.now or (self._last_now or 0)
    if adapter ~= nil and type(adapter.now) == "function" and (type(combat) ~= "table" or not is_finite(combat.now)) then
      local ok_n, n = pcall(adapter.now, adapter)
      if ok_n then now = Util.safe_num(n, now) end
    end

    -- Spec swap reset (zero bleed-through)
    local spec_key = (type(active_spec) == "table") and (active_spec.id or active_spec.key) or nil
    if spec_key ~= self._active_spec_id then
      clear_table(self._stats)
      self._combat_elapsed_sec = 0
      self._active_spec_id = spec_key
      self._watched_cache = nil
      self._watched_cached_at = nil
      self._watched_spec_key = nil
      clear_table(self._learned_cache)
      self._learned_cached_at = nil
    end

    local dt = 0
    if self._last_now ~= nil and now >= self._last_now then
      dt = now - self._last_now
    end
    self._last_now = now

    local in_combat = (type(combat) == "table" and combat.in_combat == true)
    if in_combat and not self._last_in_combat then
      clear_table(self._stats)
      self._combat_elapsed_sec = 0
      dt = 0
    end
    self._last_in_combat = in_combat
    if in_combat and dt > 0 then
      self._combat_elapsed_sec = self._combat_elapsed_sec + dt
    end

    local profile_name = (type(cfg) == "table" and cfg.activeProfile) or "mythic_plus"
    local prof = (type(cfg) == "table" and type(cfg.profiles) == "table" and cfg.profiles[profile_name]) or nil
    local default_hold_ttd = math.max(0, Util.safe_num(prof and prof.cooldownHoldTtdSec, 10))

    local watched = self._watched_cache
    local is_static_watched = (type(active_spec) == "table" and type(active_spec.watched_cooldowns) == "table")
    local need_watched = (watched == nil or self._watched_spec_key ~= spec_key or self._watched_cached_at == nil or now < self._watched_cached_at)
    if not need_watched and not is_static_watched and (now - self._watched_cached_at) >= WATCHED_CACHE_TTL_SEC then
      need_watched = true
    end
    if need_watched then
      local ctx = { combat = combat, encounter = encounter, cfg = cfg, adapter = adapter }
      watched = normalize_watched_list(active_spec, ctx)
      self._watched_cache = watched
      self._watched_cached_at = now
      self._watched_spec_key = spec_key
    end

    if self._learned_adapter ~= adapter or self._learned_cached_at == nil
        or now < self._learned_cached_at or (now - self._learned_cached_at) >= LEARNED_CACHE_TTL_SEC then
      clear_table(self._learned_cache)
      self._learned_adapter = adapter
      self._learned_cached_at = now
    end

    -- Pre-scan encounter.damage_timeline once per tick for O(1) category lookup
    local ev_raid = nil
    local ev_tank = nil
    local ev_dispel = nil
    local ev_any = nil
    local ev_other = nil
    if type(encounter) == "table" and type(encounter.damage_timeline) == "table" then
      local tl = encounter.damage_timeline
      local tl_n = #tl
      for ti = 1, tl_n do
        local ev = tl[ti]
        if ev ~= nil and is_finite(ev.eta_sec) and ev.eta_sec >= 0 then
          if ev_any == nil and (ev.severity == "critical" or ev.severity == "high") then
            ev_any = ev
          end
          local cat = ev.category
          if cat == "raid_damage" then
            if ev_raid == nil then ev_raid = ev end
          elseif cat == "tank_buster" then
            if ev_tank == nil then ev_tank = ev end
          elseif cat == "dispel" then
            if ev_dispel == nil then ev_dispel = ev end
          elseif cat ~= nil then
            if ev_other == nil then
              ev_other = self._ev_other_scratch
              if ev_other == nil then
                ev_other = {}
                self._ev_other_scratch = ev_other
              else
                clear_table(ev_other)
              end
            end
            if ev_other[cat] == nil then ev_other[cat] = ev end
          end
        end
      end
    end

    local w_n = #watched
    local cds_s = self._cds_scratch
    local ch1_s = self._ch1_scratch
    local ch2_s = self._ch2_scratch
    local learn_s = self._learn_scratch
    local name_s = self._name_scratch
    local entry_pool = self._entry_pool
    local entries = self._entries_pool
    local by_id = self._by_id_pool
    if cds_s == nil then
      cds_s = {}; self._cds_scratch = cds_s
      ch1_s = {}; self._ch1_scratch = ch1_s
      ch2_s = {}; self._ch2_scratch = ch2_s
      learn_s = {}; self._learn_scratch = learn_s
      name_s = {}; self._name_scratch = name_s
      entry_pool = {}; self._entry_pool = entry_pool
      entries = {}; self._entries_pool = entries
      by_id = {}; self._by_id_pool = by_id
    end
    for i = 1, #entries do
      local old_e = entries[i]
      if old_e ~= nil and old_e.spell_id ~= nil then
        by_id[old_e.spell_id] = nil
      end
    end
    local prev_entries_n = #entries

    local learned_cache = self._learned_cache
    local name_cache = self._name_cache
    local batch_ok = false
    if adapter ~= nil then
      local has_spell_fn = (type(adapter.has_spell) == "function") and adapter.has_spell or nil
      local is_learned_fn = (has_spell_fn == nil and type(adapter.is_spell_learned) == "function") and adapter.is_spell_learned or nil
      local get_cd_fn = (type(adapter.get_spell_cooldown) == "function") and adapter.get_spell_cooldown or nil
      local get_ch_fn = (type(adapter.get_spell_charges) == "function") and adapter.get_spell_charges or nil
      local get_nm_fn = (type(adapter.get_spell_name) == "function") and adapter.get_spell_name or nil
      local ok_b = pcall(batch_read_watched, adapter, watched, w_n, learned_cache, name_cache,
        has_spell_fn, is_learned_fn, get_cd_fn, get_ch_fn, get_nm_fn,
        learn_s, cds_s, ch1_s, ch2_s, name_s)
      batch_ok = ok_b
      if ok_b then
        for i = 1, w_n do
          local w = watched[i]
          local sid = w.spell_id
          if learned_cache[sid] == nil then
            learned_cache[sid] = learn_s[i]
          end
          if w.name == "" and name_cache[sid] == nil and type(name_s[i]) == "string" and name_s[i] ~= "" then
            name_cache[sid] = name_s[i]
          end
        end
      end
    end

    local available_count = 0
    local sum_util = 0
    local total_drift = 0
    local learned_count = 0
    local next_major_ready = nil

    for i = 1, w_n do
      local w = watched[i]
      local sid = w.spell_id
      local learned = false
      local rem_cd = 0
      local cur_charges = 0
      local max_charges = 1
      local sname = w.name

      if adapter ~= nil then
        if batch_ok then
          learned = (learn_s[i] == true)
          if cds_s[i] ~= nil then
            rem_cd = math.max(0, Util.safe_num(cds_s[i], 0))
          end
          if type(adapter.get_spell_charges) == "function" then
            if ch1_s[i] ~= nil then
              cur_charges = math.max(0, Util.safe_num(ch1_s[i], 0))
              max_charges = math.max(1, Util.safe_num(ch2_s[i], 1))
            else
              cur_charges = (rem_cd <= 0.1) and 1 or 0
              max_charges = 1
            end
          else
            cur_charges = (rem_cd <= 0.1) and 1 or 0
            max_charges = 1
          end
          if sname == "" and type(name_s[i]) == "string" and name_s[i] ~= "" then
            sname = name_s[i]
          end
        else
          local cached_l = learned_cache[sid]
          if cached_l ~= nil then
            learned = cached_l
          else
            if type(adapter.has_spell) == "function" then
              local ok_l, res_l = pcall(adapter.has_spell, adapter, sid)
              learned = (ok_l and res_l == true)
            elseif type(adapter.is_spell_learned) == "function" then
              local ok_l, res_l = pcall(adapter.is_spell_learned, adapter, sid)
              learned = (ok_l and res_l == true)
            end
            learned_cache[sid] = learned
          end
          if type(adapter.get_spell_cooldown) == "function" then
            local ok_c, cd = pcall(adapter.get_spell_cooldown, adapter, sid)
            if ok_c then rem_cd = math.max(0, Util.safe_num(cd, 0)) end
          end
          if type(adapter.get_spell_charges) == "function" then
            local ok_ch, c1, c2 = pcall(adapter.get_spell_charges, adapter, sid)
            if ok_ch then
              cur_charges = math.max(0, Util.safe_num(c1, 0))
              max_charges = math.max(1, Util.safe_num(c2, 1))
            else
              cur_charges = (rem_cd <= 0.1) and 1 or 0
              max_charges = 1
            end
          else
            cur_charges = (rem_cd <= 0.1) and 1 or 0
            max_charges = 1
          end
          if sname == "" then
            local cached_n = name_cache[sid]
            if cached_n ~= nil then
              sname = cached_n
            elseif type(adapter.get_spell_name) == "function" then
              local ok_sn, sn = pcall(adapter.get_spell_name, adapter, sid)
              if ok_sn and type(sn) == "string" and sn ~= "" then
                sname = sn
                name_cache[sid] = sn
              end
            end
          end
        end
      end
      if sname == "" then
        sname = "Spell_" .. tostring(sid)
      end

      local available = (learned and cur_charges >= 1 and rem_cd <= 0.1)
      if learned and max_charges > 1 and cur_charges >= 1 then
        available = true
      end
      local on_cd = (learned and (rem_cd > 0.1 or cur_charges < max_charges))

      -- Per-CD utilization & drift tracking
      local st = self._stats[sid]
      if st == nil then
        st = {
          on_cd_time_sec = 0,
          ready_idle_sec = 0,
          continuous_ready_sec = 0,
          drift_sec = 0,
          times_used = 0,
          last_rem_cd = rem_cd,
          last_charges = cur_charges,
        }
        self._stats[sid] = st
      end

      if learned then
        learned_count = learned_count + 1
        if (rem_cd > (st.last_rem_cd + 1.5)) or (cur_charges < st.last_charges) then
          st.times_used = st.times_used + 1
        end
        if in_combat and dt > 0 then
          if on_cd then
            st.on_cd_time_sec = st.on_cd_time_sec + dt
          end
          if available then
            st.ready_idle_sec = st.ready_idle_sec + dt
            st.continuous_ready_sec = st.continuous_ready_sec + dt
            if st.continuous_ready_sec > w.drift_threshold_sec then
              local drift_add = math.min(dt, st.continuous_ready_sec - w.drift_threshold_sec)
              st.drift_sec = st.drift_sec + math.max(0, drift_add)
            end
          else
            st.continuous_ready_sec = 0
          end
        elseif not in_combat then
          st.continuous_ready_sec = 0
        end
      end
      st.last_rem_cd = rem_cd
      st.last_charges = cur_charges

      local util_pct = 0
      if self._combat_elapsed_sec > 0 then
        util_pct = Util.clamp((st.on_cd_time_sec / self._combat_elapsed_sec) * 100, 0, 100)
      end

      -- Align with upcoming encounter damage window (O(1) lookup from pre-scanned timeline)
      local align_cat = w.align_cat
      local ev = nil
      if align_cat == "raid_damage" then
        ev = ev_raid
      elseif align_cat == "tank_buster" then
        ev = ev_tank
      elseif align_cat == "dispel" then
        ev = ev_dispel
      elseif align_cat == "any" then
        ev = ev_any
      elseif ev_other ~= nil then
        ev = ev_other[align_cat]
      end
      local window_eta = nil
      local window_name = nil
      local window_cat = nil
      local ready_before_event = nil
      local should_hold = false
      if ev ~= nil then
        window_eta = ev.eta_sec
        window_name = ev.name
        window_cat = ev.category
        ready_before_event = learned and (available or rem_cd <= window_eta)
        local hold_thresh = (w.hold_threshold_sec ~= nil) and w.hold_threshold_sec or default_hold_ttd
        if available and window_eta > 1.0 and window_eta <= hold_thresh then
          should_hold = true
        end
      end

      local entry = entry_pool[i]
      if entry == nil then
        entry = {}
        entry_pool[i] = entry
      end
      entry.spell_id = sid
      entry.name = sname
      entry.category = w.category
      entry.learned = learned
      entry.available = available
      entry.ready = available
      entry.remaining_cd = rem_cd
      entry.charges = cur_charges
      entry.max_charges = max_charges
      entry.utilization_pct = util_pct
      entry.on_cd_time_sec = st.on_cd_time_sec
      entry.ready_idle_sec = st.ready_idle_sec
      entry.drift_sec = st.drift_sec
      entry.waste_sec = st.drift_sec
      entry.times_used = st.times_used
      entry.window_eta = window_eta
      entry.window_name = window_name
      entry.window_category = window_cat
      entry.ready_before_event = ready_before_event
      entry.should_hold = should_hold
      entries[i] = entry
      by_id[sid] = entry

      if available then
        available_count = available_count + 1
        if next_major_ready == nil and (w.category == "major" or w.category == "raid" or w.category == "aoe" or w.category == "external") then
          next_major_ready = entry
        end
      end
      if learned then
        sum_util = sum_util + util_pct
        total_drift = total_drift + st.drift_sec
      end
    end

    for i = prev_entries_n, w_n + 1, -1 do
      entries[i] = nil
    end

    -- watched is already sorted by compare_entry in normalize_watched_list; entries preserves that exact order.

    local res = self._result
    if res == nil then
      res = {}
      self._result = res
    end
    res.entries = entries
    res.by_id = by_id
    res.available_count = available_count
    res.learned_count = learned_count
    res.total_watched = w_n
    res.avg_utilization_pct = (learned_count > 0) and (sum_util / learned_count) or 0
    res.total_drift_sec = total_drift
    res.combat_elapsed_sec = self._combat_elapsed_sec
    res.next_major_ready = next_major_ready
    res.updated_at = now
    return res
  end

  return inst
end

return M
