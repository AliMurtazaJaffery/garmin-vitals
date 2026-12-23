/* Garmin Vitals PWA — Averages (3D…All + Avg Total Sleep) and Trends (charts). */
(function () {
  'use strict';
  const GV = window.GV;
  const DASH = GV.DASH;

  const TREND_RANGES = [
    { days: 3, label: '3D' }, { days: 7, label: '7D' }, { days: 14, label: '14D' },
    { days: 30, label: '30D' }, { days: 60, label: '60D' }, { days: 90, label: '90D' },
    { days: 180, label: '6M' }, { days: 365, label: '1Y' }, { days: 0, label: 'All' },
  ];

  const TREND_TITLES = {
    hrv_rhr: 'HRV & Resting HR',
    body_battery_stress: 'Body Battery & Stress',
    sleep_stages: 'Sleep Stages',
    steps: 'Steps & Activity',
    sleep_readiness: 'Sleep Score & Training Readiness',
    training_load: 'Training Load',
    weight: 'Weight & Body Composition',
  };

  // ---------- Date slicing ----------
  function isoDate(d) {
    return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0');
  }

  function sliceHistory(days) {
    const rows = GV.state.history || [];
    if (!days || days <= 0) return rows;
    if (!rows.length) return [];
    const latest = GV.parseDate(rows[rows.length - 1].date);
    if (!latest || isNaN(latest)) return rows;
    const cutoff = new Date(latest.getFullYear(), latest.getMonth(), latest.getDate());
    cutoff.setDate(cutoff.getDate() - (days - 1));
    const c = isoDate(cutoff);
    return rows.filter((r) => r.date >= c);
  }

  function cutoffDate(days) {
    const rows = GV.state.history || [];
    const base = rows.length ? GV.parseDate(rows[rows.length - 1].date) : new Date();
    if (!days || days <= 0) return null;
    const d = new Date(base.getFullYear(), base.getMonth(), base.getDate());
    d.setDate(d.getDate() - (days - 1));
    return isoDate(d);
  }

  // ---------- Chart helpers ----------
  function latestValue(rows, get) {
    for (let i = rows.length - 1; i >= 0; i--) {
      const v = get(rows[i]);
      if (GV.isNum(v)) return Number(v);
    }
    return null;
  }

  function lineChart(rows, series, opts) {
    opts = opts || {};
    const W = 600, H = opts.height || 138, padL = 46, padR = 10, padT = 10, padB = 22;
    const n = rows.length;
    const vals = [];
    series.forEach((s) => rows.forEach((r) => { const v = s.get(r); if (GV.isNum(v)) vals.push(Number(v)); }));
    if (!vals.length) return '<div class="chart-empty">No data in this range</div>';
    let min = Math.min.apply(null, vals), max = Math.max.apply(null, vals);
    if (min === max) { const d = Math.abs(min) * 0.1 || 1; min -= d; max += d; }
    const span = max - min;
    min -= span * 0.08; max += span * 0.08;
    const plotW = W - padL - padR, plotH = H - padT - padB;
    const base = padT + plotH;
    const x = (i) => n <= 1 ? padL + plotW / 2 : padL + (i / (n - 1)) * plotW;
    const y = (v) => padT + ((max - v) / (max - min)) * plotH;
    const digits = opts.digits == null ? (Math.abs(max - min) < 10 ? 1 : 0) : opts.digits;
    const fmtY = opts.fmtY || ((v) => GV.num(v, digits));

    let svg = '<svg class="chart-svg" viewBox="0 0 ' + W + ' ' + H + '" preserveAspectRatio="xMidYMid meet" role="img">';
    for (let k = 0; k <= 2; k++) {
      const val = max - (max - min) * (k / 2);
      const yy = padT + plotH * (k / 2);
      svg += '<line x1="' + padL + '" y1="' + yy.toFixed(1) + '" x2="' + (W - padR) + '" y2="' + yy.toFixed(1) + '" stroke="rgba(130,150,173,0.16)" stroke-width="1"/>';
      svg += '<text x="' + (padL - 6) + '" y="' + (yy + 5).toFixed(1) + '" text-anchor="end" fill="#8296ad" font-size="17">' + GV.esc(fmtY(val)) + '</text>';
    }
    const labelIdx = n === 1 ? [0] : [0, Math.floor((n - 1) / 2), n - 1].filter((v, i, a) => a.indexOf(v) === i);
    labelIdx.forEach((i) => {
      const anchor = i === 0 && n > 1 ? 'start' : (i === n - 1 && n > 1 ? 'end' : 'middle');
      svg += '<text x="' + x(i).toFixed(1) + '" y="' + (H - 4) + '" text-anchor="' + anchor + '" fill="#8296ad" font-size="16">' + GV.esc(GV.fmtShort(rows[i].date)) + '</text>';
    });

    series.forEach((s) => {
      let d = '';
      let started = false;
      rows.forEach((r, i) => {
        const v = s.get(r);
        if (GV.isNum(v)) {
          d += (started ? ' L' : 'M') + x(i).toFixed(1) + ' ' + y(Number(v)).toFixed(1);
          started = true;
        } else {
          started = false;
        }
      });
      if (d) svg += '<path d="' + d + '" fill="none" stroke="' + s.color + '" stroke-width="2.6" stroke-linejoin="round" stroke-linecap="round"/>';
      if (n <= 18) {
        rows.forEach((r, i) => {
          const v = s.get(r);
          if (GV.isNum(v)) svg += '<circle cx="' + x(i).toFixed(1) + '" cy="' + y(Number(v)).toFixed(1) + '" r="2.8" fill="' + s.color + '"/>';
        });
      }
    });
    svg += '</svg>';

    let legend = '<div class="chart-legend">';
    series.forEach((s) => {
      const last = latestValue(rows, s.get);
      const formatted = last == null ? DASH : (s.fmt ? s.fmt(last) : GV.num(last, s.digits == null ? digits : s.digits));
      legend += '<span><i style="background:' + s.color + '"></i>' + GV.esc(s.name) +
        ' · <b style="color:var(--text)">' + GV.esc(formatted) + '</b></span>';
    });
    legend += '</div>';
    return svg + legend;
  }

  function barChart(rows, get, color, opts) {
    opts = opts || {};
    const W = 600, H = opts.height || 140, padL = 46, padR = 8, padT = 10, padB = 22;
    const n = rows.length;
    const vals = [];
    rows.forEach((r) => { const v = get(r); if (GV.isNum(v)) vals.push(Number(v)); });
    if (!vals.length) return '<div class="chart-empty">No data in this range</div>';
    let max = Math.max.apply(null, vals);
    if (max <= 0) max = 1;
    const plotW = W - padL - padR, plotH = H - padT - padB;
    const base = padT + plotH;
    const step = n > 0 ? plotW / n : plotW;
    const bw = Math.max(1, Math.min(28, step * 0.68));
    const fmtY = opts.fmtY || ((v) => GV.num(v, 0));

    let svg = '<svg class="chart-svg" viewBox="0 0 ' + W + ' ' + H + '" preserveAspectRatio="xMidYMid meet" role="img">';
    for (let k = 0; k <= 2; k++) {
      const val = max * (1 - k / 2);
      const yy = padT + plotH * (k / 2);
      svg += '<line x1="' + padL + '" y1="' + yy.toFixed(1) + '" x2="' + (W - padR) + '" y2="' + yy.toFixed(1) + '" stroke="rgba(130,150,173,0.16)" stroke-width="1"/>';
      svg += '<text x="' + (padL - 6) + '" y="' + (yy + 5).toFixed(1) + '" text-anchor="end" fill="#8296ad" font-size="17">' + GV.esc(fmtY(val)) + '</text>';
    }
    rows.forEach((r, i) => {
      const v = get(r);
      if (!GV.isNum(v) || Number(v) <= 0) return;
      const h = Math.max(1.5, (Number(v) / max) * plotH);
      const xx = padL + step * i + (step - bw) / 2;
      const yy = base - h;
      svg += '<rect x="' + xx.toFixed(1) + '" y="' + yy.toFixed(1) + '" width="' + bw.toFixed(1) + '" height="' + h.toFixed(1) + '" rx="' + Math.min(3, bw / 2).toFixed(1) + '" fill="' + color + '" opacity="0.88"/>';
    });
    const labelIdx = n === 1 ? [0] : [0, Math.floor((n - 1) / 2), n - 1].filter((v, i, a) => a.indexOf(v) === i);
    labelIdx.forEach((i) => {
      const anchor = i === 0 && n > 1 ? 'start' : (i === n - 1 && n > 1 ? 'end' : 'middle');
      svg += '<text x="' + (padL + step * i + step / 2).toFixed(1) + '" y="' + (H - 4) + '" text-anchor="' + anchor + '" fill="#8296ad" font-size="16">' + GV.esc(GV.fmtShort(rows[i].date)) + '</text>';
    });
    svg += '</svg>';
    const last = latestValue(rows, get);
    const legend = '<div class="chart-legend"><span><i class="sq" style="background:' + color + '"></i>' + GV.esc(opts.name || 'Value') +
      ' · latest <b style="color:var(--text)">' + GV.esc(last == null ? DASH : (opts.fmt ? opts.fmt(last) : fmtY(last))) + '</b></span></div>';
    return svg + legend;
  }

  function sleepStagesChart(rows, selectedDate) {
    const stages = [
      ['sleep_deep_sec', '#4d7cfe'],
      ['sleep_light_sec', '#38bdf8'],
      ['sleep_rem_sec', '#a78bfa'],
      ['sleep_awake_sec', '#f59e0b'],
    ];
    const W = 600, H = 178, padL = 46, padR = 8, padT = 10, padB = 22;
    const n = rows.length;
    const totals = rows.map((r) => stages.reduce((a, st) => a + (Number(r[st[0]]) || 0), 0));
    const max = Math.max.apply(null, [0].concat(totals));
    if (max <= 0) return '<div class="chart-empty">No sleep stage data in this range</div>';
    const plotW = W - padL - padR, plotH = H - padT - padB;
    const base = padT + plotH;
    const step = n > 0 ? plotW / n : plotW;
    const bw = Math.max(2, Math.min(30, step * 0.72));

    let svg = '<svg class="chart-svg" viewBox="0 0 ' + W + ' ' + H + '" preserveAspectRatio="xMidYMid meet" role="img">';
    for (let k = 0; k <= 2; k++) {
      const val = max / 3600 * (1 - k / 2);
      const yy = padT + plotH * (k / 2);
      svg += '<line x1="' + padL + '" y1="' + yy.toFixed(1) + '" x2="' + (W - padR) + '" y2="' + yy.toFixed(1) + '" stroke="rgba(130,150,173,0.16)" stroke-width="1"/>';
      svg += '<text x="' + (padL - 6) + '" y="' + (yy + 5).toFixed(1) + '" text-anchor="end" fill="#8296ad" font-size="17">' + GV.num(val, 1) + 'h</text>';
    }
    rows.forEach((r, i) => {
      const total = totals[i];
      if (total <= 0) return;
      const xx = padL + step * i + (step - bw) / 2;
      let yy = base;
      let group = '<g class="chart-bar-hit' + (selectedDate === r.date ? ' chart-bar selected' : '') + '" data-action="sleep-bar" data-date="' + GV.esc(r.date) + '">';
      group += '<rect x="' + (xx - 2).toFixed(1) + '" y="' + padT + '" width="' + (bw + 4).toFixed(1) + '" height="' + plotH + '" fill="transparent"/>';
      stages.forEach((st) => {
        const v = Number(r[st[0]]) || 0;
        if (v <= 0) return;
        const h = (v / max) * plotH;
        yy -= h;
        group += '<rect x="' + xx.toFixed(1) + '" y="' + yy.toFixed(1) + '" width="' + bw.toFixed(1) + '" height="' + Math.max(0.8, h).toFixed(1) + '" fill="' + st[1] + '"/>';
      });
      group += '</g>';
      svg += group;
    });
    const labelIdx = n === 1 ? [0] : [0, Math.floor((n - 1) / 2), n - 1].filter((v, i, a) => a.indexOf(v) === i);
    labelIdx.forEach((i) => {
      const anchor = i === 0 && n > 1 ? 'start' : (i === n - 1 && n > 1 ? 'end' : 'middle');
      svg += '<text x="' + (padL + step * i + step / 2).toFixed(1) + '" y="' + (H - 4) + '" text-anchor="' + anchor + '" fill="#8296ad" font-size="16">' + GV.esc(GV.fmtShort(rows[i].date)) + '</text>';
    });
    svg += '</svg>';

    const legend = '<div class="chart-legend">' +
      '<span><i class="sq" style="background:#4d7cfe"></i>Deep</span>' +
      '<span><i class="sq" style="background:#38bdf8"></i>Light</span>' +
      '<span><i class="sq" style="background:#a78bfa"></i>REM</span>' +
      '<span><i class="sq" style="background:#f59e0b"></i>Awake</span>' +
      '<span class="faint">· tap a bar for details</span></div>';

    let detail = '';
    if (selectedDate) {
      const r = rows.find((x) => x.date === selectedDate);
      if (r) {
        detail = '<div class="sleep-detail-box">' +
          '<b>' + GV.fmtDay(r.date) + '</b> · Sleep ' + GV.fmtDur(r.sleep_duration_sec) +
          ' · Score ' + GV.esc(r.sleep_score == null ? DASH : r.sleep_score) +
          ' · Need ' + GV.fmtMin(r.sleep_need_min) + '<br>' +
          'Deep ' + GV.fmtDur(r.sleep_deep_sec) + ' · Light ' + GV.fmtDur(r.sleep_light_sec) +
          ' · REM ' + GV.fmtDur(r.sleep_rem_sec) + ' · Awake ' + GV.fmtDur(r.sleep_awake_sec) +
          '</div>';
      }
    }
    return svg + legend + detail;
  }

  function chartSub(text) {
    return '<div class="tiny muted" style="margin:9px 0 1px;letter-spacing:.3px;font-weight:600">' + GV.esc(text) + '</div>';
  }

  // ---------- AVERAGES ----------
  GV.loaders.averages = async function (force) {
    const s = GV.state;
    if (!force && s.averages) return false;
    s.loading.averages = true;
    if (s.tab === 'averages') GV.updateView();
    try {
      s.averages = await GV.api('/api/averages');
      return true;
    } finally {
      s.loading.averages = false;
      if (s.tab === 'averages') GV.updateView();
    }
  };

  function avgTile(label, value, unit, sub, accent, info, badge) {
    return GV.tile({ label, value, unit, sub, accent, info, badge });
  }

  function totalSleepPanel(iv) {
    const sleepDays = iv.total_sleep_days == null ? 0 : iv.total_sleep_days;
    const napDays = iv.nap_days == null ? 0 : iv.nap_days;
    const avgNight = Number(iv.avg_total_night_sleep_sec) || 0;
    const avgNap = Number(iv.avg_total_nap_sec) || 0;
    const avgTotal = GV.isNum(iv.avg_total_sleep_sec) ? Number(iv.avg_total_sleep_sec) : (avgNight + avgNap);
    const avgTarget = GV.isNum(iv.avg_sleep_need_min) ? Number(iv.avg_sleep_need_min) * 60 : 0;
    const ratio = avgTarget > 0 && avgTotal > 0 ? avgTotal / avgTarget : null;
    const pct = ratio == null ? null : Math.round(ratio * 100);
    const dailyDelta = avgTotal - avgTarget;
    const accumTotal = Number(iv.total_sleep_sec) || 0;
    const accumTarget = Number(iv.total_sleep_need_sec) || 0;
    const accumRatio = accumTarget > 0 && accumTotal > 0 ? accumTotal / accumTarget : null;
    const hasSleep = avgTotal > 0 && sleepDays > 0;
    const accent = ratio == null ? 'var(--muted)' : (ratio >= 1 ? 'var(--green)' : (ratio >= 0.9 ? 'var(--amber)' : 'var(--rose)'));
    const badgeCls = ratio == null ? '' : (ratio >= 1 ? 'green' : (ratio >= 0.9 ? 'amber' : 'rose'));

    const nightPct = avgTarget > 0 ? Math.min(100, (avgNight / avgTarget) * 100) : 0;
    const napPct = avgTarget > 0 ? Math.min(100 - nightPct, (avgNap / avgTarget) * 100) : 0;

    let deltaText = '';
    if (ratio != null && hasSleep) {
      if (dailyDelta > 30) deltaText = '+' + GV.fmtDur(dailyDelta) + ' / day above';
      else if (dailyDelta < -30) deltaText = GV.fmtDur(-dailyDelta) + ' / day short';
      else deltaText = 'On daily target';
    }

    let html = '<div class="total-sleep-panel" style="margin-top:12px;padding:12px;border-radius:13px;background:rgba(9,13,19,0.32);border:1px solid var(--border)">';
    html += '<div class="row-between">' +
      '<div class="card-title" style="margin:0">' + GV.ic('moon', 12) + ' Avg Total Sleep · Night + Naps' + GV.infoBtn('sleep_total') + '</div>' +
      (pct != null ? '<span class="badge ' + badgeCls + '">' + pct + '% of daily target</span>' : '') +
    '</div>';
    html += '<div class="row-between" style="margin-top:7px;align-items:flex-end">' +
      '<div><div class="big">' + (hasSleep ? GV.fmtDur(avgTotal) : DASH) + '</div>' +
      '<div class="tiny muted">avg per day · overnight + naps</div></div>' +
      (deltaText ? '<div class="delta" style="color:' + accent + '">' + GV.esc(deltaText) + '</div>' : '') +
    '</div>';
    if (avgTarget > 0) {
      html += '<div class="stack-bar">' +
        '<span class="night" style="width:' + nightPct.toFixed(1) + '%"></span>' +
        '<span class="nap" style="width:' + napPct.toFixed(1) + '%"></span>' +
        '</div>';
    }
    html += '<div class="tile-grid three" style="margin-top:9px">' +
      GV.tile({
        label: 'Avg Night Sleep', value: avgNight > 0 ? GV.fmtDur(avgNight) : DASH, accent: 'green',
        info: 'sleep_duration', sub: sleepDays > 0 ? 'per day · ' + sleepDays + ' day' + (sleepDays === 1 ? '' : 's') : 'No sleep recorded',
      }) +
      GV.tile({
        label: 'Avg Naps', value: avgNap > 0 ? GV.fmtDur(avgNap) : '0m', accent: 'amber',
        info: 'naps', sub: napDays > 0 ? 'per day · ' + napDays + ' nap day' + (napDays === 1 ? '' : 's') : 'No naps recorded',
      }) +
      GV.tile({
        label: 'Daily Target', value: avgTarget > 0 ? GV.fmtDur(avgTarget) : DASH, accent: 'sky',
        info: 'sleep_target', sub: 'Garmin Sleep Need',
      }) +
      '</div>';
    if (accumTotal > 0 && accumTarget > 0) {
      html += '<div class="row-between tiny muted" style="margin-top:9px">' +
        '<span>' + GV.ic('chart', 11) + ' Accumulated: ' + GV.fmtDur(accumTotal) + ' of ' + GV.fmtDur(accumTarget) + ' target</span>' +
        (accumRatio != null ? '<span style="font-weight:700;color:' + accent + '">' + Math.round(accumRatio * 100) + '%</span>' : '') +
        '</div>';
    }
    html += '<div class="hint mt-8">Average total sleep combines overnight sleep and recorded naps per day. The progress bar compares that daily average with your personal Sleep Need; night is green and naps are amber.</div>';
    html += '</div>';
    return html;
  }

  GV.views.averages = function () {
    const s = GV.state;
    if (!s.averages) {
      return s.loading.averages ? GV.loadingHtml('Loading averages…') : GV.loadingHtml('Loading averages…');
    }
    const intervals = s.averages.intervals || [];
    if (!intervals.length) return GV.emptyHtml('No averages yet', 'Sync Garmin data to build interval averages.');
    const iv = intervals.find((x) => x.days === s.avgDays) || intervals.find((x) => x.days === 7) || intervals[0];
    s.avgDays = iv.days;
    const windowText = iv.window_start && iv.window_end
      ? GV.fmtShort(iv.window_start) + ' – ' + GV.fmtShort(iv.window_end) + ' · ' + (iv.days_recorded || 0) + ' days recorded'
      : 'Anchored to latest recorded day';

    let html = '<div class="view-header"><div>' +
      '<div class="view-title">Averages by Interval</div>' +
      '<div class="view-sub">' + GV.esc(windowText) + '</div>' +
    '</div><button class="btn sm ai" data-action="analyze-averages">' + GV.ic('spark', 12) + ' Analyze</button></div>';

    html += '<div class="pill-tabs">' + intervals.map((it) => (
      '<button class="pill-tab' + (it.days === iv.days ? ' active' : '') + '" data-action="avg-range" data-days="' + it.days + '">' + GV.esc(it.label) + '</button>'
    )).join('') + '</div>';

    html += '<div class="card">' +
      '<div class="card-title"><span class="title-icon">' + GV.ic('chart', 13) + '</span>' + GV.esc(iv.label) + ' Averages</div>' +
      '<div class="hero-grid">' +
        '<div class="hero-metric"><div class="hm-label">Avg Sleep / Night' + GV.infoBtn('sleep_duration') + '</div><div class="hm-value">' + GV.fmtDur(iv.avg_sleep_duration_sec) + '</div><div class="hm-sub">' + (iv.nights ? iv.nights + ' recorded nights' : 'Overnight only') + '</div></div>' +
        '<div class="hero-metric"><div class="hm-label">Avg Sleep Score' + GV.infoBtn('sleep_score') + '</div><div class="hm-value">' + (GV.isNum(iv.avg_sleep_score) ? GV.num(iv.avg_sleep_score, 0) : DASH) + '</div><div class="hm-sub">out of 100</div></div>' +
        '<div class="hero-metric"><div class="hm-label">Avg Sleep Need' + GV.infoBtn('sleep_need') + '</div><div class="hm-value">' + GV.fmtMin(iv.avg_sleep_need_min) + '</div><div class="hm-sub">Garmin target</div></div>' +
      '</div>' +
      totalSleepPanel(iv) +
    '</div>';

    // Sleep stage averages
    html += '<div class="card">' +
      '<div class="card-title"><span class="title-icon">' + GV.ic('moon', 13) + '</span>Average Sleep Stages' + '</div>' +
      '<div class="tile-grid">' +
        avgTile('Deep', GV.fmtDur(iv.avg_deep_sec), '', 'average per night', 'indigo', 'sleep_stages') +
        avgTile('Light', GV.fmtDur(iv.avg_light_sec), '', 'average per night', 'sky', 'sleep_stages') +
        avgTile('REM', GV.fmtDur(iv.avg_rem_sec), '', 'average per night', 'violet', 'sleep_stages') +
        avgTile('Awake', GV.fmtDur(iv.avg_awake_sec), '', 'average per night', 'amber', 'sleep_stages') +
      '</div>' +
    '</div>';

    // Other averages
    const other = [
      { label: 'HRV Last Night', value: GV.fNum(iv.avg_hrv_last_night, 1), unit: iv.avg_hrv_last_night != null ? 'ms' : '', accent: 'sky', info: 'hrv', sub: 'Avg weekly ' + GV.fNum(iv.avg_hrv_weekly, 1) + ' ms' },
      { label: 'Resting HR', value: GV.fNum(iv.avg_resting_hr, 0), unit: iv.avg_resting_hr != null ? 'bpm' : '', accent: 'rose', info: 'resting_hr', sub: 'Overnight average' },
      { label: 'Overnight HR', value: GV.fNum(iv.avg_sleep_avg_hr, 0), unit: iv.avg_sleep_avg_hr != null ? 'bpm' : '', accent: 'rose', info: 'overnight_hr', sub: 'During sleep' },
      { label: 'Overnight HRV', value: GV.fNum(iv.avg_sleep_avg_hrv, 1), unit: iv.avg_sleep_avg_hrv != null ? 'ms' : '', accent: 'sky', info: 'overnight_hrv', sub: 'During sleep' },
      { label: 'Overnight Respiration', value: GV.fNum(iv.avg_sleep_avg_respiration, 1), unit: iv.avg_sleep_avg_respiration != null ? 'br/min' : '', accent: 'indigo', info: 'respiration', sub: 'During sleep' },
      { label: 'Stress', value: GV.fNum(iv.avg_stress, 0), unit: iv.avg_stress != null ? '/100' : '', accent: 'amber', info: 'stress', sub: 'Daily average' },
      { label: 'Body Battery', value: GV.fNum(iv.avg_body_battery, 0), unit: iv.avg_body_battery != null ? '/100' : '', accent: 'green', info: 'body_battery', sub: 'High ' + GV.fNum(iv.avg_body_battery_high, 0) + ' · Low ' + GV.fNum(iv.avg_body_battery_low, 0) },
      { label: 'Steps', value: GV.isNum(iv.avg_steps) ? GV.num(iv.avg_steps, 0) : DASH, accent: 'green', info: 'steps', sub: 'Daily average' },
      { label: 'Active Calories', value: GV.fNum(iv.avg_calories_active, 0), unit: iv.avg_calories_active != null ? 'kcal' : '', accent: 'amber', info: 'calories', sub: 'Daily average' },
      { label: 'Training Readiness', value: GV.fNum(iv.avg_training_readiness, 0), unit: iv.avg_training_readiness != null ? '/100' : '', accent: 'green', info: 'training_readiness', sub: 'Daily average' },
      { label: 'VO₂ Max', value: GV.fNum(iv.avg_vo2_max, 1), unit: iv.avg_vo2_max != null ? 'mL/kg/min' : '', accent: 'sky', info: 'vo2', sub: 'Recorded readings' },
      { label: 'Respiration', value: GV.fNum(iv.avg_respiration, 1), unit: iv.avg_respiration != null ? 'br/min' : '', accent: 'indigo', info: 'respiration', sub: 'Daily average' },
      { label: 'Sleep BB Change', value: GV.fNum(iv.avg_sleep_bb_change, 0), accent: 'green', info: 'sleep_bb', sub: 'Battery restored overnight' },
      { label: 'Nap Days', value: GV.num(iv.nap_days, 0), sub: (iv.total_naps || 0) + ' naps · ' + GV.fmtDur(iv.avg_nap_duration_sec) + ' avg duration', accent: 'amber', info: 'naps' },
    ];
    html += '<div class="card">' +
      '<div class="card-title"><span class="title-icon">' + GV.ic('pulse', 13) + '</span>Other Averages</div>' +
      '<div class="tile-grid">' + other.map((o) => avgTile(o.label, o.value, o.unit, o.sub, o.accent, o.info)).join('') + '</div>' +
    '</div>';

    return html;
  };

  // ---------- TRENDS ----------
  GV.loaders.trends = async function (force) {
    const s = GV.state;
    if (!force && s.historyLoaded && s.insights) return false;
    s.loading.trends = true;
    if (s.tab === 'trends') GV.updateView();
    try {
      await Promise.all([GV.ensureHistory(force), GV.ensureInsights(force)]);
      return true;
    } finally {
      s.loading.trends = false;
      if (s.tab === 'trends') GV.updateView();
    }
  };

  function trendCard(title, focus, body) {
    return '<div class="card chart-card">' +
      '<div class="row-between mb-8">' +
        '<div class="card-title" style="margin:0"><span class="title-icon">' + GV.ic('trend', 13) + '</span>' + GV.esc(title) + '</div>' +
        '<button class="btn sm ai" data-action="analyze-trend" data-focus="' + focus + '">' + GV.ic('spark', 12) + ' Analyze</button>' +
      '</div>' +
      body +
    '</div>';
  }

  GV.views.trends = function () {
    const s = GV.state;
    if (!s.historyLoaded || !s.insights) return GV.loadingHtml('Loading trends…');
    const rows = sliceHistory(s.trendDays);
    const rangeText = s.trendDays > 0 ? 'last ' + TREND_RANGES.find((r) => r.days === s.trendDays)?.label : 'entire archive';
    let html = '<div class="view-header"><div>' +
      '<div class="view-title">Trends</div>' +
      '<div class="view-sub">' + GV.esc(s.trendDays > 0 ? rangeText : 'Entire local archive') + (rows.length ? ' · ' + rows.length + ' days' : '') + '</div>' +
    '</div></div>';

    html += '<div class="pill-tabs">' + TREND_RANGES.map((r) => (
      '<button class="pill-tab' + (r.days === s.trendDays ? ' active' : '') + '" data-action="trend-range" data-days="' + r.days + '">' + r.label + '</button>'
    )).join('') + '</div>';

    if (!rows.length) return html + GV.emptyHtml('No data in this range', 'Pick a wider interval or sync Garmin data.');

    // 1. HRV & Resting HR
    html += trendCard('HRV & Resting HR', 'hrv_rhr',
      chartSub('HRV last night (ms)') +
      lineChart(rows, [{ name: 'HRV', color: '#a78bfa', get: (r) => r.hrv_last_night_avg, digits: 1, fmt: (v) => GV.num(v, 1) + ' ms' }], { height: 122, digits: 1 }) +
      chartSub('Resting HR (bpm)') +
      lineChart(rows, [{ name: 'Resting HR', color: '#ff6b81', get: (r) => r.resting_hr, digits: 0, fmt: (v) => GV.num(v, 0) + ' bpm' }], { height: 122, digits: 0 })
    );

    // 2. Body Battery & Stress
    html += trendCard('Body Battery & Stress', 'body_battery_stress',
      chartSub('Body Battery (/100)') +
      lineChart(rows, [{ name: 'Body Battery', color: '#42d392', get: (r) => r.body_battery_current, digits: 0, fmt: (v) => GV.num(v, 0) + ' / 100' }], { height: 122, digits: 0 }) +
      chartSub('Stress average (/100)') +
      lineChart(rows, [{ name: 'Stress avg', color: '#ffb454', get: (r) => r.stress_avg, digits: 0, fmt: (v) => GV.num(v, 0) + ' / 100' }], { height: 122, digits: 0 })
    );

    // 3. Sleep Stages (tap bar for detail)
    html += trendCard('Sleep Stages', 'sleep_stages', sleepStagesChart(rows, s.sleepBarDate));

    // 4. Steps
    html += trendCard('Steps', 'steps',
      barChart(rows, (r) => r.steps, '#4db8ff', { height: 140, name: 'Steps', fmt: (v) => GV.num(v, 0) + ' steps' })
    );

    // 5. Sleep Score & Training Readiness
    html += trendCard('Sleep Score & Training Readiness', 'sleep_readiness',
      chartSub('Sleep score (/100)') +
      lineChart(rows, [{ name: 'Sleep score', color: '#a78bfa', get: (r) => r.sleep_score, digits: 0, fmt: (v) => GV.num(v, 0) + ' / 100' }], { height: 122, digits: 0 }) +
      chartSub('Training readiness (/100)') +
      lineChart(rows, [{ name: 'Readiness', color: '#42d392', get: (r) => r.training_readiness, digits: 0, fmt: (v) => GV.num(v, 0) + ' / 100' }], { height: 122, digits: 0 })
    );

    // 6. Training Load
    html += trendCard('Training Load', 'training_load',
      lineChart(rows, [
        { name: 'Acute load', color: '#ffb454', get: (r) => r.acute_load, digits: 0 },
        { name: 'Chronic load', color: '#4db8ff', get: (r) => r.chronic_load, digits: 0 },
      ], { height: 140, digits: 0 })
    );

    // 7. Weight
    const cutoff = cutoffDate(s.trendDays);
    const weighInsRaw = ((s.insights && s.insights.body_composition) || [])
      .filter((b) => GV.isNum(b.weight_kg) && (!cutoff || b.calendar_date >= cutoff))
      .sort((a, b) => (a.calendar_date < b.calendar_date ? -1 : 1));
    const seen = {};
    const weighIns = [];
    weighInsRaw.forEach((b) => { seen[b.calendar_date] = b; });
    Object.keys(seen).sort().forEach((d) => {
      const b = seen[d];
      weighIns.push({ date: d, weight_kg: b.weight_kg, bmi: b.bmi });
    });
    html += trendCard('Weight & Body Composition', 'weight',
      lineChart(weighIns, [{ name: 'Weight', color: '#a78bfa', get: (r) => r.weight_kg, digits: 1, fmt: (v) => GV.num(v, 1) + ' kg' }], { height: 140, digits: 1 }) +
      (weighIns.length < 2 ? '<div class="hint mt-8">Weigh-ins are sparse — add recordings from Garmin Connect or manual logs for a fuller trend.</div>' : '')
    );

    return html;
  };

  // ---------- Actions ----------
  GV.actions['avg-range'] = function (el) {
    GV.state.avgDays = Number(el.dataset.days);
    GV.updateView();
  };

  GV.actions['trend-range'] = function (el) {
    GV.state.trendDays = Number(el.dataset.days);
    GV.state.sleepBarDate = null;
    GV.updateView();
  };

  GV.actions['sleep-bar'] = function (el) {
    const d = el.dataset.date;
    GV.state.sleepBarDate = GV.state.sleepBarDate === d ? null : d;
    GV.updateView();
  };

  GV.actions['analyze-averages'] = function () {
    const s = GV.state;
    const iv = ((s.averages && s.averages.intervals) || []).find((x) => x.days === s.avgDays);
    const label = iv ? iv.label : s.avgDays + 'D';
    GV.openAnalysis({
      scope: 'averages',
      focus: 'sleep',
      days: s.avgDays,
      title: 'Averages · ' + label,
      subtitle: iv && iv.window_start && iv.window_end ? GV.fmtShort(iv.window_start) + ' – ' + GV.fmtShort(iv.window_end) : 'Sleep, recovery and activity averages',
    });
  };

  GV.actions['analyze-trend'] = function (el) {
    const focus = el.dataset.focus;
    const s = GV.state;
    GV.openAnalysis({
      scope: 'trend',
      focus,
      days: s.trendDays,
      title: TREND_TITLES[focus] || 'Trend Analysis',
      subtitle: s.trendDays > 0 ? 'Last ' + s.trendDays + ' days' : 'Entire archive',
    });
  };

  // Used by the Activities tab charts.
  GV.charts.bar = barChart;
  GV._barChart = barChart;
  GV._lineChart = lineChart;
})();
