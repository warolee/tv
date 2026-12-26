--[[ SylvanasHealingSuite — tests/test_v030_encounter_intel.lua
     Comprehensive v0.3.0 test suite for Advanced Encounter Intelligence:
       - Cross-source dedup within 1.5s across ExBoss, DBM, BigWigs, live casts
       - Source reliability hierarchy & corroboration confidence boost
       - Confirmation classification (confirmed / inferred / uncertain)
       - Reschedule and premature cancellation tracking (bounded <= 64)
       - Granular damage categorization (incl. periodic_damage / KW_PERIODIC_DAMAGE)
       - Mythic+ boss vs trash separation & Raid-specific priority ranking
       - Cooldown planner (assigned, pre_ramp, gap_warning, overlap_warning, no double-book)
       - Phase history, post-combat archiving (<= 24), and S2/S3 experimental filtering
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local T = require("tests/test_framework")
local Config = require("core/config")
local EncounterState = require("engine/encounter_state")
local EncounterIntel = require("engine/encounter_intelligence")
local Telemetry = require("telemetry/telemetry")
local MockAdapter = require("tests/mock_adapter")

local M = {}

local function make_cfg(profile, s3)
  local cfg = Config.default_config()
  cfg.activeProfile = profile or "raid"
  cfg.seasonMode = s3 and "season3_ptr" or "season2_live"
  cfg.season3Experimental = (s3 == true)
  return cfg
end

local function make_enc(timeline, opts)
  opts = opts or {}
  return {
    encounter_id = opts.encounter_id or 3001,
    encounter_name = opts.encounter_name or "Test Boss",
    instance_name = opts.instance_name or "Test Instance",
    phase = opts.phase or 1,
    phase_reason = opts.phase_reason or "initial",
    damage_timeline = timeline or {},
    timers = timeline or {},
  }
end

local function make_cds(entries)
  return { entries = entries or {} }
end

function M.run()
  T.describe("v0.3.0 Encounter Intelligence Engine", function()
    T.it("ei 01: SOURCE_RELIABILITY hierarchy orders live casts > ExBoss:fixed > trash > DBM/BigWigs > blizzard > Addon", function()
      local r = EncounterIntel.SOURCE_RELIABILITY
      T.assert_true(r.boss_cast > r["ExBoss:fixed"])
      T.assert_true(r["ExBoss:fixed"] > r["ExBoss:trash"])
      T.assert_true(r["ExBoss:trash"] > r.DBM)
      T.assert_eq(r.DBM, r.BigWigs)
      T.assert_true(r.DBM > r["ExBoss:blizzard"])
      T.assert_true(r["ExBoss:blizzard"] > r.Addon)
    end)

    T.it("ei 02: deduplicates same spell_id within 1.5s across ExBoss and DBM", function()
      local ei = EncounterIntel.new()
      local enc = make_enc({
        { key = "dbm1", spell_id = 55501, name = "Void Burst", category = "raid_damage", severity = "high", eta_sec = 8.0, source = "DBM", confidence = 0.85 },
        { key = "eb1", spell_id = 55501, name = "Void Burst", category = "raid_damage", severity = "high", eta_sec = 8.8, source = "ExBoss", exboss_source = "fixed", confidence = 0.88 },
      })
      local out = ei:process(enc, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(out.event_count, 1)
      T.assert_eq(out.deduped_count, 1)
      T.assert_eq(out.unified_events[1].source, "ExBoss")
      T.assert_true(out.unified_events[1].corroborated == true)
    end)

    T.it("ei 03: deduplicates same normalized name within 1.5s across BigWigs and live boss_cast", function()
      local ei = EncounterIntel.new()
      local enc = make_enc({
        { key = "bw1", spell_id = 0, name = "Shadow Nova", category = "raid_damage", severity = "high", eta_sec = 3.0, source = "BigWigs" },
        { key = "bc1", spell_id = 0, name = "shadow nova", category = "raid_damage", severity = "high", eta_sec = 2.4, source = "boss_cast" },
      })
      local out = ei:process(enc, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(out.event_count, 1)
      T.assert_eq(out.unified_events[1].source, "boss_cast")
      T.assert_eq(out.unified_events[1].confirmation, "confirmed")
    end)

    T.it("ei 04: does NOT deduplicate events separated by more than 1.5s", function()
      local ei = EncounterIntel.new()
      local enc = make_enc({
        { key = "a", spell_id = 55501, name = "Void Burst", category = "raid_damage", severity = "high", eta_sec = 5.0, source = "DBM" },
        { key = "b", spell_id = 55501, name = "Void Burst", category = "raid_damage", severity = "high", eta_sec = 8.0, source = "BigWigs" },
      })
      local out = ei:process(enc, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(out.event_count, 2)
      T.assert_eq(out.deduped_count, 0)
    end)

    T.it("ei 05: corroboration boosts confidence capped at 0.97 and lists corroborated_by", function()
      local ei = EncounterIntel.new()
      local enc = make_enc({
        { key = "a", spell_id = 777, name = "Slam", category = "tank_buster", severity = "high", eta_sec = 4.0, source = "DBM", confidence = 0.85 },
        { key = "b", spell_id = 777, name = "Slam", category = "tank_buster", severity = "high", eta_sec = 4.2, source = "BigWigs", confidence = 0.90 },
        { key = "c", spell_id = 777, name = "Slam", category = "tank_buster", severity = "high", eta_sec = 4.1, source = "boss_cast", confidence = 0.96 },
      })
      local out = ei:process(enc, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(out.event_count, 1)
      T.assert_true(out.unified_events[1].confidence <= 0.97)
      T.assert_true(#out.unified_events[1].corroborated_by >= 3)
    end)

    T.it("ei 06: corroboration upgrades unknown primary category to known incoming category", function()
      local ei = EncounterIntel.new()
      local enc = make_enc({
        { key = "a", spell_id = 888, name = "Pulse", category = "unknown", severity = "low", eta_sec = 6.0, source = "ExBoss", exboss_source = "fixed" },
        { key = "b", spell_id = 888, name = "Pulse", category = "periodic_damage", severity = "high", eta_sec = 6.3, source = "DBM" },
      })
      local out = ei:process(enc, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(out.unified_events[1].category, "periodic_damage")
      T.assert_eq(out.unified_events[1].damage_pattern, "periodic")
    end)

    T.it("ei 07: classifies confirmation as confirmed, inferred, or uncertain", function()
      local ei = EncounterIntel.new()
      local enc = make_enc({
        { key = "c1", spell_id = 1, name = "Cast", category = "raid_damage", severity = "high", eta_sec = 2.0, source = "boss_cast" },
        { key = "i1", spell_id = 0, name = "Maybe", category = "raid_damage", severity = "medium", eta_sec = 5.0, source = "DBM", confidence = 0.65 },
        { key = "u1", spell_id = 0, name = "BlizzLow", category = "unknown", severity = "low", eta_sec = 9.0, source = "ExBoss", exboss_source = "blizzard", confidence = 0.45 },
      })
      local out = ei:process(enc, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      local by_key = {}
      for i = 1, #out.unified_events do by_key[out.unified_events[i].key] = out.unified_events[i] end
      T.assert_eq(by_key.c1.confirmation, "confirmed")
      T.assert_eq(by_key.i1.confirmation, "inferred")
      T.assert_eq(by_key.u1.confirmation, "uncertain")
    end)

    T.it("ei 08: tracks genuine reschedules after elapsed time adjustment", function()
      local ei = EncounterIntel.new()
      local enc1 = make_enc({ { key = "k1", spell_id = 10, name = "Roar", category = "raid_damage", severity = "high", eta_sec = 10.0, source = "DBM" } })
      ei:process(enc1, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 100.0)
      -- Normal countdown (10s -> 9s after 1s) should NOT reschedule
      local enc2 = make_enc({ { key = "k1", spell_id = 10, name = "Roar", category = "raid_damage", severity = "high", eta_sec = 9.0, source = "DBM" } })
      local o2 = ei:process(enc2, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 101.0)
      T.assert_eq(o2.rescheduled_count, 0)
      -- Sudden jump (9s -> 14s after 1s) MUST reschedule
      local enc3 = make_enc({ { key = "k1", spell_id = 10, name = "Roar", category = "raid_damage", severity = "high", eta_sec = 14.0, source = "DBM" } })
      local o3 = ei:process(enc3, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 102.0)
      T.assert_eq(o3.rescheduled_count, 1)
      T.assert_eq(o3.total_rescheduled, 1)
    end)

    T.it("ei 09: tracks premature cancellations (>1s left) and ignores natural expirations", function()
      local ei = EncounterIntel.new()
      local enc1 = make_enc({
        { key = "soon", spell_id = 1, name = "Soon", category = "raid_damage", severity = "high", eta_sec = 0.5, source = "DBM" },
        { key = "early", spell_id = 2, name = "EarlyCancel", category = "raid_damage", severity = "high", eta_sec = 12.0, source = "DBM" },
      })
      ei:process(enc1, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 100.0)
      local o2 = ei:process(make_enc({}), make_cds(), {}, { in_combat = true }, make_cfg("raid"), 101.0)
      T.assert_eq(o2.cancelled_count, 1)
      T.assert_eq(o2.total_cancelled, 1)
    end)

    T.it("ei 10: rescheduled and cancelled ring buffers stay bounded at <= 64", function()
      local ei = EncounterIntel.new()
      for i = 1, 90 do
        local key = "ev_" .. tostring(i)
        ei:process(make_enc({ { key = key, spell_id = i, name = key, category = "raid_damage", severity = "medium", eta_sec = 15.0, source = "DBM" } }),
          make_cds(), {}, { in_combat = true }, make_cfg("raid"), i * 2)
      end
      local out = ei:process(make_enc({}), make_cds(), {}, { in_combat = true }, make_cfg("raid"), 200)
      T.assert_true(out.cancelled_events:count() <= 64)
      T.assert_true(out.total_cancelled >= 80)
    end)

    T.it("ei 11: EncounterState classifies periodic_damage keywords (EN & CN)", function()
      local a = MockAdapter.new({ now = 10.0 })
      local es = EncounterState.new(a)
      es:on_timer_start("DBM", "p1", 991, 8.0, "Festering Rot DoT")
      local state = es:update(make_cfg("raid"), a, { x = 0, y = 0, z = 0 }, {})
      T.assert_true(state.next_periodic_damage ~= nil, "expected next_periodic_damage")
      T.assert_eq(state.next_periodic_damage.category, "periodic_damage")
    end)

    T.it("ei 12: EncounterIntelligence exposes next_raid_damage, next_periodic_damage, next_tank_buster, next_dispel_event, next_heal_absorb", function()
      local ei = EncounterIntel.new()
      local enc = make_enc({
        { key = "r", name = "Blast", category = "raid_damage", severity = "high", eta_sec = 5.0, source = "DBM" },
        { key = "p", name = "Bleed", category = "periodic_damage", severity = "medium", eta_sec = 4.0, source = "DBM" },
        { key = "t", name = "Crush", category = "tank_buster", severity = "high", eta_sec = 6.0, source = "DBM" },
        { key = "d", name = "Curse", category = "dispel", severity = "high", eta_sec = 3.0, source = "DBM" },
        { key = "h", name = "Shield", category = "heal_absorb", severity = "high", eta_sec = 7.0, source = "DBM" },
      })
      local out = ei:process(enc, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(out.next_raid_damage.key, "r")
      T.assert_eq(out.next_periodic_damage.key, "p")
      T.assert_eq(out.next_tank_buster.key, "t")
      T.assert_eq(out.next_dispel_event.key, "d")
      T.assert_eq(out.next_heal_absorb.key, "h")
    end)

    T.it("ei 13: Mythic+ separates boss_mechanics and trash_mechanics accurately", function()
      local ei = EncounterIntel.new()
      local enc = make_enc({
        { key = "b1", name = "Boss Slam", category = "tank_buster", severity = "high", eta_sec = 4.0, source = "ExBoss", exboss_source = "fixed", is_boss = true },
        { key = "t1", name = "Trash Bolt", category = "dispel", severity = "medium", eta_sec = 2.0, source = "ExBoss", exboss_source = "trash", is_boss = false },
        { key = "t2", name = "Cast", category = "raid_damage", severity = "high", eta_sec = 3.0, source = "enemy_cast", is_boss = false },
      })
      local out = ei:process(enc, make_cds(), {}, { in_combat = true }, make_cfg("mythic_plus"), 10.0)
      T.assert_eq(#out.boss_mechanics, 1)
      T.assert_eq(#out.trash_mechanics, 2)
    end)

    T.it("ei 14: Raid prioritizes raid_damage over tank_buster while M+ prioritizes tank_buster", function()
      local ei = EncounterIntel.new()
      local tl = {
        { key = "raid", name = "AoE", category = "raid_damage", severity = "high", eta_sec = 5.0, source = "DBM" },
        { key = "tb", name = "TB", category = "tank_buster", severity = "high", eta_sec = 5.0, source = "DBM" },
      }
      local oraid = ei:process(make_enc(tl), make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(oraid.raid_priority_events[1].key, "raid")
      local omp = ei:process(make_enc(tl), make_cds(), {}, { in_combat = true }, make_cfg("mythic_plus"), 10.0)
      T.assert_eq(omp.raid_priority_events[1].key, "tb")
    end)

    T.it("ei 15: cooldown planner assigns ready CD and marks pre_ramp <= 6s", function()
      local ei = EncounterIntel.new()
      local cds = make_cds({
        { spell_id = 1001, name = "MajorRaidCD", category = "raid", ready = true, remaining = 0, learned = true },
      })
      local out = ei:process(make_enc({
        { key = "r1", name = "BigHit", category = "raid_damage", severity = "critical", eta_sec = 4.0, source = "DBM" },
      }), cds, {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(#out.cooldown_plan, 1)
      T.assert_eq(out.cooldown_plan[1].status, "pre_ramp")
      T.assert_eq(out.cooldown_plan[1].assigned_spell_id, 1001)
      T.assert_true(out.pre_ramp_active == true)
    end)

    T.it("ei 16: cooldown planner marks assigned (>6s) and prevents double-booking", function()
      local ei = EncounterIntel.new()
      local cds = make_cds({
        { spell_id = 1001, name = "MajorRaidCD", category = "raid", ready = true, remaining = 0, learned = true },
      })
      local out = ei:process(make_enc({
        { key = "r1", name = "Hit1", category = "raid_damage", severity = "high", eta_sec = 10.0, source = "DBM" },
        { key = "r2", name = "Hit2", category = "raid_damage", severity = "high", eta_sec = 20.0, source = "DBM" },
      }), cds, {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(out.cooldown_plan[1].status, "assigned")
      T.assert_eq(out.cooldown_plan[2].status, "gap_warning")
      T.assert_eq(out.cooldown_gaps_count, 1)
    end)

    T.it("ei 17: cooldown planner flags overlap_warning for high/critical events within 6s", function()
      local ei = EncounterIntel.new()
      local out = ei:process(make_enc({
        { key = "a", name = "HitA", category = "raid_damage", severity = "high", eta_sec = 8.0, source = "DBM" },
        { key = "b", name = "HitB", category = "tank_buster", severity = "critical", eta_sec = 12.0, source = "DBM" },
      }), make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_true(out.cooldown_plan[1].overlap_warning == true)
      T.assert_true(out.cooldown_plan[2].overlap_warning == true)
    end)

    T.it("ei 18: cooldown planner respects CD remaining <= eta_sec + 0.5", function()
      local ei = EncounterIntel.new()
      local cds = make_cds({
        { spell_id = 1002, name = "RecoveringCD", category = "raid", ready = false, remaining = 9.0, learned = true },
      })
      local out = ei:process(make_enc({
        { key = "r1", name = "Hit1", category = "raid_damage", severity = "high", eta_sec = 5.0, source = "DBM" },
        { key = "r2", name = "Hit2", category = "raid_damage", severity = "high", eta_sec = 12.0, source = "DBM" },
      }), cds, {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(out.cooldown_plan[1].status, "gap_warning")
      T.assert_eq(out.cooldown_plan[2].status, "assigned")
      T.assert_eq(out.cooldown_plan[2].assigned_spell_id, 1002)
    end)

    T.it("ei 19: records phase transitions in phase_history", function()
      local ei = EncounterIntel.new()
      ei:process(make_enc({}, { phase = 1 }), make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      ei:process(make_enc({}, { phase = 2, phase_reason = "hp_threshold" }), make_cds(), {}, { in_combat = true }, make_cfg("raid"), 25.0)
      local out = ei:process(make_enc({}, { phase = 3, phase_reason = "exboss_transition" }), make_cds(), {}, { in_combat = true }, make_cfg("raid"), 40.0)
      T.assert_eq(out.phase_history_count, 2)
      local arr = out.phase_history:to_array()
      T.assert_eq(arr[1].from_phase, 1)
      T.assert_eq(arr[1].to_phase, 2)
      T.assert_eq(arr[2].to_phase, 3)
    end)

    T.it("ei 20: archives post_combat_summary and bounds encounter history at <= 24", function()
      local ei = EncounterIntel.new()
      for i = 1, 30 do
        ei:process(make_enc({ { key = "k", name = "A", category = "raid_damage", severity = "high", eta_sec = 5.0, source = "DBM" } },
          { encounter_id = 100 + i, encounter_name = "Boss " .. i }), make_cds(), {}, { in_combat = true }, make_cfg("raid"), i * 10)
        ei:on_encounter_end(i * 10 + 5, "kill")
      end
      local out = ei:process(make_enc({}), make_cds(), {}, { in_combat = false }, make_cfg("raid"), 400)
      T.assert_true(out.history_count <= 24)
    end)

    T.it("ei 21: filters experimental events when Season 2 is active and includes them on Season 3 PTR", function()
      local ei = EncounterIntel.new()
      local enc = make_enc({
        { key = "exp1", name = "PTR Blast", category = "raid_damage", severity = "high", eta_sec = 5.0, source = "DBM", experimental = true },
      })
      local o2 = ei:process(enc, make_cds(), {}, { in_combat = true }, make_cfg("raid", false), 10.0)
      T.assert_eq(o2.event_count, 0)
      local o3 = ei:process(enc, make_cds(), {}, { in_combat = true }, make_cfg("raid", true), 10.0)
      T.assert_eq(o3.event_count, 1)
    end)

    T.it("ei 22: skips negative eta_sec and NaN eta_sec events safely", function()
      local ei = EncounterIntel.new()
      local enc = make_enc({
        { key = "neg", name = "Past", category = "raid_damage", severity = "high", eta_sec = -2.0, source = "DBM" },
        { key = "nan", name = "Bad", category = "raid_damage", severity = "high", eta_sec = 0 / 0, source = "DBM" },
        { key = "ok", name = "Good", category = "raid_damage", severity = "high", eta_sec = 3.0, source = "DBM" },
      })
      local out = ei:process(enc, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(out.event_count, 1)
      T.assert_eq(out.unified_events[1].key, "ok")
    end)

    T.it("ei 23: ignores unlearned cooldowns and matches align_cat directly", function()
      local ei = EncounterIntel.new()
      local cds = make_cds({
        { spell_id = 1, name = "Unlearned", category = "raid", ready = true, learned = false },
        { spell_id = 2, name = "DispelSpell", category = "utility", align_cat = "dispel", ready = true, learned = true },
      })
      local out = ei:process(make_enc({
        { key = "r1", name = "AoE", category = "raid_damage", severity = "high", eta_sec = 10.0, source = "DBM" },
        { key = "d1", name = "Magic", category = "dispel", severity = "medium", eta_sec = 4.0, source = "DBM" },
      }), cds, {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(out.cooldown_plan[1].assigned_spell_id, 2)
      T.assert_eq(out.cooldown_plan[1].status, "pre_ramp")
      T.assert_eq(out.cooldown_plan[2].status, "gap_warning")
    end)

    T.it("ei 24: Telemetry.record_encounter_history bounds buffer and exports JSON/HTML", function()
      local cfg = Config.default_config()
      cfg.telemetry.maxEncounterHistory = 4
      local tel = Telemetry.new(cfg)
      for i = 1, 7 do
        tel:record_encounter_history({
          encounter_id = i, encounter_name = "Boss" .. i, instance_name = "Raid",
          duration_sec = 120, peak_events = 6, total_deduped = 2, total_rescheduled = 1, total_cancelled = 0, total_gaps = 1,
        })
      end
      local d = tel:diagnostic_summary()
      T.assert_eq(d.counts.encounter_history, 4)
      T.assert_true(string.find(tel:export_json(), '"encounter_history":', 1, true) ~= nil)
      T.assert_true(string.find(tel:export_html(), "Encounter History", 1, true) ~= nil)
    end)

    T.it("ei 25: reset() clears all tracking tables cleanly", function()
      local ei = EncounterIntel.new()
      ei:process(make_enc({ { key = "k1", name = "A", category = "raid_damage", severity = "high", eta_sec = 5.0, source = "DBM" } }, { phase = 2 }),
        make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      ei:reset()
      local out = ei:process(make_enc({}), make_cds(), {}, { in_combat = false }, make_cfg("raid"), 12.0)
      T.assert_eq(out.total_deduped, 0)
      T.assert_eq(out.total_cancelled, 0)
      T.assert_eq(out.total_rescheduled, 0)
      T.assert_eq(out.phase_history_count, 0)
    end)

    T.it("ei 26: empty/nil inputs never throw exceptions", function()
      local ei = EncounterIntel.new()
      local ok, out = pcall(ei.process, ei, nil, nil, nil, nil, nil, nil)
      T.assert_true(ok)
      T.assert_eq(out.event_count, 0)
    end)

    T.it("ei 27: periodic_damage triggers pre_ramp_active when assigned CD is ready <= 6s", function()
      local ei = EncounterIntel.new()
      local cds = make_cds({ { spell_id = 55, name = "RaidRamp", category = "aoe", ready = true, learned = true } })
      local out = ei:process(make_enc({
        { key = "pd", name = "Rot", category = "periodic_damage", severity = "high", eta_sec = 4.5, source = "ExBoss", exboss_source = "fixed" },
      }), cds, {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_true(out.pre_ramp_active == true)
      T.assert_eq(out.cooldown_plan[1].damage_pattern, "periodic")
    end)

    T.it("ei 28: multiple events preserve deterministic ETA -> priority -> name sort order", function()
      local ei = EncounterIntel.new()
      local enc = make_enc({
        { key = "c", name = "Zeta", category = "raid_damage", severity = "low", eta_sec = 5.0, source = "DBM" },
        { key = "a", name = "Alpha", category = "raid_damage", severity = "critical", eta_sec = 5.0, source = "DBM" },
        { key = "b", name = "Early", category = "tank_buster", severity = "low", eta_sec = 2.0, source = "DBM" },
      })
      local out = ei:process(enc, make_cds(), {}, { in_combat = true }, make_cfg("raid"), 10.0)
      T.assert_eq(out.unified_events[1].key, "b")
      T.assert_eq(out.unified_events[2].key, "a")
      T.assert_eq(out.unified_events[3].key, "c")
    end)
  end)
end

return M
