/* Garmin Vitals PWA — History & Records, Daily Vitals Detail, Activities + detail sheet. */
(function () {
  'use strict';
  const GV = window.GV;
  const DASH = GV.DASH;

  // ---------- Activity category helpers (same mapping as backend / macOS app) ----------
  function activityCategoryKey(raw) {
    const text = String(raw || '').trim().toLowerCase();
    if (!text) return 'other';
    if (text.includes('run')) return 'running';
    if (text.includes('tennis')) return 'tennis';
    if (text.includes('paddel') || text.includes('padel')) return 'padel';
    if (text.includes('strength') || text.includes('weight') || text.includes('train')) return 'strength';
    if (text.includes('swim')) return 'swimming';
    if (text.includes('walk') || text.includes('hik')) return 'walking';
    if (text.includes('cycl') || text.includes('bik')) return 'cycling';
    if (text.includes('row')) return 'rowing';
    if (text.includes('yoga')) return 'yoga';
    const cleaned = text.replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '');
    return cleaned || 'other';
  }

  const CAT_LABELS = {
    all: 'All', running: 'Running', tennis: 'Tennis', padel: 'Padel', strength: 'Strength',
    swimming: 'Swimming', walking: 'Walking', cycling: 'Cycling', rowing: 'Rowing', yoga: 'Yoga', other: 'Other',
  };
  function catLabel(key) {
    return CAT_LABELS[key] || key.replace(/_/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase());
  }
  function catIcon(key) {
    if (key === 'running' || key === 'walking') return 'run';
    if (key === 'strength') return 'bolt';
    if (key === 'swimming') return 'drop';
    if (key === 'cycling') return 'wind';
    if (key === 'yoga') return 'brain';
    return 'pulse';
  }

  // ---------- Loaders ----------
  GV.loaders.history = async function (force) {
    const s = GV.state;
    if (!force && s.insights && s.historyLoaded) return false;
    s.loading.history = true;
    if (s.tab === 'history') GV.updateView();
    try {
      await Promise.all([GV.ensureInsights(force), GV.ensureHistory(force)]);
      return true;
    } finally {
      s.loading.history = false;
      if (s.tab === 'history') GV.updateView();
    }
  };

  GV.loaders.activities = async function (force) {
    const s = GV.state;
    if (!force && s.activities) return false;
    s.loading.activities = true;
    if (s.tab === 'activities') GV.updateView();
    try {
      const results = await Promise.all([
        GV.api('/api/activities?limit=500'),
        s.bestEfforts ? Promise.resolve(s.bestEfforts) : GV.api('/api/activities/best-efforts').catch(() => null),
      ]);
      s.activities = Array.isArray(results[0]) ? results[0] : [];
      if (results[1]) s.bestEfforts = results[1];
      return true;
    } finally {
      s.loading.activities = false;
      if (s.tab === 'activities') GV.updateView();
    }
  };

  // ---------- HISTORY ----------
  function formatPrValue(pr) {
    const v = pr.value;
    if (!GV.isNum(v)) return DASH;
    const unit = String(pr.unit || '').toLowerCase();
    if (unit.includes('second')) return GV.fmtRace(v);
    if (unit === 'meters' || unit === 'meter') return GV.fmtKm(v, 2);
    if (unit === 'kilometers' || unit === 'km') return GV.num(v, 2) + ' km';
    if (unit === 'steps') return GV.num(v, 0);
    const digits = Math.abs(Number(v) % 1) > 0.001 ? 1 : 0;
    return GV.num(v, digits) + (pr.unit ? ' ' + pr.unit : '');
  }

  function historyDetailHtml(row) {
    const d = row.date || DASH;
    const groups = [
      {
        title: 'Recovery & Training',
        rows: [
          ['Resting HR', GV.fNum(row.resting_hr, 0, 'bpm')],
          ['Min / Max HR', GV.fNum(row.min_hr, 0) + ' / ' + GV.fNum(row.max_hr, 0) + ' bpm'],
          ['HRV Status', row.hrv_status ? GV.esc(row.hrv_status) : DASH],
          ['HRV Last Night', GV.fNum(row.hrv_last_night_avg, 1, 'ms')],
          ['HRV Weekly Avg', GV.fNum(row.hrv_weekly_avg, 1, 'ms')],
          ['HRV 5-min High', GV.fNum(row.hrv_five_min_high, 1, 'ms')],
          ['HRV Baseline', GV.isNum(row.hrv_baseline_low) || GV.isNum(row.hrv_baseline_high)
            ? GV.fNum(row.hrv_baseline_low, 0) + ' – ' + GV.fNum(row.hrv_baseline_high, 0) + ' ms' : DASH],
          ['HRV Feedback', row.hrv_feedback ? GV.esc(row.hrv_feedback) : DASH],
          ['Body Battery', GV.isNum(row.body_battery_current)
            ? GV.num(row.body_battery_current, 0) + ' / 100 (high ' + GV.fNum(row.body_battery_high, 0) + ' · low ' + GV.fNum(row.body_battery_low, 0) + ')' : DASH],
          ['BB Charged / Drained', (GV.isNum(row.body_battery_charged) || GV.isNum(row.body_battery_drained))
            ? '+' + GV.fNum(row.body_battery_charged, 0) + ' / −' + GV.fNum(row.body_battery_drained, 0) : DASH],
          ['Stress Avg / Max', GV.isNum(row.stress_avg) ? GV.num(row.stress_avg, 0) + ' / ' + GV.fNum(row.stress_max, 0) : DASH],
          ['Stress Duration', GV.isNum(row.stress_rest_sec)
            ? 'Rest ' + GV.fmtDur(row.stress_rest_sec) + ' · Low ' + GV.fmtDur(row.stress_low_sec) + ' · Med ' + GV.fmtDur(row.stress_medium_sec) + ' · High ' + GV.fmtDur(row.stress_high_sec) : DASH],
          ['Stress Activity Time', row.stress_activity_sec != null ? GV.fmtDur(row.stress_activity_sec) : DASH],
          ['Training Readiness', GV.isNum(row.training_readiness) ? GV.num(row.training_readiness, 0) + ' / 100' : DASH],
          ['Readiness Level', row.readiness_level ? GV.esc(row.readiness_level) : DASH],
          ['Readiness Feedback', row.readiness_feedback ? GV.esc(row.readiness_feedback) : DASH],
          ['Training Status', row.training_status ? GV.esc(row.training_status) : DASH],
          ['Acute / Chronic Load', GV.isNum(row.acute_load) || GV.isNum(row.chronic_load)
            ? GV.fNum(row.acute_load, 0) + ' / ' + GV.fNum(row.chronic_load, 0) : DASH],
          ['ACWR', GV.isNum(row.acwr_percent) ? GV.num(row.acwr_percent, 0) + '%' + (row.acwr_status ? ' · ' + GV.esc(row.acwr_status) : '') : DASH],
        ],
      },
      {
        title: 'Sleep',
        rows: [
          ['Sleep Score', GV.isNum(row.sleep_score) ? GV.num(row.sleep_score, 0) + ' / 100' + (row.sleep_quality ? ' · ' + GV.esc(row.sleep_quality) : '') : DASH],
          ['Sleep Duration', GV.fmtDur(row.sleep_duration_sec)],
          ['Sleep Need', GV.fmtMin(row.sleep_need_min)],
          ['Sleep Window', (row.sleep_start || row.sleep_end) ? GV.fmtClock(row.sleep_start) + ' → ' + GV.fmtClock(row.sleep_end) : DASH],
          ['Deep / Light', GV.fmtDur(row.sleep_deep_sec) + ' / ' + GV.fmtDur(row.sleep_light_sec)],
          ['REM / Awake', GV.fmtDur(row.sleep_rem_sec) + ' / ' + GV.fmtDur(row.sleep_awake_sec)],
          ['Overnight HR', GV.fNum(row.sleep_avg_hr, 0, 'bpm')],
          ['Overnight HRV', GV.fNum(row.sleep_avg_hrv, 1, 'ms')],
          ['Overnight Respiration', GV.fNum(row.sleep_avg_respiration, 1, 'br/min')],
          ['Overnight SpO₂', GV.isNum(row.sleep_spo2) ? GV.num(row.sleep_spo2, 0) + '%' : DASH],
          ['Skin Temp', GV.fNum(row.skin_temp_c, 1, '°C')],
          ['Sleep BB Change', GV.fNum(row.sleep_bb_change, 0)],
          ['Naps', row.nap_count != null ? GV.num(row.nap_count, 0) + ' · ' + GV.fmtDur(row.nap_total_sec) : DASH],
        ],
      },
      {
        title: 'Activity & Energy',
        rows: [
          ['Steps', GV.isNum(row.steps) ? GV.num(row.steps, 0) + (row.steps_goal != null ? ' / ' + GV.num(row.steps_goal, 0) + ' goal' : '') : DASH],
          ['Distance', GV.fNum(row.distance_m, 0, 'm')],
          ['Floors Up / Down', GV.fNum(row.floors_up, 0) + ' / ' + GV.fNum(row.floors_down, 0)],
          ['Intensity Minutes', GV.isNum(row.intensity_moderate_min) || GV.isNum(row.intensity_vigorous_min)
            ? 'Mod ' + GV.fNum(row.intensity_moderate_min, 0) + ' · Vig ' + GV.fNum(row.intensity_vigorous_min, 0) + ' · Goal ' + GV.fNum(row.intensity_goal_min, 0) : DASH],
          ['Calories Active', GV.fNum(row.calories_active, 0, 'kcal')],
          ['Calories Total', GV.fNum(row.calories_total, 0, 'kcal')],
          ['Resting Calories', GV.fNum(row.resting_calories, 0, 'kcal')],
          ['Hydration', GV.isNum(row.hydration_ml) ? GV.num(row.hydration_ml, 0) + ' mL' + (row.hydration_goal_ml != null ? ' / ' + GV.num(row.hydration_goal_ml, 0) + ' goal' : '') : DASH],
          ['Respiration Avg', GV.fNum(row.respiration_avg, 1, 'br/min')],
          ['Respiration Range', GV.isNum(row.respiration_min) || GV.isNum(row.respiration_max)
            ? GV.fNum(row.respiration_min, 0) + ' – ' + GV.fNum(row.respiration_max, 0) + ' br/min' : DASH],
          ['SpO₂ Avg', GV.isNum(row.spo2_avg) ? GV.num(row.spo2_avg, 0) + '%' : DASH],
        ],
      },
      {
        title: 'Cardio & Body',
        rows: [
          ['VO₂ Max', GV.fNum(row.vo2_max, 1, 'mL/kg/min')],
          ['Fitness Age', GV.fNum(row.fitness_age, 1, 'yrs')],
        ],
      },
    ];

    let html = '';
    groups.forEach((g) => {
      html += '<div class="detail-group"><h3>' + esc(g.title) + '</h3><div class="card flat" style="padding:4px 12px;margin-bottom:0">' +
        g.rows.map((r) => GV.detailRow(r[0], esc(String(r[1])))).join('') + '</div></div>';
    });
    const naps = Array.isArray(row.naps) ? row.naps : [];
    if (naps.length) {
      html += '<div class="detail-group"><h3>Naps</h3><div class="card flat" style="padding:8px 12px;margin-bottom:0">' +
        naps.map((n) => {
          const source = n.source_label || (n.source === 0 ? 'Auto-detected' : n.source === 2 ? 'Manual' : 'Nap');
          return '<div class="detail-row"><span class="dl">' + esc(GV.fmtClock(n.start_local || n.start_gmt)) + '–' + esc(GV.fmtClock(n.end_local || n.end_gmt)) + '</span>' +
            '<span class="dv">' + esc(GV.fmtDur(n.duration_sec)) + ' · ' + esc(source) + '</span></div>';
        }).join('') + '</div></div>';
    }
    return html;
  }

  function esc(s) { return GV.esc(s); }

  GV.views.history = function () {
    const s = GV.state;
    if (!s.insights || !s.historyLoaded) return GV.loadingHtml('Loading history…');
    const arch = s.insights.archive || {};
    const ins = s.insights;
    const days = GV.recordedDays();
    if (!s.detailDate || !days.includes(s.detailDate)) {
      s.detailDate = days.length ? days[days.length - 1] : (arch.last_date || null);
    }
    const detailRow = s.detailDate ? GV.rowForDate(s.detailDate) : {};

    let html = '<div class="view-header"><div>' +
      '<div class="view-title">History & Records</div>' +
      '<div class="view-sub">' + esc((arch.first_date || DASH) + ' → ' + (arch.last_date || DASH)) + ' · ' + GV.num(arch.total_days || 0, 0) + ' days archived</div>' +
    '</div><button class="btn sm ai" data-action="analyze-history">' + GV.ic('spark', 12) + ' Analyze</button></div>';

    html += '<div class="card">' +
      '<div class="card-title"><span class="title-icon">' + GV.ic('clock', 13) + '</span>All-Time Archive</div>' +
      '<div class="tile-grid">' +
        GV.tile({ label: 'Days Archived', value: GV.num(arch.total_days || 0, 0), accent: 'green', sub: (arch.first_date || DASH) + ' → ' + (arch.last_date || DASH) }) +
        GV.tile({ label: 'Total Steps', value: GV.num(arch.total_steps || 0, 0), accent: 'sky', sub: 'Across all days' }) +
        GV.tile({ label: 'Total Distance', value: GV.fmtKm(arch.total_distance_m, 1), accent: 'indigo', sub: 'Daily walking / running' }) +
        GV.tile({ label: 'Active Calories', value: GV.num(arch.total_calories_active || 0, 0), unit: 'kcal', accent: 'amber', info: 'calories', sub: 'All-time active burn' }) +
        GV.tile({ label: 'Sleep Logged', value: GV.fmtDur(arch.total_sleep_sec), accent: 'violet', info: 'sleep_duration', sub: GV.num(arch.sleep_nights || 0, 0) + ' nights' }) +
        GV.tile({ label: 'Naps', value: GV.num(arch.total_naps || 0, 0), accent: 'amber', info: 'naps', sub: GV.fmtDur(arch.total_nap_sec) + ' over ' + GV.num(arch.nap_days || 0, 0) + ' days' }) +
        GV.tile({ label: 'Activities', value: GV.num(arch.total_activities || 0, 0), accent: 'green', sub: GV.fmtKm(arch.total_activity_distance_m, 1) + ' total' }) +
        GV.tile({ label: 'Activity Time', value: GV.fmtDur(arch.total_activity_duration_sec), accent: 'sky', sub: GV.num(arch.total_activity_calories || 0, 0) + ' kcal burned' }) +
        GV.tile({ label: 'Weigh-ins', value: GV.num(arch.total_weigh_ins || 0, 0), accent: 'violet', info: 'weight', sub: 'Scale + manual entries' }) +
        GV.tile({ label: 'Personal Records', value: GV.num(arch.total_personal_records || 0, 0), accent: 'amber', sub: 'Garmin PRs' }) +
      '</div>' +
    '</div>';

    // Race predictions
    const race = ins.race_predictions;
    html += '<div class="card">' +
      '<div class="card-title"><span class="title-icon">' + GV.ic('trophy', 13) + '</span>Race Predictions' +
        (race && race.date ? '<span class="badge" style="margin-left:auto;text-transform:none;letter-spacing:0">' + esc(race.date) + '</span>' : '') +
      '</div>';
    if (race) {
      html += '<div class="tile-grid">' +
        GV.tile({ label: '5K', value: GV.fmtRace(race.time5k), accent: 'green' }) +
        GV.tile({ label: '10K', value: GV.fmtRace(race.time10k), accent: 'sky' }) +
        GV.tile({ label: 'Half Marathon', value: GV.fmtRace(race.time_half_marathon), accent: 'violet' }) +
        GV.tile({ label: 'Marathon', value: GV.fmtRace(race.time_marathon), accent: 'amber' }) +
      '</div>';
    } else {
      html += '<div class="hint">No race predictions stored yet.</div>';
    }
    html += '</div>';

    // Personal records
    const prs = ins.personal_records || [];
    html += '<div class="card">' +
      '<div class="card-title"><span class="title-icon">' + GV.ic('trophy', 13) + '</span>Personal Records</div>';
    if (prs.length) {
      html += '<div class="stack">' + prs.map((pr) => (
        '<div class="row-card">' +
          '<div class="row-icon">' + GV.ic('trophy', 15) + '</div>' +
          '<div class="row-main"><div class="row-title">' + esc(pr.label || 'Record') + '</div>' +
            '<div class="row-sub">' + esc((pr.activity_type || 'activity') + (pr.achieved_at ? ' · ' + GV.fmtShort(pr.achieved_at) : '') + (pr.activity_name ? ' · ' + pr.activity_name : '')) + '</div></div>' +
          '<div class="row-right"><div class="row-value">' + esc(formatPrValue(pr)) + '</div></div>' +
        '</div>'
      )).join('') + '</div>';
    } else {
      html += '<div class="hint">No personal records synced yet.</div>';
    }
    html += '</div>';

    // Body & weight
    const body = (ins.body_composition || []).slice().sort((a, b) => (a.calendar_date < b.calendar_date ? 1 : -1));
    html += '<div class="card">' +
      '<div class="card-title"><span class="title-icon">' + GV.ic('weight', 13) + '</span>Body & Weight History</div>';
    if (body.length) {
      html += '<div class="stack">' + body.map((b) => (
        '<div class="row-card">' +
          '<div class="row-icon">' + GV.ic('weight', 15) + '</div>' +
          '<div class="row-main"><div class="row-title">' + GV.fNum(b.weight_kg, 1, 'kg') + '</div>' +
            '<div class="row-sub">' + esc(b.calendar_date) + (b.bmi != null ? ' · BMI ' + GV.num(b.bmi, 1) : '') + (b.body_fat_pct != null ? ' · fat ' + GV.num(b.body_fat_pct, 1) + '%' : '') + '</div></div>' +
          '<div class="row-right"><div class="row-note">' + esc(b.source || '') + '</div></div>' +
        '</div>'
      )).join('') + '</div>';
    } else {
      html += '<div class="hint">No weigh-ins stored yet.</div>';
    }
    html += '</div>';

    // Daily Vitals Detail
    html += '<div class="section-head"><div><h2>Daily Vitals Detail</h2><div class="sub">Every stored Garmin field for any archived day</div></div></div>';
    html += '<div class="card">' +
      '<div class="date-nav" style="margin-bottom:10px">' +
        '<button class="nav-btn" data-action="detail-prev" ' + (days.indexOf(s.detailDate) <= 0 ? 'disabled' : '') + '>‹</button>' +
        '<div class="date-display">' + GV.ic('clock', 14) + '<span>' + esc(GV.fmtDay(s.detailDate)) + '</span>' +
          '<span class="dow">' + esc(s.detailDate || '') + '</span>' +
          '<input type="date" id="detail-date-input" value="' + esc(s.detailDate || '') + '" min="' + esc(days[0] || '') + '" max="' + esc(days[days.length - 1] || '') + '">' +
        '</div>' +
        '<button class="nav-btn" data-action="detail-next" ' + (days.indexOf(s.detailDate) >= days.length - 1 ? 'disabled' : '') + '>›</button>' +
      '</div>' +
      historyDetailHtml(detailRow) +
    '</div>';

    return html;
  };

  // ---------- ACTIVITIES ----------
  function summarize(rows, key) {
    const n = rows.length;
    const sum = (fn) => rows.reduce((a, r) => a + (Number(fn(r)) || 0), 0);
    const dist = sum((r) => r.distance_m);
    const dur = sum((r) => r.duration_sec);
    const cal = sum((r) => r.calories);
    const hrRows = rows.filter((r) => GV.isNum(r.avg_hr));
    const avgHr = hrRows.length ? hrRows.reduce((a, r) => a + Number(r.avg_hr), 0) / hrRows.length : null;
    const paces = rows.filter((r) => GV.isNum(r.avg_pace_sec_per_km) && Number(r.avg_pace_sec_per_km) > 0);
    const paceCats = ['running', 'walking', 'hiking'];
    let pace = null;
    if (paceCats.includes(key) && dist > 0 && dur > 0) pace = dur / (dist / 1000);
    else if (paces.length) pace = paces.reduce((a, r) => a + Number(r.avg_pace_sec_per_km), 0) / paces.length;
    const longest = rows.reduce((m, r) => Math.max(m, Number(r.distance_m) || 0), 0);
    const elevation = sum((r) => r.elevation_gain_m);
    return {
      count: n, distance: dist, duration: dur, calories: cal, avgHr, pace,
      avgDuration: n ? dur / n : null, longest, elevation,
    };
  }

  function trackSvg(track) {
    const pts = (track || []).filter((p) => Array.isArray(p) && p.length >= 2 && GV.isNum(p[0]) && GV.isNum(p[1]));
    if (pts.length < 2) return '';
    let minLat = Infinity, maxLat = -Infinity, minLon = Infinity, maxLon = -Infinity;
    pts.forEach((p) => {
      const lat = Number(p[0]), lon = Number(p[1]);
      if (lat < minLat) minLat = lat;
      if (lat > maxLat) maxLat = lat;
      if (lon < minLon) minLon = lon;
      if (lon > maxLon) maxLon = lon;
    });
    const W = 600, H = 250, pad = 18;
    const cosLat = Math.cos(((minLat + maxLat) / 2) * Math.PI / 180) || 1;
    const xSpan = Math.max((maxLon - minLon) * cosLat, 1e-7);
    const ySpan = Math.max(maxLat - minLat, 1e-7);
    const scale = Math.min((W - 2 * pad) / xSpan, (H - 2 * pad) / ySpan);
    const offX = (W - xSpan * scale) / 2;
    const offY = (H - ySpan * scale) / 2;
    const px = (p) => offX + ((Number(p[1]) - minLon) * cosLat) * scale;
    const py = (p) => H - offY - (Number(p[0]) - minLat) * scale;
    const step = Math.max(1, Math.ceil(pts.length / 1200));
    const sampled = pts.filter((p, i) => i % step === 0 || i === pts.length - 1);
    const points = sampled.map((p) => px(p).toFixed(1) + ',' + py(p).toFixed(1)).join(' ');
    const start = sampled[0], end = sampled[sampled.length - 1];
    return '<svg viewBox="0 0 ' + W + ' ' + H + '" preserveAspectRatio="xMidYMid meet" role="img" aria-label="GPS route">' +
      '<rect width="' + W + '" height="' + H + '" fill="#0b1119"/>' +
      '<polyline points="' + points + '" fill="none" stroke="#42d392" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round" opacity="0.95"/>' +
      '<circle cx="' + px(start).toFixed(1) + '" cy="' + py(start).toFixed(1) + '" r="5" fill="#42d392" stroke="#0b1119" stroke-width="2"/>' +
      '<circle cx="' + px(end).toFixed(1) + '" cy="' + py(end).toFixed(1) + '" r="5" fill="#ff6b81" stroke="#0b1119" stroke-width="2"/>' +
      '</svg>';
  }

  GV.views.activities = function () {
    const s = GV.state;
    if (!s.activities) return GV.loadingHtml('Loading activities…');
    const acts = s.activities || [];
    if (!acts.length) return GV.emptyHtml('No activities yet', 'Sync Garmin data to pull your recorded sessions.');

    const counts = {};
    acts.forEach((a) => {
      const k = activityCategoryKey(a.activity_type);
      counts[k] = (counts[k] || 0) + 1;
    });
    const cats = [{ key: 'all', label: 'All', count: acts.length }];
    Object.keys(counts).sort((a, b) => counts[b] - counts[a]).forEach((k) => {
      cats.push({ key: k, label: catLabel(k), count: counts[k] });
    });
    if (!cats.some((c) => c.key === s.activityCategory)) s.activityCategory = 'all';
    const selectedKey = s.activityCategory;
    const filtered = acts.filter((a) => selectedKey === 'all' || activityCategoryKey(a.activity_type) === selectedKey);
    const filteredAsc = filtered.slice().sort((a, b) => (a.start_time < b.start_time ? -1 : 1));
    const summary = summarize(filtered, selectedKey);
    const selLabel = catLabel(selectedKey);

    let html = '<div class="view-header"><div>' +
      '<div class="view-title">Activity Analysis</div>' +
      '<div class="view-sub">' + acts.length + ' sessions archived · ' + selLabel + '</div>' +
    '</div></div>';

    html += '<div class="pill-tabs">' + cats.map((c) => (
      '<button class="pill-tab' + (c.key === selectedKey ? ' active' : '') + '" data-action="activity-category" data-key="' + esc(c.key) + '">' +
        esc(c.label) + ' <span class="faint">' + c.count + '</span></button>'
    )).join('') + '</div>';

    // Summary card
    html += '<div class="card">' +
      '<div class="row-between mb-8">' +
        '<div class="card-title" style="margin:0"><span class="title-icon">' + GV.ic(catIcon(selectedKey), 13) + '</span>' + esc(selLabel) + ' Summary</div>' +
        '<button class="btn sm ai" data-action="analyze-activity-type">' + GV.ic('spark', 12) + ' Analyze with AI</button>' +
      '</div>' +
      '<div class="tile-grid">' +
        GV.tile({ label: 'Sessions', value: GV.num(summary.count, 0), accent: 'green', sub: selectedKey === 'all' ? 'All activity types' : selLabel }) +
        GV.tile({ label: 'Total Distance', value: summary.distance > 0 ? GV.fmtKm(summary.distance, 1) : DASH, accent: 'sky', sub: 'Across sessions' }) +
        GV.tile({ label: 'Total Time', value: summary.duration > 0 ? GV.fmtDur(summary.duration) : DASH, accent: 'indigo', sub: 'Moving / recorded time' }) +
        GV.tile({ label: 'Active Calories', value: summary.calories > 0 ? GV.num(summary.calories, 0) : DASH, unit: summary.calories > 0 ? 'kcal' : '', accent: 'amber', info: 'calories', sub: 'Total burn' }) +
        GV.tile({ label: 'Avg Session', value: summary.avgDuration ? GV.fmtDur(summary.avgDuration) : DASH, accent: 'violet', sub: 'Duration per session' }) +
        GV.tile({ label: 'Avg HR', value: GV.isNum(summary.avgHr) ? GV.num(summary.avgHr, 0) : DASH, unit: GV.isNum(summary.avgHr) ? 'bpm' : '', accent: 'rose', sub: 'Session average' }) +
        (summary.pace ? GV.tile({ label: 'Weighted Pace', value: GV.fmtPace(summary.pace), accent: 'green', sub: selectedKey === 'all' ? 'From recorded paces' : 'Time / distance' }) : '') +
        GV.tile({ label: 'Longest', value: summary.longest > 0 ? GV.fmtKm(summary.longest, 2) : DASH, accent: 'sky', sub: 'Single session' }) +
        GV.tile({ label: 'Elevation Gain', value: summary.elevation > 0 ? GV.num(summary.elevation, 0) + ' m' : DASH, accent: 'amber', sub: 'Total climbed' }) +
      '</div>' +
    '</div>';

    // Charts (2+ sessions)
    if (filteredAsc.length >= 2) {
      html += '<div class="card chart-card">' +
        '<div class="card-title"><span class="title-icon">' + GV.ic('chart', 13) + '</span>Session Duration</div>' +
        GV.charts.bar(filteredAsc, (r) => r.duration_sec, '#42d392', { height: 130, name: 'Duration', fmtY: (v) => GV.num(v / 60, 0) + 'm', fmt: (v) => GV.fmtDur(v) }) +
      '</div>';
      if (filteredAsc.some((r) => GV.isNum(r.avg_hr))) {
        html += '<div class="card chart-card">' +
          '<div class="card-title"><span class="title-icon">' + GV.ic('heart', 13) + '</span>Average Heart Rate</div>' +
          GV.charts.bar(filteredAsc, (r) => r.avg_hr, '#ff6b81', { height: 130, name: 'Avg HR', fmtY: (v) => GV.num(v, 0), fmt: (v) => GV.num(v, 0) + ' bpm' }) +
        '</div>';
      }
    }

    // Best efforts
    const be = s.bestEfforts;
    if (be && Array.isArray(be.targets) && be.targets.length) {
      html += '<div class="card">' +
        '<div class="card-title"><span class="title-icon">' + GV.ic('trophy', 13) + '</span>Best Efforts' +
          '<span class="badge" style="margin-left:auto;text-transform:none;letter-spacing:0">' + (be.recent_days || 90) + '-day recent</span>' +
        '</div><div class="stack">' +
        be.targets.map((t) => {
          const all = t.all_time, rec = t.recent;
          return '<div class="row-card">' +
            '<div class="row-icon">' + GV.ic('trophy', 15) + '</div>' +
            '<div class="row-main"><div class="row-title">' + esc(t.label) + '</div>' +
              '<div class="row-sub">' + (all ? 'All-time ' + GV.fmtRace(all.time_sec) + ' · ' + GV.fmtPace(all.pace_sec_per_km) + (all.date ? ' · ' + GV.fmtShort(all.date) : '') : 'No time recorded') + '</div></div>' +
            '<div class="row-right"><div class="row-value">' + (rec ? GV.fmtRace(rec.time_sec) : DASH) + '</div><div class="row-note">recent</div></div>' +
          '</div>';
        }).join('') + '</div>' +
        '<div class="hint mt-8">Computed on your server from stored running laps' + (be.activities_with_splits != null ? ' · ' + be.activities_with_splits + ' activities with splits' : '') + '.</div>' +
      '</div>';
    }

    // Session list
    html += '<div class="section-head"><div><h2>' + esc(selLabel) + ' Sessions</h2><div class="sub">Tap a session for splits, HR zones, route and weather</div></div></div>';
    html += '<div class="stack">' + filtered.map((a) => {
      const key = activityCategoryKey(a.activity_type);
      const bits = [];
      if (a.distance_m > 0) bits.push(GV.fmtKm(a.distance_m, 2));
      if (a.duration_sec > 0) bits.push(GV.fmtDur(a.duration_sec));
      if (a.avg_pace_sec_per_km > 0) bits.push(GV.fmtPace(a.avg_pace_sec_per_km));
      if (a.avg_hr != null) bits.push('HR ' + GV.num(a.avg_hr, 0));
      if (a.calories != null) bits.push(GV.num(a.calories, 0) + ' kcal');
      return '<div class="row-card" style="padding:0">' +
        '<button class="row-btn" data-action="open-activity" data-id="' + esc(a.activity_id) + '">' +
          '<div class="row-icon">' + GV.ic(catIcon(key), 16) + '</div>' +
          '<div class="row-main"><div class="row-title">' + esc(a.name || catLabel(key)) + '</div>' +
            '<div class="row-sub">' + esc(GV.fmtDay(a.date) + ' · ' + bits.join(' · ')) + '</div></div>' +
        '</button>' +
        '<button class="icon-btn" style="margin-right:10px;flex-shrink:0" data-action="analyze-activity" data-id="' + esc(a.activity_id) + '" aria-label="Analyze session">' + GV.ic('spark', 15) + '</button>' +
      '</div>';
    }).join('') + '</div>';

    return html;
  };

  // Expose chart helpers for activities (from averages-trends.js)
  GV.charts.bar = function (rows, get, color, opts) {
    return GV._barChart(rows, get, color, opts);
  };

  // ---------- Activity detail ----------
  function openActivityDetail(id) {
    const s = GV.state;
    s.sheet = { type: 'activity', id };
    if (!s.activityDetails.has(id)) {
      s.activityDetails.set(id, { loading: true });
      GV.updateOverlay();
      GV.api('/api/activities/' + encodeURIComponent(id)).then((data) => {
        s.activityDetails.set(id, { data });
        if (s.sheet && s.sheet.type === 'activity' && s.sheet.id === id) GV.updateOverlay();
      }).catch((err) => {
        s.activityDetails.set(id, { error: err.message || 'Could not load activity' });
        if (s.sheet && s.sheet.type === 'activity' && s.sheet.id === id) GV.updateOverlay();
      });
    }
    GV.updateOverlay();
  }

  GV.sheets.activity = function (sheet) {
    const entry = GV.state.activityDetails.get(sheet.id);
    if (!entry || entry.loading) {
      return GV.sheetFrame('Activity', '<div class="loading-block"><div class="spinner sm"></div><span>Loading session…</span></div>');
    }
    if (entry.error) {
      return GV.sheetFrame('Activity', '<div class="empty"><strong>Could not load activity</strong>' + esc(entry.error) + '</div>');
    }
    const d = entry.data || {};
    const a = d.activity || {};
    const w = d.weather;
    const key = activityCategoryKey(a.activity_type);
    const title = a.name || catLabel(key);
    const bits = [];
    if (a.distance_m > 0) bits.push(GV.fmtKm(a.distance_m, 2) + ' distance');
    if (a.duration_sec > 0) bits.push(GV.fmtDur(a.duration_sec) + ' time');
    if (a.avg_hr != null) bits.push('HR ' + GV.num(a.avg_hr, 0));

    let body = '<p class="hint" style="margin-top:-6px">' + esc(GV.fmtDay(a.date) + ' · ' + bits.join(' · ')) + '</p>';

    body += '<div class="tile-grid">' +
      GV.tile({ label: 'Distance', value: a.distance_m > 0 ? GV.fmtKm(a.distance_m, 2) : DASH, accent: 'sky' }) +
      GV.tile({ label: 'Duration', value: a.duration_sec > 0 ? GV.fmtDur(a.duration_sec) : DASH, accent: 'green' }) +
      GV.tile({ label: 'Avg HR', value: GV.fNum(a.avg_hr, 0), unit: a.avg_hr != null ? 'bpm' : '', accent: 'rose', sub: 'Max ' + GV.fNum(a.max_hr, 0) + ' bpm' }) +
      GV.tile({ label: 'Calories', value: GV.fNum(a.calories, 0), unit: a.calories != null ? 'kcal' : '', accent: 'amber' }) +
      GV.tile({ label: 'Avg Pace', value: GV.fmtPace(a.avg_pace_sec_per_km), accent: 'violet' }) +
      GV.tile({ label: 'Elevation Gain', value: GV.isNum(a.elevation_gain_m) ? GV.num(a.elevation_gain_m, 0) + ' m' : DASH, accent: 'indigo' }) +
    '</div>';

    body += '<div class="sheet-actions" style="margin-bottom:12px">' +
      '<button class="btn ai" data-action="analyze-activity" data-id="' + esc(a.activity_id) + '">' + GV.ic('spark', 14) + ' Analyze this session</button>' +
    '</div>';

    // Map
    if (Array.isArray(d.track) && d.track.length > 1) {
      body += '<div class="card-title" style="margin-top:4px">Route</div>' +
        '<div class="map-wrap">' + trackSvg(d.track) + '</div>';
    }

    // Weather
    if (w) {
      const bitsW = [];
      if (w.condition) bitsW.push(w.condition);
      if (GV.isNum(w.temperature_c)) bitsW.push(GV.num(w.temperature_c, 1) + '°C');
      if (GV.isNum(w.apparent_temperature_c)) bitsW.push('feels ' + GV.num(w.apparent_temperature_c, 1) + '°C');
      if (GV.isNum(w.humidity_pct)) bitsW.push('humidity ' + GV.num(w.humidity_pct, 0) + '%');
      if (GV.isNum(w.wind_speed_kmh)) bitsW.push('wind ' + GV.num(w.wind_speed_kmh, 1) + ' km/h');
      const aqi = w.us_aqi != null ? w.us_aqi : w.european_aqi;
      if (aqi != null) bitsW.push('AQI ' + GV.num(aqi, 0));
      if (GV.isNum(w.pm25)) bitsW.push('PM2.5 ' + GV.num(w.pm25, 0));
      body += '<div class="card-title" style="margin-top:12px">Conditions</div>' +
        '<div class="detail-group"><div class="card flat" style="padding:6px 12px">' +
          GV.detailRow('Weather', esc(bitsW.join(' · ') || DASH)) +
          (GV.isNum(w.heat_penalty_pct) ? GV.detailRow('Heat penalty', GV.num(w.heat_penalty_pct, 1) + '%') : '') +
          (GV.isNum(w.adjusted_pace_sec_per_km) ? GV.detailRow('Heat-adjusted pace', GV.fmtPace(w.adjusted_pace_sec_per_km)) : '') +
        '</div></div>';
    }

    // HR zones
    if (Array.isArray(d.hr_zones) && d.hr_zones.length) {
      body += '<div class="card-title" style="margin-top:4px">Heart Rate Zones</div><div class="detail-group"><div class="card flat" style="padding:10px 12px">' +
        d.hr_zones.map((z) => {
          const pct = Math.max(0, Math.min(100, Number(z.percent) || 0));
          return '<div class="hr-zone"><span class="zlabel">' + esc(z.label || ('Z' + z.zone)) + '</span>' +
            '<span class="zbar"><span style="width:' + pct + '%"></span></span>' +
            '<span class="zval">' + GV.fmtDur(z.seconds) + ' · ' + GV.num(z.percent || 0, 1) + '%</span></div>';
        }).join('') + '</div></div>';
    }

    // Splits
    if (Array.isArray(d.splits) && d.splits.length) {
      body += '<div class="card-title" style="margin-top:4px">Splits</div>' +
        '<div style="overflow-x:auto"><table class="split-table"><thead><tr>' +
          '<th>#</th><th>Dist</th><th>Time</th><th>Pace</th><th>HR</th>' +
        '</tr></thead><tbody>' +
        d.splits.map((sp) => (
          '<tr><td>' + sp.index + '</td>' +
          '<td>' + (GV.isNum(sp.distance_m) ? GV.num(sp.distance_m / 1000, 2) + ' km' : DASH) + '</td>' +
          '<td>' + (GV.isNum(sp.duration_sec) ? GV.fmtRace(sp.duration_sec) : DASH) + '</td>' +
          '<td>' + (GV.isNum(sp.pace_sec_per_km) ? GV.fmtPace(sp.pace_sec_per_km).replace('/km', '') : DASH) + '</td>' +
          '<td>' + (GV.isNum(sp.avg_hr) ? GV.num(sp.avg_hr, 0) : DASH) + '</td></tr>'
        )).join('') + '</tbody></table></div>';
    }

    if (!d.has_details && !(d.splits && d.splits.length)) {
      body += '<p class="hint mt-8">Splits, HR zones and GPS track have not been synced for this activity yet. Use Sync activity details in Settings (or normal Sync) to fetch them.</p>';
    }

    return GV.sheetFrame(title, body);
  };

  // ---------- Actions ----------
  GV.actions['analyze-history'] = function () {
    GV.openAnalysis({
      scope: 'history',
      focus: 'all',
      days: 0,
      title: 'History & Records · Archive Analysis',
      subtitle: 'All-time archive totals, records, race predictions and weight',
    });
  };

  GV.actions['detail-prev'] = function () {
    const days = GV.recordedDays();
    const idx = days.indexOf(GV.state.detailDate);
    if (idx > 0) { GV.state.detailDate = days[idx - 1]; GV.updateView(); }
  };

  GV.actions['detail-next'] = function () {
    const days = GV.recordedDays();
    const idx = days.indexOf(GV.state.detailDate);
    if (idx >= 0 && idx < days.length - 1) { GV.state.detailDate = days[idx + 1]; GV.updateView(); }
  };

  GV.actions['activity-category'] = function (el) {
    GV.state.activityCategory = el.dataset.key || 'all';
    GV.updateView();
    window.scrollTo(0, 0);
  };

  GV.actions['analyze-activity-type'] = function () {
    const key = GV.state.activityCategory || 'all';
    GV.openActivityTypeAnalysis(key, catLabel(key));
  };

  GV.actions['open-activity'] = function (el) {
    openActivityDetail(el.dataset.id);
  };

  GV.actions['analyze-activity'] = function (el) {
    const id = el.dataset.id;
    const acts = GV.state.activities || [];
    const act = acts.find((a) => a.activity_id === id);
    const name = act ? (act.name || 'Activity') : 'Activity';
    const date = act && act.date ? GV.fmtShort(act.date) : '';
    GV.openAnalysis({
      scope: 'activity',
      focus: 'activity',
      days: 0,
      activity_id: id,
      title: 'Session Analysis · ' + name,
      subtitle: date ? GV.fmtDay(date) : 'Single activity breakdown',
    });
  };
})();
