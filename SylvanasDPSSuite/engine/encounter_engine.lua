--[[ SylvanasDPSSuite — engine/encounter_engine.lua
     Smart Encounter Engine: ingests BigWigs / LittleWigs / DBM timers,
     spell-cast callbacks, and Midnight encounter profiles; evaluates upcoming
     mechanics across 1s–30s windows; produces explainable, priority-ranked
     encounter overrides (CD holds, add pooling, defensive triggers, burst sync). ]]

local Profiles = require("data/encounters_midnight")

local M = {}

function M.new(adapter)
  local ee = {
    _timers = {},        -- [key] = { id, source, spell_id, name, category, severity, starts_at, fires_at, expires_at, mult }
    _active_phase = nil, -- current active window if any
    _bridges_installed = false,
    _bridge_status = { dbm = false, bigwigs = false },
  }

  local function classify(spell_id, text)
    if spell_id and Profiles.BY_SPELL_ID[spell_id] then
      local p = Profiles.BY_SPELL_ID[spell_id]
      return p.category, p.severity, p.name, p.duration or 3.0, p.mult
    end
    local low = string.lower(tostring(text or ""))
    for i = 1, #Profiles.KEYWORDS do
      local kw = Profiles.KEYWORDS[i]
      local words = kw.keywords
      if type(words) == "table" then
        for j = 1, #words do
          if low:find(words[j], 1, true) then
            return kw.category, kw.severity, text, 3.0, nil
          end
        end
      elseif type(kw.pattern) == "string" and low:match(kw.pattern) then
        return kw.category, kw.severity, text, 3.0, nil
      end
    end
    return nil, "low", text, 3.0, nil
  end

  function ee:install_bridges()
    if self._bridges_installed then return self._bridge_status end
    self._bridges_installed = true
    self._bridge_status = adapter:register_addon_bridges(
      function(source, key, spell_id, sec, text)
        self:ingest_timer(source, key, spell_id, sec, text)
      end,
      function(_source, key)
        self:cancel_timer(key)
      end,
      function(source, spell_id, text)
        -- Immediate announcement with no bar duration -> 1.5s urgent window
        self:ingest_timer(source, "msg_" .. tostring(spell_id or text), spell_id, 1.5, text)
      end
    )
    return self._bridge_status
  end

  function ee:ingest_timer(source, key, spell_id, sec, text)
    local cat, sev, label, dur, mult = classify(spell_id, text)
    if not cat then return false end
    local now = adapter:now()
    local delay = math.max(0, tonumber(sec) or 0)
    local id = tostring(key or (tostring(spell_id or "0") .. ":" .. tostring(label)))
    self._timers[id] = {
      id = id,
      source = source or "profile",
      spell_id = spell_id,
      name = label or tostring(spell_id or id),
      raw_text = tostring(text or label or ""),
      category = cat,
      severity = sev or "medium",
      starts_at = now,
      fires_at = now + delay,
      expires_at = now + delay + dur,
      mult = mult,
    }
    return true
  end

  function ee:cancel_timer(key_or_text)
    if key_or_text == nil then return end
    local needle = tostring(key_or_text)
    if self._timers[needle] ~= nil then
      self._timers[needle] = nil
      return
    end
    -- BigWigs_StopBar passes the rendered bar text rather than the original bar key.
    for id, t in pairs(self._timers) do
      if t.raw_text == needle or t.name == needle then
        self._timers[id] = nil
      end
    end
  end

  function ee:clear()
    self._timers = {}
    self._active_phase = nil
  end

  --- Observe live enemy casts from CombatState / TargetEval and feed profile matches.
  function ee:observe_casts(targets, now)
    if not (targets and targets.enemies) then return end
    for i = 1, #targets.enemies do
      local e = targets.enemies[i]
      if (e.is_casting or e.is_channeling) and e.cast_spell_id and e.cast_spell_id > 0 then
        local prof = Profiles.BY_SPELL_ID[e.cast_spell_id]
        if prof then
          local rem = 1.5
          if e.cast_end and e.cast_end > now then
            rem = e.cast_end - now
          end
          local id = "cast_" .. tostring(e.key) .. "_" .. tostring(e.cast_spell_id)
          if not self._timers[id] then
            self._timers[id] = {
              id = id,
              source = "cast_poll",
              spell_id = e.cast_spell_id,
              name = prof.name,
              category = prof.category,
              severity = prof.severity,
              starts_at = now,
              fires_at = now + rem,
              expires_at = now + rem + (prof.duration or 3.0),
              mult = prof.mult,
            }
          end
        end
      end
    end
  end

  function ee:evaluate(snap, targets, cfg)
    local now = snap.now
    local enc_cfg = cfg.encounter or {}
    if enc_cfg.enabled == false then
      return {
        enabled = false,
        upcoming = {},
        active = {},
        overrides = {},
        flags = {},
        bridge_status = self._bridge_status,
      }
    end

    self:observe_casts(targets, now)

    local upcoming = {}
    local active   = {}
    local flags    = {
      raid_damage_soon = false,
      tank_damage_soon = false,
      forced_movement_soon = false,
      invuln_soon = false,
      invuln_active = false,
      add_spawn_soon = false,
      vulnerability_active = false,
      vulnerability_soon = false,
      downtime_soon = false,
      interrupt_conflict_soon = false,
    }

    for id, t in pairs(self._timers) do
      if t.expires_at <= now then
        self._timers[id] = nil
      else
        local time_to_fire = math.max(0, t.fires_at - now)
        local time_to_end  = math.max(0, t.expires_at - now)
        local item = {
          id = t.id,
          source = t.source,
          spell_id = t.spell_id,
          name = t.name,
          category = t.category,
          severity = t.severity,
          in_sec = time_to_fire,
          remains_sec = time_to_end,
          mult = t.mult,
        }
        if now >= t.fires_at then
          active[#active + 1] = item
          if t.category == "invulnerability" then flags.invuln_active = true end
          if t.category == "vulnerability" then flags.vulnerability_active = true end
          if t.category == "raid_damage" then flags.raid_damage_soon = true end
          if t.category == "tank_damage" then flags.tank_damage_soon = true end
        else
          upcoming[#upcoming + 1] = item
          if t.category == "raid_damage" and time_to_fire <= 4.0 then flags.raid_damage_soon = true end
          if t.category == "tank_damage" and time_to_fire <= 3.5 then flags.tank_damage_soon = true end
          if t.category == "forced_movement" and time_to_fire <= (enc_cfg.delayCdOnMovementSec or 5.0) then
            flags.forced_movement_soon = true
          end
          if (t.category == "invulnerability" or t.category == "downtime") and time_to_fire <= (enc_cfg.delayCdOnInvulnSec or 6.0) then
            flags.invuln_soon = true
            if t.category == "downtime" then flags.downtime_soon = true end
          end
          if t.category == "add_spawn" and time_to_fire <= (enc_cfg.poolBeforeAddSec or 4.0) then
            flags.add_spawn_soon = true
          end
          if t.category == "vulnerability" and time_to_fire <= (enc_cfg.burstSyncWindowSec or 4.0) then
            flags.vulnerability_soon = true
          end
          if t.category == "interrupt_critical" and time_to_fire <= 3.0 then
            flags.interrupt_conflict_soon = true
          end
        end
      end
    end

    table.sort(upcoming, function(a, b) return a.in_sec < b.in_sec end)
    table.sort(active,   function(a, b) return a.remains_sec < b.remains_sec end)

    -- Generate explainable, priority-ranked overrides
    local overrides = {}
    if flags.invuln_active or flags.invuln_soon then
      overrides[#overrides + 1] = {
        type = "HOLD_MAJOR_CD",
        priority = 100,
        reason_code = flags.invuln_active and "ENC_INVULN_ACTIVE" or "ENC_INVULN_SOON",
        message = flags.invuln_active and "Boss invulnerable: hold major offensive CDs" or "Boss invulnerability/downtime imminent: delay major offensive CDs",
      }
    end
    if flags.forced_movement_soon then
      overrides[#overrides + 1] = {
        type = "HOLD_MAJOR_CD",
        priority = 90,
        reason_code = "ENC_FORCED_MOVEMENT_SOON",
        message = "Forced movement mechanic imminent: delay major offensive burst window",
      }
    end
    if flags.vulnerability_soon and not flags.vulnerability_active then
      overrides[#overrides + 1] = {
        type = "SYNC_BURST_SOON",
        priority = 85,
        reason_code = "ENC_VULNERABILITY_SOON",
        message = "Damage vulnerability window imminent: hold major CDs & pool resources to sync",
      }
    end
    if flags.vulnerability_active then
      overrides[#overrides + 1] = {
        type = "SEND_BURST_NOW",
        priority = 95,
        reason_code = "ENC_VULNERABILITY_ACTIVE",
        message = "Damage vulnerability window active: prioritize burst CDs & trinkets",
      }
    end
    if flags.add_spawn_soon then
      overrides[#overrides + 1] = {
        type = "POOL_FOR_ADDS",
        priority = 75,
        reason_code = "ENC_ADD_SPAWN_SOON",
        message = "Priority adds spawning soon: pool resources for AoE burst/spread",
      }
    end
    if flags.raid_damage_soon then
      overrides[#overrides + 1] = {
        type = "DEFENSIVE_PREP",
        priority = 80,
        reason_code = "ENC_RAID_DAMAGE_SOON",
        message = "Incoming raid-wide damage: prepare defensive mitigation",
      }
    end
    if flags.interrupt_conflict_soon and enc_cfg.warnChannelInterruptConflict ~= false then
      overrides[#overrides + 1] = {
        type = "INTERRUPT_WARNING",
        priority = 82,
        reason_code = "ENC_INTERRUPT_CONFLICT",
        message = "Critical interrupt cast imminent: avoid long channel commitments",
      }
    end

    table.sort(overrides, function(a, b) return a.priority > b.priority end)

    return {
      enabled = true,
      instance_name = snap.instance.instance_name or "",
      instance_kind = snap.instance.kind or "open_world",
      upcoming = upcoming,
      active = active,
      overrides = overrides,
      flags = flags,
      bridge_status = self._bridge_status,
    }
  end

  return ee
end

return M
