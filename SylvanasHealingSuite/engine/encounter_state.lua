--[[ SylvanasHealingSuite — engine/encounter_state.lua
     Layer 4: Specialization-independent encounter intelligence.
     Ingests BigWigs/LittleWigs/DBM boss timers using plain literal keyword
     classification (no regex alternation), scans active enemy/boss casts with
     ms/sec normalization, tracks encounter phases, and emits a structured
     damage_timeline WITHOUT fabricating events when no timers or casts exist.
     Handles stale timer expiry and backward clock jumps cleanly.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")

local M = {}

local MAX_TIMERS = 64
local MAX_MESSAGES = 32
local MAX_SPELL_NAME_CACHE = 128

local function clear_table(t)
  for k in pairs(t) do
    t[k] = nil
  end
  return t
end

local function clear_array(t)
  for i = #t, 1, -1 do
    t[i] = nil
  end
  return t
end

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function is_pos_num(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge and v > 0
end

local function contains_any(lower_text, keywords)
  for i = 1, #keywords do
    if string.find(lower_text, keywords[i], 1, true) ~= nil then
      return true
    end
  end
  return false
end

local KW_ENRAGE = { "enrage", "berserk", "soft enrage", "wipe", "狂暴" }
local KW_PHASE = { "phase", "stage", "intermission", "transition", "阶段", "转阶段" }
local KW_TANK_BUSTER = {
  "tank", "buster", "slam", "crush", "cleave", "rend", "smash",
  "pierce", "impale", "mortal", "sunder", "bite", "claws", "execute",
  "坦克", "重击", "顺劈", "碎甲", "破甲",
}
local KW_HEAL_ABSORB = { "healing absorb", "heal absorb", "necrotic", "absorb shield", "治疗吸收", "吸收盾" }
local KW_DISPEL = { "dispel", "magic", "poison", "curse", "disease", "cleanse", "purge", "hex", "afflict", "驱散", "中毒", "诅咒", "疾病" }
local KW_RAID_DAMAGE = {
  "aoe", "raid", "nova", "quake", "pulse", "storm", "burst", "eruption",
  "shockwave", "explosion", "roar", "wail", "shriek", "tempest", "cataclysm",
  "blast", "wave", "beam", "bomb", "infest", "blizzard",
  "全团", "冲击波", "新星", "震荡", "爆炸", "咆哮", "风暴",
}
local KW_PERIODIC_DAMAGE = {
  "rot", "bleed", "burn", "periodic", "ticking", "festering", "choking", "searing", "plague",
  "持续", "掉血", "周期", "流血",
}
local KW_MOVEMENT = {
  "move", "spread", "stack", "soak", "dodge", "run", "swirl", "frontal",
  "knock", "push", "pull", "charge", "leap", "meteor", "drop",
  "躲避", "分散", "分摊", "点名", "击退", "击飞", "头前",
}
local KW_ADDS = { "adds", "summon", "spawn", "reinforce", "portal", "rift", "小怪", "召唤", "增援" }

--- Plain-keyword timer/event classifier (zero regex alternation).
function M.classify_text(text)
  if type(text) ~= "string" or text == "" then
    return "unknown", "low"
  end
  local low = string.lower(text)
  if contains_any(low, KW_ENRAGE) then
    return "enrage", "critical"
  end
  if contains_any(low, KW_PHASE) then
    return "phase", "high"
  end
  if contains_any(low, KW_HEAL_ABSORB) then
    return "heal_absorb", "high"
  end
  if contains_any(low, KW_TANK_BUSTER) then
    return "tank_buster", "high"
  end
  if contains_any(low, KW_RAID_DAMAGE) then
    return "raid_damage", "high"
  end
  if contains_any(low, KW_PERIODIC_DAMAGE) then
    return "periodic_damage", "high"
  end
  if contains_any(low, KW_DISPEL) then
    return "dispel", "medium"
  end
  if contains_any(low, KW_MOVEMENT) then
    return "movement", "medium"
  end
  if contains_any(low, KW_ADDS) then
    return "adds", "medium"
  end
  return "unknown", "low"
end

local function extract_phase_from_text(text)
  if type(text) ~= "string" or text == "" then
    return nil
  end
  local low = string.lower(text)
  if string.find(low, "intermission", 1, true) ~= nil then
    return "intermission"
  end
  local p = string.match(low, "phase%s+(%d+)")
  if p ~= nil then
    return tonumber(p)
  end
  local s = string.match(low, "stage%s+(%d+)")
  if s ~= nil then
    return tonumber(s)
  end
  return nil
end

local function normalize_cast_remaining(end_raw, now_s, gt_ms)
  local e = Util.safe_num(end_raw, 0)
  if e <= 0 then
    return 0
  end
  local is_ms = false
  if gt_ms > 10000 and now_s < (gt_ms * 0.1) and e > (gt_ms * 0.5) then
    is_ms = true
  elseif e > (now_s + 86400) then
    is_ms = true
  end
  local rem
  if is_ms then
    local ref = (gt_ms > 0) and gt_ms or (now_s * 1000)
    rem = (e - ref) * 0.001
  else
    rem = e - now_s
  end
  if rem < 0 then return 0 end
  return rem
end

local function normalize_cast_duration(start_raw, end_raw, now_s, gt_ms)
  local s = Util.safe_num(start_raw, 0)
  local e = Util.safe_num(end_raw, 0)
  if e <= s or s <= 0 then
    return 0
  end
  local diff = e - s
  if gt_ms > 10000 and now_s < (gt_ms * 0.1) and e > (gt_ms * 0.5) then
    diff = diff * 0.001
  elseif e > (now_s + 86400) then
    diff = diff * 0.001
  end
  if diff < 0 then return 0 end
  return diff
end

--- Batched zero-closure fast-path enemy cast reader.
local function read_enemy_fast(e)
  local valid = e:is_valid()
  local dead = e:is_dead()
  local is_boss = e:is_boss()
  local casting = e:is_casting_spell()
  local channeling = e:is_channelling_spell()
  local spell_id = 0
  local start_t = 0
  local end_t = 0
  local interruptable = false
  local npc_id = 0
  local name = ""
  local hp_pct = 100
  if is_boss or casting or channeling then
    npc_id = e:get_npc_id()
    name = e:get_name()
  end
  if is_boss then
    local hp = e:get_health()
    local mhp = e:get_max_health()
    if is_pos_num(mhp) then
      hp_pct = Util.clamp((Util.safe_num(hp, 0) / mhp) * 100, 0, 100)
    end
  end
  if casting then
    spell_id = e:get_active_spell_id()
    start_t = e:get_active_spell_cast_start_time()
    end_t = e:get_active_spell_cast_end_time()
    interruptable = e:is_active_spell_interruptable()
  elseif channeling then
    spell_id = e:get_active_channel_spell_id()
    start_t = e:get_active_channel_cast_start_time()
    end_t = e:get_active_channel_cast_end_time()
  end
  return valid, dead, is_boss, casting, channeling, spell_id, start_t, end_t, interruptable, npc_id, name, hp_pct
end

local function compare_timeline(a, b)
  if a.eta_sec ~= b.eta_sec then
    return a.eta_sec < b.eta_sec
  end
  if a.category ~= b.category then
    return a.category < b.category
  end
  return a.name < b.name
end

local function severity_rank(sev)
  if sev == "critical" then return 4 end
  if sev == "high" then return 3 end
  if sev == "medium" then return 2 end
  return 1
end

local function empty_state()
  return {
    phase = 1,
    phase_changed_at = 0,
    phase_reason = "initial",
    encounter_id = nil,
    instance_name = "",
    encounter_name = "",
    boss_name = "",
    boss_npc_id = 0,
    boss_hp_pct = nil,
    timers = {},
    active_casts = {},
    damage_timeline = {},
    recent_messages = {},
    next_raid_damage = nil,
    next_periodic_damage = nil,
    next_tank_buster = nil,
    next_dispel_event = nil,
    next_heal_absorb = nil,
    next_critical_event = nil,
    has_timeline_data = false,
    timer_count = 0,
    active_cast_count = 0,
    updated_at = 0,
    fault_count = 0,
  }
end

function M.new(adapter)
  local inst = {
    _adapter = adapter,
    _timers = {},
    _timer_count = 0,
    _exboss_seen = {},
    _timer_snap_pool = {},
    _cast_entry_pool = {},
    _messages = Util.new_ring_buffer(MAX_MESSAGES),
    _messages_dirty = false,
    _spell_name_cache = {},
    _spell_name_count = 0,
    _encounter_def = nil,
    _encounters = {},
    _encounter_list = {},
    _spell_categories = {},
    _state = empty_state(),
    _last_now = 0,
    _fault_count = 0,
  }

  local function current_now()
    local a = inst._adapter
    if a and type(a.now) == "function" then
      local ok, n = pcall(a.now, a)
      if ok then
        return Util.safe_num(n, inst._last_now)
      end
    end
    return inst._last_now
  end

  local function resolve_spell_name(a, sid)
    if not is_pos_num(sid) then
      return ""
    end
    local cached = inst._spell_name_cache[sid]
    if cached ~= nil then
      return cached
    end
    local sname = ""
    if a and type(a.get_spell_name) == "function" then
      local ok, n = pcall(a.get_spell_name, a, sid)
      if ok and type(n) == "string" then
        sname = n
      end
    end
    if inst._spell_name_count >= MAX_SPELL_NAME_CACHE then
      clear_table(inst._spell_name_cache)
      inst._spell_name_count = 0
    end
    inst._spell_name_cache[sid] = sname
    inst._spell_name_count = inst._spell_name_count + 1
    return sname
  end

  local function classify_with_def(spell_id, text)
    if is_pos_num(spell_id) then
      local def = inst._encounter_def
      if def and type(def.spell_categories) == "table" then
        local meta = def.spell_categories[spell_id]
        if type(meta) == "table" then
          return meta.category or "unknown", meta.severity or "medium", Util.safe_num(meta.duration, 0)
        end
      end
      local merged = inst._spell_categories[spell_id]
      if type(merged) == "table" then
        return merged.category or "unknown", merged.severity or "medium", Util.safe_num(merged.duration, 0)
      end
    end
    local cat, sev = M.classify_text(text)
    return cat, sev, 0
  end

  local function prune_expired(now)
    for k, t in pairs(inst._timers) do
      if now >= t.expires_at then
        inst._timers[k] = nil
        inst._timer_count = math.max(0, inst._timer_count - 1)
      end
    end
  end

  local function evict_one_timer()
    local drop_k = nil
    local oldest_start = math.huge
    for k, t in pairs(inst._timers) do
      if t.started_at < oldest_start or (t.started_at == oldest_start and k < tostring(drop_k)) then
        drop_k = k
        oldest_start = t.started_at
      end
    end
    if drop_k ~= nil then
      inst._timers[drop_k] = nil
      inst._timer_count = math.max(0, inst._timer_count - 1)
    end
  end

  --- Clear all registered encounter definitions and merged spell categories.
  function inst:clear_encounters()
    self._encounter_def = nil
    clear_table(self._encounters)
    clear_array(self._encounter_list)
    clear_table(self._spell_categories)
    self._state.encounter_id = nil
    self._state.instance_name = ""
    self._state.encounter_name = ""
  end

  --- Register encounter metadata into the multi-encounter registry without clobbering prior spell_categories.
  function inst:register_encounter(def)
    if type(def) == "table" then
      local key = def.encounter_id or def.id or def.name
      if key ~= nil then
        if self._encounters[key] == nil then
          self._encounter_list[#self._encounter_list + 1] = def
        end
        self._encounters[key] = def
      else
        self._encounter_list[#self._encounter_list + 1] = def
      end
      if type(def.spell_categories) == "table" then
        for sid, meta in pairs(def.spell_categories) do
          if is_pos_num(sid) and type(meta) == "table" then
            self._spell_categories[sid] = meta
          end
        end
      end
      self._encounter_def = def
      -- Single-encounter registration activates immediately for unit tests;
      -- multi-encounter catalogs resolve _active_encounter_def dynamically per instance/boss in update().
      if #self._encounter_list == 1 then
        self._active_encounter_def = def
        self._state.encounter_id = def.encounter_id or def.id
        self._state.instance_name = (type(def.instance_name) == "string") and def.instance_name or ""
        self._state.encounter_name = (type(def.name) == "string") and def.name or ""
      else
        self._active_encounter_def = nil
        self._state.encounter_id = nil
        self._state.instance_name = ""
        self._state.encounter_name = ""
      end
    else
      self:clear_encounters()
    end
  end

  function inst:set_phase(phase, reason, now_override)
    if phase == nil then
      return false
    end
    local now = (now_override ~= nil) and Util.safe_num(now_override, self._last_now) or current_now()
    if self._state.phase ~= phase then
      self._state.phase = phase
      self._state.phase_changed_at = now
      self._state.phase_reason = (type(reason) == "string" and reason ~= "") and reason or "manual"
      return true
    end
    return false
  end

  --- Ingest BigWigs/LittleWigs/DBM timer start event.
  function inst:on_timer_start(source, id, spell_id, duration_sec, text)
    local dur = Util.safe_num(duration_sec, 0)
    if dur <= 0 then
      return false
    end
    local now = current_now()
    prune_expired(now)
    local src = (type(source) == "string" and source ~= "") and source or "Addon"
    local tid = (id ~= nil) and tostring(id) or tostring(spell_id or text or "")
    local key = src .. ":" .. tid
    local label = (type(text) == "string" and text ~= "") and text or tid
    local sid = is_pos_num(spell_id) and spell_id or 0
    local cat, sev, def_dur = classify_with_def(sid, label)
    local conf = (cat == "unknown") and 0.65 or 0.85

    if self._timers[key] == nil and self._timer_count >= MAX_TIMERS then
      evict_one_timer()
    end
    local is_new = (self._timers[key] == nil)
    self._timers[key] = {
      key = key,
      id = tid,
      spell_id = sid,
      name = label,
      category = cat,
      severity = sev,
      duration = (def_dur > 0) and def_dur or dur,
      bar_duration = dur,
      started_at = now,
      expires_at = now + dur,
      confidence = conf,
      source = src,
    }
    if is_new then
      self._timer_count = self._timer_count + 1
    end

    if cat == "phase" then
      local detected = extract_phase_from_text(label)
      if detected ~= nil then
        self:set_phase(detected, "timer:" .. label, now)
      end
    end
    return true
  end

  --- Ingest BigWigs/LittleWigs/DBM timer stop/cancel event.
  function inst:on_timer_stop(source, id)
    local src = (type(source) == "string" and source ~= "") and source or nil
    local tid = (id ~= nil) and tostring(id) or ""
    if tid == "" then
      return 0
    end
    local removed = 0
    if tid == "*" then
      for k, t in pairs(self._timers) do
        if src == nil or t.source == src then
          self._timers[k] = nil
          self._timer_count = math.max(0, self._timer_count - 1)
          removed = removed + 1
        end
      end
      return removed
    end
    if src ~= nil then
      local exact_key = src .. ":" .. tid
      if self._timers[exact_key] ~= nil then
        self._timers[exact_key] = nil
        self._timer_count = math.max(0, self._timer_count - 1)
        removed = removed + 1
      end
    end
    for k, t in pairs(self._timers) do
      if (src == nil or t.source == src) and (t.id == tid or t.name == tid) then
        self._timers[k] = nil
        self._timer_count = math.max(0, self._timer_count - 1)
        removed = removed + 1
      end
    end
    return removed
  end

  --- Ingest boss addon announcement/message event.
  function inst:on_message(source, spell_id, text)
    local now = current_now()
    local label = (type(text) == "string") and text or ""
    local sid = is_pos_num(spell_id) and spell_id or 0
    local cat, sev = classify_with_def(sid, label)
    self._messages:push({
      source = (type(source) == "string") and source or "Addon",
      spell_id = sid,
      text = label,
      category = cat,
      severity = sev,
      at = now,
    })
    self._messages_dirty = true
    if cat == "phase" then
      local detected = extract_phase_from_text(label)
      if detected ~= nil then
        self:set_phase(detected, "message:" .. label, now)
      end
    end
    return true
  end

  --- Convenience hook binding adapter addon timer bridges directly to this instance.
  function inst:bind_adapter(override_adapter)
    local a = override_adapter or self._adapter
    if a == nil or type(a.register_addon_bridges) ~= "function" then
      return { dbm = false, bigwigs = false, exboss = false }
    end
    self._adapter = a
    local ok, res = pcall(a.register_addon_bridges, a, {
      on_timer_start = function(src, id, sid, sec, msg)
        self:on_timer_start(src, id, sid, sec, msg)
      end,
      on_timer_stop = function(src, id)
        self:on_timer_stop(src, id)
      end,
      on_message = function(src, sid, msg)
        self:on_message(src, sid, msg)
      end,
      on_phase = function(phase, reason)
        self:set_phase(phase, reason)
      end,
    })
    if ok and type(res) == "table" then
      return res
    end
    return { dbm = false, bigwigs = false, exboss = false }
  end

  --- Clear transient encounter timers and boss state on encounter/combat end.
  function inst:on_encounter_end()
    clear_table(self._timers)
    self._timer_count = 0
    local st = self._state
    clear_array(st.timers)
    clear_array(st.active_casts)
    clear_array(st.damage_timeline)
    st.boss_name = ""
    st.boss_npc_id = 0
    st.boss_hp_pct = nil
    st.next_raid_damage = nil
    st.next_periodic_damage = nil
    st.next_tank_buster = nil
    st.next_dispel_event = nil
    st.next_heal_absorb = nil
    st.next_critical_event = nil
    st.has_timeline_data = false
    st.timer_count = 0
    st.active_cast_count = 0
    st.phase = 1
    st.phase_reason = "encounter_end"
    if #self._encounter_list > 1 then
      self._active_encounter_def = nil
      st.encounter_id = nil
      st.encounter_name = ""
    end
  end

  local function match_active_encounter(inst_name, boss_name, exboss_enc_id)
    if #inst._encounter_list == 1 then
      return inst._encounter_list[1]
    end
    if is_pos_num(exboss_enc_id) and inst._encounters[exboss_enc_id] ~= nil then
      return inst._encounters[exboss_enc_id]
    end
    local bl = (type(boss_name) == "string" and boss_name ~= "") and string.lower(boss_name) or nil
    local il = (type(inst_name) == "string" and inst_name ~= "") and string.lower(inst_name) or nil
    if bl ~= nil then
      for ei = 1, #inst._encounter_list do
        local d = inst._encounter_list[ei]
        if type(d.name) == "string" and d.name ~= "" then
          local dl = string.lower(d.name)
          if dl == bl or string.find(dl, bl, 1, true) ~= nil or string.find(bl, dl, 1, true) ~= nil then
            return d
          end
        end
      end
    end
    if il ~= nil then
      for ei = 1, #inst._encounter_list do
        local d = inst._encounter_list[ei]
        if type(d.instance_name) == "string" and string.lower(d.instance_name) == il then
          return d
        end
        if type(d.name) == "string" and string.lower(d.name) == il then
          return d
        end
      end
    end
    return nil
  end

  function inst:reset()
    clear_table(self._timers)
    self._timer_count = 0
    self._messages:clear()
    self._messages_dirty = false
    clear_table(self._spell_name_cache)
    self._spell_name_count = 0
    self._state = empty_state()
    if #self._encounter_list == 1 then
      local def = self._encounter_list[1]
      self._encounter_def = def
      self._state.encounter_id = def.encounter_id or def.id
      self._state.instance_name = (type(def.instance_name) == "string") and def.instance_name or ""
      self._state.encounter_name = (type(def.name) == "string") and def.name or ""
    else
      self._encounter_def = nil
    end
    self._last_now = 0
    self._fault_count = 0
  end

  function inst:get_state()
    return self._state
  end

  --- Scan active boss/enemy casts, expire stale timers, and rebuild damage_timeline.
  function inst:update(cfg, override_adapter, player_pos, optional_enemies)
    if override_adapter ~= nil then
      self._adapter = override_adapter
    end
    local a = self._adapter
    local st = self._state

    local now = self._last_now
    local gt_ms = now * 1000
    if a ~= nil and type(a.now) == "function" then
      local ok_now, raw_now = pcall(a.now, a)
      if ok_now then now = Util.safe_num(raw_now, now) end
    end
    if a ~= nil and type(a.game_time_ms) == "function" then
      local ok_gt, raw_gt = pcall(a.game_time_ms, a)
      if ok_gt then gt_ms = Util.safe_num(raw_gt, now * 1000) end
    end

    -- Handle backward clock jumps safely
    if now < self._last_now then
      local jump = self._last_now - now
      if jump > 60 then
        -- Large jump (e.g., clock reset): purge stale timers so no phantom ETAs linger
        clear_table(self._timers)
        self._timer_count = 0
      else
        -- Small backward jitter: shift timer windows backward to preserve remaining ETA
        for _, t in pairs(self._timers) do
          t.started_at = t.started_at - jump
          t.expires_at = t.expires_at - jump
        end
      end
    end
    self._last_now = now

    prune_expired(now)

    local exboss_enc_id = nil
    if a ~= nil and type(a.get_exboss_timers) == "function" then
      local ok_ex, ex_list = pcall(a.get_exboss_timers, a)
      if ok_ex and type(ex_list) == "table" then
        local seen = self._exboss_seen
        clear_table(seen)
        for i = 1, #ex_list do
          local ex = ex_list[i]
          if type(ex) == "table" then
            if exboss_enc_id == nil and is_pos_num(ex.encounter_id) then
              exboss_enc_id = ex.encounter_id
            end
            local rem = Util.safe_num(ex.remaining_sec, 0)
            if rem > 0 then
              local tid = tostring(ex.id or ex.spell_id or i)
              local key = "ExBoss:" .. tid
              seen[key] = true
              local sid = is_pos_num(ex.spell_id) and ex.spell_id or 0
              local label = (type(ex.name) == "string" and ex.name ~= "") and ex.name or tid
              local dur = Util.safe_num(ex.duration, rem)
              if dur < rem then dur = rem end
              local cat, sev, def_dur = classify_with_def(sid, label)
              local conf
              if ex.is_secret == true and cat == "unknown" then
                conf = 0.50
              else
                conf = (cat == "unknown") and 0.70 or 0.90
              end
              local existing = self._timers[key]
              if existing == nil then
                if self._timer_count >= MAX_TIMERS then
                  evict_one_timer()
                end
                self._timer_count = self._timer_count + 1
                self._timers[key] = {
                  key = key,
                  id = tid,
                  spell_id = sid,
                  name = label,
                  category = cat,
                  severity = sev,
                  duration = (def_dur > 0) and def_dur or dur,
                  bar_duration = dur,
                  started_at = now,
                  expires_at = now + rem,
                  confidence = conf,
                  source = "ExBoss",
                  exboss_source = ex.exboss_source or "fixed",
                  paused = (ex.is_paused == true),
                  _poll_synced = true,
                }
              else
                existing.id = tid
                existing.spell_id = sid
                existing.name = label
                existing.category = cat
                existing.severity = sev
                existing.duration = (def_dur > 0) and def_dur or dur
                existing.bar_duration = dur
                existing.expires_at = now + rem
                existing.confidence = conf
                existing.source = "ExBoss"
                existing.exboss_source = ex.exboss_source or existing.exboss_source or "fixed"
                existing.paused = (ex.is_paused == true)
                existing._poll_synced = true
              end
            end
          end
        end
        for k, t in pairs(self._timers) do
          if t.source == "ExBoss" and t._poll_synced == true and not seen[k] then
            self._timers[k] = nil
            self._timer_count = math.max(0, self._timer_count - 1)
          end
        end
      end
    end

    clear_array(st.timers)
    clear_array(st.active_casts)
    clear_array(st.damage_timeline)

    local t_idx = 0
    local tl_idx = 0

    for _, t in pairs(self._timers) do
      local eta = t.expires_at - now
      if eta > 0 then
        if eta > t.bar_duration then
          eta = t.bar_duration
        end
        t_idx = t_idx + 1
        local snap = self._timer_snap_pool[t_idx]
        if snap == nil then
          snap = {}
          self._timer_snap_pool[t_idx] = snap
        end
        snap.key = t.key
        snap.id = t.id
        snap.spell_id = t.spell_id
        snap.name = t.name
        snap.category = t.category
        snap.eta_sec = eta
        snap.duration = t.duration
        snap.severity = t.severity
        snap.confidence = t.confidence
        snap.source = t.source
        snap.exboss_source = t.exboss_source
        st.timers[t_idx] = snap
        tl_idx = tl_idx + 1
        st.damage_timeline[tl_idx] = snap
      end
    end

    -- Scan active enemy/boss casts
    local enemies = optional_enemies
    if enemies == nil and a ~= nil and type(a.get_enemy_list_around) == "function" then
      local scan_range = 60
      if type(cfg) == "table" and type(cfg.runtime) == "table" then
        scan_range = Util.safe_num(cfg.runtime.scanRange, 60)
      end
      local ok_e, list = pcall(a.get_enemy_list_around, a, player_pos, scan_range, false, false)
      if ok_e and type(list) == "table" then
        enemies = list
      end
    end

    local boss_hp_pct = nil
    local boss_name = ""
    local boss_npc_id = 0
    local c_idx = 0

    if type(enemies) == "table" then
      for i = 1, #enemies do
        local e = enemies[i]
        if e ~= nil then
          local ok_fast, valid, dead, is_boss, casting, channeling, spell_id,
            start_t, end_t, interruptable, npc_id, uname, hp_pct = pcall(read_enemy_fast, e)
          if not ok_fast then
            self._fault_count = self._fault_count + 1
            valid = Util.safe_method(e, "is_valid", false)
            dead = Util.safe_method(e, "is_dead", false)
            is_boss = Util.safe_method(e, "is_boss", false)
            casting = Util.safe_method(e, "is_casting_spell", false)
            channeling = Util.safe_method(e, "is_channelling_spell", false)
            npc_id = Util.safe_method(e, "get_npc_id", 0)
            uname = Util.safe_method(e, "get_name", "")
            if is_boss == true then
              local hp = Util.safe_method(e, "get_health", 0)
              local mhp = Util.safe_method(e, "get_max_health", 0)
              hp_pct = is_pos_num(mhp) and Util.clamp((Util.safe_num(hp, 0) / mhp) * 100, 0, 100) or 100
            else
              hp_pct = 100
            end
            if casting == true then
              spell_id = Util.safe_method(e, "get_active_spell_id", 0)
              start_t = Util.safe_method(e, "get_active_spell_cast_start_time", 0)
              end_t = Util.safe_method(e, "get_active_spell_cast_end_time", 0)
              interruptable = Util.safe_method(e, "is_active_spell_interruptable", false)
            elseif channeling == true then
              spell_id = Util.safe_method(e, "get_active_channel_spell_id", 0)
              start_t = Util.safe_method(e, "get_active_channel_cast_start_time", 0)
              end_t = Util.safe_method(e, "get_active_channel_cast_end_time", 0)
              interruptable = false
            else
              spell_id, start_t, end_t, interruptable = 0, 0, 0, false
            end
          end

          if valid ~= false and dead ~= true then
            if is_boss == true and boss_hp_pct == nil then
              boss_hp_pct = Util.safe_num(hp_pct, 100)
              boss_name = (type(uname) == "string") and uname or ""
              boss_npc_id = Util.safe_num(npc_id, 0)
            end
            if casting == true or channeling == true then
              local sid = Util.safe_num(spell_id, 0)
              local eta = normalize_cast_remaining(end_t, now, gt_ms)
              local dur = normalize_cast_duration(start_t, end_t, now, gt_ms)
              if dur <= 0 and eta > 0 then dur = eta end
              local sname = resolve_spell_name(a, sid)
              if sname == "" then
                sname = (sid > 0) and ("Spell_" .. tostring(sid)) or "EnemyCast"
              end
              local cat, sev = classify_with_def(sid, sname)
              local src = (is_boss == true) and "boss_cast" or "enemy_cast"
              c_idx = c_idx + 1
              local cast_entry = self._cast_entry_pool[c_idx]
              if cast_entry == nil then
                cast_entry = {}
                self._cast_entry_pool[c_idx] = cast_entry
              end
              cast_entry.name = sname
              cast_entry.spell_id = sid
              cast_entry.category = cat
              cast_entry.eta_sec = eta
              cast_entry.duration = dur
              cast_entry.severity = (is_boss == true and sev == "low") and "medium" or sev
              cast_entry.confidence = (is_boss == true) and 0.95 or 0.85
              cast_entry.source = src
              cast_entry.unit_name = (type(uname) == "string") and uname or ""
              cast_entry.npc_id = Util.safe_num(npc_id, 0)
              cast_entry.is_boss = (is_boss == true)
              cast_entry.is_channel = (channeling == true)
              cast_entry.interruptable = (interruptable == true)
              st.active_casts[c_idx] = cast_entry
              tl_idx = tl_idx + 1
              st.damage_timeline[tl_idx] = cast_entry
            end
          end
        end
      end
    end

    -- Resolve active encounter dynamically (multi-encounter safe)
    local inst_name = ""
    if a ~= nil and type(a.get_instance_name) == "function" then
      local ok_in, iname = pcall(a.get_instance_name, a)
      if ok_in and type(iname) == "string" then
        inst_name = iname
      end
    end
    local def = match_active_encounter(inst_name, boss_name, exboss_enc_id)
    self._active_encounter_def = def
    if def ~= nil then
      self._encounter_def = def
      st.encounter_id = def.encounter_id or def.id
      st.encounter_name = (type(def.name) == "string") and def.name or ""
      st.instance_name = (inst_name ~= "") and inst_name or ((type(def.instance_name) == "string") and def.instance_name or "")
    else
      st.encounter_id = exboss_enc_id
      st.encounter_name = ""
      st.instance_name = inst_name
    end

    -- Automatic phase detection from encounter definition (supports { hp_pct, phase } tables and string phase labels)
    local phase_labels = nil
    if def and type(def.phases) == "table" then
      local has_strings = false
      for pi = 1, #def.phases do
        local pdef = def.phases[pi]
        if type(pdef) == "table" and boss_hp_pct ~= nil and is_finite(pdef.hp_pct) and boss_hp_pct <= pdef.hp_pct then
          if pdef.npc_id == nil or pdef.npc_id == boss_npc_id then
            self:set_phase(pdef.phase, "boss_hp_threshold", now)
          end
        elseif type(pdef) == "string" then
          has_strings = true
        end
      end
      if has_strings then
        phase_labels = def.phases
      end
    end
    st.phase_labels = phase_labels
    if phase_labels ~= nil and type(st.phase) == "number" and phase_labels[st.phase] ~= nil then
      st.phase_label = phase_labels[st.phase]
    else
      st.phase_label = (type(st.phase) == "string") and st.phase or nil
    end

    if tl_idx > 1 then
      table.sort(st.damage_timeline, compare_timeline)
    end
    if t_idx > 1 then
      table.sort(st.timers, compare_timeline)
    end

    -- Identify next key events (nil when none exist; never fabricated)
    local next_raid, next_per, next_tb, next_disp, next_abs, next_crit = nil, nil, nil, nil, nil, nil
    for i = 1, tl_idx do
      local ev = st.damage_timeline[i]
      if next_raid == nil and ev.category == "raid_damage" then
        next_raid = ev
      end
      if next_per == nil and ev.category == "periodic_damage" then
        next_per = ev
      end
      if next_tb == nil and ev.category == "tank_buster" then
        next_tb = ev
      end
      if next_disp == nil and ev.category == "dispel" then
        next_disp = ev
      end
      if next_abs == nil and ev.category == "heal_absorb" then
        next_abs = ev
      end
      if severity_rank(ev.severity) >= 3 and next_crit == nil then
        next_crit = ev
      end
    end

    st.boss_name = boss_name
    st.boss_npc_id = boss_npc_id
    st.boss_hp_pct = boss_hp_pct
    if self._messages_dirty then
      st.recent_messages = self._messages:to_array()
      self._messages_dirty = false
    end
    st.next_raid_damage = next_raid
    st.next_periodic_damage = next_per
    st.next_tank_buster = next_tb
    st.next_dispel_event = next_disp
    st.next_heal_absorb = next_abs
    st.next_critical_event = next_crit
    st.has_timeline_data = (tl_idx > 0)
    st.timer_count = t_idx
    st.active_cast_count = c_idx
    st.updated_at = now
    st.fault_count = self._fault_count

    return st
  end

  return inst
end

return M
