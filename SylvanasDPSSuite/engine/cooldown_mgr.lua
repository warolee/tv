--[[ SylvanasDPSSuite — engine/cooldown_mgr.lua
     Cooldown Manager: tracks spell cooldowns & charges, forecasts availability
     across 1s–30s windows, evaluates TTD gates, and tracks Trinket/Racial CDs
     with cached offensive racial discovery and closure-free item cooldown reads. ]]

local Util = require("core/util")

local M = {}

local safe_method1 = Util.safe_method1

local RACIAL_CACHE_TTL_SEC = 10.0

local OFFENSIVE_RACIALS = {
  { key = "blood_fury",     id = 20572,  name = "Blood Fury" },
  { key = "berserking",     id = 26297,  name = "Berserking" },
  { key = "fireblood",      id = 265221, name = "Fireblood" },
  { key = "ancestral_call", id = 274738, name = "Ancestral Call" },
}

local function finite_num(v, fallback)
  if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
    return v
  end
  return fallback
end

function M.new(adapter)
  local cm = {
    _learned_racials = nil,
    _racials_cached_at = -1e9,
    _racials_spec_id = nil,
    _was_in_combat = false,
  }

  function cm:reset()
    self._learned_racials = nil
    self._racials_cached_at = -1e9
    self._racials_spec_id = nil
    self._was_in_combat = false
  end

  function cm:inspect_spell(spell_id)
    if not spell_id then
      return { ready = false, remains = 999, charges = 0, max_charges = 0 }
    end
    local cd = finite_num(adapter:get_spell_cooldown(spell_id), 0)
    if cd < 0 then cd = 0 end
    local cur_c, max_c = adapter:get_spell_charges(spell_id)
    cur_c = finite_num(cur_c, 0)
    max_c = finite_num(max_c, 0)
    local ready = (cd <= 0.1) or (max_c > 1 and cur_c >= 1)
    return {
      spell_id = spell_id,
      ready = ready,
      remains = cd,
      charges = cur_c,
      max_charges = max_c,
    }
  end

  function cm:inspect_trinket(me, item_id)
    if not (me and type(item_id) == "number" and item_id > 0) then
      return { equipped = false, ready = false, remains = 999 }
    end
    local cd = finite_num(safe_method1(me, "get_item_cooldown", item_id, 0), 0)
    local rem = (cd > 0) and cd or 0
    return {
      equipped = true,
      item_id = item_id,
      ready = rem <= 0.1,
      remains = rem,
    }
  end

  function cm:is_ttd_valid(ttd, min_ttd, is_boss)
    if is_boss and (ttd or 0) >= 8 then
      return true
    end
    return (ttd or 0) >= (min_ttd or 12)
  end

  function cm:_refresh_learned_racials(now, spec_id)
    local learned = {}
    for i = 1, #OFFENSIVE_RACIALS do
      local r = OFFENSIVE_RACIALS[i]
      if adapter:is_spell_learned(r.id) or adapter:has_spell(r.id) then
        learned[#learned + 1] = r
      end
    end
    self._learned_racials = learned
    self._racials_cached_at = now
    self._racials_spec_id = spec_id
  end

  --- Build per-tick cooldown summary and 1s–30s readiness forecast for watched spells.
  function cm:evaluate(snap, targets, cfg, watched_spells)
    local spells = {}
    local h1, h3, h5, h10, h15, h30 = {}, {}, {}, {}, {}, {}

    if type(watched_spells) == "table" then
      for name, sid in pairs(watched_spells) do
        local info = self:inspect_spell(sid)
        spells[name] = info
        local rem = info.remains
        if rem <= 30 then
          h30[name] = true
          if rem <= 15 then
            h15[name] = true
            if rem <= 10 then
              h10[name] = true
              if rem <= 5 then
                h5[name] = true
                if rem <= 3 then
                  h3[name] = true
                  if rem <= 1 then
                    h1[name] = true
                  end
                end
              end
            end
          end
        end
      end
    end
    local ready_within = { [1] = h1, [3] = h3, [5] = h5, [10] = h10, [15] = h15, [30] = h30 }

    local p = snap.player
    local trinkets = p and p.trinkets
    local eq = p and p.equipped_items
    local slot13 = (trinkets and trinkets.slot13) or (eq and eq[13]) or nil
    local slot14 = (trinkets and trinkets.slot14) or (eq and eq[14]) or nil
    local t1 = self:inspect_trinket(p and p.unit, slot13)
    local t2 = self:inspect_trinket(p and p.unit, slot14)

    local now = snap.now or 0
    local spec_id = p and p.spec_id or nil
    local in_combat = snap.in_combat == true
    local ooc_transition = self._was_in_combat and not in_combat
    self._was_in_combat = in_combat

    if self._learned_racials == nil
        or ooc_transition
        or spec_id ~= self._racials_spec_id
        or now < self._racials_cached_at
        or (now - self._racials_cached_at) >= RACIAL_CACHE_TTL_SEC then
      self:_refresh_learned_racials(now, spec_id)
    end

    local racials = {}
    local learned = self._learned_racials
    for i = 1, #learned do
      local r = learned[i]
      local info = self:inspect_spell(r.id)
      info.key = r.key
      info.name = r.name
      racials[#racials + 1] = info
    end

    local ttd = targets.is_aoe and targets.global_ttd or (targets.primary and targets.primary.ttd or 0)
    local is_boss = targets.primary and targets.primary.is_boss or false
    local min_major = targets.is_aoe and (cfg.rotation.minTtdAoeCdSec or 16) or (cfg.rotation.minTtdMajorCdSec or 14)

    return {
      spells = spells,
      ready_within = ready_within,
      trinket1 = t1,
      trinket2 = t2,
      racials = racials,
      effective_ttd = ttd,
      major_ttd_ok = cfg.rotation.useCooldowns and cfg.rotation.useMajorCooldowns and self:is_ttd_valid(ttd, min_major, is_boss),
      minor_ttd_ok = cfg.rotation.useCooldowns and self:is_ttd_valid(ttd, cfg.rotation.minTtdMinorCdSec or 8, is_boss),
    }
  end

  return cm
end

return M
