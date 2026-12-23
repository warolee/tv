--[[ SylvanasDPSSuite — ui/astro_ui.lua
     Integrates astro_custom_ui/rotation_settings_ui (theme = "rogue") with
     ghost core.menu elements, native Sylvanas menu fallback, Control Panel,
     and 2D Recommendation HUD overlay. ]]

local Panels       = require("ui/panels")
local HUD          = require("ui/hud")
local ControlPanel = require("ui/control_panel")

local M = {}

local function eid(s) return "sdps_" .. s end

local function safe_require(p)
  local ok, mod = pcall(require, p)
  return ok and mod or nil
end

local function create_menu_elements(cfg)
  if not (core and core.menu) then return nil end
  local m = core.menu
  local rot = cfg.rotation or {}
  local enc = cfg.encounter or {}
  local def = cfg.defensives or {}
  local int = cfg.interrupts or {}
  local assa = (cfg.specs and cfg.specs.rogue_assassination) or {}

  return {
    native_tree = m.tree_node(),
    cb_enabled  = m.checkbox(cfg.runtime.enabled ~= false, eid("enabled")),
    cb_hud      = m.checkbox(cfg.ui.showHud ~= false, eid("show_hud")),
    kb_assist   = m.keybind(999, false, eid("kb_assist")),
    kb_cooldowns= m.keybind(999, true, eid("kb_cooldowns")),

    -- Rotation tab
    cb_assist_mode  = m.checkbox(cfg.runtime.executionMode == "assist", eid("assist_mode")),
    combo_rot_mode  = m.combobox and m.combobox(0, eid("rot_mode")) or nil,
    sl_aoe_thresh   = m.slider_int(2, 10, rot.aoeThreshold or 2, eid("aoe_thresh")),
    cb_use_cds      = m.checkbox(rot.useCooldowns ~= false, eid("use_cds")),
    cb_use_major    = m.checkbox(rot.useMajorCooldowns ~= false, eid("use_major")),
    cb_use_trinkets = m.checkbox(rot.useTrinkets ~= false, eid("use_trinkets")),
    cb_use_racials  = m.checkbox(rot.useRacials ~= false, eid("use_racials")),
    cb_pooling      = m.checkbox(rot.allowPooling ~= false, eid("allow_pooling")),
    sl_min_ttd_st   = m.slider_int(1, 60, rot.minTtdMajorCdSec or 14, eid("min_ttd_st")),
    sl_min_ttd_aoe  = m.slider_int(1, 60, rot.minTtdAoeCdSec or 16, eid("min_ttd_aoe")),

    -- Assassination tab/section
    cb_assa_stealth = m.checkbox(assa.autoStealthOoc ~= false, eid("assa_stealth")),
    cb_assa_poisons = m.checkbox(assa.autoPoisons ~= false, eid("assa_poisons")),
    cb_assa_vanish  = m.checkbox(assa.useVanishOffensively ~= false, eid("assa_vanish")),
    cb_assa_ct      = m.checkbox(assa.crimsonTempestSpread ~= false, eid("assa_ct")),
    cb_assa_dn7     = m.checkbox(assa.darkestNightSevenCp ~= false, eid("assa_dn7")),
    cb_assa_tricks  = m.checkbox(assa.autoTricksOnTank ~= false, eid("assa_tricks")),

    -- Encounter / Defensive / Interrupt tab
    cb_enc_enabled  = m.checkbox(enc.enabled ~= false, eid("enc_enabled")),
    cb_pred_enabled = m.checkbox(cfg.prediction.enabled ~= false, eid("pred_enabled")),
    cb_def_enabled  = m.checkbox(def.enabled ~= false, eid("def_enabled")),
    cb_int_enabled  = m.checkbox(int.enabled ~= false, eid("int_enabled")),
    cb_int_prio     = m.checkbox(int.priorityOnly == true, eid("int_prio")),
    cb_warn_conflict= m.checkbox(enc.warnChannelInterruptConflict ~= false, eid("warn_conflict")),
    sl_feint_hp     = m.slider_int(10, 100, def.feintHpPct or 75, eid("feint_hp")),
    sl_cloak_hp     = m.slider_int(10, 100, def.cloakHpPct or 60, eid("cloak_hp")),
    sl_evasion_hp   = m.slider_int(10, 100, def.evasionHpPct or 55, eid("evasion_hp")),
    sl_vial_hp      = m.slider_int(10, 100, def.crimsonVialHpPct or 65, eid("vial_hp")),
    sl_kick_pct     = m.slider_int(5, 95, int.kickDelayPct or 35, eid("kick_pct")),
  }
end

local function sync_from_menu(runtime, els)
  if not els then return end
  local cfg = runtime.config
  local changed = false
  local function pull_cb(el, tbl, key)
    if el and el.get_state then
      local v = el:get_state() == true
      if tbl[key] ~= v then tbl[key] = v; changed = true end
    end
  end
  local function pull_sl(el, tbl, key)
    if el and el.get then
      local v = el:get()
      if type(v) == "number" and tbl[key] ~= v then tbl[key] = v; changed = true end
    end
  end

  pull_cb(els.cb_enabled, cfg.runtime, "enabled")
  pull_cb(els.cb_hud, cfg.ui, "showHud")
  if els.cb_assist_mode and els.cb_assist_mode.get_state then
    local mode = els.cb_assist_mode:get_state() and "assist" or "recommend"
    if cfg.runtime.executionMode ~= mode then cfg.runtime.executionMode = mode; changed = true end
  end
  if els.kb_assist and els.kb_assist.get_toggle_state then
    runtime.assist_active = els.kb_assist:get_toggle_state() == true
  end

  pull_sl(els.sl_aoe_thresh, cfg.rotation, "aoeThreshold")
  pull_cb(els.cb_use_cds, cfg.rotation, "useCooldowns")
  pull_cb(els.cb_use_major, cfg.rotation, "useMajorCooldowns")
  pull_cb(els.cb_use_trinkets, cfg.rotation, "useTrinkets")
  pull_cb(els.cb_use_racials, cfg.rotation, "useRacials")
  pull_cb(els.cb_pooling, cfg.rotation, "allowPooling")
  pull_sl(els.sl_min_ttd_st, cfg.rotation, "minTtdMajorCdSec")
  pull_sl(els.sl_min_ttd_aoe, cfg.rotation, "minTtdAoeCdSec")

  local assa = cfg.specs.rogue_assassination
  pull_cb(els.cb_assa_stealth, assa, "autoStealthOoc")
  pull_cb(els.cb_assa_poisons, assa, "autoPoisons")
  pull_cb(els.cb_assa_vanish, assa, "useVanishOffensively")
  pull_cb(els.cb_assa_ct, assa, "crimsonTempestSpread")
  pull_cb(els.cb_assa_dn7, assa, "darkestNightSevenCp")
  pull_cb(els.cb_assa_tricks, assa, "autoTricksOnTank")

  pull_cb(els.cb_enc_enabled, cfg.encounter, "enabled")
  pull_cb(els.cb_pred_enabled, cfg.prediction, "enabled")
  pull_cb(els.cb_def_enabled, cfg.defensives, "enabled")
  pull_cb(els.cb_int_enabled, cfg.interrupts, "enabled")
  pull_cb(els.cb_int_prio, cfg.interrupts, "priorityOnly")
  pull_cb(els.cb_warn_conflict, cfg.encounter, "warnChannelInterruptConflict")
  pull_sl(els.sl_feint_hp, cfg.defensives, "feintHpPct")
  pull_sl(els.sl_cloak_hp, cfg.defensives, "cloakHpPct")
  pull_sl(els.sl_evasion_hp, cfg.defensives, "evasionHpPct")
  pull_sl(els.sl_vial_hp, cfg.defensives, "crimsonVialHpPct")
  pull_sl(els.sl_kick_pct, cfg.interrupts, "kickDelayPct")

  if changed then
    runtime.persistence:mark_dirty()
  end
end

function M.install(runtime)
  local RotationUI = safe_require("astro_custom_ui/rotation_settings_ui")
  local els = create_menu_elements(runtime.config)
  local astro = nil

  if RotationUI and RotationUI.new and core and core.menu and core.menu.window then
    astro = RotationUI.new({
      id = "sylvanas_dps_suite_v1",
      title = "Sylvanas DPS Suite",
      default_x = 120,
      default_y = 100,
      default_w = 580,
      default_h = 680,
      theme = (runtime.config.ui and runtime.config.ui.theme) or "rogue",
      accessibility_scale = ((runtime.config.ui and runtime.config.ui.accessibilityScalePct) or 100) / 100,
    })

    if els then
      astro:add_tab({ id = "dashboard", label = "Dashboard" }, function(t)
        t:keybind_grid({
          elements = { els.kb_assist, els.kb_cooldowns },
          labels = { "Assist Cast Toggle", "Cooldowns Toggle" },
        })
        t:custom_panel({
          render = function(rot, y0) return Panels.render_dashboard(rot, y0, runtime) end,
        })
      end)

      astro:add_tab({ id = "rotation", label = "Rotation" }, function(t)
        t:checkbox_grid({
          label = "Execution & Cooldowns",
          columns = 2,
          elements = {
            { element = els.cb_enabled,      label = "Suite Enabled" },
            { element = els.cb_assist_mode,  label = "Assist Cast Mode (vs Recommend)" },
            { element = els.cb_use_cds,      label = "Use Cooldowns" },
            { element = els.cb_use_major,    label = "Use Major Cooldowns" },
            { element = els.cb_use_trinkets, label = "Sync On-Use Trinkets" },
            { element = els.cb_use_racials,  label = "Sync Offensive Racials" },
            { element = els.cb_pooling,      label = "Allow Resource Pooling" },
            { element = els.cb_hud,          label = "Show 2D Recommendation HUD" },
          },
        })
        t:slider_list({
          label = "Thresholds & TTD",
          elements = {
            { element = els.sl_aoe_thresh,  label = "AoE Target Threshold" },
            { element = els.sl_min_ttd_st,  label = "Min TTD Major CD (ST)", suffix = "s" },
            { element = els.sl_min_ttd_aoe, label = "Min TTD Major CD (AoE)", suffix = "s" },
          },
        })
        t:checkbox_grid({
          label = "Assassination Rogue",
          columns = 2,
          elements = {
            { element = els.cb_assa_stealth, label = "Auto Stealth OOC" },
            { element = els.cb_assa_poisons, label = "Auto Maintain Poisons" },
            { element = els.cb_assa_vanish,  label = "Offensive Vanish (Imp. Garrote)" },
            { element = els.cb_assa_ct,      label = "Crimson Tempest Bleed Spread" },
            { element = els.cb_assa_dn7,     label = "Darkest Night 7-CP Pool" },
            { element = els.cb_assa_tricks,  label = "Auto Tricks on Tank" },
          },
        })
      end)

      astro:add_tab({ id = "encounter", label = "Encounter" }, function(t)
        t:checkbox_grid({
          label = "Smart Encounter & Survival",
          columns = 2,
          elements = {
            { element = els.cb_enc_enabled,   label = "Encounter Awareness (BW/DBM)" },
            { element = els.cb_pred_enabled,  label = "Predictive Engine (1-30s)" },
            { element = els.cb_def_enabled,   label = "Defensive Recommendations" },
            { element = els.cb_int_enabled,   label = "Interrupt Alerts / Kick" },
            { element = els.cb_int_prio,      label = "Interrupt Priority Casts Only" },
            { element = els.cb_warn_conflict, label = "Channel/Interrupt Conflict Warn" },
          },
        })
        t:slider_list({
          label = "Defensive & Interrupt Thresholds",
          elements = {
            { element = els.sl_feint_hp,   label = "Feint HP%", suffix = "%" },
            { element = els.sl_cloak_hp,   label = "Cloak of Shadows HP%", suffix = "%" },
            { element = els.sl_evasion_hp, label = "Evasion HP%", suffix = "%" },
            { element = els.sl_vial_hp,    label = "Crimson Vial HP%", suffix = "%" },
            { element = els.sl_kick_pct,   label = "Kick Cast Delay%", suffix = "%" },
          },
        })
      end)

      astro:add_tab({ id = "diagnostics", label = "Diagnostics" }, function(t)
        t:custom_panel({
          render = function(rot, y0) return Panels.render_diagnostics(rot, y0, runtime) end,
        })
      end)

      astro:add_tab({ id = "profiles", label = "Profiles" }, function(t)
        t:custom_panel({
          render = function(rot, y0) return Panels.render_profiles(rot, y0, runtime) end,
        })
      end)
    end
  end

  if core and core.register_on_render_menu_callback and els then
    pcall(function()
      core.register_on_render_menu_callback(function()
        if astro then astro:on_menu_render() end
        els.native_tree:render("Sylvanas DPS Suite", function()
          els.cb_enabled:render("Enable Suite")
          els.cb_hud:render("Show 2D Recommendation HUD")
          els.cb_assist_mode:render("Assist Cast Mode")
          els.kb_assist:render("Assist Toggle Key")
          if astro and astro.menu and astro.menu.enable then
            astro.menu.enable:render("Show Settings Window")
          end
        end)
      end)
    end)
  end

  if core and core.register_on_render_callback then
    pcall(function()
      core.register_on_render_callback(function()
        if astro then astro:on_render() end
        HUD.render(runtime)
      end)
    end)
  end

  ControlPanel.install(runtime, els)

  return {
    sync = function()
      sync_from_menu(runtime, els)
      if astro and astro.menu and astro.menu.enable then
        local toggle_vk = (runtime.config.ui and runtime.config.ui.toggleKey) or 0x78
        local down = runtime.adapter:is_key_pressed(toggle_vk)
        if down and not runtime._ui_toggle_prev then
          local cur = astro.menu.enable:get_state() == true
          astro.menu.enable:set_state(not cur)
        end
        runtime._ui_toggle_prev = down
      end
    end,
  }
end

return M
