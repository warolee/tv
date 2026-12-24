--[[ SylvanasDPSSuite — data/apl_rogue_assassination.lua
     Combat APL adapted from simulationcraft/simc (midnight branch)
     ActionPriorityLists/default/rogue_assassination.simc (Midnight 12.1.7).

     Intentionally omitted / externally handled upstream lines:
       - actions.precombat=apply_poison          (handled OOC in assassination.lua)
       - actions.precombat+=/snapshot_stats      (SimC-only stat snapshot)
       - actions.precombat+=/variable,name=trinket_sync_slot (2 lines; trinket sync handled via CooldownMgr)
       - actions.precombat+=/stealth             (handled OOC in assassination.lua)
       - actions.precombat+=/slice_and_dice,precombat_seconds=1 (SimC-only precombat cast)
       - actions.cds+=/invoke_external_buff,name=power_infusion (external raid buff, not player-cast)
       - actions.cds+=/call_action_list,name=items (generic trinket1/2 handled in assassination.lua)
       - actions.cds+=/call_action_list,name=misc_cds (racials handled in assassination.lua; potions gated by cfg.rotation.usePotions)
       - actions.items (6 lines: base_trinket_condition, astral_gladiators_badge_of_ferocity,
                        algethar_puzzle_box, font_of_venomous_rage, use_items trinket1/trinket2;
                        named item IDs and trinket sync-slot variables are not simulated)
       - actions.misc_cds (5 lines: potion, blood_fury, berserking, fireblood, ancestral_call;
                           handled outside APL via CooldownMgr + cfg.rotation.useRacials/usePotions)

     Unsupported theoretical tokens retained intentionally so diagnostics surface them:
       - raid_event.adds.in / raid_event.adds.remains (in actions.vanish) ]]

return {
  "actions=stealth",
  "actions+=/kick",
  "actions+=/variable,name=single_target,value=spell_targets.fan_of_knives=1",
  "actions+=/thistle_tea,if=energy.pct<30|fight_remains<10",
  "actions+=/ambush,if=stealthed.rogue&variable.single_target&talent.blindside&talent.improved_ambush&!talent.shrouded_suffocation",
  "actions+=/call_action_list,name=cds,if=variable.single_target|!talent.scent_of_blood|buff.scent_of_blood.stack>=(2*talent.scent_of_blood.rank*spell_targets.fan_of_knives>?20)",
  "actions+=/call_action_list,name=core_dot",
  "actions+=/call_action_list,name=generate,if=!buff.darkest_night.up&combo_points<5|buff.darkest_night.up&combo_points.deficit>0",
  "actions+=/call_action_list,name=spend,if=!buff.darkest_night.up&combo_points>=5|buff.darkest_night.up&combo_points.deficit=0",

  "actions.cds=deathmark,if=dot.garrote.ticking&dot.rupture.ticking&cooldown.kingsbane.remains<=2&buff.envenom.remains>2&(target.time_to_die>10|fight_remains<20)",
  "actions.cds+=/kingsbane,if=dot.garrote.ticking&dot.rupture.ticking&(dot.deathmark.ticking|cooldown.deathmark.remains>52)&buff.envenom.up&(target.time_to_die>10|fight_remains<20)",
  "actions.cds+=/call_action_list,name=vanish,if=!stealthed.rogue",

  "actions.core_dot=garrote,if=(buff.improved_garrote.up|stealthed.rogue)&(pmultiplier<=1|remains<=14+6*talent.razor_wire+4*!variable.single_target)",
  "actions.core_dot+=/garrote,if=combo_points.deficit>=1&(pmultiplier<=1|!variable.single_target)&refreshable&target.time_to_die-remains>12",
  "actions.core_dot+=/garrote,cycle_targets=1,if=!talent.crimson_tempest&combo_points.deficit>=1&(pmultiplier<=1|!variable.single_target)&refreshable&target.time_to_die-remains>12",
  "actions.core_dot+=/rupture,if=combo_points>=5&refreshable&target.time_to_die-remains>12&(!buff.darkest_night.up|!dot.rupture.ticking)",
  "actions.core_dot+=/rupture,cycle_targets=1,if=!talent.crimson_tempest&combo_points>=5&refreshable&target.time_to_die-remains>12&(!buff.darkest_night.up|!dot.rupture.ticking)",

  "actions.generate=crimson_tempest,target_if=max:dot.rupture.remains,if=!variable.single_target&(active_dot.garrote<spell_targets.fan_of_knives|active_dot.rupture<spell_targets.fan_of_knives)&(dot.rupture.remains>5|energy.regen_combined>40)",
  "actions.generate+=/shiv,if=spell_targets.fan_of_knives<=1&talent.toxic_stiletto&talent.darkest_night",
  "actions.generate+=/fan_of_knives,if=buff.darkest_night.up&combo_points.deficit=1&spell_targets.fan_of_knives<=1",
  "actions.generate+=/fan_of_knives,if=spell_targets.fan_of_knives>1+(talent.blindside&!talent.clear_the_witnesses)",
  "actions.generate+=/ambush,if=spell_targets.fan_of_knives<=1+(talent.blindside&!talent.clear_the_witnesses)",
  "actions.generate+=/mutilate,if=spell_targets.fan_of_knives<=1+(talent.blindside&!talent.clear_the_witnesses)",
  "actions.generate+=/fan_of_knives,if=!(main_hand.dagger&off_hand.dagger)",

  "actions.spend=envenom,if=buff.envenom.remains<=1|buff.deathmark.up",
  "actions.spend+=/envenom,if=energy.pct>70|fight_remains<15",
  "actions.spend+=/envenom,if=energy.pct>30&(target.time_to_die<12|spell_targets.fan_of_knives>=4)",

  "actions.vanish=vanish,if=variable.single_target&talent.improved_garrote&dot.garrote.pmultiplier<=1&(dot.deathmark.ticking|cooldown.deathmark.remains>target.time_to_die-10)&!raid_event.adds.in<=30",
  "actions.vanish+=/vanish,if=!variable.single_target&talent.improved_garrote&dot.garrote.pmultiplier<=1&(raid_event.adds.remains>=10|!raid_event.adds.in<=30)",
}
