--[[ SylvanasDPSSuite — engine/cooldown_mgr.lua
     Cooldown Manager: tracks spell cooldowns & charges, forecasts availability
     across 1s–30s windows, evaluates TTD gates, and tracks Trinket/Racial CDs. ]]

local M = {}

local OFFENSIVE_RACIALS = {
  { key = "blood_fury",    id = 20572,  name = "Blood Fury" },
  { key = "berserking",    id = 26297,  name = "Berserking" },
  { key = "fireblood",     id = 265221, name = "Fireblood" },
  { key = "ancestral_call",id = 274738, name = "Ancestral Call" },
}

function M.new(adapter)
  local cm = {}

  function cm:inspect_spell(spell_id)
    if not spell_id then
      return { ready = false, remains = 999, charges = 0, max_charges = 0 }
    end
    local cd = adapter:get_spell_cooldown(spell_id)
    local cur_c, max_c = adapter:get_spell_charges(spell_id)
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
    if not (me and item_id and item_id > 0) then
      return { equipped = false, ready = false, remains = 999 }
    end
    local ok, cd = pcall(function()
      if me.get_item_cooldown then return me:get_item_cooldown(item_id) end
      return 0
    end)
    local rem = (ok and type(cd) == "number" and cd > 0) and cd or 0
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

  --- Build per-tick cooldown summary and 1s–30s readiness forecast for watched spells.
  function cm:evaluate(snap, targets, cfg, watched_spells)
    local spells = {}
    local ready_within = { [1] = {}, [3] = {}, [5] = {}, [10] = {}, [15] = {}, [30] = {} }

    if type(watched_spells) == "table" then
      for name, sid in pairs(watched_spells) do
        local info = self:inspect_spell(sid)
        spells[name] = info
        for h, bucket in pairs(ready_within) do
          if info.remains <= h then
            bucket[name] = true
          end
        end
      end
    end

    local t1 = self:inspect_trinket(snap.player.unit, snap.player.trinkets and snap.player.trinkets.slot13)
    local t2 = self:inspect_trinket(snap.player.unit, snap.player.trinkets and snap.player.trinkets.slot14)

    local racials = {}
    for i = 1, #OFFENSIVE_RACIALS do
      local r = OFFENSIVE_RACIALS[i]
      if adapter:is_spell_learned(r.id) or adapter:has_spell(r.id) then
        local info = self:inspect_spell(r.id)
        info.key = r.key
        info.name = r.name
        racials[#racials + 1] = info
      end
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
