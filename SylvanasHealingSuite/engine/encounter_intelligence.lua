--[[ SylvanasHealingSuite — engine/encounter_intelligence.lua
     Layer 4b: Specialization-independent Encounter Intelligence engine.
     Unifies ExBoss, ExwindTools, DBM, BigWigs, and live cast timelines with:
       - Cross-source timer deduplication & corroboration reliability boost
       - Confirmation classification (confirmed / inferred / uncertain)
       - Reschedule and premature cancellation tracking
       - Granular damage categorization (incl. periodic_damage)
       - Mythic+ trash vs boss mechanic separation
       - Raid-specific prioritization
       - Healing cooldown planning with pre-ramp & gap/overlap warnings
       - Phase history & bounded post-combat encounter history
     Requires ONLY core/util and core/config (zero upward layer imports).
     Zero hardcoded Mistweaver spell IDs.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")
local Config = require("core/config")

local M = {}

local MAX_RESCHEDULED = 64
local MAX_CANCELLED = 64
local MAX_PHASE_HISTORY = 32
local MAX_HISTORY = 24
local DEDUPE_ETA_WINDOW_SEC = 1.5
local RESCHEDULE_DELTA_SEC = 1.0
local CANCEL_MIN_ETA_SEC = 1.0
local OVERLAP_WINDOW_SEC = 6.0
local PLAN_HORIZON_SEC = 30.0
local PRE_RAMP_WINDOW_SEC = 6.0

M.SOURCE_RELIABILITY = {
  boss_cast = 0.96,
  enemy_cast = 0.88,
  ["ExBoss:fixed"] = 0.90,
  ["ExBoss:fixed_ai"] = 0.90,
  ["ExBoss:trash"] = 0.86,
  ["ExBoss:blizzard"] = 0.82,
  ExBoss = 0.88,
  DBM = 0.85,
  BigWigs = 0.85,
  Addon = 0.65,
}

local SEV_RANK = {
  low = 1,
  medium = 2,
  high = 3,
  critical = 4,
}

local function is_finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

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

local function source_reliability(ev)
  if type(ev) ~= "table" then
    return 0.60
  end
  local src = tostring(ev.source or "Addon")
  if src == "ExBoss" and type(ev.exboss_source) == "string" and ev.exboss_source ~= "" then
    local k = "ExBoss:" .. ev.exboss_source
    if M.SOURCE_RELIABILITY[k] ~= nil then
      return M.SOURCE_RELIABILITY[k]
    end
  end
  return M.SOURCE_RELIABILITY[src] or 0.65
end

local function is_confirmed_event(ev, corroborated)
  if corroborated then
    return "confirmed"
  end
  local src = tostring(ev.source or "")
  if src == "boss_cast" or src == "enemy_cast" then
    return "confirmed"
  end
  if src == "ExBoss" then
    local eb = tostring(ev.exboss_source or "fixed")
    if eb == "blizzard" then
      local conf = Util.safe_num(ev.confidence, 0.5)
      if conf <= 0.55 then
        return "uncertain"
      end
      return "inferred"
    end
    return "confirmed"
  end
  if ev.experimental == true then
    return "inferred"
  end
  local cat = tostring(ev.category or "unknown")
  local conf = Util.safe_num(ev.confidence, 0.5)
  if cat == "unknown" and conf < 0.70 then
    return "uncertain"
  end
  local sid = Util.safe_num(ev.spell_id, 0)
  if sid > 0 and conf >= 0.80 then
    return "confirmed"
  end
  return "inferred"
end

local function normalize_key_name(ev)
  local name = tostring(ev.name or "")
  if name == "" then
    return ""
  end
  return string.lower(name)
end

local function is_same_mechanic(a, b)
  local eta_a = Util.safe_num(a.eta_sec, -999)
  local eta_b = Util.safe_num(b.eta_sec, -999)
  if math.abs(eta_a - eta_b) > DEDUPE_ETA_WINDOW_SEC then
    return false
  end
  local sid_a = Util.safe_num(a.spell_id, 0)
  local sid_b = Util.safe_num(b.spell_id, 0)
  if sid_a > 0 and sid_b > 0 and sid_a == sid_b then
    return true
  end
  local na = a._norm_name
  local nb = b._norm_name
  if na ~= "" and na == nb then
    return true
  end
  return false
end

local function event_scope(ev, is_mplus)
  if ev.source == "ExBoss" and ev.exboss_source == "trash" then
    return "trash"
  end
  if ev.source == "enemy_cast" and ev.is_boss ~= true then
    return "trash"
  end
  if ev.source == "boss_cast" or ev.is_boss == true then
    return "boss"
  end
  if is_mplus and ev.is_boss == false then
    return "trash"
  end
  return "boss"
end

local function align_category_for(cat)
  if cat == "tank_buster" then
    return "tank_buster"
  end
  if cat == "dispel" then
    return "dispel"
  end
  if cat == "raid_damage" or cat == "periodic_damage" or cat == "heal_absorb" then
    return "raid_damage"
  end
  return nil
end

local function compute_priority(ev, is_raid)
  local score = (SEV_RANK[ev.severity] or 1) * 25
  local cat = ev.category
  if is_raid then
    if cat == "raid_damage" then score = score + 30
    elseif cat == "periodic_damage" then score = score + 24
    elseif cat == "heal_absorb" then score = score + 22
    elseif cat == "dispel" then score = score + 14
    elseif cat == "tank_buster" then score = score + 10
    elseif cat == "enrage" then score = score + 40 end
  else
    if cat == "tank_buster" then score = score + 22
    elseif cat == "raid_damage" then score = score + 20
    elseif cat == "periodic_damage" then score = score + 18
    elseif cat == "dispel" then score = score + 18
    elseif cat == "heal_absorb" then score = score + 16
    elseif cat == "enrage" then score = score + 35 end
  end
  if ev.confirmation == "confirmed" then score = score + 8
  elseif ev.confirmation == "uncertain" then score = score - 10 end
  local eta = math.max(0, Util.safe_num(ev.eta_sec, PLAN_HORIZON_SEC))
  if eta <= 3 then score = score + 25
  elseif eta <= 6 then score = score + 15
  elseif eta <= 12 then score = score + 8 end
  return score
end

local function compare_unified(a, b)
  if a.eta_sec ~= b.eta_sec then
    return a.eta_sec < b.eta_sec
  end
  if a.priority_score ~= b.priority_score then
    return a.priority_score > b.priority_score
  end
  return tostring(a.name) < tostring(b.name)
end

local function compare_priority(a, b)
  if a.priority_score ~= b.priority_score then
    return a.priority_score > b.priority_score
  end
  return a.eta_sec < b.eta_sec
end

local function damage_pattern_for(cat)
  if cat == "periodic_damage" then return "periodic" end
  if cat == "raid_damage" then return "group_burst" end
  if cat == "tank_buster" then return "tank_spike" end
  if cat == "heal_absorb" then return "heal_absorb" end
  if cat == "dispel" then return "dispel" end
  if cat == "movement" then return "positioning" end
  if cat == "enrage" then return "enrage" end
  return "general"
end

function M.new()
  local inst = {
    _rescheduled = Util.new_ring_buffer(MAX_RESCHEDULED),
    _cancelled = Util.new_ring_buffer(MAX_CANCELLED),
    _phase_history = Util.new_ring_buffer(MAX_PHASE_HISTORY),
    _history = Util.new_ring_buffer(MAX_HISTORY),
    _prev_tracked = {},
    _seen_keys = {},
    _unified_pool = {},
    _unified = {},
    _boss_mechs = {},
    _trash_mechs = {},
    _raid_prio = {},
    _cd_plan = {},
    _cd_plan_pool = {},
    _cd_reserved = {},
    _mech_counts = {},
    _active_enc = {
      started_at = nil,
      encounter_id = nil,
      encounter_name = "",
      instance_name = "",
      peak_events = 0,
      total_deduped = 0,
      total_rescheduled = 0,
      total_cancelled = 0,
      total_gaps = 0,
      phases_seen = 0,
    },
    _last_phase = nil,
    _last_now = 0,
    _total_deduped = 0,
    _total_rescheduled = 0,
    _total_cancelled = 0,
    _out = {},
  }

  local function get_unified_slot(idx)
    local t = inst._unified_pool[idx]
    if t == nil then
      t = { corroborated_by = {} }
      inst._unified_pool[idx] = t
    else
      clear_array(t.corroborated_by)
    end
    return t
  end

  local function get_plan_slot(idx)
    local t = inst._cd_plan_pool[idx]
    if t == nil then
      t = {}
      inst._cd_plan_pool[idx] = t
    end
    return t
  end

  local function reset_active_enc()
    local ae = inst._active_enc
    ae.started_at = nil
    ae.encounter_id = nil
    ae.encounter_name = ""
    ae.instance_name = ""
    ae.peak_events = 0
    ae.total_deduped = 0
    ae.total_rescheduled = 0
    ae.total_cancelled = 0
    ae.total_gaps = 0
    ae.phases_seen = 0
  end

  function inst:reset()
    self._rescheduled:clear()
    self._cancelled:clear()
    self._phase_history:clear()
    self._history:clear()
    clear_table(self._prev_tracked)
    clear_table(self._seen_keys)
    clear_array(self._unified)
    clear_array(self._boss_mechs)
    clear_array(self._trash_mechs)
    clear_array(self._raid_prio)
    clear_array(self._cd_plan)
    clear_table(self._mech_counts)
    reset_active_enc()
    self._last_phase = nil
    self._last_now = 0
    self._total_deduped = 0
    self._total_rescheduled = 0
    self._total_cancelled = 0
    clear_table(self._out)
  end

  function inst:on_encounter_end(now, outcome)
    local t = is_finite(now) and now or self._last_now
    local ae = self._active_enc
    if ae.started_at ~= nil then
      local dur = math.max(0, t - ae.started_at)
      self._history:push({
        encounter_id = ae.encounter_id,
        encounter_name = ae.encounter_name,
        instance_name = ae.instance_name,
        started_at = ae.started_at,
        ended_at = t,
        duration_sec = Util.round(dur, 2),
        outcome = tostring(outcome or "ended"),
        peak_events = ae.peak_events,
        deduped_count = ae.total_deduped,
        rescheduled_count = ae.total_rescheduled,
        cancelled_count = ae.total_cancelled,
        cooldown_gaps_count = ae.total_gaps,
        phases_seen = ae.phases_seen,
      })
    end
    clear_table(self._prev_tracked)
    clear_table(self._seen_keys)
    clear_array(self._unified)
    clear_array(self._boss_mechs)
    clear_array(self._trash_mechs)
    clear_array(self._raid_prio)
    clear_array(self._cd_plan)
    clear_table(self._mech_counts)
    reset_active_enc()
    self._last_phase = nil
  end

  function inst:get_history()
    return self._history:to_array()
  end

  function inst:post_combat_summary(entry)
    local target = entry
    if target == nil then
      local h = self._history:to_array()
      target = h[#h]
    end
    if type(target) ~= "table" then
      return nil
    end
    local stability = "stable"
    if (target.rescheduled_count or 0) + (target.cancelled_count or 0) >= 3 then
      stability = "volatile"
    elseif (target.rescheduled_count or 0) + (target.cancelled_count or 0) >= 1 then
      stability = "adjusted"
    end
    return {
      encounter_id = target.encounter_id,
      encounter_name = target.encounter_name,
      instance_name = target.instance_name,
      duration_sec = target.duration_sec,
      outcome = target.outcome,
      peak_events = target.peak_events,
      deduped_count = target.deduped_count,
      rescheduled_count = target.rescheduled_count,
      cancelled_count = target.cancelled_count,
      cooldown_gaps_count = target.cooldown_gaps_count,
      phases_seen = target.phases_seen,
      timeline_stability = stability,
    }
  end

  --- Unify, deduplicate, classify, separate trash/boss, prioritize, and plan CDs.
  function inst:process(encounter, cooldowns, roster, combat, cfg, now)
    local t = is_finite(now) and now or self._last_now
    if t < self._last_now and (self._last_now - t) > 60 then
      clear_table(self._prev_tracked)
    end
    self._last_now = t

    local enc = (type(encounter) == "table") and encounter or {}
    local raw_tl = (type(enc.damage_timeline) == "table") and enc.damage_timeline or {}
    local s3_active = Config.is_season3_active(cfg)
    local alive_count = (type(roster) == "table" and is_finite(roster.alive_count)) and roster.alive_count or 0
    local active_profile = (type(cfg) == "table" and cfg.activeProfile) or "mythic_plus"
    local is_raid = (active_profile == "raid") or (alive_count > 5)
    local is_mplus = not is_raid

    -- Track active encounter metadata & phase history
    local ae = self._active_enc
    if (#raw_tl > 0 or enc.encounter_id ~= nil or (type(enc.boss_name) == "string" and enc.boss_name ~= "")) and ae.started_at == nil then
      ae.started_at = t
      ae.encounter_id = enc.encounter_id
      ae.encounter_name = tostring(enc.encounter_name or enc.boss_name or "")
      ae.instance_name = tostring(enc.instance_name or "")
    elseif ae.started_at ~= nil then
      if enc.encounter_id ~= nil then ae.encounter_id = enc.encounter_id end
      if type(enc.encounter_name) == "string" and enc.encounter_name ~= "" then
        ae.encounter_name = enc.encounter_name
      end
      if type(enc.instance_name) == "string" and enc.instance_name ~= "" then
        ae.instance_name = enc.instance_name
      end
    end

    local cur_phase = enc.phase
    if cur_phase ~= nil and cur_phase ~= self._last_phase then
      if self._last_phase ~= nil then
        self._phase_history:push({
          t = t,
          from_phase = self._last_phase,
          to_phase = cur_phase,
          reason = tostring(enc.phase_reason or "transition"),
        })
        ae.phases_seen = ae.phases_seen + 1
      elseif ae.phases_seen == 0 then
        ae.phases_seen = 1
      end
      self._last_phase = cur_phase
    end

    -- 1. Cancel/Reschedule tracking by stable source key
    local seen = self._seen_keys
    clear_table(seen)
    local prev = self._prev_tracked
    local tick_resched = 0
    local tick_cancel = 0

    for i = 1, #raw_tl do
      local ev = raw_tl[i]
      if type(ev) == "table" and is_finite(ev.eta_sec) then
        local src = tostring(ev.source or "Addon")
        local key = (ev.key ~= nil and ev.key ~= "") and tostring(ev.key) or (src .. ":" .. tostring(ev.id or ev.spell_id or ev.name or i))
        seen[key] = true
        local pe = prev[key]
        if pe ~= nil then
          local delta = ev.eta_sec - pe.eta_sec
          if math.abs(delta) > RESCHEDULE_DELTA_SEC and not (pe.eta_sec > ev.eta_sec and math.abs(delta) <= 2.0 and t > pe.at) then
            -- Adjust for elapsed time before flagging a genuine reschedule
            local expected_eta = pe.eta_sec - math.max(0, t - pe.at)
            local adj_delta = ev.eta_sec - expected_eta
            if math.abs(adj_delta) > RESCHEDULE_DELTA_SEC then
              tick_resched = tick_resched + 1
              self._total_rescheduled = self._total_rescheduled + 1
              ae.total_rescheduled = ae.total_rescheduled + 1
              self._rescheduled:push({
                t = t,
                key = key,
                name = tostring(ev.name or ""),
                prev_eta = Util.round(expected_eta, 2),
                new_eta = Util.round(ev.eta_sec, 2),
                delta = Util.round(adj_delta, 2),
              })
            end
          end
          pe.eta_sec = ev.eta_sec
          pe.at = t
          pe.name = tostring(ev.name or "")
        else
          prev[key] = {
            eta_sec = ev.eta_sec,
            at = t,
            name = tostring(ev.name or ""),
          }
        end
      end
    end

    for k, pe in pairs(prev) do
      if not seen[k] then
        local remaining_est = pe.eta_sec - math.max(0, t - pe.at)
        if remaining_est > CANCEL_MIN_ETA_SEC then
          tick_cancel = tick_cancel + 1
          self._total_cancelled = self._total_cancelled + 1
          ae.total_cancelled = ae.total_cancelled + 1
          self._cancelled:push({
            t = t,
            key = k,
            name = pe.name,
            remaining_at_cancel = Util.round(remaining_est, 2),
          })
        end
        prev[k] = nil
      end
    end

    -- 2. Cross-source deduplication & reliability weighting
    local unified = self._unified
    clear_array(unified)
    local u_count = 0
    local deduped = 0

    for i = 1, #raw_tl do
      local ev = raw_tl[i]
      if type(ev) == "table" and is_finite(ev.eta_sec) and ev.eta_sec >= 0 then
        local is_exp = (ev.experimental == true)
        if not is_exp or s3_active then
          local norm_name = normalize_key_name(ev)
          local rel = source_reliability(ev)
          local ev_conf = Util.safe_num(ev.confidence, rel)
          local matched_idx = nil

          for j = 1, u_count do
            local existing = unified[j]
            local sid_a = Util.safe_num(ev.spell_id, 0)
            local sid_b = Util.safe_num(existing.spell_id, 0)
            local same = false
            if math.abs(ev.eta_sec - existing.eta_sec) <= DEDUPE_ETA_WINDOW_SEC then
              if sid_a > 0 and sid_b > 0 and sid_a == sid_b then
                same = true
              elseif norm_name ~= "" and norm_name == existing._norm_name then
                same = true
              end
            end
            if same then
              matched_idx = j
              break
            end
          end

          if matched_idx ~= nil then
            deduped = deduped + 1
            local target = unified[matched_idx]
            local ev_src = tostring(ev.source or "Addon")
            local cb_list = target.corroborated_by
            local already = false
            for ci = 1, #cb_list do
              if cb_list[ci] == ev_src then already = true break end
            end
            if not already then
              cb_list[#cb_list + 1] = ev_src
            end
            -- Upgrade primary metadata if the incoming source is strictly more reliable
            if rel > target.source_reliability then
              local prev_src = target.source
              local prev_already = false
              for ci = 1, #cb_list do
                if cb_list[ci] == prev_src then prev_already = true break end
              end
              if not prev_already then
                cb_list[#cb_list + 1] = prev_src
              end
              target.source = ev_src
              target.exboss_source = ev.exboss_source
              target.source_reliability = rel
              target.key = ev.key or target.key
              target.id = ev.id or target.id
              target.eta_sec = ev.eta_sec
              target.duration = Util.safe_num(ev.duration, target.duration)
              if type(ev.name) == "string" and ev.name ~= "" then
                target.name = ev.name
                target._norm_name = norm_name
              end
            end
            if ev.category ~= "unknown" and target.category == "unknown" then
              target.category = ev.category
              target.severity = ev.severity or target.severity
              target.damage_pattern = damage_pattern_for(target.category)
            end
            local best_c = math.max(target.confidence, ev_conf)
            target.confidence = Util.round(math.min(0.97, best_c + 0.06), 4)
            target.confirmation = "confirmed"
            target.corroborated = true
          else
            u_count = u_count + 1
            local slot = get_unified_slot(u_count)
            local cat = tostring(ev.category or "unknown")
            local sev = tostring(ev.severity or "low")
            local src = tostring(ev.source or "Addon")
            slot.key = ev.key
            slot.id = ev.id
            slot.spell_id = Util.safe_num(ev.spell_id, 0)
            slot.name = tostring(ev.name or "")
            slot._norm_name = norm_name
            slot.category = cat
            slot.severity = sev
            slot.damage_pattern = damage_pattern_for(cat)
            slot.eta_sec = ev.eta_sec
            slot.duration = Util.safe_num(ev.duration, 0)
            slot.source = src
            slot.exboss_source = ev.exboss_source
            slot.is_boss = ev.is_boss
            slot.is_channel = ev.is_channel
            slot.interruptable = ev.interruptable
            slot.experimental = is_exp
            slot.source_reliability = rel
            slot.confidence = Util.round(Util.clamp(ev_conf, 0, 1), 4)
            slot.corroborated = false
            slot.corroborated_by[1] = src
            slot.confirmation = is_confirmed_event(ev, false)
            slot.scope = event_scope(ev, is_mplus)
            slot.priority_score = 0
            unified[u_count] = slot
          end
        end
      end
    end

    self._total_deduped = self._total_deduped + deduped
    ae.total_deduped = ae.total_deduped + deduped
    if u_count > ae.peak_events then
      ae.peak_events = u_count
    end

    -- 3. Priority scoring, boss/trash separation, category counters
    local boss_mechs = self._boss_mechs
    local trash_mechs = self._trash_mechs
    local raid_prio = self._raid_prio
    local counts = self._mech_counts
    clear_array(boss_mechs)
    clear_array(trash_mechs)
    clear_array(raid_prio)
    clear_table(counts)

    local next_raid, next_periodic, next_tb, next_disp, next_abs, next_crit = nil, nil, nil, nil, nil, nil
    for i = 1, u_count do
      local ev = unified[i]
      ev.priority_score = compute_priority(ev, is_raid)
    end
    if u_count > 1 then
      table.sort(unified, compare_unified)
    end

    for i = 1, u_count do
      local ev = unified[i]
      local cat = ev.category
      counts[cat] = (counts[cat] or 0) + 1
      if ev.scope == "trash" then
        trash_mechs[#trash_mechs + 1] = ev
      else
        boss_mechs[#boss_mechs + 1] = ev
      end
      raid_prio[i] = ev
      if next_raid == nil and cat == "raid_damage" then next_raid = ev end
      if next_periodic == nil and cat == "periodic_damage" then next_periodic = ev end
      if next_tb == nil and cat == "tank_buster" then next_tb = ev end
      if next_disp == nil and cat == "dispel" then next_disp = ev end
      if next_abs == nil and cat == "heal_absorb" then next_abs = ev end
      if next_crit == nil and (SEV_RANK[ev.severity] or 1) >= 3 then next_crit = ev end
    end
    if #raid_prio > 1 then
      table.sort(raid_prio, compare_priority)
    end

    -- 4. Healing Cooldown Planning (next 30s)
    local cd_plan = self._cd_plan
    local cd_reserved = self._cd_reserved
    clear_array(cd_plan)
    clear_table(cd_reserved)
    local cd_entries = (type(cooldowns) == "table" and type(cooldowns.entries) == "table") and cooldowns.entries or {}
    local p_idx = 0
    local gaps = 0
    local pre_ramp_active = false

    for i = 1, u_count do
      local ev = unified[i]
      local need_cat = align_category_for(ev.category)
      if need_cat ~= nil and ev.eta_sec <= PLAN_HORIZON_SEC then
        local overlap = false
        for j = 1, u_count do
          if j ~= i then
            local other = unified[j]
            if (SEV_RANK[other.severity] or 1) >= 3 and math.abs(other.eta_sec - ev.eta_sec) <= OVERLAP_WINDOW_SEC then
              overlap = true
              break
            end
          end
        end

        local best_cd = nil
        local best_rem = math.huge
        for ci = 1, #cd_entries do
          local cd = cd_entries[ci]
          if type(cd) == "table" and cd.learned ~= false and not cd_reserved[cd.spell_id] then
            local match = (cd.align_cat == need_cat)
              or (need_cat == "raid_damage" and (cd.category == "raid" or cd.category == "major" or cd.category == "aoe"))
              or (need_cat == "tank_buster" and (cd.category == "tank" or cd.category == "external"))
              or (need_cat == "dispel" and cd.category == "dispel")
            if match then
              local rem = (cd.ready == true or (cd.charges or 0) > 0) and 0 or Util.safe_num(cd.remaining, 999)
              if rem <= ev.eta_sec + 0.5 and rem < best_rem then
                best_rem = rem
                best_cd = cd
              end
            end
          end
        end

        p_idx = p_idx + 1
        local slot = get_plan_slot(p_idx)
        slot.event_name = ev.name
        slot.spell_id = ev.spell_id
        slot.category = ev.category
        slot.damage_pattern = ev.damage_pattern
        slot.eta_sec = ev.eta_sec
        slot.severity = ev.severity
        slot.confirmation = ev.confirmation
        slot.scope = ev.scope
        slot.overlap_warning = overlap
        if best_cd ~= nil then
          cd_reserved[best_cd.spell_id] = true
          slot.assigned_spell_id = best_cd.spell_id
          slot.assigned_spell_name = tostring(best_cd.name or "")
          slot.assigned_ready_in = best_rem
          if ev.eta_sec <= PRE_RAMP_WINDOW_SEC then
            slot.status = "pre_ramp"
            pre_ramp_active = true
          else
            slot.status = "assigned"
          end
        else
          slot.assigned_spell_id = nil
          slot.assigned_spell_name = nil
          slot.assigned_ready_in = nil
          slot.status = "gap_warning"
          gaps = gaps + 1
        end
        cd_plan[p_idx] = slot
      end
    end
    ae.total_gaps = math.max(ae.total_gaps, gaps)

    local out = self._out
    out.unified_events = unified
    out.event_count = u_count
    out.boss_mechanics = boss_mechs
    out.trash_mechanics = trash_mechs
    out.raid_priority_events = raid_prio
    out.cooldown_plan = cd_plan
    out.cooldown_gaps_count = gaps
    out.pre_ramp_active = pre_ramp_active
    out.mechanic_counts = counts
    out.deduped_count = deduped
    out.total_deduped = self._total_deduped
    out.rescheduled_count = tick_resched
    out.total_rescheduled = self._total_rescheduled
    out.cancelled_count = tick_cancel
    out.total_cancelled = self._total_cancelled
    out.next_raid_damage = next_raid
    out.next_periodic_damage = next_periodic
    out.next_tank_buster = next_tb
    out.next_dispel_event = next_disp
    out.next_heal_absorb = next_abs
    out.next_critical_event = next_crit
    out.season3_active = s3_active
    out.is_raid = is_raid
    out.phase = cur_phase
    out.phase_history_count = self._phase_history:count()
    out.history_count = self._history:count()
    out.rescheduled_events = self._rescheduled
    out.cancelled_events = self._cancelled
    out.phase_history = self._phase_history
    return out
  end

  return inst
end

return M
