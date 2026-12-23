--[[ SylvanasDPSSuite — specs/rogue/talents_rogue.lua
     Talent, Hero Tree (Deathstalker / Fatebound), and Apex Talent detection
     for Midnight 12.x Rogue. Cached per combat_state frame/out-of-combat. ]]

local M = {}

M.TALENT_IDS = {
  -- Spec & Class Talents
  SUBTERFUGE          = 108208,
  IMPROVED_GARROTE    = 381632,
  BLINDSIDE           = 111240,
  IMPROVED_AMBUSH     = 381620,
  SHROUDED_SUFFOCATION= 385478,
  CRIMSON_TEMPEST     = 1247227,
  KINGSBANE           = 385627,
  DEATHMARK           = 360194,
  SCENT_OF_BLOOD      = 381799,
  INDISCRIMINATE_CARN = 381802,
  CAUSTIC_SPATTER     = 421975,
  TOXIC_STILETTO      = 1267182,
  RAZOR_WIRE          = 1249802,
  THISTLE_TEA         = 381623,
  AMPLIFYING_POISON   = 381664,
  ATROPHIC_POISON     = 381637,
  DEEPER_STRATAGEM    = 193531,

  -- Hero: Deathstalker
  DEATHSTALKERS_MARK  = 457052,
  DARKEST_NIGHT       = 457058,
  CLEAR_THE_WITNESSES = 1248793,
  MARK_FOR_DEATH      = 1293340,

  -- Hero: Fatebound
  HAND_OF_FATE        = 452536,

  -- Apex: Implacable
  IMPLACABLE_1        = 1265385,
  IMPLACABLE_4        = 1265387,
}

function M.detect(combat_state, snap)
  local t = {}
  for key, sid in pairs(M.TALENT_IDS) do
    t[string.lower(key)] = combat_state:is_learned(sid)
  end
  -- Fallback heuristics when passive talent IDs differ on some builds:
  if not t.crimson_tempest then
    t.crimson_tempest = combat_state:is_learned(121411)
  end
  if not t.darkest_night and combat_state:has_buff(snap, 457280) then
    t.darkest_night = true
    t.deathstalkers_mark = true
  end
  if t.mark_for_death then
    t.deathstalkers_mark = true
  end

  local hero_tree = "none"
  if t.deathstalkers_mark or t.darkest_night or t.clear_the_witnesses then
    hero_tree = "deathstalker"
  elseif t.hand_of_fate then
    hero_tree = "fatebound"
  else
    hero_tree = "fatebound" -- Default Assassination Midnight secondary tree when Deathstalker absent
  end

  t.hero_tree = hero_tree
  -- Rupture base duration scales with max combo points (24s at 5, 28s at 6, 32s at 7)
  local max_cp = snap and snap.player and snap.player.max_cp or 5
  t.rupture_base_dur = (max_cp >= 7 and 32) or (max_cp == 6 and 28) or 24
  return t
end

return M
