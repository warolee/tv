--[[ SylvanasHealingSuite — engine/group_state.lua
     Layer 3: Normalized 1..40 group roster scanner built on GroupModel.
     Uses batched zero-closure fast-path pcall with per-field fault-isolated slow
     fallback, pooled member records, honest API gap reporting (virtual 5-player
     subgroups, visibility-inferred connectivity with grace timer, unavailable
     incoming heals/heal absorbs), player-cast HoT tracking, absorb buff tracking,
     and strict enum/string dispel matching without guessing unknown numeric IDs.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Util = require("core/util")
local GroupModel = require("core/group_model")
local CombatState = require("engine/combat_state")

local M = {}

local MAX_RAID_SIZE = GroupModel.MAX_RAID_SIZE
local SUBGROUP_SIZE = GroupModel.SUBGROUP_SIZE
local MAX_SUBGROUPS = 8
local PROBE_CACHE_TTL_SEC = 5.0
local MISSING_POS_DIST = 999
local CALL_FAILED = {}
local HASH_MOD = 2147483647

local KNOWN_DISPEL_NAMES = {
  magic = true,
  poison = true,
  disease = true,
  curse = true,
}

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

local function compute_dist(origin, pos, is_self)
  if is_self then
    return 0, true
  end
  if type(origin) ~= "table" or type(pos) ~= "table" then
    return MISSING_POS_DIST, false
  end
  local ox, oy, oz = origin.x, origin.y, origin.z
  local px, py, pz = pos.x, pos.y, pos.z
  if not (is_finite(ox) and is_finite(oy) and is_finite(px) and is_finite(py)) then
    return MISSING_POS_DIST, false
  end
  local z1 = is_finite(oz) and oz or 0
  local z2 = is_finite(pz) and pz or 0
  local dx = px - ox
  local dy = py - oy
  local dz = z2 - z1
  local d = math.sqrt(dx * dx + dy * dy + dz * dz)
  if not is_finite(d) then
    return MISSING_POS_DIST, false
  end
  return d, true
end

local function role_id_to_name(role_id, role_enums)
  if type(role_id) == "string" then
    local low = string.lower(role_id)
    if low == "tank" then return GroupModel.ROLES.TANK end
    if low == "healer" then return GroupModel.ROLES.HEALER end
    if low == "dps" or low == "damager" then return GroupModel.ROLES.DPS end
    return GroupModel.ROLES.UNKNOWN
  end
  if type(role_enums) == "table" and is_finite(role_id) then
    if role_enums.TANK ~= nil and role_id == role_enums.TANK then return GroupModel.ROLES.TANK end
    if role_enums.HEALER ~= nil and role_id == role_enums.HEALER then return GroupModel.ROLES.HEALER end
    if role_enums.DAMAGER ~= nil and role_id == role_enums.DAMAGER then return GroupModel.ROLES.DPS end
  end
  return GroupModel.ROLES.UNKNOWN
end

--- Convert table/array/function ID specification into a `{ [spell_id] = true|meta }` lookup map.
local function normalize_id_set(raw, ctx, out_map)
  clear_table(out_map)
  local spec_val = raw
  if type(raw) == "function" then
    local ok, res = pcall(raw, ctx)
    if not ok then
      return out_map
    end
    spec_val = res
  end
  if type(spec_val) ~= "table" then
    return out_map
  end
  local n = #spec_val
  if n > 0 then
    for i = 1, n do
      local v = spec_val[i]
      if is_pos_num(v) then
        out_map[v] = true
      elseif type(v) == "table" and is_pos_num(v.spell_id or v.id) then
        out_map[v.spell_id or v.id] = v
      end
    end
  end
  for k, v in pairs(spec_val) do
    if is_pos_num(k) and v ~= false and v ~= nil then
      out_map[k] = v
    end
  end
  return out_map
end

--- Convert dispel capabilities into a lowercase `{ magic=bool, poison=bool, disease=bool, curse=bool }` set.
local function normalize_dispel_caps(raw, ctx, out_map)
  clear_table(out_map)
  local spec_val = raw
  if type(raw) == "function" then
    local ok, res = pcall(raw, ctx)
    if not ok then
      return out_map
    end
    spec_val = res
  end
  if type(spec_val) ~= "table" then
    return out_map
  end
  for i = 1, #spec_val do
    local entry = spec_val[i]
    if type(entry) == "string" then
      local low = string.lower(entry)
      if KNOWN_DISPEL_NAMES[low] then
        out_map[low] = true
      end
    end
  end
  for k, v in pairs(spec_val) do
    if type(k) == "string" and v == true then
      local low = string.lower(k)
      if KNOWN_DISPEL_NAMES[low] then
        out_map[low] = true
      end
    end
  end
  return out_map
end

--- Build reverse map `{ [numeric_enum_id] = "magic"|"poison"|"disease"|"curse" }` strictly from adapter:buff_types().
local function build_buff_type_reverse(adapter, out_rev)
  clear_table(out_rev)
  if adapter == nil or type(adapter.buff_types) ~= "function" then
    return out_rev
  end
  local ok, bt = pcall(adapter.buff_types, adapter)
  if not ok or type(bt) ~= "table" then
    return out_rev
  end
  for name, val in pairs(bt) do
    if type(name) == "string" and is_finite(val) then
      local low = string.lower(name)
      if KNOWN_DISPEL_NAMES[low] then
        out_rev[val] = low
      end
    end
  end
  return out_rev
end

local function resolve_dispel_type(aura, buff_type_rev)
  local t = aura.type
  if type(t) == "string" then
    local low = string.lower(t)
    if KNOWN_DISPEL_NAMES[low] then
      return low
    end
  elseif is_finite(t) then
    local mapped = buff_type_rev[t]
    if mapped ~= nil then
      return mapped
    end
  end
  -- Fallback to explicit string type_name only if it is a known dispel string
  local tn = aura.type_name
  if type(tn) == "string" then
    local low = string.lower(tn)
    if KNOWN_DISPEL_NAMES[low] then
      return low
    end
  end
  return nil
end

local function hash_membership(keys_and_subgroups, n)
  local h = 5381
  for i = 1, n do
    local s = keys_and_subgroups[i]
    for j = 1, #s do
      h = (h * 33 + string.byte(s, j)) % HASH_MOD
    end
    h = (h * 33 + 124) % HASH_MOD
  end
  return h
end

--- Batched zero-closure fast-path reader for a single group member.
local function read_member_fast(u, probe_sub, probe_conn)
  local valid = u:is_valid()
  local visible = u:is_visible()
  local dead = u:is_dead()
  local ghost = u:is_ghost()
  local feigning = u:is_feign_death()
  local hp = u:get_health()
  local max_hp = u:get_max_health()
  local shield = 0
  if type(u.get_total_shield) == "function" then
    shield = u:get_total_shield()
  end
  local pos = u:get_position()
  local name = u:get_name()
  local class_id = u:get_class()
  local spec_id = u:get_specialization_id()
  local role_id = u:get_group_role()
  local has_buffs = (type(u.get_buffs) == "function")
  local buffs = nil
  if has_buffs then
    buffs = u:get_buffs()
  end
  local has_debuffs = (type(u.get_debuffs) == "function")
  local debuffs = nil
  if has_debuffs then
    debuffs = u:get_debuffs()
  end
  local subgroup = nil
  if probe_sub then
    subgroup = u:get_subgroup()
  end
  local connected = nil
  if probe_conn then
    connected = u:is_connected()
  end
  return valid, visible, dead, ghost, feigning, hp, max_hp, shield, pos,
    name, class_id, spec_id, role_id, has_buffs, buffs, has_debuffs, debuffs,
    subgroup, connected
end

local function make_pooled_member()
  local m = GroupModel.empty_member()
  m.buff_list = {}
  m.debuff_list = {}
  m.absorbs = {}
  m.absorb_buff_count = 0
  m.has_absorb = false
  m.hot_count = 0
  m.hot_min_remaining = 0
  m.incoming_damage_physical = 0
  m.incoming_damage_magical = 0
  m.pos_valid = true
  m.is_visible = true
  return m
end

local function init_roster()
  local r = GroupModel.empty_roster()
  for g = 1, MAX_SUBGROUPS do
    r.subgroups[g] = {}
  end
  r.total_members = 0
  r.out_of_range_count = 0
  r.subgroup_source = "virtual_index"
  r.connection_source = "inferred_from_visibility"
  r.has_incoming_damage = false
  r.last_membership_hash = 0
  r.membership_changed = false
  r.fault_count = 0
  return r
end

local function is_caster_player(caster, player, player_name)
  if caster == nil then
    return false, false -- (is_mine=false, caster_verified=false)
  end
  if caster == player or caster == "player" then
    return true, true
  end
  if player_name ~= "" and type(caster) == "string" and caster == player_name then
    return true, true
  end
  return false, true -- present, verified NOT local player
end

local function probe_unit_optionals_m(self, a, u, now)
  local entry = self._probe_cache[u]
  if entry ~= nil and now >= entry.at and (now - entry.at) < PROBE_CACHE_TTL_SEC then
    return entry.sub_ok, entry.conn_ok
  end
  local sub_ok = false
  local conn_ok = false
  if a and type(a.is_available_optional) == "function" then
    local pok1, r1 = pcall(a.is_available_optional, a, u, "get_subgroup")
    sub_ok = (pok1 and r1 == true)
    local pok2, r2 = pcall(a.is_available_optional, a, u, "is_connected")
    conn_ok = (pok2 and r2 == true)
  end
  if entry == nil then
    entry = { sub_ok = sub_ok, conn_ok = conn_ok, at = now }
    self._probe_cache[u] = entry
  else
    entry.sub_ok = sub_ok
    entry.conn_ok = conn_ok
    entry.at = now
  end
  return sub_ok, conn_ok
end

local function clear_member_hot_absorb(m, m_pools)
  local prev_hc = m.hot_count or 0
  if prev_hc > 0 then
    local hot_pool = m_pools.hot
    local hots = m.hots
    for hi = 1, prev_hc do
      local old_h = hot_pool[hi]
      if old_h ~= nil and old_h.spell_id ~= nil then
        hots[old_h.spell_id] = nil
      end
    end
  end
  local prev_ac = m.absorb_buff_count or 0
  if prev_ac > 0 then
    local abs_pool = m_pools.absorb
    local absorbs = m.absorbs
    for ai = 1, prev_ac do
      local old_a = abs_pool[ai]
      if old_a ~= nil and old_a.spell_id ~= nil then
        absorbs[old_a.spell_id] = nil
      end
    end
  end
end

local function populate_member_record(self, roster, u, raw_idx, st)
  local a = st.a
  local me = st.me
  local now = st.now
  local gt_ms = st.gt_ms
  local player_pos = st.player_pos
  local player_name = st.player_name
  local healing_range = st.healing_range
  local disconnect_grace = st.disconnect_grace
  local is_self = st.u_is_self
  local probe_sub = st.u_probe_sub
  local probe_conn = st.u_probe_conn
  local pos = st.u_pos
  local raw_sub = st.u_raw_sub
  local raw_conn = st.u_raw_conn
  local inc_known = st.u_inc_known
  local inc_total = st.u_inc_total
  local inc_phys = st.u_inc_phys
  local inc_mag = st.u_inc_mag

  local count = st.count + 1
  st.count = count
  local m = self._member_pool[count]
  local m_pools = self._member_subpools[count]
  if m == nil then
    m = make_pooled_member()
    self._member_pool[count] = m
  end
  if m_pools == nil then
    m_pools = { hot = {}, absorb = {}, dispel = {} }
    self._member_subpools[count] = m_pools
  end

  local name = st.u_name
  local uname = (type(name) == "string" and name ~= "") and name or ("Member" .. tostring(count))
  local key = uname
  if self._seen_keys[key] then
    key = uname .. "#" .. tostring(raw_idx)
  end
  self._seen_keys[key] = true

  local is_dead = (st.u_dead == true)
  local is_ghost = (st.u_ghost == true)
  local is_feigning = (st.u_feigning == true)
  local is_vis = (st.u_visible ~= false)
  local hp_n = math.max(0, Util.safe_num(st.u_hp, 0))
  local max_hp_n = math.max(0, Util.safe_num(st.u_max_hp, 0))
  local shield_n = math.max(0, Util.safe_num(st.u_shield, 0))

  local hp_pct
  if is_dead or is_ghost then
    hp_pct = 0
  elseif max_hp_n > 0 then
    hp_pct = Util.clamp((hp_n / max_hp_n) * 100, 0, 100)
  else
    hp_pct = 100
  end

  if inc_known then
    st.any_inc_known = true
  end

  local ehp
  if is_dead or is_ghost then
    ehp = 0
  elseif inc_known then
    ehp = math.max(0, hp_n + shield_n - inc_total)
  else
    ehp = math.max(0, hp_n + shield_n)
  end
  local ehp_pct = (max_hp_n > 0) and math.max(0, (ehp / max_hp_n) * 100) or ((is_dead or is_ghost) and 0 or 100)

  local dist = st.u_dist
  local pos_valid = st.u_pos_valid
  if is_self and type(pos) ~= "table" and type(player_pos) == "table" then
    pos = player_pos
  end
  local in_range = pos_valid and (dist <= healing_range)

  local subgroup = math.floor((count - 1) / SUBGROUP_SIZE) + 1
  if subgroup > MAX_SUBGROUPS then subgroup = MAX_SUBGROUPS end
  local sub_source = "virtual_index"
  if probe_sub and is_finite(raw_sub) then
    local s_int = math.floor(raw_sub)
    if s_int >= 1 and s_int <= MAX_SUBGROUPS then
      subgroup = s_int
      sub_source = "native"
      st.native_sub_count = st.native_sub_count + 1
    end
  end

  local connected = true
  local conn_source = "inferred_from_visibility"
  if probe_conn and type(raw_conn) == "boolean" then
    connected = raw_conn
    conn_source = "native"
    st.native_conn_count = st.native_conn_count + 1
    if self._missing_since[key] ~= nil then
      self._missing_since[key] = nil
      self._missing_count = math.max(0, self._missing_count - 1)
    end
  else
    if (not is_vis) or (not pos_valid) then
      local since = self._missing_since[key]
      if since == nil then
        if self._missing_count >= 64 then
          clear_table(self._missing_since)
          self._missing_count = 0
        end
        self._missing_since[key] = now
        self._missing_count = self._missing_count + 1
        since = now
      end
      if (now - since) >= disconnect_grace then
        connected = false
      end
    elseif self._missing_since[key] ~= nil then
      self._missing_since[key] = nil
      self._missing_count = math.max(0, self._missing_count - 1)
    end
  end

  local role = st.u_role
  if st.u_has_buffs and type(st.u_raw_buffs) == "table" then
    CombatState.index_aura_list(st.u_raw_buffs, now, "buff", gt_ms, false, m.buffs, m.buff_list, me)
  else
    CombatState.index_unit_auras(u, now, "buff", gt_ms, m.buffs, m.buff_list, me)
  end
  if st.u_has_debuffs and type(st.u_raw_debuffs) == "table" then
    CombatState.index_aura_list(st.u_raw_debuffs, now, "debuff", gt_ms, false, m.debuffs, m.debuff_list, me)
  else
    CombatState.index_unit_auras(u, now, "debuff", gt_ms, m.debuffs, m.debuff_list, me)
  end

  clear_member_hot_absorb(m, m_pools)
  local hot_count = 0
  local hot_min_rem = math.huge
  local abs_count = 0
  local has_hot_watch = st.has_hot_watch
  local has_abs_watch = st.has_abs_watch
  if has_hot_watch or has_abs_watch then
    local bl = m.buff_list
    local hot_pool = m_pools.hot
    local abs_pool = m_pools.absorb
    local hot_set = self._hot_id_set
    local abs_set = self._absorb_id_set
    for bi = 1, #bl do
      local aura = bl[bi]
      local sid = aura.spell_id
      if has_hot_watch and hot_set[sid] ~= nil then
        local is_mine, verified = is_caster_player(aura.caster, me, player_name)
        if is_mine or (not verified) then
          local prev_hot = m.hots[sid]
          if prev_hot == nil or (is_mine and not prev_hot.is_mine) or (aura.remaining > prev_hot.remaining) then
            local hrec = prev_hot
            if hrec == nil then
              hot_count = hot_count + 1
              hrec = hot_pool[hot_count]
              if hrec == nil then
                hrec = {}
                hot_pool[hot_count] = hrec
              end
              m.hots[sid] = hrec
            end
            hrec.spell_id = sid
            hrec.name = aura.name
            hrec.remaining = aura.remaining
            hrec.duration = aura.duration
            hrec.stacks = aura.stacks
            hrec.caster_verified = verified
            hrec.is_mine = is_mine
            if aura.remaining > 0 and aura.remaining < hot_min_rem then
              hot_min_rem = aura.remaining
            end
          end
        end
      end
      if has_abs_watch and abs_set[sid] ~= nil then
        local arec = m.absorbs[sid]
        if arec == nil then
          abs_count = abs_count + 1
          arec = abs_pool[abs_count]
          if arec == nil then
            arec = {}
            abs_pool[abs_count] = arec
          end
          m.absorbs[sid] = arec
        end
        arec.spell_id = sid
        arec.name = aura.name
        arec.remaining = aura.remaining
        arec.duration = aura.duration
        arec.stacks = aura.stacks
      end
    end
  end

  local prev_dn = #m.dispellable_debuffs
  local dn = 0
  if st.has_dispel_watch then
    local dl = m.debuff_list
    local dpool = m_pools.dispel
    local dcaps = self._dispel_caps
    local bt_rev = self._buff_type_rev
    for di = 1, #dl do
      local aura = dl[di]
      local dtype = resolve_dispel_type(aura, bt_rev)
      if dtype ~= nil and dcaps[dtype] == true then
        dn = dn + 1
        local drec = dpool[dn]
        if drec == nil then
          drec = {}
          dpool[dn] = drec
        end
        drec.spell_id = aura.spell_id
        drec.name = aura.name
        drec.type = aura.type
        drec.type_name = string.upper(dtype)
        drec.dispel_type = dtype
        drec.remaining = aura.remaining
        drec.duration = aura.duration
        drec.stacks = aura.stacks
        m.dispellable_debuffs[dn] = drec
      end
    end
  end
  for di = prev_dn, dn + 1, -1 do
    m.dispellable_debuffs[di] = nil
  end

  m.unit = u
  m.key = key
  m.name = uname
  m.class_id = Util.safe_num(st.u_class_id, 0)
  m.spec_id = Util.safe_num(st.u_spec_id, 0)
  m.role = role
  m.is_player = true
  m.is_self = is_self
  m.hp = hp_n
  m.max_hp = max_hp_n
  m.hp_pct = hp_pct
  m.shield = shield_n
  m.effective_hp = ehp
  m.effective_hp_pct = ehp_pct
  m.incoming_damage = inc_total
  m.incoming_damage_physical = inc_phys
  m.incoming_damage_magical = inc_mag
  m.incoming_damage_known = inc_known
  m.incoming_heals = nil
  m.incoming_heals_known = false
  m.heal_absorbs = nil
  m.heal_absorbs_known = false
  m.dist = dist
  m.pos_valid = pos_valid
  m.in_range = in_range
  m.in_los = st.u_in_los
  m.pos = pos
  m.dead = is_dead
  m.ghost = is_ghost
  m.feigning = is_feigning
  m.alive = (not is_dead) and (not is_ghost) and (not is_feigning) and (connected ~= false)
  m.is_visible = is_vis
  m.connected = connected
  m.connection_source = conn_source
  m.subgroup = subgroup
  m.subgroup_source = sub_source
  m.hot_count = hot_count
  m.hot_min_remaining = (hot_min_rem < math.huge) and hot_min_rem or 0
  m.absorb_buff_count = abs_count
  m.has_absorb = (shield_n > 0 or abs_count > 0)
  m.last_seen = now

  roster.members[count] = m
  roster.by_key[key] = m
  local sg = roster.subgroups[subgroup]
  sg[#sg + 1] = m
  if role == GroupModel.ROLES.TANK then
    roster.tanks[#roster.tanks + 1] = m
  elseif role == GroupModel.ROLES.HEALER then
    roster.healers[#roster.healers + 1] = m
  else
    roster.dps[#roster.dps + 1] = m
  end

  if not connected then
    st.disconnected_count = st.disconnected_count + 1
  end
  if is_dead or is_ghost then
    st.dead_count = st.dead_count + 1
  else
    st.alive_count = st.alive_count + 1
    st.sum_hp_pct = st.sum_hp_pct + hp_pct
    if hp_pct < 99.5 then
      st.injured_count = st.injured_count + 1
    end
    if in_range then
      st.in_range_count = st.in_range_count + 1
    elseif connected then
      st.out_of_range_count = st.out_of_range_count + 1
    end
    if st.u_in_los then
      st.in_los_count = st.in_los_count + 1
    end
    if connected and hp_pct < st.lowest_hp_pct then
      st.lowest_hp_pct = hp_pct
      st.lowest_member = m
    elseif connected and st.lowest_member == nil then
      st.lowest_hp_pct = hp_pct
      st.lowest_member = m
    end
  end

  if count > self._prev_count or self._prev_keys[count] ~= key or self._prev_subs[count] ~= subgroup then
    self._membership_dirty = true
  end
  self._cur_keys_tmp[count] = key
  self._cur_subs_tmp[count] = subgroup
end

local function reset_scan_accumulators(self, roster, st)
  local old_members = roster.members
  local by_key = roster.by_key
  local seen_keys = self._seen_keys
  for i = #old_members, 1, -1 do
    local om = old_members[i]
    if om ~= nil and om.key ~= nil then
      by_key[om.key] = nil
      seen_keys[om.key] = nil
    end
    old_members[i] = nil
  end
  clear_array(roster.tanks)
  clear_array(roster.healers)
  clear_array(roster.dps)
  for g = 1, MAX_SUBGROUPS do
    clear_array(roster.subgroups[g])
  end
  clear_array(self._hash_parts)
  self._membership_dirty = false
  st.count = 0
  st.alive_count = 0
  st.dead_count = 0
  st.disconnected_count = 0
  st.in_range_count = 0
  st.out_of_range_count = 0
  st.in_los_count = 0
  st.injured_count = 0
  st.sum_hp_pct = 0
  st.lowest_hp_pct = 100
  st.lowest_member = nil
  st.native_sub_count = 0
  st.native_conn_count = 0
  st.any_inc_known = false
  st.me_included = false
end

local function scan_one_unit_fast(self, roster, u, raw_idx, st)
  if u == nil or st.count >= st.max_group then return end
  local a = st.a
  local me = st.me
  local is_self = (me ~= nil and u == me)
  if is_self then st.me_included = true end

  local entry = self._probe_cache[u]
  local probe_sub, probe_conn
  if entry ~= nil and st.now >= entry.at and (st.now - entry.at) < PROBE_CACHE_TTL_SEC then
    probe_sub, probe_conn = entry.sub_ok, entry.conn_ok
  else
    probe_sub, probe_conn = probe_unit_optionals_m(self, a, u, st.now)
  end

  local valid, visible, dead, ghost, feigning, hp, max_hp, shield, pos,
    name, class_id, spec_id, role_id, has_buffs, raw_buffs, has_debuffs, raw_debuffs,
    raw_sub, raw_conn = read_member_fast(u, probe_sub, probe_conn)
  if valid == false then return end

  local inc_known, inc_total, inc_phys, inc_mag = false, 0, 0, 0
  if st.has_hp_pred then
    local t_dmg, p_dmg, m_dmg = a:get_incoming_damage(u, 3.0)
    inc_total = math.max(0, Util.safe_num(t_dmg, 0))
    inc_phys = math.max(0, Util.safe_num(p_dmg, 0))
    inc_mag = math.max(0, Util.safe_num(m_dmg, 0))
    inc_known = true
  end

  local dist, pv = compute_dist(st.player_pos, pos, is_self)
  local in_los = true
  if (not is_self) and st.has_los_cap and (dead ~= true) and (ghost ~= true) and pv and dist <= st.healing_range then
    local conn_ok = (not probe_conn) or (raw_conn ~= false)
    if conn_ok and a:is_line_of_sight(me, u) == false then
      in_los = false
    end
  end

  local role = role_id_to_name(role_id, st.role_enums)
  if role == GroupModel.ROLES.UNKNOWN and st.get_unit_role_fn ~= nil then
    local gr = st.get_unit_role_fn(a, u)
    if type(gr) == "string" then
      role = role_id_to_name(gr, st.role_enums)
    end
  end

  st.u_is_self = is_self
  st.u_probe_sub = probe_sub
  st.u_probe_conn = probe_conn
  st.u_visible = visible
  st.u_dead = dead
  st.u_ghost = ghost
  st.u_feigning = feigning
  st.u_hp = hp
  st.u_max_hp = max_hp
  st.u_shield = shield
  st.u_pos = pos
  st.u_name = name
  st.u_class_id = class_id
  st.u_spec_id = spec_id
  st.u_role = role
  st.u_has_buffs = has_buffs
  st.u_raw_buffs = raw_buffs
  st.u_has_debuffs = has_debuffs
  st.u_raw_debuffs = raw_debuffs
  st.u_raw_sub = raw_sub
  st.u_raw_conn = raw_conn
  st.u_inc_known = inc_known
  st.u_inc_total = inc_total
  st.u_inc_phys = inc_phys
  st.u_inc_mag = inc_mag
  st.u_dist = dist
  st.u_pos_valid = pv
  st.u_in_los = in_los
  populate_member_record(self, roster, u, raw_idx, st)
end

local function scan_all_units_fast(self, roster, raw_allies, st)
  local n = #raw_allies
  local max_g = st.max_group
  for i = 1, n do
    if st.count >= max_g then break end
    scan_one_unit_fast(self, roster, raw_allies[i], i, st)
  end
  if not st.me_included and st.me ~= nil and st.count < max_g then
    scan_one_unit_fast(self, roster, st.me, 0, st)
  end
end

local function scan_one_unit_safe(self, roster, u, raw_idx, st)
  if u == nil or st.count >= st.max_group then return end
  local a = st.a
  local me = st.me
  local is_self = (me ~= nil and u == me)
  if is_self then st.me_included = true end

  local probe_sub, probe_conn = probe_unit_optionals_m(self, a, u, st.now)
  local ok_fast, valid, visible, dead, ghost, feigning, hp, max_hp, shield, pos,
    name, class_id, spec_id, role_id, has_buffs, raw_buffs, has_debuffs, raw_debuffs,
    raw_sub, raw_conn = pcall(read_member_fast, u, probe_sub, probe_conn)

  if not ok_fast then
    self._fault_count = self._fault_count + 1
    valid = Util.safe_method(u, "is_valid", false)
    visible = Util.safe_method(u, "is_visible", true)
    dead = Util.safe_method(u, "is_dead", false)
    ghost = Util.safe_method(u, "is_ghost", false)
    feigning = Util.safe_method(u, "is_feign_death", false)
    hp = Util.safe_method(u, "get_health", 0)
    max_hp = Util.safe_method(u, "get_max_health", 0)
    shield = Util.safe_method(u, "get_total_shield", 0)
    pos = Util.safe_method(u, "get_position", nil)
    name = Util.safe_method(u, "get_name", "")
    class_id = Util.safe_method(u, "get_class", 0)
    spec_id = Util.safe_method(u, "get_specialization_id", 0)
    role_id = Util.safe_method(u, "get_group_role", -1)
    raw_buffs = Util.safe_method(u, "get_buffs", CALL_FAILED)
    has_buffs = (raw_buffs ~= CALL_FAILED and type(raw_buffs) == "table")
    raw_debuffs = Util.safe_method(u, "get_debuffs", CALL_FAILED)
    has_debuffs = (raw_debuffs ~= CALL_FAILED and type(raw_debuffs) == "table")
    raw_sub = probe_sub and Util.safe_method(u, "get_subgroup", nil) or nil
    raw_conn = probe_conn and Util.safe_method(u, "is_connected", nil) or nil
  end
  if valid == false then return end

  local inc_known, inc_total, inc_phys, inc_mag = false, 0, 0, 0
  if st.has_hp_pred then
    local ok_id, t_dmg, p_dmg, m_dmg = pcall(a.get_incoming_damage, a, u, 3.0)
    if ok_id then
      inc_total = math.max(0, Util.safe_num(t_dmg, 0))
      inc_phys = math.max(0, Util.safe_num(p_dmg, 0))
      inc_mag = math.max(0, Util.safe_num(m_dmg, 0))
      inc_known = true
    end
  end

  local dist, pv = compute_dist(st.player_pos, pos, is_self)
  local in_los = true
  if (not is_self) and st.has_los_cap and (dead ~= true) and (ghost ~= true) and pv and dist <= st.healing_range then
    local conn_ok = (not probe_conn) or (raw_conn ~= false)
    if conn_ok then
      local ok_los, los_res = pcall(a.is_line_of_sight, a, me, u)
      if ok_los and los_res == false then
        in_los = false
      end
    end
  end

  local role = role_id_to_name(role_id, st.role_enums)
  if role == GroupModel.ROLES.UNKNOWN and st.get_unit_role_fn ~= nil then
    local ok_gr, gr = pcall(st.get_unit_role_fn, a, u)
    if ok_gr and type(gr) == "string" then
      role = role_id_to_name(gr, st.role_enums)
    end
  end

  st.u_is_self = is_self
  st.u_probe_sub = probe_sub
  st.u_probe_conn = probe_conn
  st.u_visible = visible
  st.u_dead = dead
  st.u_ghost = ghost
  st.u_feigning = feigning
  st.u_hp = hp
  st.u_max_hp = max_hp
  st.u_shield = shield
  st.u_pos = pos
  st.u_name = name
  st.u_class_id = class_id
  st.u_spec_id = spec_id
  st.u_role = role
  st.u_has_buffs = has_buffs
  st.u_raw_buffs = raw_buffs
  st.u_has_debuffs = has_debuffs
  st.u_raw_debuffs = raw_debuffs
  st.u_raw_sub = raw_sub
  st.u_raw_conn = raw_conn
  st.u_inc_known = inc_known
  st.u_inc_total = inc_total
  st.u_inc_phys = inc_phys
  st.u_inc_mag = inc_mag
  st.u_dist = dist
  st.u_pos_valid = pv
  st.u_in_los = in_los
  populate_member_record(self, roster, u, raw_idx, st)
end

local function scan_all_units_safe(self, roster, raw_allies, st)
  local n = #raw_allies
  local max_g = st.max_group
  for i = 1, n do
    if st.count >= max_g then break end
    scan_one_unit_safe(self, roster, raw_allies[i], i, st)
  end
  if not st.me_included and st.me ~= nil and st.count < max_g then
    scan_one_unit_safe(self, roster, st.me, 0, st)
  end
end

function M.new(adapter)
  local inst = {
    _adapter = adapter,
    _roster = init_roster(),
    _member_pool = {},
    _member_subpools = {},
    _probe_cache = setmetatable({}, { __mode = "k" }),
    _missing_since = {},
    _missing_count = 0,
    _hot_id_set = {},
    _absorb_id_set = {},
    _dispel_caps = {},
    _buff_type_rev = {},
    _buff_type_cached_at = -1e9,
    _buff_type_adapter = nil,
    _seen_keys = {},
    _hash_parts = {},
    _prev_keys = {},
    _prev_subs = {},
    _prev_count = -1,
    _supp_units = {},
    _supp_cached_at = nil,
    _supp_adapter = nil,
    _last_raw_allies_n = -1,
    _last_now = 0,
    _prev_hash = nil,
    _fault_count = 0,
  }

  for i = 1, MAX_RAID_SIZE do
    inst._member_pool[i] = make_pooled_member()
    inst._member_subpools[i] = { hot = {}, absorb = {}, dispel = {} }
  end

  local function probe_unit_optionals(a, u, now)
    local entry = inst._probe_cache[u]
    if entry ~= nil and now >= entry.at and (now - entry.at) < PROBE_CACHE_TTL_SEC then
      return entry.sub_ok, entry.conn_ok
    end
    local sub_ok = false
    local conn_ok = false
    if a and type(a.is_available_optional) == "function" then
      local pok1, r1 = pcall(a.is_available_optional, a, u, "get_subgroup")
      sub_ok = (pok1 and r1 == true)
      local pok2, r2 = pcall(a.is_available_optional, a, u, "is_connected")
      conn_ok = (pok2 and r2 == true)
    end
    if entry == nil then
      entry = { sub_ok = sub_ok, conn_ok = conn_ok, at = now }
      inst._probe_cache[u] = entry
    else
      entry.sub_ok = sub_ok
      entry.conn_ok = conn_ok
      entry.at = now
    end
    return sub_ok, conn_ok
  end

  function inst:reset()
    self._roster = init_roster()
    self._probe_cache = setmetatable({}, { __mode = "k" })
    clear_table(self._missing_since)
    self._missing_count = 0
    clear_table(self._hot_id_set)
    clear_table(self._absorb_id_set)
    clear_table(self._dispel_caps)
    clear_table(self._buff_type_rev)
    self._buff_type_cached_at = -1e9
    self._buff_type_adapter = nil
    self._spec_sets_key = nil
    self._spec_sets_s3 = nil
    self._spec_sets_cached_at = nil
    self._spec_sets_dynamic = true
    for i = 1, #self._member_pool do
      local pm = self._member_pool[i]
      if pm ~= nil then
        clear_table(pm.hots)
        clear_table(pm.absorbs)
        pm.hot_count = 0
        pm.absorb_buff_count = 0
      end
    end
    clear_array(self._prev_keys)
    clear_array(self._prev_subs)
    self._prev_count = -1
    clear_array(self._supp_units)
    self._supp_cached_at = nil
    self._supp_adapter = nil
    self._last_raw_allies_n = -1
    self._last_now = 0
    self._prev_hash = nil
    self._fault_count = 0
  end

  function inst:get_roster()
    return self._roster
  end

  --- Scan up to 40 group members and normalize into the pooled GroupModel roster.
  function inst:scan(cfg, active_spec, override_adapter, combat_state)
    if override_adapter ~= nil then
      self._adapter = override_adapter
    end
    local a = self._adapter
    local roster = self._roster
    if a == nil then
      return roster
    end

    local ok_now, raw_now = pcall(a.now, a)
    local now = ok_now and Util.safe_num(raw_now, self._last_now) or self._last_now
    local gt_ms = now * 1000
    if type(a.game_time_ms) == "function" then
      local ok_gt, raw_gt = pcall(a.game_time_ms, a)
      if ok_gt then gt_ms = Util.safe_num(raw_gt, gt_ms) end
    end
    if now < self._last_now then
      clear_table(self._missing_since)
      self._missing_count = 0
    end
    self._last_now = now

    local runtime_cfg = (type(cfg) == "table" and type(cfg.runtime) == "table") and cfg.runtime or nil
    local max_group = math.min(MAX_RAID_SIZE, math.max(1, math.floor(Util.safe_num(runtime_cfg and runtime_cfg.maxGroupSize, MAX_RAID_SIZE))))
    local scan_range = Util.safe_num(runtime_cfg and runtime_cfg.scanRange, 60)
    local healing_range = Util.safe_num(runtime_cfg and runtime_cfg.healingRange, 40)
    local disconnect_grace = math.max(0, Util.safe_num(runtime_cfg and runtime_cfg.disconnectGraceSec, 20.0))

    -- Resolve local player & origin
    local me = nil
    local player_pos = nil
    local player_name = ""
    if type(combat_state) == "table" and combat_state.player ~= nil then
      me = combat_state.player
      player_pos = combat_state.pos
      player_name = combat_state.name or ""
    else
      local ok_lp, lp = pcall(a.get_local_player, a)
      if ok_lp and lp ~= nil then
        me = lp
        player_pos = Util.safe_method(me, "get_position", nil)
        local pn = Util.safe_method(me, "get_name", "")
        player_name = (type(pn) == "string") and pn or ""
      end
    end

    -- Capabilities (cached 5s by adapter)
    local has_hp_pred = false
    local has_los_cap = false
    if type(a.capabilities) == "function" then
      local ok_c, caps = pcall(a.capabilities, a)
      if ok_c and type(caps) == "table" then
        has_hp_pred = (caps.health_prediction == true) and (type(a.get_incoming_damage) == "function")
        has_los_cap = (caps.graphics_los == true) and (type(a.is_line_of_sight) == "function")
      end
    end

    -- Role enums and buff types (cache buff_type_rev for 5.0s per adapter)
    local role_enums = nil
    if type(a.group_roles) == "function" then
      local ok_r, re = pcall(a.group_roles, a)
      if ok_r and type(re) == "table" then role_enums = re end
    end
    if self._buff_type_adapter ~= a or now < self._buff_type_cached_at or (now - self._buff_type_cached_at) >= PROBE_CACHE_TTL_SEC then
      build_buff_type_reverse(a, self._buff_type_rev)
      self._buff_type_adapter = a
      self._buff_type_cached_at = now
    end

    -- Spec-declared tracking sets (skip 2s rebuild when all sources are static tables/nil)
    local spec_key = (type(active_spec) == "table") and (active_spec.id or active_spec.key) or nil
    local s3_flag = (type(cfg) == "table") and (cfg.seasonMode == "season3_ptr" or cfg.season3Experimental == true) or false
    local need_sets = (self._spec_sets_key ~= spec_key or self._spec_sets_s3 ~= s3_flag
      or self._spec_sets_cached_at == nil or now < self._spec_sets_cached_at)
    if not need_sets and self._spec_sets_dynamic ~= false and (now - self._spec_sets_cached_at) >= 2.0 then
      need_sets = true
    end
    if need_sets then
      local hook_ctx = { combat = combat_state, cfg = cfg, adapter = a }
      local hot_src = active_spec and (active_spec.hot_aura_ids or (active_spec.combat_state_hooks and active_spec.combat_state_hooks.hot_aura_ids)) or nil
      local abs_src = active_spec and active_spec.external_absorb_ids or nil
      local disp_src = active_spec and active_spec.dispel_capabilities or nil
      normalize_id_set(hot_src, hook_ctx, self._hot_id_set)
      normalize_id_set(abs_src, hook_ctx, self._absorb_id_set)
      normalize_dispel_caps(disp_src, hook_ctx, self._dispel_caps)
      self._spec_sets_dynamic = (type(hot_src) == "function" or type(abs_src) == "function" or type(disp_src) == "function")
      self._spec_sets_key = spec_key
      self._spec_sets_s3 = s3_flag
      self._spec_sets_cached_at = now
    end
    local has_hot_watch = (next(self._hot_id_set) ~= nil)
    local has_abs_watch = (next(self._absorb_id_set) ~= nil)
    local has_dispel_watch = (next(self._dispel_caps) ~= nil)

    -- Fetch candidate allies (players_only=true, party_only=true, include_dead=true).
    -- Supplement from get_all_objects() so party members with NaN/missing positions
    -- or beyond scan_range remain visible for out-of-range & disconnect tracking.
    local raw_allies = nil
    if type(a.get_ally_list_around) == "function" then
      local ok_al, list = pcall(a.get_ally_list_around, a, player_pos, scan_range, true, true, true)
      if ok_al and type(list) == "table" then
        raw_allies = list
      end
    end
    local merged_allies = self._merged_allies
    if merged_allies == nil then
      merged_allies = {}
      self._merged_allies = merged_allies
    end
    local seen_units = self._seen_units
    if seen_units == nil then
      seen_units = {}
      self._seen_units = seen_units
    else
      for i = 1, #merged_allies do
        local u = merged_allies[i]
        if u ~= nil then seen_units[u] = nil end
      end
    end
    clear_array(merged_allies)
    local merged_n = 0
    if type(raw_allies) == "table" then
      for i = 1, #raw_allies do
        local u = raw_allies[i]
        if u ~= nil and not seen_units[u] then
          seen_units[u] = true
          merged_n = merged_n + 1
          merged_allies[merged_n] = u
        end
      end
    end
    local raw_allies_n = (type(raw_allies) == "table") and #raw_allies or 0
    if type(a.get_all_objects) == "function" and merged_n < max_group then
      local need_supp = (self._supp_adapter ~= a)
        or (self._supp_cached_at == nil)
        or (now < self._supp_cached_at)
        or ((now - self._supp_cached_at) >= 0.25)
        or (raw_allies_n ~= self._last_raw_allies_n)
      local supp_units = self._supp_units
      if need_supp then
        clear_array(supp_units)
        local sn = 0
        local ok_ao, objs = pcall(a.get_all_objects, a)
        if ok_ao and type(objs) == "table" then
          for i = 1, #objs do
            local u = objs[i]
            if u ~= nil and not seen_units[u] and Util.safe_method(u, "is_valid", false) == true then
              local is_party = (u == me) or (Util.safe_method(u, "is_party_member", false) == true)
              if is_party and Util.safe_method(u, "is_player", false) == true then
                seen_units[u] = true
                sn = sn + 1
                supp_units[sn] = u
                merged_n = merged_n + 1
                merged_allies[merged_n] = u
              end
            end
          end
        end
        self._supp_adapter = a
        self._supp_cached_at = now
        self._last_raw_allies_n = raw_allies_n
      else
        for i = 1, #supp_units do
          local u = supp_units[i]
          if u ~= nil and not seen_units[u] then
            seen_units[u] = true
            merged_n = merged_n + 1
            merged_allies[merged_n] = u
          end
        end
      end
    end
    raw_allies = merged_allies

    local st = self._scan_st
    if st == nil then
      st = {}
      self._scan_st = st
    end
    if self._cur_keys_tmp == nil then self._cur_keys_tmp = {} end
    if self._cur_subs_tmp == nil then self._cur_subs_tmp = {} end

    st.a = a
    st.me = me
    st.now = now
    st.gt_ms = gt_ms
    st.player_pos = player_pos
    st.player_name = player_name
    st.max_group = max_group
    st.healing_range = healing_range
    st.disconnect_grace = disconnect_grace
    st.has_hp_pred = has_hp_pred
    st.has_los_cap = has_los_cap
    st.role_enums = role_enums
    st.get_unit_role_fn = (type(a.get_unit_role) == "function") and a.get_unit_role or nil
    st.has_hot_watch = has_hot_watch
    st.has_abs_watch = has_abs_watch
    st.has_dispel_watch = has_dispel_watch

    local truncated = (#raw_allies > max_group)
    reset_scan_accumulators(self, roster, st)
    local ok_batch = pcall(scan_all_units_fast, self, roster, raw_allies, st)
    if not ok_batch then
      self._fault_count = self._fault_count + 1
      reset_scan_accumulators(self, roster, st)
      scan_all_units_safe(self, roster, raw_allies, st)
    end

    local count = st.count
    local alive_count = st.alive_count
    local dead_count = st.dead_count
    local disconnected_count = st.disconnected_count
    local in_range_count = st.in_range_count
    local out_of_range_count = st.out_of_range_count
    local in_los_count = st.in_los_count
    local injured_count = st.injured_count
    local sum_hp_pct = st.sum_hp_pct
    local lowest_hp_pct = st.lowest_hp_pct
    local lowest_member = st.lowest_member
    local native_sub_count = st.native_sub_count
    local native_conn_count = st.native_conn_count
    local any_inc_known = st.any_inc_known

    -- Prune stale missing_since keys when count is non-trivial
    if self._missing_count > 0 then
      for k in pairs(self._missing_since) do
        if roster.by_key[k] == nil then
          self._missing_since[k] = nil
          self._missing_count = math.max(0, self._missing_count - 1)
        end
      end
    end

    -- Deterministic membership hash (skip sort/concat/hash when keys & subgroups unchanged)
    local h = self._prev_hash or 0
    local changed = false
    if self._membership_dirty or count ~= self._prev_count or self._prev_hash == nil then
      for i = 1, count do
        local k_i = self._cur_keys_tmp[i]
        local s_i = self._cur_subs_tmp[i]
        self._prev_keys[i] = k_i
        self._prev_subs[i] = s_i
        self._hash_parts[i] = k_i .. ":" .. tostring(s_i)
      end
      for i = self._prev_count, count + 1, -1 do
        self._prev_keys[i] = nil
        self._prev_subs[i] = nil
      end
      self._prev_count = count
      for hi = #self._hash_parts, count + 1, -1 do
        self._hash_parts[hi] = nil
      end
      if count > 1 then
        table.sort(self._hash_parts)
      end
      h = hash_membership(self._hash_parts, count)
      changed = (self._prev_hash ~= nil and h ~= self._prev_hash)
      self._prev_hash = h
    end

    -- Aggregate source provenance honestly
    local sub_src_all = "virtual_index"
    if count > 0 and native_sub_count == count then
      sub_src_all = "native"
    elseif native_sub_count > 0 then
      sub_src_all = "mixed"
    end
    local conn_src_all = "inferred_from_visibility"
    if count > 0 and native_conn_count == count then
      conn_src_all = "native"
    elseif native_conn_count > 0 then
      conn_src_all = "mixed"
    end

    roster.size = count
    roster.total_members = count
    roster.alive_count = alive_count
    roster.dead_count = dead_count
    roster.disconnected_count = disconnected_count
    roster.in_range_count = in_range_count
    roster.out_of_range_count = out_of_range_count
    roster.in_los_count = in_los_count
    roster.injured_count = injured_count
    roster.avg_hp_pct = (alive_count > 0) and (sum_hp_pct / alive_count) or 0
    roster.lowest_hp_pct = (lowest_member ~= nil) and lowest_hp_pct or 0
    roster.lowest_member = lowest_member
    roster.has_native_subgroups = (native_sub_count == count and count > 0)
    roster.has_native_connection = (native_conn_count == count and count > 0)
    roster.subgroup_source = sub_src_all
    roster.connection_source = conn_src_all
    roster.has_incoming_damage = any_inc_known
    roster.has_incoming_heals = false
    roster.has_heal_absorbs = false
    roster.truncated = truncated
    roster.max_group_size = max_group
    roster.last_membership_hash = h
    roster.membership_changed = changed
    roster.updated_at = now
    roster.fault_count = self._fault_count

    return roster
  end

  return inst
end

return M
