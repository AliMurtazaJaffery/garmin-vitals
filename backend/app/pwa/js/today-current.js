/* Garmin Vitals PWA — Today + Current Values (date navigation, section tabs, baselines). */
(function () {
  'use strict';
  const GV = window.GV;
  const DASH = GV.DASH;

  const CURRENT_SECTIONS = [
    { key: 'recovery', label: 'Recovery & Training', icon: 'heart' },
    { key: 'sleep', label: 'Sleep', icon: 'moon' },
    { key: 'activity', label: 'Activity & Energy', icon: 'bolt' },
    { key: 'cardio', label: 'Cardio, Oxygen & Body', icon: 'pulse' },
  ];

  // ---------- Loaders ----------
  GV.loaders.today = async function (force) {
    const s = GV.state;
    if (!force && s.today) {
      if (s.today.vitals && s.today.vitals.date) GV.ensureBaselines(s.today.vitals.date);
      return false;
    }
    s.loading.today = true;
    if (s.tab === 'today') GV.updateView();
    try {
      const results = await Promise.all([
        GV.api('/api/today'),
        GV.api('/api/environment?days=2').catch(() => null),
      ]);
      s.today = results[0];
      if (results[1]) s.env = results[1];
      if (s.today.evaluation) s.latestEval = s.today.evaluation;
      if (s.today.vitals && s.today.vitals.date) GV.ensureBaselines(s.today.vitals.date);
      return true;
    } finally {
      s.loading.today = false;
      if (s.tab === 'today') GV.updateView();
    }
  };

  // ---------- Helpers ----------
  function latestVo2(date, row) {
    if (GV.isNum(row.vo2_max)) return { value: row.vo2_max, date: row.date, fallback: false };
    const prior = (GV.state.history || [])
      .filter((r) => r.date <= date && GV.isNum(r.vo2_max))
      .sort((a, b) => (a.date < b.date ? 1 : -1));
    if (prior.length) return { value: prior[0].vo2_max, date: prior[0].date, fallback: prior[0].date !== date };
    return null;
  }

  function latestBody(date) {
    const list = ((GV.state.insights && GV.state.insights.body_composition) || [])
      .filter((b) => b.calendar_date <= date)
      .sort((a, b) => (a.calendar_date < b.calendar_date ? 1 : -1));
    return list[0] || null;
  }

  function readinessClass(label) {
    const l = String(label || '').toLowerCase();
    if (l.includes('push')) return 'green';
    if (l.includes('recover')) return 'rose';
    if (l.includes('steady')) return 'amber';
    return '';
  }

  function sleepPct(row) {
    const needSec = GV.isNum(row.sleep_need_min) ? row.sleep_need_min * 60 : 0;
    const dur = Number(row.sleep_duration_sec || 0);
    if (needSec > 0 && dur > 0) return Math.round((dur / needSec) * 100);
    return null;
  }

  function hrvSub(row) {
    const parts = [];
    if (row.hrv_status) parts.push('Status ' + row.hrv_status);
    if (GV.isNum(row.hrv_weekly_avg)) parts.push('Weekly ' + GV.fNum(row.hrv_weekly_avg, 1) + ' ms');
    if (GV.isNum(row.hrv_baseline_low) && GV.isNum(row.hrv_baseline_high)) {
      parts.push('Baseline ' + GV.num(row.hrv_baseline_low, 0) + '–' + GV.num(row.hrv_baseline_high, 0) + ' ms');
    }
    return parts.join(' · ') || DASH;
  }

  function napListHtml(row) {
    const naps = Array.isArray(row.naps) ? row.naps : [];
    if (!naps.length) return '';
    return '<div class="stack" style="margin-top:6px">' + naps.map((n) => {
      const start = GV.fmtClock(n.start_local || n.start_gmt);
      const end = GV.fmtClock(n.end_local || n.end_gmt);
      const source = n.source_label || (n.source === 0 ? 'Auto-detected' : n.source === 2 ? 'Manual' : 'Nap');
      const fb = n.feedback ? ' · ' + String(n.feedback).replace(/_/g, ' ').toLowerCase() : '';
      return '<div class="row-between tiny" style="color:var(--muted)">' +
        '<span>' + GV.esc(GV.fmtDur(n.duration_sec)) + ' · ' + GV.esc(start) + '–' + GV.esc(end) + '</span>' +
        '<span>' + GV.esc(source + fb) + '</span>' +
      '</div>';
    }).join('') + '</div>';
  }

  // ---------- TODAY ----------
  GV.views.today = function () {
    const s = GV.state;
    if (!s.today) {
      if (s.loading.today) return GV.loadingHtml('Loading today…');
      return GV.emptyHtml('No vitals synced yet', 'Connect Garmin on the server and press Sync in the top-right corner.');
    }
    const v = s.today.vitals || {};
    const date = v.date || s.today.date || '';
    const evalObj = s.latestEval;
    const env = s.env && s.env.latest ? s.env.latest : null;
    const locName = s.env && s.env.location ? s.env.location.name : '';
    let html = '';

    // AI readiness strip
    if (evalObj) {
      const cls = readinessClass(evalObj.readiness_label);
      html += '<div class="eval-strip">' +
        '<span class="badge ' + cls + '">' + GV.ic('spark', 11) + ' ' + GV.esc(evalObj.readiness_label || 'Brief') + '</span>' +
        '<div class="eval-text"><b>AI Recovery Brief</b> — ' + GV.esc(evalObj.summary || '') + '</div>' +
        '<button class="btn sm ai" data-action="tab" data-tab="ai">Open</button>' +
      '</div>';
    }

    html += '<div class="view-header"><div><div class="view-title">Today at a Glance</div>' +
      '<div class="view-sub">' + GV.esc(GV.fmtDay(date)) + (v.synced_at ? ' · synced ' + GV.relTime(v.synced_at) : '') + '</div></div></div>';

    const scoreCls = v.sleep_score != null && v.sleep_score >= 80 ? 'green' : v.sleep_score != null && v.sleep_score >= 60 ? 'amber' : 'rose';
    const hrvCls = (v.hrv_status || '').toUpperCase() === 'BALANCED' ? 'green' : 'amber';
    const bb = v.body_battery_current;
    const readinessOrVo2 = v.training_readiness != null
      ? { label: 'Training Readiness', value: v.training_readiness, unit: '/100', sub: [v.readiness_level, v.readiness_feedback].filter(Boolean).join(' · ') || 'Garmin readiness', info: 'training_readiness', accent: 'green', outlier: GV.outlierHtml('training_readiness', date) }
      : (function () {
          const eff = latestVo2(date, v);
          if (eff) return { label: 'VO₂ Max', value: GV.fNum(eff.value, 1), unit: 'mL/kg/min', sub: 'Latest reading' + (eff.date && eff.date !== date ? ' · ' + GV.fmtShort(eff.date) : ''), info: 'vo2', accent: 'sky', outlier: '' };
          return { label: 'Training Readiness', value: DASH, unit: '', sub: 'Not reported today', info: 'training_readiness', accent: 'green', outlier: '' };
        })();

    const kpis = [
      {
        label: 'Body Battery', icon: 'bolt', accent: 'green', value: v.body_battery_current, unit: '/100',
        foot: 'High ' + GV.fNum(v.body_battery_high, 0) + ' · Low ' + GV.fNum(v.body_battery_low, 0) + ' · +' + GV.fNum(v.body_battery_charged, 0) + ' / −' + GV.fNum(v.body_battery_drained, 0),
        info: 'body_battery', outlier: GV.outlierHtml('body_battery_current', date), tap: 'recovery',
        bar: GV.barHtml(bb, 100, 'green'),
      },
      {
        label: 'Sleep Score', icon: 'moon', accent: 'violet', value: v.sleep_score, unit: '/100',
        badge: v.sleep_quality ? '<span class="badge ' + scoreCls + '">' + GV.esc(v.sleep_quality) + '</span>' : '',
        foot: GV.fmtDur(v.sleep_duration_sec) + ' sleep' + (v.sleep_need_min != null ? ' · need ' + GV.fmtMin(v.sleep_need_min) : ''),
        info: 'sleep_score', outlier: GV.outlierHtml('sleep_score', date), tap: 'sleep',
        extra: GV.stageBarHtml(v),
      },
      {
        label: 'HRV Last Night', icon: 'pulse', accent: 'sky', value: GV.fNum(v.hrv_last_night_avg, 1), unit: 'ms',
        badge: v.hrv_status ? '<span class="badge ' + hrvCls + '">' + GV.esc(v.hrv_status) + '</span>' : '',
        foot: (v.hrv_weekly_avg != null ? 'Weekly ' + GV.fNum(v.hrv_weekly_avg, 0) + ' ms' : '') +
          (v.hrv_baseline_low != null && v.hrv_baseline_high != null ? ' · baseline ' + GV.num(v.hrv_baseline_low, 0) + '–' + GV.num(v.hrv_baseline_high, 0) : ''),
        info: 'hrv', outlier: GV.outlierHtml('hrv_last_night_avg', date), tap: 'recovery',
      },
      {
        label: 'Resting HR', icon: 'heart', accent: 'rose', value: v.resting_hr, unit: 'bpm',
        foot: 'Day range ' + GV.fNum(v.min_hr, 0) + '–' + GV.fNum(v.max_hr, 0) + ' bpm',
        info: 'resting_hr', outlier: GV.outlierHtml('resting_hr', date), tap: 'recovery',
      },
      {
        label: 'Stress', icon: 'brain', accent: 'amber', value: v.stress_avg, unit: '/100',
        foot: 'Max ' + GV.fNum(v.stress_max, 0) + ' · high ' + GV.fmtDur(v.stress_high_sec),
        info: 'stress', outlier: GV.outlierHtml('stress_avg', date), tap: 'recovery',
        bar: GV.barHtml(v.stress_avg, 100, 'amber'),
      },
      {
        label: 'Steps', icon: 'footsteps', accent: 'green', value: GV.isNum(v.steps) ? GV.num(v.steps, 0) : DASH, unit: '',
        foot: (v.steps_goal != null ? 'Goal ' + GV.num(v.steps_goal, 0) + ' · ' : '') + GV.fmtKm(v.distance_m, 1),
        info: 'steps', outlier: GV.outlierHtml('steps', date), tap: 'activity',
        bar: GV.barHtml(v.steps, v.steps_goal, 'green'),
      },
      {
        label: readinessOrVo2.label, icon: readinessOrVo2.info === 'vo2' ? 'wind' : 'spark', accent: readinessOrVo2.accent,
        value: readinessOrVo2.value, unit: readinessOrVo2.unit, foot: readinessOrVo2.sub, info: readinessOrVo2.info,
        outlier: readinessOrVo2.outlier, tap: readinessOrVo2.info === 'vo2' ? 'cardio' : 'recovery',
        bar: readinessOrVo2.info === 'training_readiness' ? GV.barHtml(readinessOrVo2.value, 100, 'green') : '',
      },
      {
        label: 'Calories', icon: 'flame', accent: 'amber', value: GV.isNum(v.calories_active) ? GV.num(v.calories_active, 0) : DASH, unit: 'active',
        foot: 'Total ' + GV.fNum(v.calories_total, 0) + ' kcal' + (v.resting_calories != null ? ' · resting ' + GV.num(v.resting_calories, 0) : ''),
        info: 'calories', outlier: GV.outlierHtml('calories_active', date), tap: 'activity',
      },
      {
        label: 'SpO₂', icon: 'drop', accent: 'sky', value: GV.isNum(v.spo2_avg) ? GV.num(v.spo2_avg, 0) : DASH, unit: '%',
        foot: 'Blood oxygen', info: 'spo2', outlier: GV.outlierHtml('spo2_avg', date), tap: 'cardio',
      },
      {
        label: 'Respiration', icon: 'wind', accent: 'indigo', value: GV.isNum(v.respiration_avg) ? GV.num(v.respiration_avg, 1) : DASH, unit: 'br/min',
        foot: [v.respiration_min, v.respiration_max].every(GV.isNum) ? 'Range ' + GV.num(v.respiration_min, 0) + '–' + GV.num(v.respiration_max, 0) + ' br/min' : 'Average',
        info: 'respiration', outlier: GV.outlierHtml('respiration_avg', date), tap: 'cardio',
      },
    ];

    html += '<div class="kpi-grid">' + kpis.map((k) => (
      '<div class="kpi ' + k.accent + ' tap" data-action="open-current-date" data-date="' + GV.esc(date) + '" data-section="' + k.tap + '">' +
        '<div class="kpi-top"><span class="kicon">' + GV.ic(k.icon, 13) + '</span><span>' + GV.esc(k.label) + '</span>' +
          (k.outlier || '') +
          '<span class="kpi-badge">' + (k.badge || '') + '<button class="info-btn" data-action="info" data-key="' + GV.esc(k.info) + '" aria-label="Info">i</button></span>' +
        '</div>' +
        '<div class="kpi-value' + (String(k.value) === DASH ? ' na' : '') + '">' + (String(k.value) === DASH ? DASH : k.value) +
          (String(k.value) !== DASH && k.unit ? '<span class="unit">' + GV.esc(k.unit) + '</span>' : '') +
        '</div>' +
        (k.extra || '') +
        (k.bar || '') +
        '<div class="kpi-foot">' + GV.esc(k.foot || '') + '</div>' +
      '</div>'
    )).join('') + '</div>';

    // Environment & Air (lives in Today, not Trends)
    if (env) {
      const aqi = env.us_aqi != null ? env.us_aqi : env.european_aqi;
      const aqiCls = aqi == null ? '' : aqi <= 50 ? 'green' : aqi <= 100 ? 'amber' : 'rose';
      html += '<div class="card">' +
        '<div class="card-title"><span class="title-icon">' + GV.ic('globe', 13) + '</span>Environment & Air' +
          (locName ? '<span class="badge" style="margin-left:auto;text-transform:none;letter-spacing:0">' + GV.esc(locName) + '</span>' : '') +
        '</div>' +
        '<div class="tile-grid">' +
          GV.tile({ label: 'Temperature', value: GV.fNum(env.temp_mean_c, 1), unit: '°C', accent: 'amber', sub: 'High ' + GV.fNum(env.temp_max_c, 1) + '° · Low ' + GV.fNum(env.temp_min_c, 1) + '°' }) +
          GV.tile({ label: 'Feels Like', value: GV.fNum(env.apparent_temp_mean_c, 1), unit: '°C', accent: 'rose', sub: 'Humidity ' + GV.fNum(env.humidity_mean, 0) + '% · wind ' + GV.fNum(env.wind_max_kmh, 0) + ' km/h' }) +
          GV.tile({ label: 'PM2.5', value: GV.fNum(env.pm25, 0), unit: 'µg/m³', accent: 'violet', sub: 'PM10 ' + GV.fNum(env.pm10, 1) }) +
          GV.tile({ label: 'Air Quality', value: aqi == null ? DASH : GV.num(aqi, 0), accent: 'sky', badge: aqi == null ? '' : '<span class="badge ' + aqiCls + '">' + (aqi <= 50 ? 'Good' : aqi <= 100 ? 'Moderate' : 'Unhealthy') + '</span>', sub: 'US AQI ' + GV.fNum(env.us_aqi, 0) + ' · EU ' + GV.fNum(env.european_aqi, 0) }) +
          (env.pollen_index != null ? GV.tile({ label: 'Pollen', value: GV.fNum(env.pollen_index, 1), accent: 'green', sub: 'Daily index' }) : '') +
        '</div>' +
        '<div class="hint mt-8">Weather and air quality are shown here in Today. Correlations and forecast context are informational, not medical advice.</div>' +
      '</div>';
    }

    // Today's notes
    const todayNotes = s.today.notes || [];
    if (todayNotes.length) {
      html += '<div class="card flat"><div class="card-title"><span class="title-icon">' + GV.ic('note', 13) + '</span>Today’s Notes</div>' +
        '<div class="stack">' + todayNotes.map((n) => (
          '<div class="note-card"><div class="note-meta"><span>' + GV.esc(GV.fmtDateTime(n.created_at)) + '</span>' +
            (n.mood != null ? '<span class="badge sky">Mood ' + n.mood + '</span>' : '') +
            (n.energy != null ? '<span class="badge amber">Energy ' + n.energy + '</span>' : '') +
          '</div><div class="note-text">' + GV.esc(n.text) + '</div></div>'
        )).join('') + '</div></div>';
    }

    return html;
  };

  // ---------- CURRENT VALUES ----------
  function renderCurrentTiles(section, row, date) {
    const t = [];
    if (section === 'recovery') {
      t.push(GV.tile({
        label: 'Body Battery', value: GV.fNum(row.body_battery_current, 0), unit: row.body_battery_current != null ? '/100' : '',
        accent: 'green', info: 'body_battery', outlier: GV.outlierHtml('body_battery_current', date), wide: true,
        sub: 'High ' + GV.fNum(row.body_battery_high, 0) + ' · Low ' + GV.fNum(row.body_battery_low, 0) +
          ' · Charged +' + GV.fNum(row.body_battery_charged, 0) + ' · Drained −' + GV.fNum(row.body_battery_drained, 0),
        bar: GV.barHtml(row.body_battery_current, 100, 'green'),
      }));
      t.push(GV.tile({
        label: 'Resting HR', value: GV.fNum(row.resting_hr, 0), unit: row.resting_hr != null ? 'bpm' : '',
        accent: 'rose', info: 'resting_hr', outlier: GV.outlierHtml('resting_hr', date),
        sub: 'Day range ' + GV.fNum(row.min_hr, 0) + '–' + GV.fNum(row.max_hr, 0) + ' bpm',
      }));
      t.push(GV.tile({
        label: 'HRV Last Night', value: GV.fNum(row.hrv_last_night_avg, 1), unit: row.hrv_last_night_avg != null ? 'ms' : '',
        accent: 'sky', info: 'hrv', outlier: GV.outlierHtml('hrv_last_night_avg', date),
        badge: row.hrv_status ? '<span class="badge ' + ((row.hrv_status || '').toUpperCase() === 'BALANCED' ? 'green' : 'amber') + '">' + GV.esc(row.hrv_status) + '</span>' : '',
        sub: hrvSub(row),
      }));
      t.push(GV.tile({
        label: 'Stress', value: GV.fNum(row.stress_avg, 0), unit: row.stress_avg != null ? '/100' : '',
        accent: 'amber', info: 'stress', outlier: GV.outlierHtml('stress_avg', date),
        sub: 'Max ' + GV.fNum(row.stress_max, 0) + ' · Rest ' + GV.fmtDur(row.stress_rest_sec) +
          ' · Low ' + GV.fmtDur(row.stress_low_sec) + ' · Med ' + GV.fmtDur(row.stress_medium_sec) +
          ' · High ' + GV.fmtDur(row.stress_high_sec),
        bar: GV.barHtml(row.stress_avg, 100, 'amber'), wide: true,
      }));
      const rCls = row.training_readiness != null && row.training_readiness >= 70 ? 'green' : row.training_readiness != null && row.training_readiness >= 50 ? 'amber' : 'rose';
      t.push(GV.tile({
        label: 'Training Readiness', value: GV.fNum(row.training_readiness, 0), unit: row.training_readiness != null ? '/100' : '',
        accent: 'green', info: 'training_readiness', outlier: GV.outlierHtml('training_readiness', date),
        badge: row.training_readiness != null ? '<span class="badge ' + rCls + '">' + (row.training_readiness >= 70 ? 'High' : row.training_readiness >= 50 ? 'Moderate' : 'Low') + '</span>' : '',
        sub: [row.readiness_level, row.readiness_feedback].filter(Boolean).join(' · ') || DASH,
        bar: GV.barHtml(row.training_readiness, 100, 'green'),
      }));
      t.push(GV.tile({
        label: 'Training Status', value: row.training_status ? GV.esc(row.training_status) : DASH,
        accent: 'sky', sub: row.acwr_status ? 'ACWR ' + GV.fNum(row.acwr_percent, 0) + '% · ' + GV.esc(row.acwr_status) : DASH,
      }));
      t.push(GV.tile({
        label: 'Acute Load', value: GV.fNum(row.acute_load, 0), accent: 'amber', info: 'training_load',
        outlier: GV.outlierHtml('acute_load', date), sub: 'Short-term (7-day) training load',
      }));
      t.push(GV.tile({
        label: 'Chronic Load', value: GV.fNum(row.chronic_load, 0), accent: 'sky', info: 'training_load',
        outlier: GV.outlierHtml('chronic_load', date), sub: 'Long-term (28-day) base',
      }));
      t.push(GV.tile({
        label: 'ACWR', value: GV.isNum(row.acwr_percent) ? GV.num(row.acwr_percent, 0) + '%' : DASH,
        accent: 'violet', info: 'acwr', outlier: GV.outlierHtml('acwr_percent', date),
        sub: row.acwr_status ? GV.esc(row.acwr_status) + ' workload ratio' : 'Acute:Chronic ratio',
      }));
    } else if (section === 'sleep') {
      const pct = sleepPct(row);
      const needSec = GV.isNum(row.sleep_need_min) ? row.sleep_need_min * 60 : null;
      const qualCls = row.sleep_score != null && row.sleep_score >= 80 ? 'green' : row.sleep_score != null && row.sleep_score >= 60 ? 'amber' : 'rose';
      t.push(GV.tile({
        label: 'Sleep Score', value: GV.fNum(row.sleep_score, 0), unit: row.sleep_score != null ? '/100' : '',
        accent: 'violet', info: 'sleep_score', outlier: GV.outlierHtml('sleep_score', date),
        badge: row.sleep_quality ? '<span class="badge ' + qualCls + '">' + GV.esc(row.sleep_quality) + '</span>' : '',
        sub: 'Target ' + GV.fmtMin(row.sleep_need_min) + ' · ' + (pct != null ? pct + '% attained' : 'Need not reported'),
        bar: GV.barHtml(row.sleep_duration_sec, needSec, pct != null && pct >= 100 ? 'green' : 'amber'),
      }));
      t.push(GV.tile({
        label: 'Sleep Duration', value: GV.fmtDur(row.sleep_duration_sec), accent: 'sky', info: 'sleep_duration',
        outlier: GV.outlierHtml('sleep_duration_sec', date),
        sub: pct != null ? pct + '% of ' + GV.fmtMin(row.sleep_need_min) + ' need' : 'Overnight sleep',
      }));
      t.push(GV.tile({
        label: 'Sleep Need', value: GV.fmtMin(row.sleep_need_min), accent: 'green', info: 'sleep_need',
        sub: 'Garmin personal target for the night',
      }));
      t.push(GV.tile({
        label: 'Sleep Window', value: GV.fmtClock(row.sleep_start) + ' → ' + GV.fmtClock(row.sleep_end),
        accent: 'indigo', info: 'sleep_score',
        sub: row.sleep_start ? GV.fmtDay(row.sleep_start) : 'Start → end time',
      }));
      if (row.sleep_duration_sec != null || row.sleep_deep_sec != null) {
        t.push('<div class="tile full" style="grid-column:1/-1">' +
          '<div class="tile-label">Sleep Stages' + GV.infoBtn('sleep_stages') + '</div>' +
          GV.stageBarHtml(row) + GV.stageLegendHtml() +
          '</div>');
      }
      t.push(GV.tile({ label: 'Deep', value: GV.fmtDur(row.sleep_deep_sec), accent: 'indigo', sub: 'Restorative', info: 'sleep_stages' }));
      t.push(GV.tile({ label: 'Light', value: GV.fmtDur(row.sleep_light_sec), accent: 'sky', sub: 'Light sleep', info: 'sleep_stages' }));
      t.push(GV.tile({ label: 'REM', value: GV.fmtDur(row.sleep_rem_sec), accent: 'violet', sub: 'Dream sleep', info: 'sleep_stages' }));
      t.push(GV.tile({ label: 'Awake', value: GV.fmtDur(row.sleep_awake_sec), accent: 'amber', sub: 'Time awake', info: 'sleep_stages' }));
      t.push(GV.tile({
        label: 'Overnight HR', value: GV.fNum(row.sleep_avg_hr, 0), unit: row.sleep_avg_hr != null ? 'bpm' : '',
        accent: 'rose', info: 'overnight_hr', sub: 'Average during sleep',
      }));
      t.push(GV.tile({
        label: 'Overnight HRV', value: GV.fNum(row.sleep_avg_hrv, 1), unit: row.sleep_avg_hrv != null ? 'ms' : '',
        accent: 'sky', info: 'overnight_hrv', sub: 'Average during sleep',
      }));
      t.push(GV.tile({
        label: 'Sleep Respiration', value: GV.fNum(row.sleep_avg_respiration, 1), unit: row.sleep_avg_respiration != null ? 'br/min' : '',
        accent: 'indigo', info: 'respiration', sub: 'Average during sleep',
      }));
      t.push(GV.tile({
        label: 'Overnight SpO₂', value: GV.fNum(row.sleep_spo2, 0), unit: row.sleep_spo2 != null ? '%' : '',
        accent: 'sky', info: 'spo2', sub: 'Day average ' + GV.fNum(row.spo2_avg, 0) + '%',
      }));
      t.push(GV.tile({
        label: 'Sleep Body Battery Change', value: (row.sleep_bb_change != null && row.sleep_bb_change > 0 ? '+' : '') + GV.fNum(row.sleep_bb_change, 0),
        accent: 'green', info: 'sleep_bb', sub: 'Energy restored overnight',
      }));
      const napCount = row.nap_count != null ? row.nap_count : (Array.isArray(row.naps) ? row.naps.length : null);
      t.push(GV.tile({
        label: 'Naps', value: napCount != null ? GV.num(napCount, 0) : DASH, unit: napCount === 1 ? 'nap' : (napCount != null ? 'naps' : ''),
        accent: 'amber', info: 'naps', full: true,
        sub: napCount && napCount > 0 ? GV.fmtDur(row.nap_total_sec) + ' total daytime sleep' : 'No naps recorded this day',
        extra: '',
      }));
      if (napListHtml(row)) {
        t.push('<div class="tile full" style="grid-column:1/-1">' + napListHtml(row) + '</div>');
      }
    } else if (section === 'activity') {
      const intensity = (Number(row.intensity_moderate_min) || 0) + 2 * (Number(row.intensity_vigorous_min) || 0);
      const hasIntensity = row.intensity_moderate_min != null || row.intensity_vigorous_min != null;
      t.push(GV.tile({
        label: 'Steps', value: GV.isNum(row.steps) ? GV.num(row.steps, 0) : DASH,
        accent: 'green', info: 'steps', outlier: GV.outlierHtml('steps', date), wide: true,
        sub: (row.steps_goal != null ? 'Goal ' + GV.num(row.steps_goal, 0) + ' · ' : '') +
          (row.steps_goal ? Math.round((Number(row.steps || 0) / row.steps_goal) * 100) + '% of goal' : 'Daily total'),
        bar: GV.barHtml(row.steps, row.steps_goal, 'green'),
      }));
      t.push(GV.tile({
        label: 'Distance', value: GV.isNum(row.distance_m) ? GV.num(row.distance_m / 1000, 2) : DASH,
        unit: row.distance_m != null ? 'km' : '', accent: 'sky', info: 'distance',
        outlier: GV.outlierHtml('distance_m', date), sub: 'Daily walking / running',
      }));
      t.push(GV.tile({
        label: 'Intensity Minutes', value: hasIntensity ? GV.num(intensity, 0) : DASH,
        unit: hasIntensity ? 'min' : '', accent: 'amber', info: 'intensity',
        sub: 'Moderate ' + GV.fNum(row.intensity_moderate_min, 0) + ' · Vigorous ' + GV.fNum(row.intensity_vigorous_min, 0) +
          (row.intensity_goal_min != null ? ' · goal ' + GV.num(row.intensity_goal_min, 0) : ''),
        bar: GV.barHtml(intensity, row.intensity_goal_min, 'amber'),
      }));
      t.push(GV.tile({
        label: 'Active Calories', value: GV.fNum(row.calories_active, 0), unit: row.calories_active != null ? 'kcal' : '',
        accent: 'rose', info: 'calories', outlier: GV.outlierHtml('calories_active', date), sub: 'Movement & exercise',
      }));
      t.push(GV.tile({
        label: 'Total Calories', value: GV.fNum(row.calories_total, 0), unit: row.calories_total != null ? 'kcal' : '',
        accent: 'amber', info: 'calories', outlier: GV.outlierHtml('calories_total', date),
        sub: 'Resting ' + GV.fNum(row.resting_calories, 0) + ' kcal',
      }));
      t.push(GV.tile({
        label: 'Hydration', value: GV.fNum(row.hydration_ml, 0), unit: row.hydration_ml != null ? 'mL' : '',
        accent: 'sky', info: 'hydration', outlier: GV.outlierHtml('hydration_ml', date),
        sub: 'Goal ' + GV.fNum(row.hydration_goal_ml, 0) + ' mL',
        bar: GV.barHtml(row.hydration_ml, row.hydration_goal_ml, 'sky'),
      }));
      t.push(GV.tile({
        label: 'Floors', value: row.floors_up != null || row.floors_down != null ? GV.fNum(row.floors_up, 0) + '↑ / ' + GV.fNum(row.floors_down, 0) + '↓' : DASH,
        accent: 'violet', info: 'floors', sub: 'Floors climbed / descended',
      }));
      t.push(GV.tile({
        label: 'Body Battery High / Low', value: (row.body_battery_high != null || row.body_battery_low != null)
          ? GV.fNum(row.body_battery_high, 0) + ' / ' + GV.fNum(row.body_battery_low, 0) : DASH,
        accent: 'green', info: 'body_battery', sub: 'Daily range', wide: true,
      }));
    } else {
      const eff = latestVo2(date, row);
      const body = latestBody(date);
      t.push(GV.tile({
        label: 'VO₂ Max', value: eff ? GV.fNum(eff.value, 1) : DASH, unit: eff ? 'mL/kg/min' : '',
        accent: 'sky', info: 'vo2', outlier: GV.outlierHtml('vo2_max', date),
        sub: eff ? (eff.fallback ? 'Latest reading on/before this day · ' + GV.fmtShort(eff.date) : 'Garmin estimate · ' + GV.fmtDay(eff.date)) : 'No VO₂ max reading yet',
      }));
      t.push(GV.tile({
        label: 'SpO₂', value: GV.fNum(row.spo2_avg, 0), unit: row.spo2_avg != null ? '%' : '',
        accent: 'sky', info: 'spo2', outlier: GV.outlierHtml('spo2_avg', date),
        sub: 'Overnight ' + GV.fNum(row.sleep_spo2, 0) + '% · day average',
      }));
      t.push(GV.tile({
        label: 'Respiration', value: GV.fNum(row.respiration_avg, 1), unit: row.respiration_avg != null ? 'br/min' : '',
        accent: 'indigo', info: 'respiration', outlier: GV.outlierHtml('respiration_avg', date),
        sub: [row.respiration_min, row.respiration_max].every(GV.isNum)
          ? 'Range ' + GV.num(row.respiration_min, 0) + '–' + GV.num(row.respiration_max, 0) + ' br/min'
          : 'Average breathing rate',
      }));
      t.push(GV.tile({
        label: 'Weight', value: body ? GV.fNum(body.weight_kg, 1) : DASH, unit: body ? 'kg' : '',
        accent: 'violet', info: 'weight',
        sub: body ? 'Measured ' + GV.fmtDay(body.calendar_date) + (body.bmi != null ? ' · BMI ' + GV.num(body.bmi, 1) : '') : 'No weigh-in on/before this day',
      }));
      t.push(GV.tile({
        label: 'BMI', value: body ? GV.fNum(body.bmi, 1) : DASH, accent: 'indigo', info: 'bmi',
        sub: body && body.body_fat_pct != null ? 'Body fat ' + GV.num(body.body_fat_pct, 1) + '%' : 'From latest weigh-in',
      }));
      t.push(GV.tile({
        label: 'Fitness Age', value: GV.fNum(row.fitness_age, 1), unit: row.fitness_age != null ? 'yrs' : '',
        accent: 'green', info: 'fitness_age', sub: 'Garmin fitness age estimate',
      }));
      t.push(GV.tile({
        label: 'Training Status', value: row.training_status ? GV.esc(row.training_status) : DASH,
        accent: 'amber', sub: 'Garmin training status',
      }));
      if (row.skin_temp_c != null) {
        t.push(GV.tile({ label: 'Skin Temp', value: GV.fNum(row.skin_temp_c, 1), unit: '°C', accent: 'rose', sub: 'Overnight deviation/reading' }));
      }
    }
    return t.join('');
  }

  GV.views.current = function () {
    const s = GV.state;
    if (!s.historyLoaded || !s.insights) {
      if (s.loading.current) return GV.loadingHtml('Loading current values…');
      return GV.loadingHtml('Loading current values…');
    }
    const days = GV.recordedDays();
    if (!days.length) return GV.emptyHtml('No recorded days yet', 'Sync Garmin data first.');
    if (!s.currentDate || !days.includes(s.currentDate)) s.currentDate = days[days.length - 1];
    const date = s.currentDate;
    const idx = days.indexOf(date);
    const prev = idx > 0 ? days[idx - 1] : null;
    const next = idx >= 0 && idx < days.length - 1 ? days[idx + 1] : null;
    const latest = days[days.length - 1];
    const row = GV.rowForDate(date);
    const section = s.currentSection || 'recovery';
    const sectionMeta = CURRENT_SECTIONS.find((x) => x.key === section) || CURRENT_SECTIONS[0];
    const isLatest = date === latest;

    let html = '<div class="view-header"><div>' +
      '<div class="view-title">Current Values</div>' +
      '<div class="view-sub">' + (isLatest ? 'Latest recorded day · ' : 'Browsing saved day · ') + GV.esc(date) + '</div>' +
    '</div></div>';

    html += '<div class="date-nav">' +
      '<button class="nav-btn" data-action="prev-day" ' + (prev ? '' : 'disabled') + ' aria-label="Previous recorded day">‹</button>' +
      '<div class="date-display">' +
        GV.ic('clock', 14) +
        '<span>' + GV.esc(GV.fmtDay(date)) + '</span>' +
        '<span class="dow">' + GV.esc(date) + '</span>' +
        '<input type="date" id="current-date-input" value="' + GV.esc(date) + '" min="' + GV.esc(days[0]) + '" max="' + GV.esc(latest) + '" aria-label="Pick a recorded day">' +
      '</div>' +
      '<button class="nav-btn" data-action="next-day" ' + (next ? '' : 'disabled') + ' aria-label="Next recorded day">›</button>' +
      (isLatest ? '' : '<button class="latest-chip" data-action="latest-day">Latest</button>') +
    '</div>';

    html += '<div class="pill-tabs" style="margin-bottom:12px">' + CURRENT_SECTIONS.map((sec) => (
      '<button class="pill-tab' + (sec.key === section ? ' active' : '') + '" data-action="current-section" data-key="' + sec.key + '">' +
        sec.label + '</button>'
    )).join('') + '</div>';

    html += '<div class="card">' +
      '<div class="row-between mb-8">' +
        '<div class="card-title" style="margin-bottom:0"><span class="title-icon">' + GV.ic(sectionMeta.icon, 13) + '</span>' + GV.esc(sectionMeta.label) + '</div>' +
        '<button class="btn sm ai" data-action="analyze-current">' + GV.ic('spark', 12) + ' Analyze</button>' +
      '</div>' +
      '<div class="tile-grid two">' + renderCurrentTiles(section, row, date) + '</div>' +
      '<div class="hint mt-12">' + (isLatest ? 'Showing the latest recorded day. ' : 'Showing a saved day; value dates never use future readings. ') +
        'Outlier badges compare against your personal trailing 90-day baseline. Tap ⓘ for explanations.</div>' +
    '</div>';

    return html;
  };

  GV.loaders.current = null; // handled in core

  // ---------- Actions ----------
  function setCurrentDate(date) {
    const s = GV.state;
    const days = GV.recordedDays();
    if (!date || !days.includes(date)) {
      GV.toast('No recorded data for that day', 'error');
      GV.updateView();
      return;
    }
    s.currentDate = date;
    GV.updateView();
    GV.ensureBaselines(date);
  }

  GV.actions['open-current-date'] = function (el) {
    const s = GV.state;
    const date = el.dataset.date;
    const section = el.dataset.section || 'recovery';
    if (date) {
      s.currentDate = date;
      s.currentSection = section;
    }
    GV.switchTab('current');
  };

  GV.actions['prev-day'] = function () {
    const days = GV.recordedDays();
    const idx = days.indexOf(GV.state.currentDate);
    if (idx > 0) setCurrentDate(days[idx - 1]);
  };

  GV.actions['next-day'] = function () {
    const days = GV.recordedDays();
    const idx = days.indexOf(GV.state.currentDate);
    if (idx >= 0 && idx < days.length - 1) setCurrentDate(days[idx + 1]);
  };

  GV.actions['latest-day'] = function () {
    const days = GV.recordedDays();
    if (days.length) setCurrentDate(days[days.length - 1]);
  };

  GV.actions['current-section'] = function (el) {
    GV.state.currentSection = el.dataset.key || 'recovery';
    GV.updateView();
  };

  GV.actions['analyze-current'] = function () {
    const s = GV.state;
    const meta = CURRENT_SECTIONS.find((x) => x.key === s.currentSection) || CURRENT_SECTIONS[0];
    GV.openAnalysis({
      scope: 'current',
      focus: meta.key,
      days: 14,
      date: s.currentDate,
      title: 'Current Values · ' + meta.label,
      subtitle: (s.currentDate === GV.latestRecordedDate() ? 'Latest recorded day' : 'Saved day') + ' · ' + GV.fmtDay(s.currentDate) + ' + prior 14 days',
    });
  };

  GV.actions['info'] = function (el) {
    const key = el.dataset.key;
    const titles = {
      body_battery: 'Body Battery', hrv: 'HRV', hrv_weekly: 'HRV weekly average', resting_hr: 'Resting Heart Rate',
      stress: 'Stress', sleep_score: 'Sleep Score', sleep_duration: 'Sleep Duration', sleep_need: 'Sleep Need',
      sleep_stages: 'Sleep Stages', sleep_target: 'Daily Sleep Target', sleep_total: 'Average Total Sleep', naps: 'Naps',
      steps: 'Steps', distance: 'Distance', calories: 'Calories', intensity: 'Intensity Minutes', hydration: 'Hydration',
      floors: 'Floors', training_readiness: 'Training Readiness', training_load: 'Training Load', acwr: 'ACWR',
      vo2: 'VO₂ Max', fitness_age: 'Fitness Age', spo2: 'SpO₂', respiration: 'Respiration', weight: 'Weight',
      bmi: 'BMI', sleep_bb: 'Sleep Body Battery Change', overnight_hr: 'Overnight HR', overnight_hrv: 'Overnight HRV',
    };
    GV.showSheet({ type: 'info', key, title: titles[key] || 'Metric info' });
  };

  GV.actions['baseline-info'] = function (el) {
    GV.showSheet({ type: 'baseline', date: el.dataset.date, key: el.dataset.key });
  };
})();
