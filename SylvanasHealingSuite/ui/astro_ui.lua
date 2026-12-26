--[[ SylvanasHealingSuite — ui/astro_ui.lua
     Integrates astro_custom_ui/rotation_settings_ui (theme = "hunter";
     Mistweaver jade/emerald accents applied inside panels/hud without touching
     rotation_settings_ui.lua) with ghost core.menu elements, strict
     bidirectional push_to_menu()<->sync_from_menu() synchronization (zero
     boolean ternary traps!), 1-based comboboxes with 0-based fallbacks,
     native Sylvanas menu fallback, Control Panel, and 2D HUD.
     Strictly read-only toward combat/group state; zero cast APIs; zero
     hardcoded Mistweaver spell IDs (ADR-005); nil-safe headless execution.
     Compatible with Lua 5.1 / LuaJIT 2.1 AND Lua 5.4. ]]

local Config       = require("core/config")
local Panels       = require("ui/panels")
local HUD          = require("ui/hud")
local ControlPanel = require("ui/control_panel")

local M = {}

local UI_MODES        = Config.UI_MODES or { "compact", "expanded" }
local UI_MODE_LABELS  = { "Compact", "Expanded" }

local PROFILE_MODES        = Config.PROFILE_MODES or { "auto", "mythic_plus", "raid" }
local PROFILE_MODE_LABELS  = { "Auto", "Mythic+", "Raid" }

local SEASON_MODES        = Config.SEASON_MODES or { "season2_live", "season3_ptr" }
local SEASON_MODE_LABELS  = { "Season 2 (Live 12.1.7)", "Season 3 (PTR 12.2.0)" }

local TIER_SET_MODES = Config.TIER_SET_OVERRIDES or {
  "auto", "none", "mid1_2pc", "mid1_4pc", "mid2_2pc", "mid2_4pc", "mid3_2pc_ptr", "mid3_4pc_ptr",
}
local TIER_SET_LABELS = {
  "Auto", "None", "MID1 2pc", "MID1 4pc", "MID2 2pc", "MID2 4pc", "MID3 2pc (PTR)", "MID3 4pc (PTR)",
}

local COLOR_PRESETS = Config.COLOR_PRESETS or {
  "default", "deuteranopia", "protanopia", "tritanopia", "high_contrast",
}
local COLOR_PRESET_LABELS = {
  "Default", "Deuteranopia", "Protanopia", "Tritanopia", "High Contrast",
}

local EXECUTION_MODES = Config.EXECUTION_MODES or { "manual", "simulated", "live" }
local EXECUTION_MODE_LABELS = { "Manual (Advisory)", "Simulated (Offline)", "Live (Documented)" }

local EXECUTION_BACKENDS = Config.EXECUTION_BACKENDS or {
  "auto", "spell_queue", "izi_sdk", "core_input", "manual", "simulated",
}
local EXECUTION_BACKEND_LABELS = {
  "Auto", "SpellQueue", "IZI SDK", "Core Input", "Manual", "Simulated",
}

local VISUAL_PRESETS = Config.VISUAL_PRESETS or {
  "minimal", "mythic_plus", "raid", "mistweaver", "encounter", "developer", "custom",
}
local VISUAL_PRESET_LABELS = {
  "Minimal", "Mythic+", "Raid", "Mistweaver", "Encounter", "Developer", "Custom",
}

local function enum_to_index(list, value)
  for i = 1, #list do
    if list[i] == value then
      return i
    end
  end
  return 1
end

--- Supports both 1-based Sylvanas comboboxes (1..N) and 0-based fallback (0 -> first item).
local function index_to_enum(list, idx, fallback)
  if type(idx) ~= "number" or idx ~= idx then
    return fallback
  end
  if list[idx] ~= nil then
    return list[idx]
  end
  if idx == 0 then
    return list[1]
  end
  return fallback
end

local function eid(s)
  return "sheal_" .. s
end

local function safe_require(p)
  local loaded = (type(package) == "table" and type(package.loaded) == "table") and package.loaded or nil
  local prev = loaded and loaded[p] or nil
  local ok, mod = pcall(require, p)
  if ok then
    return mod
  end
  -- LuaJIT 2.1 / Lua 5.1 leaves a loading sentinel in package.loaded on error.
  if loaded and prev == nil and loaded[p] ~= nil then
    loaded[p] = nil
  end
  return nil
end

local function set_cb(el, v)
  if not el then
    return
  end
  local b = (v == true)
  pcall(function()
    if el.set then
      el:set(b)
    elseif el.set_state then
      el:set_state(b)
    end
  end)
end

--- Strict boolean getter (NO `ok and v or fallback` ternary trap!).
local function safe_get_cb(el)
  if not el then
    return nil
  end
  local ok, v = pcall(function()
    if el.get_state then
      local s = el:get_state()
      if type(s) == "boolean" then
        return s
      end
      return nil
    end
    if el.get then
      local s = el:get()
      if type(s) == "boolean" then
        return s
      end
      return nil
    end
    return nil
  end)
  if ok then
    return v
  end
  return nil
end

local function set_sl(el, v)
  if not el or type(v) ~= "number" or v ~= v then
    return
  end
  pcall(function()
    if el.set then
      el:set(math.floor(v + 0.5))
    end
  end)
end

local function safe_get_num(el)
  if not (el and el.get) then
    return nil
  end
  local ok, v = pcall(function()
    return el:get()
  end)
  if ok and type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
    return v
  end
  return nil
end

local function set_combo(el, idx)
  if not (el and el.set) or type(idx) ~= "number" then
    return
  end
  pcall(function()
    el:set(idx)
  end)
end

local function pct_to_unit(pct, lo, hi, fallback)
  if type(pct) ~= "number" or pct ~= pct then
    return fallback
  end
  local u = pct / 100
  if u < lo then return lo end
  if u > hi then return hi end
  return u
end

local function unit_to_pct(u, fallback)
  if type(u) ~= "number" or u ~= u then
    return fallback
  end
  return math.floor((u * 100) + 0.5)
end

local function create_menu_elements(cfg)
  if not (core and core.menu and cfg) then
    return nil
  end
  local m = core.menu
  local rt_cfg  = cfg.runtime or {}
  local draw    = cfg.drawing or {}
  local ui_cfg  = cfg.ui or {}
  local tel_cfg = cfg.telemetry or {}
  local ex_cfg  = cfg.execution or {}
  local mw      = (cfg.specs and cfg.specs.monk_mistweaver) or {}

  local function make_tree()
    if m.tree_node then return m.tree_node() end
    return nil
  end
  local function make_cb(val, id)
    if m.checkbox then return m.checkbox(val == true, id) end
    return nil
  end
  local function make_sl(lo, hi, val, id)
    if m.slider_int then return m.slider_int(lo, hi, math.floor(val + 0.5), id) end
    return nil
  end
  local function make_combo(idx, id)
    if m.combobox then return m.combobox(idx, id) end
    return nil
  end

  local s3_active = Config.is_season3_active(cfg)
  local season_idx = s3_active and 2 or 1

  return {
    native_tree = make_tree(),

    -- Core / Overview
    cb_enabled         = make_cb(rt_cfg.enabled ~= false, eid("enabled")),
    combo_ui_mode      = make_combo(enum_to_index(UI_MODES, ui_cfg.mode or "compact"), eid("ui_mode")),
    cb_ui_expanded     = make_cb(ui_cfg.mode == "expanded", eid("ui_expanded")),
    combo_profile_mode = make_combo(enum_to_index(PROFILE_MODES, cfg.profileMode or "auto"), eid("profile_mode")),
    cb_cp_profile_raid = make_cb(cfg.activeProfile == "raid", eid("cp_profile_raid")),
    combo_season_mode  = make_combo(season_idx, eid("season_mode")),
    cb_s3_experimental = make_cb(s3_active, eid("s3_experimental")),
    combo_tier_override= make_combo(enum_to_index(TIER_SET_MODES, mw.tierSetOverride or "auto"), eid("tier_override")),

    -- Execution Engine controls
    cb_exec_enabled    = make_cb(ex_cfg.enabled == true, eid("exec_enabled")),
    combo_exec_mode    = make_combo(enum_to_index(EXECUTION_MODES, ex_cfg.mode or "manual"), eid("exec_mode")),
    combo_exec_backend = make_combo(enum_to_index(EXECUTION_BACKENDS, ex_cfg.backend or "auto"), eid("exec_backend")),
    cb_exec_paused     = make_cb(ex_cfg.paused == true, eid("exec_paused")),
    cb_exec_preempt    = make_cb(ex_cfg.allowEmergencyPreempt ~= false, eid("exec_preempt")),
    cb_exec_cancel_ch  = make_cb(ex_cfg.cancelChannelOnEmergency ~= false, eid("exec_cancel_ch")),
    cb_exec_protect_cc = make_cb(ex_cfg.protectCelestialConduit ~= false, eid("exec_protect_cc")),

    -- UI display toggles
    cb_show_conf       = make_cb(ui_cfg.showConfidence ~= false, eid("show_conf")),
    cb_show_expl       = make_cb(ui_cfg.showExplanations ~= false, eid("show_expl")),
    cb_show_fw_stats   = make_cb(ui_cfg.showFistweavingStats ~= false, eid("show_fw_stats")),
    cb_show_api_diag   = make_cb(ui_cfg.showApiDiagnostics ~= false, eid("show_api_diag")),
    cb_show_perf       = make_cb(ui_cfg.showPerfMonitor ~= false, eid("show_perf")),
    sl_ui_scale_pct    = make_sl(85, 200, unit_to_pct(ui_cfg.scale, 100), eid("ui_scale_pct")),

    -- Drawing settings
    cb_draw_enabled      = make_cb(draw.enabled ~= false, eid("draw_enabled")),
    combo_draw_preset    = make_combo(enum_to_index(COLOR_PRESETS, draw.preset or "default"), eid("draw_preset")),
    combo_visual_preset  = make_combo(enum_to_index(VISUAL_PRESETS, draw.visualPreset or "custom"), eid("visual_preset")),
    sl_draw_opacity      = make_sl(0, 100, unit_to_pct(draw.opacity, 85), eid("draw_opacity")),
    sl_draw_scale        = make_sl(25, 250, unit_to_pct(draw.scale, 100), eid("draw_scale")),
    sl_draw_thickness    = make_sl(50, 400, unit_to_pct(draw.thickness, 150), eid("draw_thickness")),
    sl_draw_hz           = make_sl(5, 120, draw.updateFrequencyHz or 30, eid("draw_hz")),
    sl_draw_max_prims    = make_sl(16, 512, draw.maxPrimitivesPerFrame or 128, eid("draw_max_prims")),
    cb_draw_world        = make_cb(draw.showWorldMarkers ~= false, eid("draw_world")),
    cb_draw_screen       = make_cb(draw.showScreenMarkers ~= false, eid("draw_screen")),
    cb_draw_range        = make_cb(draw.showRangeIndicators ~= false, eid("draw_range")),
    cb_draw_melee        = make_cb(draw.showMeleeRange ~= false, eid("draw_melee")),
    cb_draw_timeline     = make_cb(draw.showTimeline ~= false, eid("draw_timeline")),
    cb_draw_cd_tl        = make_cb(draw.showCooldownTimeline == true, eid("draw_cd_tl")),
    cb_draw_mana_fc      = make_cb(draw.showManaForecast == true, eid("draw_mana_fc")),
    cb_draw_hp_fc        = make_cb(draw.showHealthForecast == true, eid("draw_hp_fc")),
    cb_draw_group        = make_cb(draw.showGroupPositions == true, eid("draw_group")),
    cb_draw_hot          = make_cb(draw.showHotCoverage ~= false, eid("draw_hot")),
    cb_draw_prot         = make_cb(draw.showProtectionIndicators ~= false, eid("draw_prot")),
    cb_draw_dispel       = make_cb(draw.showDispelMarkers ~= false, eid("draw_dispel")),
    cb_draw_ss           = make_cb(draw.showStackSpread ~= false, eid("draw_ss")),
    cb_draw_dev          = make_cb(draw.showDeveloperOverlay == true, eid("draw_dev")),
    cb_draw_exp          = make_cb(draw.showExperimental == true, eid("draw_exp")),
    cb_draw_low_conf     = make_cb(draw.showLowConfidence == true, eid("draw_low_conf")),

    -- Mistweaver settings
    cb_mw_apexless     = make_cb(mw.preferApexlessInMPlus ~= false, eid("mw_apexless")),
    cb_mw_vital_alert  = make_cb(mw.vitalExpenditureAlert ~= false, eid("mw_vital_alert")),
    sl_mw_rm_mplus     = make_sl(1, 5, mw.renewingMistTargetMPlus or 4, eid("mw_rm_mplus")),
    sl_mw_rm_raid      = make_sl(1, 40, mw.renewingMistTargetRaid or 8, eid("mw_rm_raid")),
    sl_mw_mt_thresh    = make_sl(1, 20, mw.manaTeaStackThreshold or 10, eid("mw_mt_thresh")),
    sl_mw_sheilun_th   = make_sl(1, 10, mw.sheilunCloudThreshold or 4, eid("mw_sheilun_th")),
    sl_mw_cocoon_pct   = make_sl(1, 100, mw.lifeCocoonEmergencyPct or 32, eid("mw_cocoon_pct")),
    cb_mw_detox        = make_cb(mw.detoxPriority ~= false, eid("mw_detox")),
    cb_mw_fistweave    = make_cb(mw.fistweavingEnabled ~= false, eid("mw_fistweave")),

    -- Telemetry toggle
    cb_tel_enabled     = make_cb(tel_cfg.enabled ~= false, eid("tel_enabled")),
  }
end

local function push_to_menu(runtime, els, sync_state, astro)
  if not (els and runtime and runtime.config) then
    return
  end
  local cfg     = runtime.config
  local rt_cfg  = cfg.runtime or {}
  local draw    = cfg.drawing or {}
  local ui_cfg  = cfg.ui or {}
  local tel_cfg = cfg.telemetry or {}
  local ex_cfg  = cfg.execution or {}
  local mw      = (cfg.specs and cfg.specs.monk_mistweaver) or {}

  set_cb(els.cb_enabled, rt_cfg.enabled ~= false)

  local ui_mode = (ui_cfg.mode == "expanded") and "expanded" or "compact"
  set_combo(els.combo_ui_mode, enum_to_index(UI_MODES, ui_mode))
  set_cb(els.cb_ui_expanded, ui_mode == "expanded")

  local pm = cfg.profileMode or "auto"
  local is_raid = (cfg.activeProfile == "raid")
  set_combo(els.combo_profile_mode, enum_to_index(PROFILE_MODES, pm))
  set_cb(els.cb_cp_profile_raid, is_raid)

  local s3_active = Config.is_season3_active(cfg)
  local season_mode = s3_active and "season3_ptr" or "season2_live"
  set_combo(els.combo_season_mode, enum_to_index(SEASON_MODES, season_mode))
  set_cb(els.cb_s3_experimental, s3_active)

  set_combo(els.combo_tier_override, enum_to_index(TIER_SET_MODES, mw.tierSetOverride or "auto"))

  set_cb(els.cb_exec_enabled, ex_cfg.enabled == true)
  set_combo(els.combo_exec_mode, enum_to_index(EXECUTION_MODES, ex_cfg.mode or "manual"))
  set_combo(els.combo_exec_backend, enum_to_index(EXECUTION_BACKENDS, ex_cfg.backend or "auto"))
  set_cb(els.cb_exec_paused, ex_cfg.paused == true)
  set_cb(els.cb_exec_preempt, ex_cfg.allowEmergencyPreempt ~= false)
  set_cb(els.cb_exec_cancel_ch, ex_cfg.cancelChannelOnEmergency ~= false)
  set_cb(els.cb_exec_protect_cc, ex_cfg.protectCelestialConduit ~= false)

  set_cb(els.cb_show_conf, ui_cfg.showConfidence ~= false)
  set_cb(els.cb_show_expl, ui_cfg.showExplanations ~= false)
  set_cb(els.cb_show_fw_stats, ui_cfg.showFistweavingStats ~= false)
  set_cb(els.cb_show_api_diag, ui_cfg.showApiDiagnostics ~= false)
  set_cb(els.cb_show_perf, ui_cfg.showPerfMonitor ~= false)
  set_sl(els.sl_ui_scale_pct, unit_to_pct(ui_cfg.scale, 100))

  if astro and type(astro.set_accessibility_scale) == "function" then
    pcall(astro.set_accessibility_scale, astro, ui_cfg.scale or 1.0)
  end

  set_cb(els.cb_draw_enabled, draw.enabled ~= false)
  set_combo(els.combo_draw_preset, enum_to_index(COLOR_PRESETS, draw.preset or "default"))
  set_combo(els.combo_visual_preset, enum_to_index(VISUAL_PRESETS, draw.visualPreset or "custom"))
  set_sl(els.sl_draw_opacity, unit_to_pct(draw.opacity, 85))
  set_sl(els.sl_draw_scale, unit_to_pct(draw.scale, 100))
  set_sl(els.sl_draw_thickness, unit_to_pct(draw.thickness, 150))
  set_sl(els.sl_draw_hz, draw.updateFrequencyHz or 30)
  set_sl(els.sl_draw_max_prims, draw.maxPrimitivesPerFrame or 128)
  set_cb(els.cb_draw_world, draw.showWorldMarkers ~= false)
  set_cb(els.cb_draw_screen, draw.showScreenMarkers ~= false)
  set_cb(els.cb_draw_range, draw.showRangeIndicators ~= false)
  set_cb(els.cb_draw_melee, draw.showMeleeRange ~= false)
  set_cb(els.cb_draw_timeline, draw.showTimeline ~= false)
  set_cb(els.cb_draw_cd_tl, draw.showCooldownTimeline == true)
  set_cb(els.cb_draw_mana_fc, draw.showManaForecast == true)
  set_cb(els.cb_draw_hp_fc, draw.showHealthForecast == true)
  set_cb(els.cb_draw_group, draw.showGroupPositions == true)
  set_cb(els.cb_draw_hot, draw.showHotCoverage ~= false)
  set_cb(els.cb_draw_prot, draw.showProtectionIndicators ~= false)
  set_cb(els.cb_draw_dispel, draw.showDispelMarkers ~= false)
  set_cb(els.cb_draw_ss, draw.showStackSpread ~= false)
  set_cb(els.cb_draw_dev, draw.showDeveloperOverlay == true)
  set_cb(els.cb_draw_exp, draw.showExperimental == true)
  set_cb(els.cb_draw_low_conf, draw.showLowConfidence == true)

  set_cb(els.cb_mw_apexless, mw.preferApexlessInMPlus ~= false)
  set_cb(els.cb_mw_vital_alert, mw.vitalExpenditureAlert ~= false)
  set_sl(els.sl_mw_rm_mplus, mw.renewingMistTargetMPlus or 4)
  set_sl(els.sl_mw_rm_raid, mw.renewingMistTargetRaid or 8)
  set_sl(els.sl_mw_mt_thresh, mw.manaTeaStackThreshold or 10)
  set_sl(els.sl_mw_sheilun_th, mw.sheilunCloudThreshold or 4)
  set_sl(els.sl_mw_cocoon_pct, mw.lifeCocoonEmergencyPct or 32)
  set_cb(els.cb_mw_detox, mw.detoxPriority ~= false)
  set_cb(els.cb_mw_fistweave, mw.fistweavingEnabled ~= false)

  set_cb(els.cb_tel_enabled, tel_cfg.enabled ~= false)

  if sync_state then
    sync_state.prev_season_mode = season_mode
    sync_state.prev_s3_exp = s3_active
    sync_state.prev_ui_mode = ui_mode
    sync_state.prev_ui_expanded = (ui_mode == "expanded")
    sync_state.prev_profile_mode = pm
    sync_state.prev_cp_raid = is_raid
  end
end

local function apply_profile_safe(runtime, cfg, target_profile)
  if type(runtime.apply_profile) == "function" then
    local ok_call, ok_res = pcall(runtime.apply_profile, runtime, target_profile)
    if ok_call and ok_res == true then
      return true
    end
  end
  local ok_cfg = Config.apply_profile(cfg, target_profile)
  return ok_cfg == true
end

local function sync_from_menu(runtime, els, sync_state, astro)
  if not (els and runtime and runtime.config) then
    return false
  end
  local cfg     = runtime.config
  local rt_cfg  = cfg.runtime
  local draw    = cfg.drawing
  local ui_cfg  = cfg.ui
  local tel_cfg = cfg.telemetry
  local ex_cfg  = cfg.execution
  local mw      = cfg.specs and cfg.specs.monk_mistweaver
  local changed = false

  local function pull_cb(el, tbl, key)
    if not tbl then
      return
    end
    local v = safe_get_cb(el)
    if v ~= nil and tbl[key] ~= v then
      tbl[key] = v
      changed = true
    end
  end

  local function pull_sl(el, tbl, key, lo, hi)
    if not tbl then
      return
    end
    local v = safe_get_num(el)
    if v ~= nil then
      local n = math.floor(v + 0.5)
      if lo ~= nil and n < lo then n = lo end
      if hi ~= nil and n > hi then n = hi end
      if tbl[key] ~= n then
        tbl[key] = n
        changed = true
      end
    end
  end

  pull_cb(els.cb_enabled, rt_cfg, "enabled")

  -- Reconcile UI mode combobox <-> Control Panel expanded toggle cleanly (no oscillation)
  if ui_cfg then
    local combo_mode = nil
    local raw_ui_idx = safe_get_num(els.combo_ui_mode)
    if raw_ui_idx ~= nil then
      combo_mode = index_to_enum(UI_MODES, raw_ui_idx, ui_cfg.mode or "compact")
    end
    local cb_exp = safe_get_cb(els.cb_ui_expanded)
    local prev_mode = nil
    local prev_exp = nil
    if sync_state then
      prev_mode = sync_state.prev_ui_mode
      prev_exp = sync_state.prev_ui_expanded
    end
    local resolved_mode = ui_cfg.mode or "compact"

    if cb_exp ~= nil and prev_exp ~= nil and cb_exp ~= prev_exp then
      resolved_mode = cb_exp and "expanded" or "compact"
      set_combo(els.combo_ui_mode, enum_to_index(UI_MODES, resolved_mode))
      combo_mode = resolved_mode
    elseif combo_mode ~= nil and prev_mode ~= nil and combo_mode ~= prev_mode then
      resolved_mode = combo_mode
      set_cb(els.cb_ui_expanded, resolved_mode == "expanded")
      cb_exp = (resolved_mode == "expanded")
    elseif combo_mode ~= nil then
      resolved_mode = combo_mode
    elseif cb_exp ~= nil then
      resolved_mode = cb_exp and "expanded" or "compact"
    end
    if ui_cfg.mode ~= resolved_mode then
      ui_cfg.mode = resolved_mode
      changed = true
    end
    if sync_state then
      sync_state.prev_ui_mode = resolved_mode
      sync_state.prev_ui_expanded = (resolved_mode == "expanded")
    end

    pull_cb(els.cb_show_conf, ui_cfg, "showConfidence")
    pull_cb(els.cb_show_expl, ui_cfg, "showExplanations")
    pull_cb(els.cb_show_fw_stats, ui_cfg, "showFistweavingStats")
    pull_cb(els.cb_show_api_diag, ui_cfg, "showApiDiagnostics")
    pull_cb(els.cb_show_perf, ui_cfg, "showPerfMonitor")

    local sc_pct = safe_get_num(els.sl_ui_scale_pct)
    if sc_pct ~= nil then
      local sc = pct_to_unit(sc_pct, 0.85, 2.0, ui_cfg.scale or 1.0)
      if ui_cfg.scale ~= sc then
        ui_cfg.scale = sc
        changed = true
        if astro and type(astro.set_accessibility_scale) == "function" then
          pcall(astro.set_accessibility_scale, astro, sc)
        end
      end
    end
  end

  -- Reconcile Profile Mode combobox <-> Control Panel M+/Raid quick toggle
  do
    local raw_pm_idx = safe_get_num(els.combo_profile_mode)
    local combo_pm = nil
    if raw_pm_idx ~= nil then
      combo_pm = index_to_enum(PROFILE_MODES, raw_pm_idx, cfg.profileMode or "auto")
    end
    local cb_raid = safe_get_cb(els.cb_cp_profile_raid)
    local prev_pm = nil
    local prev_raid = nil
    if sync_state then
      prev_pm = sync_state.prev_profile_mode
      prev_raid = sync_state.prev_cp_raid
    end

    if cb_raid ~= nil and prev_raid ~= nil and cb_raid ~= prev_raid then
      local target = cb_raid and "raid" or "mythic_plus"
      if apply_profile_safe(runtime, cfg, target) then
        if cfg.profileMode ~= target then
          cfg.profileMode = target
        end
        set_combo(els.combo_profile_mode, enum_to_index(PROFILE_MODES, target))
        combo_pm = target
        changed = true
      end
    elseif combo_pm ~= nil and prev_pm ~= nil and combo_pm ~= prev_pm then
      if cfg.profileMode ~= combo_pm then
        cfg.profileMode = combo_pm
        changed = true
      end
      if combo_pm == "mythic_plus" or combo_pm == "raid" then
        apply_profile_safe(runtime, cfg, combo_pm)
        set_cb(els.cb_cp_profile_raid, combo_pm == "raid")
        cb_raid = (combo_pm == "raid")
      end
    elseif combo_pm ~= nil and cfg.profileMode ~= combo_pm then
      cfg.profileMode = combo_pm
      if combo_pm == "mythic_plus" or combo_pm == "raid" then
        apply_profile_safe(runtime, cfg, combo_pm)
        set_cb(els.cb_cp_profile_raid, combo_pm == "raid")
        cb_raid = (combo_pm == "raid")
      end
      changed = true
    end
    if sync_state then
      sync_state.prev_profile_mode = cfg.profileMode or "auto"
      sync_state.prev_cp_raid = (cfg.activeProfile == "raid")
    end
  end

  -- Reconcile Season Mode combobox <-> season3Experimental checkbox strictly
  do
    local raw_s_idx = safe_get_num(els.combo_season_mode)
    local combo_season = nil
    if raw_s_idx ~= nil then
      combo_season = index_to_enum(SEASON_MODES, raw_s_idx, cfg.seasonMode or "season2_live")
    end
    local cb_s3 = safe_get_cb(els.cb_s3_experimental)
    local prev_season = nil
    local prev_s3 = nil
    if sync_state then
      prev_season = sync_state.prev_season_mode
      prev_s3 = sync_state.prev_s3_exp
    end

    local next_season = cfg.seasonMode or "season2_live"
    local next_s3 = (cfg.season3Experimental == true)

    if cb_s3 ~= nil and prev_s3 ~= nil and cb_s3 ~= prev_s3 then
      next_s3 = cb_s3
      next_season = cb_s3 and "season3_ptr" or "season2_live"
      set_combo(els.combo_season_mode, enum_to_index(SEASON_MODES, next_season))
    elseif combo_season ~= nil and prev_season ~= nil and combo_season ~= prev_season then
      next_season = combo_season
      next_s3 = (combo_season == "season3_ptr")
      set_cb(els.cb_s3_experimental, next_s3)
    elseif combo_season ~= nil then
      next_season = combo_season
      next_s3 = (combo_season == "season3_ptr")
      if cb_s3 ~= nil and cb_s3 ~= next_s3 then
        set_cb(els.cb_s3_experimental, next_s3)
      end
    elseif cb_s3 ~= nil then
      next_s3 = cb_s3
      next_season = cb_s3 and "season3_ptr" or "season2_live"
    end

    if cfg.seasonMode ~= next_season then
      cfg.seasonMode = next_season
      changed = true
    end
    if cfg.season3Experimental ~= next_s3 then
      cfg.season3Experimental = next_s3
      changed = true
    end
    if sync_state then
      sync_state.prev_season_mode = next_season
      sync_state.prev_s3_exp = next_s3
    end
  end

  -- Drawing settings
  if draw then
    pull_cb(els.cb_draw_enabled, draw, "enabled")
    local raw_preset = safe_get_num(els.combo_draw_preset)
    if raw_preset ~= nil then
      local pname = index_to_enum(COLOR_PRESETS, raw_preset, draw.preset or "default")
      if draw.preset ~= pname then
        draw.preset = pname
        changed = true
      end
    end
    local raw_vp = safe_get_num(els.combo_visual_preset)
    if raw_vp ~= nil then
      local vp = index_to_enum(VISUAL_PRESETS, raw_vp, draw.visualPreset or "custom")
      if draw.visualPreset ~= vp then
        draw.visualPreset = vp
        changed = true
      end
    end
    local op_pct = safe_get_num(els.sl_draw_opacity)
    if op_pct ~= nil then
      local op = pct_to_unit(op_pct, 0.0, 1.0, draw.opacity or 0.85)
      if draw.opacity ~= op then
        draw.opacity = op
        changed = true
      end
    end
    local ds_pct = safe_get_num(els.sl_draw_scale)
    if ds_pct ~= nil then
      local ds = pct_to_unit(ds_pct, 0.25, 4.0, draw.scale or 1.0)
      if draw.scale ~= ds then
        draw.scale = ds
        changed = true
      end
    end
    local th_pct = safe_get_num(els.sl_draw_thickness)
    if th_pct ~= nil then
      local th = pct_to_unit(th_pct, 0.5, 4.0, draw.thickness or 1.5)
      if draw.thickness ~= th then
        draw.thickness = th
        changed = true
      end
    end
    pull_sl(els.sl_draw_hz, draw, "updateFrequencyHz", 5, 120)
    pull_sl(els.sl_draw_max_prims, draw, "maxPrimitivesPerFrame", 0, 4096)
    pull_cb(els.cb_draw_world, draw, "showWorldMarkers")
    pull_cb(els.cb_draw_screen, draw, "showScreenMarkers")
    pull_cb(els.cb_draw_range, draw, "showRangeIndicators")
    pull_cb(els.cb_draw_melee, draw, "showMeleeRange")
    pull_cb(els.cb_draw_timeline, draw, "showTimeline")
    pull_cb(els.cb_draw_cd_tl, draw, "showCooldownTimeline")
    pull_cb(els.cb_draw_mana_fc, draw, "showManaForecast")
    pull_cb(els.cb_draw_hp_fc, draw, "showHealthForecast")
    pull_cb(els.cb_draw_group, draw, "showGroupPositions")
    pull_cb(els.cb_draw_hot, draw, "showHotCoverage")
    pull_cb(els.cb_draw_prot, draw, "showProtectionIndicators")
    pull_cb(els.cb_draw_dispel, draw, "showDispelMarkers")
    pull_cb(els.cb_draw_ss, draw, "showStackSpread")
    pull_cb(els.cb_draw_dev, draw, "showDeveloperOverlay")
    pull_cb(els.cb_draw_exp, draw, "showExperimental")
    pull_cb(els.cb_draw_low_conf, draw, "showLowConfidence")
  end

  -- Execution settings (mirror pause/resume into execution_engine)
  if ex_cfg then
    pull_cb(els.cb_exec_enabled, ex_cfg, "enabled")
    local raw_emode = safe_get_num(els.combo_exec_mode)
    if raw_emode ~= nil then
      local em = index_to_enum(EXECUTION_MODES, raw_emode, ex_cfg.mode or "manual")
      if ex_cfg.mode ~= em then
        ex_cfg.mode = em
        changed = true
      end
    end
    local raw_eback = safe_get_num(els.combo_exec_backend)
    if raw_eback ~= nil then
      local eb = index_to_enum(EXECUTION_BACKENDS, raw_eback, ex_cfg.backend or "auto")
      if ex_cfg.backend ~= eb then
        ex_cfg.backend = eb
        changed = true
      end
    end
    local prev_paused = (ex_cfg.paused == true)
    pull_cb(els.cb_exec_paused, ex_cfg, "paused")
    if (ex_cfg.paused == true) ~= prev_paused and runtime.execution_engine then
      if ex_cfg.paused == true and type(runtime.execution_engine.pause) == "function" then
        pcall(runtime.execution_engine.pause, runtime.execution_engine, "ui_toggle")
      elseif ex_cfg.paused ~= true and type(runtime.execution_engine.resume) == "function" then
        pcall(runtime.execution_engine.resume, runtime.execution_engine)
      end
    end
    pull_cb(els.cb_exec_preempt, ex_cfg, "allowEmergencyPreempt")
    pull_cb(els.cb_exec_cancel_ch, ex_cfg, "cancelChannelOnEmergency")
    pull_cb(els.cb_exec_protect_cc, ex_cfg, "protectCelestialConduit")
  end

  -- Mistweaver settings
  if mw then
    local raw_tier = safe_get_num(els.combo_tier_override)
    if raw_tier ~= nil then
      local tier = index_to_enum(TIER_SET_MODES, raw_tier, mw.tierSetOverride or "auto")
      if mw.tierSetOverride ~= tier then
        mw.tierSetOverride = tier
        changed = true
      end
    end
    pull_cb(els.cb_mw_apexless, mw, "preferApexlessInMPlus")
    pull_cb(els.cb_mw_vital_alert, mw, "vitalExpenditureAlert")
    pull_sl(els.sl_mw_rm_mplus, mw, "renewingMistTargetMPlus", 1, 5)
    pull_sl(els.sl_mw_rm_raid, mw, "renewingMistTargetRaid", 1, 40)
    pull_sl(els.sl_mw_mt_thresh, mw, "manaTeaStackThreshold", 1, 20)
    pull_sl(els.sl_mw_sheilun_th, mw, "sheilunCloudThreshold", 1, 10)
    pull_sl(els.sl_mw_cocoon_pct, mw, "lifeCocoonEmergencyPct", 1, 100)
    pull_cb(els.cb_mw_detox, mw, "detoxPriority")
    pull_cb(els.cb_mw_fistweave, mw, "fistweavingEnabled")
  end

  -- Telemetry toggle
  pull_cb(els.cb_tel_enabled, tel_cfg, "enabled")

  if changed and runtime.persistence and type(runtime.persistence.mark_dirty) == "function" then
    pcall(runtime.persistence.mark_dirty, runtime.persistence)
  end
  return changed
end

function M.install(runtime)
  if type(runtime) ~= "table" or type(runtime.config) ~= "table" then
    return {
      push_to_menu = function() end,
      sync = function() return false end,
      sync_from_menu = function() return false end,
      elements = nil,
      window = nil,
    }
  end

  local els = create_menu_elements(runtime.config)
  local cfg = runtime.config
  local init_s3 = Config.is_season3_active(cfg)
  local init_mode = (cfg.ui and cfg.ui.mode == "expanded") and "expanded" or "compact"
  local sync_state = {
    prev_season_mode = init_s3 and "season3_ptr" or "season2_live",
    prev_s3_exp = init_s3,
    prev_ui_mode = init_mode,
    prev_ui_expanded = (init_mode == "expanded"),
    prev_profile_mode = cfg.profileMode or "auto",
    prev_cp_raid = (cfg.activeProfile == "raid"),
  }
  local astro = nil

  local function do_push()
    push_to_menu(runtime, els, sync_state, astro)
  end

  local function do_sync()
    return sync_from_menu(runtime, els, sync_state, astro)
  end

  local RotationUI = nil
  if core and core.menu and core.menu.window then
    RotationUI = safe_require("astro_custom_ui/rotation_settings_ui")
  end

  if RotationUI and type(RotationUI.new) == "function" and core and core.menu and core.menu.window then
    astro = RotationUI.new({
      id = "sylvanas_healing_suite",
      title = "Sylvanas Healing Suite — Mistweaver",
      default_x = 120,
      default_y = 80,
      default_w = 720,
      default_h = 720,
      theme = "hunter",
      accessibility_scale = (cfg.ui and cfg.ui.scale) or 1.0,
    })

    if els and astro and type(astro.add_tab) == "function" then
      -- Tab 1: Overview (Panel 1)
      astro:add_tab({ id = "overview", label = "Overview" }, function(t)
        t:combo_list({
          label = "Mode & Season Selection",
          elements = {
            { element = els.combo_ui_mode,      label = "Display Mode",  options = UI_MODE_LABELS },
            { element = els.combo_profile_mode, label = "Profile Mode",  options = PROFILE_MODE_LABELS },
            { element = els.combo_season_mode,  label = "Season Mode",   options = SEASON_MODE_LABELS },
          },
        })
        t:checkbox_grid({
          label = "Suite & Overview Toggles",
          columns = 2,
          elements = {
            { element = els.cb_enabled,         label = "Enable Suite Analysis" },
            { element = els.cb_s3_experimental, label = "Season 3 Experimental (PTR)" },
            { element = els.cb_show_conf,       label = "Show Confidence & Uncertainty" },
            { element = els.cb_show_expl,       label = "Show Explanations" },
          },
        })
        t:combo_list({
          label = "Healing Execution Engine",
          elements = {
            { element = els.combo_exec_mode,    label = "Execution Mode",    options = EXECUTION_MODE_LABELS },
            { element = els.combo_exec_backend, label = "Execution Backend", options = EXECUTION_BACKEND_LABELS },
          },
        })
        t:checkbox_grid({
          label = "Execution Safety Controls",
          columns = 2,
          elements = {
            { element = els.cb_exec_enabled,    label = "Enable Execution Engine" },
            { element = els.cb_exec_paused,     label = "Pause Execution" },
            { element = els.cb_exec_preempt,    label = "Emergency Preempt" },
            { element = els.cb_exec_cancel_ch,  label = "Cancel Channel on Emergency" },
            { element = els.cb_exec_protect_cc, label = "Protect Celestial Conduit" },
          },
        })
        t:custom_panel({
          render = function(rot, y0)
            return Panels.render_healing_overview(rot, y0, runtime)
          end,
        })
      end)

      -- Tab 2: Raid / M+ (Panels 2, 3, 7, 8)
      astro:add_tab({ id = "group", label = "Raid/M+" }, function(t)
        t:checkbox_grid({
          label = "Mistweaver Group & Combat Options",
          columns = 2,
          elements = {
            { element = els.cb_mw_apexless,   label = "Prefer Apexless in M+" },
            { element = els.cb_mw_detox,      label = "Detox Priority" },
            { element = els.cb_mw_fistweave,  label = "Fistweaving Enabled" },
            { element = els.cb_show_fw_stats, label = "Show Fistweaving Stats" },
          },
        })
        t:slider_list({
          label = "Renewing Mist & Emergency Thresholds",
          elements = {
            { element = els.sl_mw_rm_mplus,   label = "RM Target (M+)" },
            { element = els.sl_mw_rm_raid,    label = "RM Target (Raid)" },
            { element = els.sl_mw_cocoon_pct, label = "Life Cocoon Emergency", suffix = "%" },
          },
        })
        t:custom_panel({
          render = function(rot, y0)
            local y = Panels.render_group_health(rot, y0, runtime)
            y = Panels.render_hot_coverage(rot, y, runtime)
            y = Panels.render_healing_efficiency(rot, y, runtime)
            y = Panels.render_fistweaving_stats(rot, y, runtime)
            return y
          end,
        })
      end)

      -- Tab 3: Mana & CDs (Panels 4, 5)
      astro:add_tab({ id = "mana_cds", label = "Mana & CDs" }, function(t)
        t:checkbox_grid({
          label = "Mana Alerts",
          columns = 2,
          elements = {
            { element = els.cb_mw_vital_alert, label = "Vital Expenditure Alert" },
          },
        })
        t:slider_list({
          label = "Tea & Sheilun Thresholds",
          elements = {
            { element = els.sl_mw_mt_thresh,  label = "Mana Tea Stack Threshold" },
            { element = els.sl_mw_sheilun_th, label = "Sheilun Cloud Threshold" },
          },
        })
        t:custom_panel({
          render = function(rot, y0)
            local y = Panels.render_mana_forecast(rot, y0, runtime)
            y = Panels.render_cooldown_timeline(rot, y, runtime)
            return y
          end,
        })
      end)

      -- Tab 4: Encounter (Panel 6)
      astro:add_tab({ id = "encounter", label = "Encounter" }, function(t)
        t:combo_list({
          label = "Tier Set Override",
          elements = {
            { element = els.combo_tier_override, label = "Tier Set Override", options = TIER_SET_LABELS },
          },
        })
        t:custom_panel({
          render = function(rot, y0)
            return Panels.render_encounter_info(rot, y0, runtime)
          end,
        })
      end)

      -- Tab 5: Drawing (Panel 13)
      astro:add_tab({ id = "drawing", label = "Drawing" }, function(t)
        t:combo_list({
          label = "Visualization & Colorblind Presets",
          elements = {
            { element = els.combo_visual_preset, label = "Visual Preset", options = VISUAL_PRESET_LABELS },
            { element = els.combo_draw_preset,   label = "Color Preset",  options = COLOR_PRESET_LABELS },
          },
        })
        t:slider_list({
          label = "Overlay Appearance & Frame Budget",
          elements = {
            { element = els.sl_draw_opacity,   label = "Overlay Opacity", suffix = "%" },
            { element = els.sl_draw_scale,     label = "Overlay Scale", suffix = "%" },
            { element = els.sl_draw_thickness, label = "Line Thickness (x100)", suffix = "%" },
            { element = els.sl_draw_hz,        label = "Update Frequency", suffix = "Hz" },
            { element = els.sl_draw_max_prims, label = "Max Primitives / Frame" },
            { element = els.sl_ui_scale_pct,   label = "Window UI Scale", suffix = "%" },
          },
        })
        t:checkbox_grid({
          label = "Drawing Layers",
          columns = 2,
          elements = {
            { element = els.cb_draw_enabled,  label = "Enable Drawing" },
            { element = els.cb_draw_world,    label = "World Markers" },
            { element = els.cb_draw_screen,   label = "Screen Markers" },
            { element = els.cb_draw_range,    label = "Healing Range Ring" },
            { element = els.cb_draw_melee,    label = "Melee Range Ring" },
            { element = els.cb_draw_timeline, label = "30s Damage Timeline" },
            { element = els.cb_draw_cd_tl,    label = "CD Plan Timeline" },
            { element = els.cb_draw_mana_fc,  label = "Mana Forecast Bar" },
            { element = els.cb_draw_hp_fc,    label = "Group HP Forecast Bar" },
            { element = els.cb_draw_group,    label = "Group Positions" },
            { element = els.cb_draw_hot,      label = "HoT Coverage Rings" },
            { element = els.cb_draw_prot,     label = "Protection Indicators" },
            { element = els.cb_draw_dispel,   label = "Dispel Markers" },
            { element = els.cb_draw_ss,       label = "Stack / Spread Alerts" },
            { element = els.cb_draw_dev,      label = "Developer Diagnostics" },
            { element = els.cb_draw_exp,      label = "Show Experimental (PTR)" },
            { element = els.cb_draw_low_conf, label = "Show Low Confidence" },
          },
        })
        t:custom_panel({
          render = function(rot, y0)
            return Panels.render_drawing_summary(rot, y0, runtime)
          end,
        })
      end)

      -- Tab 6: Profiles (Panels 12, 11)
      astro:add_tab({ id = "profiles", label = "Profiles" }, function(t)
        t:checkbox_grid({
          label = "Telemetry & Replay",
          columns = 2,
          elements = {
            { element = els.cb_tel_enabled, label = "Enable Telemetry & Replay" },
          },
        })
        t:custom_panel({
          render = function(rot, y0)
            local y = Panels.render_profiles(rot, y0, runtime, do_push)
            y = Panels.render_telemetry_replay(rot, y, runtime)
            return y
          end,
        })
      end)

      -- Tab 7: Diagnostics (Panels 9, 10)
      astro:add_tab({ id = "diagnostics", label = "Diagnostics" }, function(t)
        t:checkbox_grid({
          label = "Diagnostics Display",
          columns = 2,
          elements = {
            { element = els.cb_show_api_diag, label = "Show API Diagnostics" },
            { element = els.cb_show_perf,     label = "Show Perf Monitor" },
          },
        })
        t:custom_panel({
          render = function(rot, y0)
            local y = Panels.render_api_diagnostics(rot, y0, runtime)
            y = Panels.render_performance_monitor(rot, y, runtime)
            return y
          end,
        })
      end)
    end
  end

  if core and core.register_on_render_menu_callback and els and els.native_tree then
    pcall(function()
      core.register_on_render_menu_callback(function()
        pcall(function()
          if astro then astro:on_menu_render() end
          els.native_tree:render("Sylvanas Healing Suite", function()
            if els.cb_enabled then els.cb_enabled:render("Enable Analysis") end
            if els.cb_exec_paused then els.cb_exec_paused:render("Pause Execution") end
            if els.cb_draw_enabled then els.cb_draw_enabled:render("Enable Drawing") end
            if els.cb_ui_expanded then els.cb_ui_expanded:render("Expanded View") end
            if els.cb_s3_experimental then els.cb_s3_experimental:render("Season 3 PTR Mode") end
            if astro and astro.menu and astro.menu.enable then
              astro.menu.enable:render("Show Settings Window")
            end
          end)
        end)
      end)
    end)
  end

  if core and core.register_on_render_callback then
    pcall(function()
      core.register_on_render_callback(function()
        pcall(function()
          if astro then astro:on_render() end
        end)
      end)
    end)
  end

  ControlPanel.install(runtime, els)

  return {
    push_to_menu = do_push,
    sync = do_sync,
    sync_from_menu = do_sync,
    elements = els,
    window = astro,
  }
end

return M
