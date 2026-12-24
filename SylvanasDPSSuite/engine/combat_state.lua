--[[ SylvanasDPSSuite — engine/combat_state.lua
     Per-tick cached Combat State Engine. Minimizes Sylvanas API calls by
     reading player vitals, resources, auras, cast state, and equipped slots
     once per tick. Also tracks cast-time empowered DoT snapshots (e.g.
     Improved Garrote) via `on_spell_cast`. ]]

local M = {}

local function safe(fn, fallback)
  local ok, v = pcall(fn)
  if ok and v ~= nil then
    return v
  end
  return fallback
end

local function normalize_aura_times(exp, dur, now, game_time_ms)
  local rem = 0
  local exp_is_ms = false
  if exp > 0 then
    local has_distinct_ms = type(game_time_ms) == "number" and math.abs(game_time_ms - now * 1000) > 1000
    if has_distinct_ms and math.abs(exp - game_time_ms) < math.abs(exp - now) then
      exp_is_ms = true
      rem = (exp - game_time_ms) / 1000
    elseif exp > 1e7 and now < 1e7 then
      exp_is_ms = true
      rem = (exp / 1000) - now
    else
      rem = exp - now
    end
    if rem < 0 then rem = 0 end
  elseif dur == 0 then
    rem = 999
  end
  if exp_is_ms and dur > 100 then
    dur = dur / 1000
  elseif dur > 10000 then
    dur = dur / 1000
  end
  return rem, dur
end

local function index_auras(unit, now, game_time_ms, kind)
  local map = {}
  if not unit then return map end
  local list
  pcall(function()
    if kind == "buff" and unit.get_buffs then
      list = unit:get_buffs()
    elseif kind == "debuff" and unit.get_debuffs then
      list = unit:get_debuffs()
    end
    if (not list or #list == 0) and unit.get_auras then
      list = unit:get_auras()
    end
  end)
  if type(list) ~= "table" then
    return map
  end
  for i = 1, #list do
    local a = list[i]
    if a then
      local id = a.buff_id or a.spell_id
      if id then
        local rem, dur = normalize_aura_times(a.expire_time or 0, a.duration or 0, now, game_time_ms)
        local entry = {
          id = id,
          name = a.buff_name or "",
          stacks = math.max(1, a.count or 1),
          duration = dur,
          remains = rem,
          caster = a.caster,
        }
        local prev = map[id]
        if not prev or entry.remains > prev.remains then
          map[id] = entry
        end
      end
    end
  end
  return map
end

function M.new(adapter)
  local cs = {
    _adapter = adapter,
    _combat_start_at = nil,
    _last_move_at = 0,
    _last_mount_at = 0,
    _last_cast_at = 0,
    _last_cast_spell_id = 0,
    _empowered_dots = {}, -- [guid_or_key] = { [spell_id] = { pmultiplier, applied_at } }
    _last_dot_prune_at = 0,
    _spell_learned_cache = {},
    _trinkets_cache = nil,
    _trinkets_cached_at = -1,
    snapshot = nil,
  }

  local EMPOWERED_DOT_TTL_SEC = 45.0

  function cs:_prune_empowered_dots(now)
    for ukey, by_spell in pairs(self._empowered_dots) do
      local any_left = false
      for sid, entry in pairs(by_spell) do
        if not entry or (now - (entry.applied_at or 0)) > EMPOWERED_DOT_TTL_SEC or now < (entry.applied_at or 0) then
          by_spell[sid] = nil
        else
          any_left = true
        end
      end
      if not any_left then
        self._empowered_dots[ukey] = nil
      end
    end
    self._last_dot_prune_at = now
  end

  function cs:invalidate_talent_cache()
    self._spell_learned_cache = {}
  end

  function cs:is_learned(id_or_list)
    if type(id_or_list) == "number" then
      local cached = self._spell_learned_cache[id_or_list]
      if cached ~= nil then return cached end
      local v = self._adapter:is_spell_learned(id_or_list) or self._adapter:has_spell(id_or_list)
      self._spell_learned_cache[id_or_list] = v
      return v
    elseif type(id_or_list) == "table" then
      for i = 1, #id_or_list do
        if self:is_learned(id_or_list[i]) then
          return true
        end
      end
    end
    return false
  end

  function cs:resolve_spell_id(id_or_list)
    if type(id_or_list) == "number" then
      return id_or_list
    end
    if type(id_or_list) == "table" then
      for i = 1, #id_or_list do
        if self:is_learned(id_or_list[i]) then
          return id_or_list[i]
        end
      end
      return id_or_list[1]
    end
    return nil
  end

  --- Hook called from `core.register_on_spell_cast_callback` to track
  --- player casts and Improved Garrote / stealth-empowered DoT snapshots.
  function cs:on_spell_cast(spell_id, caster, target)
    local me = self._adapter:get_local_player()
    if not me or caster ~= me then
      return
    end
    local now = self._adapter:now()
    self._last_cast_at = now
    self._last_cast_spell_id = spell_id or 0
    -- Garrote (703) empowered check
    if spell_id == 703 and target then
      local snap = self.snapshot
      local empowered = false
      if snap and snap.player then
        empowered = snap.player.stealthed
          or self:has_buff(snap, { 392401, 392403 })
      end
      local key = tostring(target)
      self._empowered_dots[key] = self._empowered_dots[key] or {}
      self._empowered_dots[key][703] = {
        pmultiplier = empowered and 1.5 or 1.0,
        applied_at = now,
      }
    end
  end

  function cs:get_dot_pmultiplier(target, spell_id, current_remains)
    if not target then return 1.0 end
    local key = tostring(target)
    local rec = self._empowered_dots[key]
    local entry = rec and rec[spell_id]
    if not entry then return 1.0 end
    local now = self._adapter:now()
    if (current_remains ~= nil and current_remains <= 0)
        or (now - (entry.applied_at or 0)) > EMPOWERED_DOT_TTL_SEC
        or now < (entry.applied_at or 0) then
      rec[spell_id] = nil
      if next(rec) == nil then self._empowered_dots[key] = nil end
      return 1.0
    end
    return entry.pmultiplier or 1.0
  end

  function cs:aura_info(aura_map, id_or_list)
    if not aura_map then return nil end
    if type(id_or_list) == "number" then
      return aura_map[id_or_list]
    end
    if type(id_or_list) == "table" then
      local best = nil
      for i = 1, #id_or_list do
        local e = aura_map[id_or_list[i]]
        if e and (not best or e.remains > best.remains) then
          best = e
        end
      end
      return best
    end
    return nil
  end

  function cs:has_buff(snap, id_or_list)
    return self:aura_info(snap.player.buffs, id_or_list) ~= nil
  end

  function cs:buff_remains(snap, id_or_list)
    local a = self:aura_info(snap.player.buffs, id_or_list)
    return a and a.remains or 0
  end

  function cs:buff_stacks(snap, id_or_list)
    local a = self:aura_info(snap.player.buffs, id_or_list)
    return a and a.stacks or 0
  end

  function cs:has_debuff(unit_auras, id_or_list)
    return self:aura_info(unit_auras, id_or_list) ~= nil
  end

  function cs:debuff_remains(unit_auras, id_or_list)
    local a = self:aura_info(unit_auras, id_or_list)
    return a and a.remains or 0
  end

  function cs:debuff_stacks(unit_auras, id_or_list)
    local a = self:aura_info(unit_auras, id_or_list)
    return a and a.stacks or 0
  end

  --- Pandemic check: refreshable if remaining <= base_duration * ratio (default 0.30).
  function cs:is_refreshable(remains, base_duration, ratio)
    if remains <= 0 then return true end
    return remains <= (base_duration * (ratio or 0.30))
  end

  function cs:capture(cfg)
    local now = self._adapter:now()
    local game_time_ms = self._adapter:game_time_ms()
    if (now - (self._last_dot_prune_at or 0)) >= 10.0 or now < (self._last_dot_prune_at or 0) then
      self:_prune_empowered_dots(now)
    end
    local me = self._adapter:get_local_player()
    if not me then
      self.snapshot = nil
      return nil
    end

    local pt = self._adapter:power_types()
    local class_id = safe(function() return me:get_class() end, 0)
    local spec_id  = self._adapter:get_specialization_id(me)
    local in_combat = safe(function() return me:is_in_combat() end, false)
    local is_moving = safe(function() return me:is_moving() end, false)
    local is_mounted = safe(function() return me:is_mounted() end, false)

    if in_combat then
      if not self._combat_start_at then self._combat_start_at = now end
    else
      self._combat_start_at = nil
      -- Periodically refresh talent cache out of combat
      self._spell_learned_cache = {}
    end
    if is_moving then self._last_move_at = now end
    if is_mounted then self._last_mount_at = now end

    local hp = safe(function() return me:get_health() end, 1)
    local max_hp = safe(function() return me:get_max_health() end, 1)
    if max_hp <= 0 then max_hp = 1 end
    local energy = safe(function() return me:get_power(pt.ENERGY) end, 0)
    local max_energy = safe(function() return me:get_max_power(pt.ENERGY) end, 100)
    if max_energy <= 0 then max_energy = 100 end
    local cp = safe(function() return me:get_power(pt.COMBOPOINTS) end, 0)
    local max_cp = safe(function() return me:get_max_power(pt.COMBOPOINTS) end, 5)
    if max_cp <= 0 then max_cp = 5 end
    local mana = safe(function() return me:get_power(pt.MANA) end, 0)
    local max_mana = safe(function() return me:get_max_power(pt.MANA) end, 0)

    local ping_ms = self._adapter:get_ping_ms()
    local gcd = self._adapter:get_global_cooldown(me)
    local buffs = index_auras(me, now, game_time_ms, "buff")
    local debuffs = index_auras(me, now, game_time_ms, "debuff")

    -- Stealth mask: Stealth (1784 / 115191), Vanish (11327 / 1856), Subterfuge (115192), Shadow Dance (185422)
    local stealthed = (buffs[1784] ~= nil) or (buffs[115191] ~= nil)
      or (buffs[11327] ~= nil) or (buffs[1856] ~= nil)
      or (buffs[115192] ~= nil) or (buffs[185422] ~= nil)

    local casting = safe(function() return me:is_casting_spell() end, false)
    local channeling = safe(function() return me:is_channelling_spell() end, false)
    local active_spell_id = 0
    if casting then
      active_spell_id = safe(function() return me:get_active_spell_id() end, 0)
    elseif channeling then
      active_spell_id = safe(function() return me:get_active_channel_spell_id() end, 0)
    end

    -- Refresh equipped trinket item IDs every 5 seconds
    if not self._trinkets_cache or (now - self._trinkets_cached_at) > 5.0 or now < self._trinkets_cached_at then
      local t1, t2 = nil, nil
      pcall(function()
        if me.get_item_at_inventory_slot then
          local s13 = me:get_item_at_inventory_slot(13)
          if s13 and s13.object and s13.object.get_item_id then t1 = s13.object:get_item_id() end
          local s14 = me:get_item_at_inventory_slot(14)
          if s14 and s14.object and s14.object.get_item_id then t2 = s14.object:get_item_id() end
        end
      end)
      self._trinkets_cache = { slot13 = t1, slot14 = t2 }
      self._trinkets_cached_at = now
    end

    local dismount_grace = (cfg and cfg.runtime and cfg.runtime.dismountGraceSec) or 0.8
    local dismount_elapsed = math.max(0, now - (self._last_mount_at or 0))

    local snap = {
      now = now,
      game_time_ms = game_time_ms,
      ping_ms = ping_ms,
      ping_sec = ping_ms / 1000,
      gcd = gcd,
      in_combat = in_combat,
      combat_time_sec = self._combat_start_at and math.max(0, now - self._combat_start_at) or 0,
      instance = self._adapter:get_instance_context(),
      player = {
        unit = me,
        class_id = class_id,
        spec_id = spec_id,
        hp = hp,
        max_hp = max_hp,
        hp_pct = (hp / max_hp) * 100,
        shield = safe(function() return me:get_total_shield() end, 0),
        energy = energy,
        max_energy = max_energy,
        energy_pct = (energy / max_energy) * 100,
        energy_deficit = max_energy - energy,
        cp = cp,
        max_cp = max_cp,
        cp_deficit = max_cp - cp,
        mana = mana,
        max_mana = max_mana,
        is_moving = is_moving,
        standing_sec = is_moving and 0 or math.max(0, now - (self._last_move_at or now)),
        is_mounted = is_mounted,
        dismount_ready = (not is_mounted) and (dismount_elapsed >= dismount_grace),
        stealthed = stealthed,
        casting = casting,
        channeling = channeling,
        active_spell_id = active_spell_id,
        buffs = buffs,
        debuffs = debuffs,
        trinkets = self._trinkets_cache,
        position = safe(function() return me:get_position() end, nil),
        rotation = safe(function() return me:get_rotation() end, 0),
        direction = safe(function() return me:get_direction() end, nil),
        target = safe(function() return me:get_target() end, nil),
      },
      aura_cache_fn = function(unit, kind)
        return index_auras(unit, now, game_time_ms, kind)
      end,
    }

    self.snapshot = snap
    return snap
  end

  return cs
end

return M
