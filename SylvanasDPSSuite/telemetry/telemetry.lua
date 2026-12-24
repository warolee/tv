--[[ SylvanasDPSSuite — telemetry/telemetry.lua
     Structured Telemetry & Combat Analysis:
       - Bounded ring buffers for snapshots, recommendations, player casts, errors
       - Tracks spec-provided aura uptimes, resource overcapping, missed opportunities,
         encounter overrides, and microsecond evaluation latency (avg/p95/max)
       - Exports RFC 8259 JSON, RFC 4180 CSV, and self-contained HTML combat audit reports. ]]

local Util   = require("core/util")
local Config = require("core/config")

local M = {}

local function html_escape(s)
  return tostring(s or "")
    :gsub("&", "&amp;")
    :gsub("<", "&lt;")
    :gsub(">", "&gt;")
    :gsub('"', "&quot;")
    :gsub("'", "&#39;")
end

local function format_aura_label(key)
  local s = tostring(key or ""):gsub("_+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if s == "" then
    return "Aura"
  end
  return (s:gsub("(%a)([%w']*)", function(first, rest)
    return first:upper() .. rest
  end))
end

local function is_enabled(self)
  if self.enabled == false then
    return false
  end
  if not (self._cfg and self._cfg.telemetry) then
    return false
  end
  return self._cfg.telemetry.enabled ~= false
end

function M.new(cfg)
  local tc = (cfg and cfg.telemetry) or {}
  local tm = {
    _cfg = cfg,
    enabled = nil,
    _snapshots = Util.new_ring_buffer(tc.maxSnapshots or 600),
    _decisions = Util.new_ring_buffer(tc.maxDecisionLog or 300),
    _casts     = Util.new_ring_buffer(300),
    _errors    = Util.new_ring_buffer(100),
    _latencies = Util.new_ring_buffer((cfg and cfg.diagnostics and cfg.diagnostics.benchmarkWindow) or 120),
    _metrics = {
      ticks = 0,
      in_combat_ticks = 0,
      aura_up_ticks = {},
      envenom_up_ticks = 0,
      garrote_up_ticks = 0,
      rupture_up_ticks = 0,
      energy_overcap_events = 0,
      cp_overcap_events = 0,
      encounter_override_ticks = 0,
      missed_opportunities = 0,
      last_energy = nil,
      last_cp = nil,
      last_rec_spell = 0,
      last_rec_at = 0,
    },
  }

  function tm:reset()
    self._snapshots:clear()
    self._decisions:clear()
    self._casts:clear()
    self._errors:clear()
    self._latencies:clear()
    self._metrics = {
      ticks = 0,
      in_combat_ticks = 0,
      aura_up_ticks = {},
      envenom_up_ticks = 0,
      garrote_up_ticks = 0,
      rupture_up_ticks = 0,
      energy_overcap_events = 0,
      cp_overcap_events = 0,
      encounter_override_ticks = 0,
      missed_opportunities = 0,
      last_energy = nil,
      last_cp = nil,
      last_rec_spell = 0,
      last_rec_at = 0,
    }
  end

  function tm:record_error(label, err, now)
    self._errors:push({
      t = now or 0,
      label = tostring(label),
      error = tostring(err),
    })
  end

  function tm:record_player_cast(spell_id, spell_name, now, in_combat)
    if not is_enabled(self) then
      return
    end
    local m = self._metrics
    now = now or 0
    local dt = now - (m.last_rec_at or 0)
    local valid_window = (m.last_rec_at or 0) > 0 and dt >= 0
    local matched = valid_window and (m.last_rec_spell == spell_id) and (dt <= 2.0)
    if in_combat ~= false and valid_window and m.last_rec_spell > 0 and not matched and dt <= 1.5 then
      m.missed_opportunities = m.missed_opportunities + 1
    end
    self._casts:push({
      t = now,
      spell_id = spell_id or 0,
      spell_name = spell_name or tostring(spell_id or 0),
      matched_recommendation = matched,
    })
  end

  function tm:record_tick(snap, rec, ctx)
    if not is_enabled(self) then
      return
    end
    local m = self._metrics
    m.ticks = m.ticks + 1

    if rec and type(rec.eval_time_us) == "number" then
      self._latencies:push(rec.eval_time_us)
    end

    if snap and snap.in_combat then
      m.in_combat_ticks = m.in_combat_ticks + 1
      local p = snap.player
      if p.energy >= p.max_energy and m.last_energy and m.last_energy >= p.max_energy then
        m.energy_overcap_events = m.energy_overcap_events + 1
      end
      if p.cp >= p.max_cp and m.last_cp and m.last_cp >= p.max_cp and rec and rec.category == "builder" then
        m.cp_overcap_events = m.cp_overcap_events + 1
      end
      m.last_energy = p.energy
      m.last_cp = p.cp

      if ctx and ctx.combat_state and ctx.telemetry_auras then
        local cs = ctx.combat_state
        local ta = ctx.telemetry_auras
        if type(ta.player_buffs) == "table" then
          for name, ids in pairs(ta.player_buffs) do
            if cs:has_buff(snap, ids) then
              m.aura_up_ticks[name] = (m.aura_up_ticks[name] or 0) + 1
            end
          end
        end
        local primary = ctx.targets and ctx.targets.primary
        if primary and type(ta.target_debuffs) == "table" then
          for name, ids in pairs(ta.target_debuffs) do
            if cs:has_debuff(primary.debuffs, ids) then
              m.aura_up_ticks[name] = (m.aura_up_ticks[name] or 0) + 1
            end
          end
        end
        m.envenom_up_ticks = m.aura_up_ticks.envenom or 0
        m.garrote_up_ticks = m.aura_up_ticks.garrote or 0
        m.rupture_up_ticks = m.aura_up_ticks.rupture or 0
      end
    elseif snap and not snap.in_combat then
      -- Reset inter-pull resource state so a new pull never inherits stale overcap ticks
      m.last_energy = nil
      m.last_cp = nil
    end

    if rec and rec.encounter_overrides and #rec.encounter_overrides > 0 then
      m.encounter_override_ticks = m.encounter_override_ticks + 1
    end

    if rec then
      m.last_rec_spell = rec.spell_id or 0
      m.last_rec_at = snap and snap.now or 0
    end

    if snap and rec then
      self._snapshots:push({
        t = Util.round(snap.now, 3),
        in_combat = snap.in_combat,
        energy = snap.player.energy,
        cp = snap.player.cp,
        hp_pct = Util.round(snap.player.hp_pct, 1),
        action = rec.action_id,
        spell_id = rec.spell_id or 0,
        reason_code = rec.reason_code,
        eval_us = Util.round(rec.eval_time_us or 0, 1),
      })

      local prev = self._decisions:latest()
      if not prev or prev.action_id ~= rec.action_id or prev.reason_code ~= rec.reason_code
          or (snap.now - prev.t) >= 1.0 or snap.now < prev.t then
        self._decisions:push({
          t = Util.round(snap.now, 3),
          action_id = rec.action_id,
          spell_id = rec.spell_id or 0,
          spell_name = rec.spell_name,
          category = rec.category,
          reason_code = rec.reason_code,
          reason = rec.reason,
          rejected_count = rec.alternatives_rejected and #rec.alternatives_rejected or 0,
          override_count = rec.encounter_overrides and #rec.encounter_overrides or 0,
        })
      end
    end
  end

  function tm:summary()
    local m = self._metrics
    local lats = self._latencies:to_array()
    table.sort(lats)
    local sum = 0
    for i = 1, #lats do sum = sum + lats[i] end
    local avg_us = (#lats > 0) and (sum / #lats) or 0
    local p95_us = (#lats > 0) and lats[math.max(1, math.ceil(#lats * 0.95))] or 0
    local max_us = (#lats > 0) and lats[#lats] or 0
    local cticks = math.max(1, m.in_combat_ticks)

    local aura_uptimes = {}
    for k, v in pairs(m.aura_up_ticks) do
      aura_uptimes[k] = Util.round((v / cticks) * 100, 1)
    end

    return {
      ticks = m.ticks,
      in_combat_ticks = m.in_combat_ticks,
      aura_uptimes_pct = aura_uptimes,
      envenom_uptime_pct = Util.round((m.envenom_up_ticks / cticks) * 100, 1),
      garrote_uptime_pct = Util.round((m.garrote_up_ticks / cticks) * 100, 1),
      rupture_uptime_pct = Util.round((m.rupture_up_ticks / cticks) * 100, 1),
      energy_overcap_events = m.energy_overcap_events,
      cp_overcap_events = m.cp_overcap_events,
      encounter_override_ticks = m.encounter_override_ticks,
      missed_opportunities = m.missed_opportunities,
      avg_eval_us = Util.round(avg_us, 1),
      p95_eval_us = Util.round(p95_us, 1),
      max_eval_us = Util.round(max_us, 1),
      errors = self._errors:count(),
    }
  end

  --- Pure, zero-side-effect diagnostic summary of ring-buffer fills/capacities,
  --- active errors, overcap metrics, and evaluation latency statistics.
  function tm:diagnostic_summary()
    local s = self:summary()
    return {
      enabled = is_enabled(self),
      buffers = {
        snapshots = { count = self._snapshots:count(), capacity = self._snapshots._cap or 0 },
        recommendations = { count = self._decisions:count(), capacity = self._decisions._cap or 0 },
        decisions = { count = self._decisions:count(), capacity = self._decisions._cap or 0 },
        events = { count = self._casts:count(), capacity = self._casts._cap or 0 },
        casts = { count = self._casts:count(), capacity = self._casts._cap or 0 },
        errors = { count = self._errors:count(), capacity = self._errors._cap or 0 },
        latencies = { count = self._latencies:count(), capacity = self._latencies._cap or 0 },
      },
      error_count = s.errors,
      active_errors = s.errors,
      ticks = s.ticks,
      in_combat_ticks = s.in_combat_ticks,
      overcaps = {
        energy = s.energy_overcap_events,
        cp = s.cp_overcap_events,
      },
      energy_overcap_events = s.energy_overcap_events,
      cp_overcap_events = s.cp_overcap_events,
      missed_opportunities = s.missed_opportunities,
      encounter_override_ticks = s.encounter_override_ticks,
      latency_us = {
        avg = s.avg_eval_us,
        p95 = s.p95_eval_us,
        max = s.max_eval_us,
      },
    }
  end

  function tm:recent_decisions(limit)
    local arr = self._decisions:to_array()
    if not limit or #arr <= limit then return arr end
    local out = {}
    for i = #arr - limit + 1, #arr do
      out[#out + 1] = arr[i]
    end
    return out
  end

  function tm:recent_errors()
    return self._errors:to_array()
  end

  function tm:export_json()
    return Util.encode_json({
      suite = "SylvanasDPSSuite",
      version = Config.SUITE_VERSION,
      summary = self:summary(),
      decisions = Util.json_array(self._decisions:to_array()),
      casts = Util.json_array(self._casts:to_array()),
      snapshots = Util.json_array(self._snapshots:to_array()),
      errors = Util.json_array(self._errors:to_array()),
    })
  end

  function tm:export_csv()
    local lines = { "t,in_combat,energy,cp,hp_pct,action,spell_id,reason_code,eval_us" }
    local snaps = self._snapshots:to_array()
    for i = 1, #snaps do
      local s = snaps[i]
      lines[#lines + 1] = table.concat({
        string.format("%.3f", s.t or 0),
        tostring(s.in_combat == true),
        tostring(s.energy or 0),
        tostring(s.cp or 0),
        string.format("%.1f", s.hp_pct or 0),
        Util.csv_escape(s.action or ""),
        tostring(s.spell_id or 0),
        Util.csv_escape(s.reason_code or ""),
        string.format("%.1f", s.eval_us or 0),
      }, ",")
    end
    return table.concat(lines, "\n") .. "\n"
  end

  function tm:export_html()
    local s = self:summary()
    local decs = self._decisions:to_array()
    local errs = self._errors:to_array()
    local rows = {}
    for i = 1, #decs do
      local d = decs[i]
      rows[#rows + 1] = string.format(
        "<tr><td>%.2f</td><td>%s</td><td>%d</td><td>%s</td><td>%s</td><td>%s</td></tr>",
        d.t or 0,
        html_escape(d.spell_name or d.action_id),
        d.spell_id or 0,
        html_escape(d.category),
        html_escape(d.reason_code),
        html_escape(d.reason)
      )
    end
    local err_rows = {}
    for i = 1, #errs do
      local e = errs[i]
      err_rows[#err_rows + 1] = string.format(
        "<tr><td>%.2f</td><td>%s</td><td>%s</td></tr>",
        e.t or 0, html_escape(e.label), html_escape(e.error)
      )
    end
    local aura_cards = {}
    local aura_keys = {}
    if type(s.aura_uptimes_pct) == "table" then
      for k in pairs(s.aura_uptimes_pct) do
        aura_keys[#aura_keys + 1] = k
      end
    end
    if #aura_keys > 0 then
      table.sort(aura_keys, function(a, b) return tostring(a) < tostring(b) end)
      for i = 1, #aura_keys do
        local k = aura_keys[i]
        aura_cards[#aura_cards + 1] = string.format(
          '  <div class="card"><div class="k">%s Uptime</div><div class="v">%.1f%%</div></div>',
          html_escape(format_aura_label(k)),
          s.aura_uptimes_pct[k] or 0
        )
      end
    else
      aura_cards[1] = string.format('  <div class="card"><div class="k">Garrote Uptime</div><div class="v">%.1f%%</div></div>', s.garrote_uptime_pct)
      aura_cards[2] = string.format('  <div class="card"><div class="k">Rupture Uptime</div><div class="v">%.1f%%</div></div>', s.rupture_uptime_pct)
      aura_cards[3] = string.format('  <div class="card"><div class="k">Envenom Uptime</div><div class="v">%.1f%%</div></div>', s.envenom_uptime_pct)
    end
    return string.format([[<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<title>SylvanasDPSSuite Combat Audit Report</title>
<style>
body{font-family:system-ui,-apple-system,sans-serif;background:#111318;color:#e6e8ef;margin:24px}
h1{color:#e05252;margin-bottom:4px}
.grid{display:grid;grid-template-columns:repeat(4,minmax(140px,1fr));gap:12px;margin:16px 0}
.card{background:#1a1d24;border:1px solid #2c313d;border-radius:8px;padding:12px}
.k{font-size:12px;color:#9aa3b2}.v{font-size:20px;font-weight:700;margin-top:4px}
table{width:100%%;border-collapse:collapse;background:#1a1d24;border:1px solid #2c313d;margin-bottom:20px}
th,td{padding:8px 10px;border-bottom:1px solid #2c313d;text-align:left;font-size:13px}
th{background:#222630;color:#c9d1d9}
</style></head><body>
<h1>SylvanasDPSSuite — Combat Audit Report</h1>
<p>Version %s | Ticks: %d (In Combat: %d) | Errors: %d</p>
<div class="grid">
%s
  <div class="card"><div class="k">Avg / p95 Latency</div><div class="v">%.1f / %.1f us</div></div>
  <div class="card"><div class="k">Energy Overcaps</div><div class="v">%d</div></div>
  <div class="card"><div class="k">CP Overcaps</div><div class="v">%d</div></div>
  <div class="card"><div class="k">Encounter Overrides</div><div class="v">%d</div></div>
  <div class="card"><div class="k">Missed Opportunities</div><div class="v">%d</div></div>
</div>
<h2>Decision Timeline (%d entries)</h2>
<table><thead><tr><th>Time (s)</th><th>Recommendation</th><th>Spell ID</th><th>Category</th><th>Reason Code</th><th>Explanation</th></tr></thead>
<tbody>%s</tbody></table>
<h2>Recorded Errors (%d entries)</h2>
<table><thead><tr><th>Time (s)</th><th>Component</th><th>Error</th></tr></thead>
<tbody>%s</tbody></table></body></html>]],
      html_escape(Config.SUITE_VERSION),
      s.ticks, s.in_combat_ticks, s.errors,
      table.concat(aura_cards, "\n"),
      s.avg_eval_us, s.p95_eval_us,
      s.energy_overcap_events, s.cp_overcap_events,
      s.encounter_override_ticks, s.missed_opportunities,
      #decs, table.concat(rows, "\n"),
      #errs, table.concat(err_rows, "\n")
    )
  end

  return tm
end

return M
