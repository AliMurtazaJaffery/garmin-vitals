/* Garmin Vitals — dashboard logic (vanilla JS, no build step).
   Fetches the local FastAPI backend and renders KPI cards, Chart.js trends,
   the AI brief, activities and quick notes. */
(function () {
  'use strict';

  // ---------------------------------------------------------------------------
  // Constants & helpers
  // ---------------------------------------------------------------------------

  const ALLOWED_RANGES = [7, 14, 30];
  const CHART_IDS = ['chart-hrv-rhr', 'chart-battery-stress', 'chart-sleep'];

  const CHART_COLORS = {
    hrv: '#34d399',
    rhr: '#fb7185',
    bbHigh: '#38bdf8',
    bbLow: '#22d3ee',
    stress: '#fbbf24',
    deep: '#818cf8',
    light: '#38bdf8',
    rem: '#c084fc',
    awake: '#fbbf24',
  };

  const ICONS = {
    battery: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="7" width="17" height="10" rx="2.5"/><path d="M22 11v2"/><path d="M6 10v4M10 10v4M14 10v4"/></svg>',
    moon: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12.8A8.5 8.5 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8Z"/></svg>',
    heart: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M19 14c1.5-1.5 3-3.3 3-5.5A5.5 5.5 0 0 0 12 5.4 5.5 5.5 0 0 0 2 8.5c0 2.2 1.5 4 3 5.5l7 7Z"/></svg>',
    pulse: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M22 12h-4l-3 8-4-16-3 8H2"/></svg>',
    waves: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M2 8c2.5-2.5 5-2.5 7.5 0s5 2.5 7.5 0 4-2 5 .5"/><path d="M2 13c2.5-2.5 5-2.5 7.5 0s5 2.5 7.5 0 4-2 5 .5"/><path d="M2 18c2.5-2.5 5-2.5 7.5 0s5 2.5 7.5 0 4-2 5 .5"/></svg>',
    steps: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M8 3c2.2 0 3.5 2.2 3.5 5.5S10.2 14 8 14s-3.5-2.2-3.5-5.5S5.8 3 8 3Z"/><path d="M8 17v3"/><path d="M17 7c2.2 0 3.5 2.2 3.5 5.5S19.2 18 17 18s-3.5-2.2-3.5-5.5S14.8 7 17 7Z"/></svg>',
    gauge: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3.5 18a9 9 0 1 1 17 0"/><path d="M12 14l4.2-4.2"/><circle cx="12" cy="14" r="1.4"/></svg>',
    flame: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 22c4 0 7-2.7 7-7 0-3-2-5.2-3.6-7C14 6.5 13 4.5 13 2c-3 2-4.5 5.5-3 9-1.2-.4-2.2-1.4-2.8-2.6C5.8 10 5 12.3 5 15c0 4.3 3 7 7 7Z"/></svg>',
    eye: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7-10-7-10-7Z"/><circle cx="12" cy="12" r="3"/></svg>',
    check: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6 9 17l-5-5"/></svg>',
    drop: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 2.5c3 4 5.5 7.3 5.5 10.5a5.5 5.5 0 0 1-11 0c0-3.2 2.5-6.5 5.5-10.5Z"/></svg>',
    wind: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 8h11a3 3 0 1 0-3-3"/><path d="M3 12h15a3 3 0 1 1-3 3"/><path d="M3 16h7"/></svg>',
  };

  const ACTIVITY_META = {
    running: { label: 'Running', icon: '🏃', cls: 'running' },
    cycling: { label: 'Cycling', icon: '🚴', cls: 'cycling' },
    walking: { label: 'Walking', icon: '🚶', cls: 'walking' },
    strength: { label: 'Strength', icon: '🏋️', cls: 'strength' },
  };

  const state = {
    range: 14,
    health: null,
    today: null,
    history: [],
    activities: [],
    notes: [],
    evaluation: null,
    charts: {},
    busy: { sync: false, evaluate: false, note: false, refresh: false },
    refreshSeq: 0,
  };

  const noteState = { mood: null, energy: null };

  function $(selector, root) {
    return (root || document).querySelector(selector);
  }

  function $all(selector, root) {
    return Array.from((root || document).querySelectorAll(selector));
  }

  const ESC_MAP = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };

  function esc(value) {
    return String(value == null ? '' : value).replace(/[&<>"']/g, (ch) => ESC_MAP[ch]);
  }

  function toNum(value) {
    if (value == null || value === '' || typeof value === 'boolean') return null;
    const n = Number(value);
    return Number.isFinite(n) ? n : null;
  }

  function clampPct(value) {
    const n = Number(value);
    if (!Number.isFinite(n)) return 0;
    return Math.max(0, Math.min(100, n));
  }

  function fmtNum(value, digits) {
    const n = toNum(value);
    if (n == null) return '—';
    return n.toLocaleString(undefined, {
      minimumFractionDigits: digits || 0,
      maximumFractionDigits: digits || 0,
    });
  }

  function fmtHoursMins(sec) {
    const n = toNum(sec);
    if (n == null) return '—';
    const totalMin = Math.round(n / 60);
    const h = Math.floor(totalMin / 60);
    const m = totalMin % 60;
    return h > 0 ? `${h}h ${String(m).padStart(2, '0')}m` : `${m}m`;
  }

  function fmtDuration(sec) {
    const n = toNum(sec);
    if (n == null) return '—';
    const s = Math.round(n);
    const h = Math.floor(s / 3600);
    const m = Math.floor((s % 3600) / 60);
    const ss = s % 60;
    if (h > 0) return `${h}:${String(m).padStart(2, '0')}:${String(ss).padStart(2, '0')}`;
    return `${m}:${String(ss).padStart(2, '0')}`;
  }

  function fmtPace(secPerKm) {
    const n = toNum(secPerKm);
    if (n == null) return null;
    const s = Math.round(n);
    return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
  }

  function parseDay(day) {
    const d = new Date(`${day}T00:00:00`);
    return Number.isNaN(d.getTime()) ? null : d;
  }

  function fmtDateShort(day) {
    const d = parseDay(day);
    if (!d) return String(day || '—');
    return d.toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
  }

  function fmtDateLong(day) {
    const d = parseDay(day);
    if (!d) return String(day || '—');
    return d.toLocaleDateString(undefined, { weekday: 'short', month: 'short', day: 'numeric' });
  }

  function fmtDateTime(iso) {
    if (!iso) return '';
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return String(iso);
    return d.toLocaleString(undefined, { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' });
  }

  function fmtTime(iso) {
    if (!iso) return '';
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return '';
    return d.toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
  }

  function relTime(iso) {
    if (!iso) return '';
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return '';
    const diff = Date.now() - d.getTime();
    if (diff < 0) return fmtDateTime(iso);
    const mins = Math.floor(diff / 60000);
    if (mins < 1) return 'just now';
    if (mins < 60) return `${mins}m ago`;
    const hrs = Math.floor(mins / 60);
    if (hrs < 24) return `${hrs}h ago`;
    return fmtDateTime(iso);
  }

  function titleCase(text) {
    return String(text || '')
      .split(/[\s_-]+/)
      .filter(Boolean)
      .map((w) => w.charAt(0).toUpperCase() + w.slice(1))
      .join(' ');
  }

  function parseJsonList(raw) {
    if (Array.isArray(raw)) return raw;
    if (typeof raw !== 'string' || !raw) return [];
    try {
      const parsed = JSON.parse(raw);
      return Array.isArray(parsed) ? parsed : [];
    } catch (err) {
      return [];
    }
  }

  // ---------------------------------------------------------------------------
  // API
  // ---------------------------------------------------------------------------

  async function api(path, options) {
    const opts = options || {};
    const { headers = {}, ...rest } = opts;
    let response;
    try {
      response = await fetch(path, {
        ...rest,
        headers: {
          ...(rest.body ? { 'Content-Type': 'application/json' } : {}),
          ...headers,
        },
      });
    } catch (err) {
      const error = new Error('Cannot reach the backend. Is uvicorn running on http://127.0.0.1:8000?');
      error.isNetwork = true;
      throw error;
    }
    let data = null;
    const text = await response.text();
    if (text) {
      try {
        data = JSON.parse(text);
      } catch (err) {
        data = null;
      }
    }
    if (!response.ok) {
      let detail = `Request failed (${response.status})`;
      if (data && data.detail) {
        detail = typeof data.detail === 'string' ? data.detail : JSON.stringify(data.detail);
      }
      const error = new Error(detail);
      error.status = response.status;
      throw error;
    }
    return data;
  }

  // ---------------------------------------------------------------------------
  // Header / status
  // ---------------------------------------------------------------------------

  function renderHeader() {
    const pill = $('#status-pill');
    const statusText = $('#status-text');
    const lastSync = $('#last-sync');
    const health = state.health;

    if (pill && statusText) {
      if (!health) {
        pill.className = 'pill pill-muted';
        statusText.textContent = 'Offline';
        pill.title = 'Backend unreachable';
      } else {
        pill.className = 'pill pill-live';
        statusText.textContent = 'LIVE';
        pill.title = 'Connected — data synced from Garmin Connect';
      }
    }

    if (lastSync) {
      lastSync.textContent = health && health.last_sync ? `Synced ${relTime(health.last_sync)}` : 'Not synced yet';
    }

    const vitalsDate = state.today && state.today.vitals ? state.today.vitals.date : null;
    const vitalsDateEl = $('#vitals-date');
    if (vitalsDateEl) vitalsDateEl.textContent = vitalsDate ? fmtDateLong(vitalsDate) : 'No data yet';
    const todayDateEl = $('#today-date');
    if (todayDateEl) todayDateEl.textContent = vitalsDate ? `Latest readings · ${fmtDateLong(vitalsDate)}` : '';
    const rangeLabelEl = $('#trends-range-label');
    if (rangeLabelEl) rangeLabelEl.textContent = `Last ${state.range} days`;
  }

  // ---------------------------------------------------------------------------
  // KPI cards
  // ---------------------------------------------------------------------------

  function kpiCard(opts) {
    const tone = opts.tone || 'neutral';
    return `<article class="card kpi-card tone-${tone}">
      <div class="kpi-head">
        <span class="kpi-label">${esc(opts.label)}</span>
        <span class="kpi-icon" aria-hidden="true">${opts.icon || ''}</span>
      </div>
      <div class="kpi-value-row">
        <span class="kpi-value">${esc(opts.main == null ? '—' : opts.main)}</span>
        ${opts.unit ? `<span class="kpi-unit">${esc(opts.unit)}</span>` : ''}
        ${opts.badgeHtml || ''}
      </div>
      <div class="kpi-sub">${opts.subHtml || '&nbsp;'}</div>
      ${opts.extraHtml ? `<div class="kpi-extra">${opts.extraHtml}</div>` : ''}
      ${opts.bottomHtml || ''}
    </article>`;
  }

  function meter(pct, color) {
    return `<div class="kpi-bottom"><div class="meter" aria-hidden="true"><span style="width:${clampPct(pct).toFixed(1)}%; background:${color};"></span></div></div>`;
  }

  function restingHrDelta(history) {
    if (!Array.isArray(history) || history.length < 2) return null;
    const latest = history[history.length - 1];
    const cur = toNum(latest.resting_hr);
    const latestDate = parseDay(latest.date);
    if (cur == null || !latestDate) return null;

    let prevRow = null;
    for (let i = history.length - 2; i >= 0; i -= 1) {
      prevRow = history[i];
      const d = parseDay(history[i].date);
      if (!d) continue;
      const diffDays = Math.round((latestDate - d) / 86400000);
      if (diffDays >= 7) break;
    }
    if (!prevRow) return null;
    const prev = toNum(prevRow.resting_hr);
    const prevDate = parseDay(prevRow.date);
    if (prev == null || !prevDate) return null;
    const days = Math.max(1, Math.round((latestDate - prevDate) / 86400000));
    return { diff: Math.round(cur - prev), prev: Math.round(prev), days };
  }

  function buildKpiCards(v, history) {
    const cards = [];

    // 1. Body Battery ---------------------------------------------------------
    const bb = toNum(v.body_battery_current);
    const bbTone = bb == null ? 'neutral' : bb >= 70 ? 'good' : bb >= 45 ? 'warn' : 'bad';
    const bbColor = bbTone === 'good'
      ? 'linear-gradient(90deg,#34d399,#22d3ee)'
      : bbTone === 'warn'
        ? 'linear-gradient(90deg,#fbbf24,#fb923c)'
        : 'linear-gradient(90deg,#fb7185,#f43f5e)';
    cards.push(kpiCard({
      label: 'Body Battery',
      icon: ICONS.battery,
      tone: bbTone,
      main: bb == null ? null : fmtNum(bb),
      unit: bb == null ? '' : '/ 100',
      subHtml: `High ${fmtNum(v.body_battery_high)} · Low ${fmtNum(v.body_battery_low)}`,
      extraHtml: (v.body_battery_charged != null || v.body_battery_drained != null)
        ? `⚡ +${fmtNum(v.body_battery_charged)} charged · −${fmtNum(v.body_battery_drained)} drained`
        : '',
      bottomHtml: bb == null ? '' : meter(bb, bbColor),
    }));

    // 2. Sleep ----------------------------------------------------------------
    const sleepScore = toNum(v.sleep_score);
    const sleepTone = sleepScore == null ? 'neutral' : sleepScore >= 80 ? 'good' : sleepScore >= 65 ? 'warn' : 'bad';
    const deep = toNum(v.sleep_deep_sec);
    const light = toNum(v.sleep_light_sec);
    const rem = toNum(v.sleep_rem_sec);
    const awake = toNum(v.sleep_awake_sec);
    const stageTotal = (deep || 0) + (light || 0) + (rem || 0) + (awake || 0);
    let sleepBottom = '';
    if (stageTotal > 0) {
      const seg = (cls, val) => `<span class="${cls}" style="width:${((val || 0) / stageTotal * 100).toFixed(1)}%"></span>`;
      sleepBottom = `<div class="kpi-bottom">
        <div class="stage-bar" role="img" aria-label="Sleep stage distribution">${seg('stage-deep', deep)}${seg('stage-light', light)}${seg('stage-rem', rem)}${seg('stage-awake', awake)}</div>
        <div class="stage-legend">
          <span><i class="stage-deep"></i>Deep ${esc(fmtHoursMins(deep))}</span>
          <span><i class="stage-rem"></i>REM ${esc(fmtHoursMins(rem))}</span>
          <span><i class="stage-light"></i>Light ${esc(fmtHoursMins(light))}</span>
          <span><i class="stage-awake"></i>Awake ${esc(fmtHoursMins(awake))}</span>
        </div>
      </div>`;
    }
    cards.push(kpiCard({
      label: 'Sleep',
      icon: ICONS.moon,
      tone: sleepTone,
      main: sleepScore == null ? null : fmtNum(sleepScore),
      unit: sleepScore == null ? '' : '/ 100',
      subHtml: v.sleep_duration_sec != null ? `${esc(fmtHoursMins(v.sleep_duration_sec))} slept` : 'No sleep data',
      bottomHtml: sleepBottom,
    }));

    // 3. HRV -------------------------------------------------------------------
    const hrv = toNum(v.hrv_last_night_avg);
    const hrvStatus = String(v.hrv_status || '').toUpperCase();
    const hrvTone = hrvStatus === 'BALANCED' ? 'good' : hrvStatus === 'UNBALANCED' ? 'warn' : (hrvStatus === 'LOW' || hrvStatus === 'POOR') ? 'bad' : 'neutral';
    const badgeCls = ['BALANCED', 'UNBALANCED', 'LOW', 'POOR'].includes(hrvStatus) ? hrvStatus.toLowerCase() : 'unknown';
    const hrvDigits = hrv != null && Math.abs(hrv - Math.round(hrv)) > 0.05 ? 1 : 0;
    cards.push(kpiCard({
      label: 'HRV',
      icon: ICONS.heart,
      tone: hrvTone,
      main: hrv == null ? null : fmtNum(hrv, hrvDigits),
      unit: hrv == null ? '' : 'ms',
      badgeHtml: hrvStatus ? `<span class="badge badge-${badgeCls}">${esc(hrvStatus)}</span>` : '',
      subHtml: `7-day avg ${esc(fmtNum(v.hrv_weekly_avg, 1))} ms`,
    }));

    // 4. Resting HR ------------------------------------------------------------
    const rhr = toNum(v.resting_hr);
    const delta = restingHrDelta(history);
    let rhrTone = 'neutral';
    let rhrSub = '7-day delta unavailable';
    if (rhr != null && delta) {
      if (delta.diff === 0) {
        rhrSub = `Steady vs ${delta.days}d ago (${delta.prev} bpm)`;
      } else {
        const cls = delta.diff < 0 ? 'delta-down' : 'delta-up';
        const arrow = delta.diff < 0 ? '↓' : '↑';
        rhrSub = `<span class="${cls}">${arrow} ${Math.abs(delta.diff)} bpm</span> vs ${delta.days}d ago (${delta.prev} bpm)`;
      }
      rhrTone = delta.diff < 0 ? 'good' : delta.diff >= 3 ? 'bad' : delta.diff >= 1 ? 'warn' : 'good';
    }
    cards.push(kpiCard({
      label: 'Resting HR',
      icon: ICONS.pulse,
      tone: rhrTone,
      main: rhr == null ? null : fmtNum(rhr),
      unit: rhr == null ? '' : 'bpm',
      subHtml: rhrSub,
      extraHtml: (v.min_hr != null || v.max_hr != null) ? `Day range ${esc(fmtNum(v.min_hr))}–${esc(fmtNum(v.max_hr))} bpm` : '',
    }));

    // 5. Stress -----------------------------------------------------------------
    const stress = toNum(v.stress_avg);
    const stressTone = stress == null ? 'neutral' : stress < 26 ? 'good' : stress <= 50 ? 'warn' : 'bad';
    const stressWord = stress == null ? '' : stress < 26 ? 'Low' : stress <= 50 ? 'Moderate' : 'High';
    const stressColor = stressTone === 'good'
      ? 'linear-gradient(90deg,#34d399,#22d3ee)'
      : stressTone === 'warn'
        ? 'linear-gradient(90deg,#fbbf24,#fb923c)'
        : 'linear-gradient(90deg,#fb7185,#f43f5e)';
    cards.push(kpiCard({
      label: 'Stress',
      icon: ICONS.waves,
      tone: stressTone,
      main: stress == null ? null : fmtNum(stress),
      unit: stress == null ? '' : 'avg',
      subHtml: `Peak ${esc(fmtNum(v.stress_max))}${stressWord ? ` · ${esc(stressWord)}` : ''}`,
      bottomHtml: stress == null ? '' : meter(stress, stressColor),
    }));

    // 6. Steps ------------------------------------------------------------------
    const steps = toNum(v.steps);
    const distanceKm = toNum(v.distance_m);
    const stepsPct = steps == null ? 0 : clampPct((steps / 10000) * 100);
    const stepsTone = steps == null ? 'neutral' : steps >= 8000 ? 'good' : steps >= 5000 ? 'warn' : 'bad';
    cards.push(kpiCard({
      label: 'Steps',
      icon: ICONS.steps,
      tone: stepsTone,
      main: steps == null ? null : fmtNum(steps),
      unit: steps == null ? '' : 'steps',
      subHtml: distanceKm == null ? 'Distance unavailable' : `${esc((distanceKm / 1000).toFixed(2))} km covered`,
      extraHtml: steps == null ? '' : `${Math.round(stepsPct)}% of 10k goal`,
      bottomHtml: steps == null ? '' : meter(stepsPct, stepsTone === 'good' ? 'linear-gradient(90deg,#34d399,#22d3ee)' : 'linear-gradient(90deg,#fbbf24,#fb923c)'),
    }));

    // 7. Training Readiness / VO2 Max (hidden only if neither is available) ------
    const readiness = toNum(v.training_readiness);
    const vo2 = toNum(v.vo2_max);
    // Garmin only reports VO2 Max on days with an outdoor run etc.; fall back to
    // the most recent reading in the selected range so it doesn't vanish.
    let latestVo2 = vo2 == null ? null : { value: vo2, date: null };
    if (!latestVo2) {
      for (let i = (history?.length ?? 0) - 1; i >= 0; i -= 1) {
        const prior = toNum(history[i].vo2_max);
        if (prior != null) { latestVo2 = { value: prior, date: history[i].date }; break; }
      }
    }
    if (readiness != null || latestVo2) {
      const trTone = readiness == null ? 'info' : readiness >= 70 ? 'good' : readiness >= 50 ? 'warn' : 'bad';
      const vo2Label = latestVo2
        ? `VO2 Max <strong>${esc(fmtNum(latestVo2.value, 1))}</strong> mL/kg/min${latestVo2.date ? ` · ${esc(fmtDateShort(latestVo2.date))}` : ''}`
        : 'VO2 Max not reported yet';
      if (readiness != null) {
        cards.push(kpiCard({
          label: 'Training Readiness',
          icon: ICONS.gauge,
          tone: trTone,
          main: fmtNum(readiness),
          unit: '/ 100',
          subHtml: vo2Label,
          bottomHtml: meter(readiness, trTone === 'good' ? 'linear-gradient(90deg,#34d399,#22d3ee)' : trTone === 'warn' ? 'linear-gradient(90deg,#fbbf24,#fb923c)' : 'linear-gradient(90deg,#fb7185,#f43f5e)'),
        }));
      } else {
        cards.push(kpiCard({
          label: 'VO2 Max',
          icon: ICONS.gauge,
          tone: 'info',
          main: fmtNum(latestVo2.value, 1),
          unit: 'mL/kg/min',
          subHtml: latestVo2.date ? `Latest reading · ${esc(fmtDateShort(latestVo2.date))}` : 'Today\'s reading',
        }));
      }
    }

    // 8. Calories ---------------------------------------------------------------
    const active = toNum(v.calories_active);
    const total = toNum(v.calories_total);
    const calRatio = active != null && total ? clampPct((active / total) * 100) : null;
    cards.push(kpiCard({
      label: 'Calories',
      icon: ICONS.flame,
      tone: 'info',
      main: active == null ? null : fmtNum(active),
      unit: active == null ? '' : 'active kcal',
      subHtml: total == null ? 'Total unavailable' : `Total ${esc(fmtNum(total))} kcal`,
      bottomHtml: calRatio == null ? '' : meter(calRatio, 'linear-gradient(90deg,#fb923c,#fbbf24)'),
    }));

    // 9. Blood Oxygen (SpO2) & Respiration ---------------------------------------
    const spo2 = toNum(v.spo2_avg);
    const spo2Tone = spo2 == null ? 'neutral' : spo2 >= 95 ? 'good' : spo2 >= 90 ? 'warn' : 'bad';
    cards.push(kpiCard({
      label: 'SpO₂',
      icon: ICONS.drop,
      tone: spo2Tone,
      main: spo2 == null ? null : fmtNum(spo2, 1),
      unit: spo2 == null ? '' : '%',
      subHtml: spo2 == null ? 'Not recorded — enable Pulse Ox on watch' : 'Average blood oxygen',
    }));
    const respiration = toNum(v.respiration_avg);
    cards.push(kpiCard({
      label: 'Respiration',
      icon: ICONS.wind,
      tone: 'info',
      main: respiration == null ? null : fmtNum(respiration, 1),
      unit: respiration == null ? '' : 'br/min',
      subHtml: respiration == null ? 'Not recorded' : 'Average waking respiration',
    }));

    return cards;
  }

  function renderKpis() {
    const grid = $('#kpi-grid');
    const empty = $('#kpi-empty');
    if (!grid || !empty) return;
    const v = state.today && state.today.vitals;
    if (!v) {
      grid.innerHTML = '';
      grid.classList.add('hidden');
      empty.classList.remove('hidden');
      return;
    }
    grid.classList.remove('hidden');
    empty.classList.add('hidden');
    grid.innerHTML = buildKpiCards(v, state.history || []).join('');
  }

  // ---------------------------------------------------------------------------
  // AI evaluation card
  // ---------------------------------------------------------------------------

  function renderEvaluation() {
    const card = $('#ai-card');
    const tag = $('#ai-provider-tag');
    if (!card) return;
    const ev = state.evaluation;

    if (!ev) {
      if (tag) tag.textContent = state.health ? `Provider: ${state.health.llm_provider}` : '';
      card.innerHTML = `<div class="ai-empty">
        <div class="ai-empty-icon" aria-hidden="true">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9L12 3Z"/><path d="M19 15l.8 2.2L22 18l-2.2.8L19 21l-.8-2.2L16 18l2.2-.8L19 15Z"/></svg>
        </div>
        <h3>No AI brief yet</h3>
        <p class="muted">Turn your last ${esc(String(state.range))} days of vitals, activities and notes into a grounded readiness label with clear observations and recommendations.</p>
        <button type="button" class="btn btn-primary" data-action="evaluate" data-range-label="last ${esc(String(state.range))} days">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9L12 3Z"/></svg>
          <span class="btn-label">Evaluate last ${esc(String(state.range))} days</span>
        </button>
      </div>`;
      return;
    }

    const rawLabel = String(ev.readiness_label || 'Steady').toLowerCase();
    const label = rawLabel.includes('push') ? 'Push' : rawLabel.includes('recover') ? 'Recover' : 'Steady';
    const descriptions = {
      Push: 'Recovery is strong — green light for a demanding day',
      Steady: 'Recovery is balanced — train and work as planned',
      Recover: 'Recovery is suppressed — downshift and recharge',
    };
    const observations = Array.isArray(ev.observations) && ev.observations.length
      ? ev.observations
      : parseJsonList(ev.observations_json);
    const recommendations = Array.isArray(ev.recommendations) && ev.recommendations.length
      ? ev.recommendations
      : parseJsonList(ev.recommendations_json);

    const listHtml = (items, emptyText) => (items.length
      ? items.map((item) => `<li>${esc(String(item))}</li>`).join('')
      : `<li class="ai-col-empty">${esc(emptyText)}</li>`);

    if (tag) tag.textContent = `Provider: ${ev.provider || '—'}`;

    card.innerHTML = `<div class="ai-top">
        <div class="ai-top-left">
          <span class="readiness readiness-${label.toLowerCase()}">${esc(label)}</span>
          <span class="ai-readiness-desc">${esc(descriptions[label])}</span>
        </div>
        <div class="ai-meta">
          <span class="ai-provider">${esc(ev.provider || '—')} · ${esc(ev.model || '—')}</span>
          <span>${esc(fmtDateTime(ev.created_at))}</span>
          <span class="dot-sep" aria-hidden="true">·</span>
          <span>last ${esc(String(ev.range_days == null ? state.range : ev.range_days))} days</span>
        </div>
      </div>
      <p class="ai-summary">${esc(ev.summary || '')}</p>
      <div class="ai-columns">
        <div class="ai-col">
          <h4>${ICONS.eye}Observations</h4>
          <ul>${listHtml(observations, 'No observations were returned.')}</ul>
        </div>
        <div class="ai-col recs">
          <h4>${ICONS.check}Recommendations</h4>
          <ul>${listHtml(recommendations, 'No recommendations were returned.')}</ul>
        </div>
      </div>`;
  }

  // ---------------------------------------------------------------------------
  // Charts (Chart.js via CDN, graceful fallback when unavailable)
  // ---------------------------------------------------------------------------

  function destroyChart(key) {
    if (state.charts[key]) {
      try {
        state.charts[key].destroy();
      } catch (err) {
        /* ignore */
      }
      delete state.charts[key];
    }
  }

  function setChartFallback(canvasId, message) {
    const canvas = document.getElementById(canvasId);
    if (!canvas) return;
    const wrap = canvas.closest('.chart-wrap');
    const fallback = wrap ? wrap.querySelector('.chart-fallback') : null;
    if (!fallback) return;
    if (message) {
      canvas.classList.add('hidden');
      fallback.textContent = message;
      fallback.classList.remove('hidden');
    } else {
      canvas.classList.remove('hidden');
      fallback.classList.add('hidden');
      fallback.textContent = '';
    }
  }

  function tooltipConfig() {
    return {
      backgroundColor: 'rgba(10, 16, 28, 0.96)',
      borderColor: 'rgba(148, 163, 184, 0.25)',
      borderWidth: 1,
      titleColor: '#e8eef8',
      bodyColor: '#c3cfdf',
      padding: 10,
      cornerRadius: 10,
      boxPadding: 4,
      usePointStyle: true,
    };
  }

  function legendConfig() {
    return {
      display: true,
      position: 'top',
      align: 'end',
      labels: {
        color: '#93a4bb',
        usePointStyle: true,
        pointStyle: 'circle',
        boxWidth: 8,
        boxHeight: 8,
        boxPadding: 5,
        padding: 14,
        font: { size: 11.5, weight: '500' },
      },
    };
  }

  function xAxis() {
    return {
      grid: { display: false },
      border: { display: false },
      ticks: {
        color: '#7c8ba3',
        maxRotation: 0,
        autoSkip: true,
        maxTicksLimit: state.range <= 14 ? 7 : 8,
        font: { size: 11 },
      },
    };
  }

  function yAxis(extra) {
    return {
      grid: { color: 'rgba(148, 163, 184, 0.09)' },
      border: { display: false },
      ticks: { color: '#7c8ba3', font: { size: 11 }, precision: 0 },
      ...(extra || {}),
    };
  }

  function axisTitle(text) {
    return { display: true, text, color: '#64748b', font: { size: 10.5, weight: '600' } };
  }

  function safeCreateChart(key, canvasId, config) {
    try {
      const canvas = document.getElementById(canvasId);
      if (!canvas) return;
      state.charts[key] = new window.Chart(canvas, config);
    } catch (err) {
      if (window.console && console.warn) console.warn('Chart render failed:', err);
      setChartFallback(canvasId, 'This chart could not be rendered in your browser.');
    }
  }

  function renderCharts() {
    Object.keys(state.charts).forEach(destroyChart);

    const history = Array.isArray(state.history) ? state.history : [];

    if (typeof window.Chart === 'undefined') {
      CHART_IDS.forEach((id) => setChartFallback(
        id,
        'Charts need Chart.js from the CDN — reconnect to the internet and reload. Cards, AI brief, activities and notes all keep working.'
      ));
      return;
    }

    if (!history.length) {
      CHART_IDS.forEach((id) => setChartFallback(id, 'No history yet — hit Sync to populate the trend charts.'));
      return;
    }

    CHART_IDS.forEach((id) => setChartFallback(id, null));

    try {
      window.Chart.defaults.font.family = window.getComputedStyle(document.body).fontFamily;
      window.Chart.defaults.color = '#93a4bb';
    } catch (err) {
      /* non-fatal */
    }

    const labels = history.map((row) => fmtDateShort(row.date));
    const linePoint = { pointRadius: 2.5, pointHoverRadius: 5, pointBorderColor: '#07101c', pointBorderWidth: 1.5 };
    const dateLabels = history.map((row) => fmtDateShort(row.date));

    // 1. HRV & Resting HR -------------------------------------------------------
    safeCreateChart('hrv', 'chart-hrv-rhr', {
      type: 'line',
      data: {
        labels,
        datasets: [
          {
            label: 'HRV (ms)',
            data: history.map((row) => toNum(row.hrv_last_night_avg)),
            borderColor: CHART_COLORS.hrv,
            backgroundColor: CHART_COLORS.hrv,
            yAxisID: 'y',
            borderWidth: 2.2,
            tension: 0.35,
            spanGaps: true,
            ...linePoint,
            pointBackgroundColor: CHART_COLORS.hrv,
          },
          {
            label: 'Resting HR (bpm)',
            data: history.map((row) => toNum(row.resting_hr)),
            borderColor: CHART_COLORS.rhr,
            backgroundColor: CHART_COLORS.rhr,
            yAxisID: 'y1',
            borderWidth: 2.2,
            borderDash: [6, 4],
            tension: 0.35,
            spanGaps: true,
            ...linePoint,
            pointBackgroundColor: CHART_COLORS.rhr,
          },
        ],
      },
      options: {
        responsive: true,
        maintainAspectRatio: false,
        interaction: { mode: 'index', intersect: false },
        plugins: { legend: legendConfig(), tooltip: tooltipConfig() },
        scales: {
          x: xAxis(),
          y: yAxis({
            position: 'left',
            ticks: { color: '#7c8ba3', font: { size: 11 }, precision: 0 },
            title: axisTitle('HRV ms'),
          }),
          y1: {
            ...yAxis(),
            position: 'right',
            grid: { drawOnChartArea: false },
            title: axisTitle('bpm'),
          },
        },
      },
    });

    // 2. Body Battery & Stress --------------------------------------------------
    safeCreateChart('battery', 'chart-battery-stress', {
      type: 'line',
      data: {
        labels,
        datasets: [
          {
            label: 'Body Battery high',
            data: history.map((row) => toNum(row.body_battery_high)),
            borderColor: CHART_COLORS.bbHigh,
            backgroundColor: 'rgba(56, 189, 248, 0.12)',
            fill: '+1',
            borderWidth: 2,
            tension: 0.35,
            spanGaps: true,
            ...linePoint,
            pointBackgroundColor: CHART_COLORS.bbHigh,
          },
          {
            label: 'Body Battery low',
            data: history.map((row) => toNum(row.body_battery_low)),
            borderColor: CHART_COLORS.bbLow,
            backgroundColor: 'rgba(34, 211, 238, 0.05)',
            fill: false,
            borderWidth: 1.8,
            borderDash: [5, 4],
            tension: 0.35,
            spanGaps: true,
            ...linePoint,
            pointBackgroundColor: CHART_COLORS.bbLow,
          },
          {
            label: 'Stress avg',
            data: history.map((row) => toNum(row.stress_avg)),
            borderColor: CHART_COLORS.stress,
            backgroundColor: CHART_COLORS.stress,
            fill: false,
            borderWidth: 2,
            tension: 0.35,
            spanGaps: true,
            ...linePoint,
            pointBackgroundColor: CHART_COLORS.stress,
          },
        ],
      },
      options: {
        responsive: true,
        maintainAspectRatio: false,
        interaction: { mode: 'index', intersect: false },
        plugins: { legend: legendConfig(), tooltip: tooltipConfig() },
        scales: {
          x: xAxis(),
          y: {
            min: 0,
            max: 100,
            grid: { color: 'rgba(148, 163, 184, 0.09)' },
            border: { display: false },
            ticks: { stepSize: 25, color: '#7c8ba3', font: { size: 11 } },
          },
        },
      },
    });

    // 3. Sleep stages (stacked bars) --------------------------------------------
    const toHours = (sec) => {
      const n = toNum(sec);
      return n == null ? null : Math.round((n / 3600) * 100) / 100;
    };
    const barCommon = { borderRadius: 3, borderSkipped: false, barPercentage: 0.62, categoryPercentage: 0.74 };
    const sleepOptions = tooltipConfig();
    sleepOptions.callbacks = {
      label: (ctx) => `${ctx.dataset.label}: ${Number(ctx.parsed.y || 0).toFixed(2)} h`,
    };

    safeCreateChart('sleep', 'chart-sleep', {
      type: 'bar',
      data: {
        labels: dateLabels,
        datasets: [
          { label: 'Deep', data: history.map((row) => toHours(row.sleep_deep_sec)), backgroundColor: CHART_COLORS.deep, ...barCommon },
          { label: 'Light', data: history.map((row) => toHours(row.sleep_light_sec)), backgroundColor: CHART_COLORS.light, ...barCommon },
          { label: 'REM', data: history.map((row) => toHours(row.sleep_rem_sec)), backgroundColor: CHART_COLORS.rem, ...barCommon },
          { label: 'Awake', data: history.map((row) => toHours(row.sleep_awake_sec)), backgroundColor: CHART_COLORS.awake, ...barCommon },
        ],
      },
      options: {
        responsive: true,
        maintainAspectRatio: false,
        interaction: { mode: 'index', intersect: false },
        plugins: { legend: legendConfig(), tooltip: sleepOptions },
        scales: {
          x: { ...xAxis(), stacked: true },
          y: {
            stacked: true,
            beginAtZero: true,
            grid: { color: 'rgba(148, 163, 184, 0.09)' },
            border: { display: false },
            ticks: { color: '#7c8ba3', font: { size: 11 }, callback: (value) => `${value}h` },
            title: axisTitle('hours'),
          },
        },
      },
    });
  }

  // ---------------------------------------------------------------------------
  // Activities
  // ---------------------------------------------------------------------------

  function activityMeta(type) {
    const key = String(type || '').toLowerCase();
    for (const name of Object.keys(ACTIVITY_META)) {
      if (key.includes(name)) return { ...ACTIVITY_META[name], key: name };
    }
    if (key.includes('weight') || key.includes('core') || key.includes('training')) {
      return { ...ACTIVITY_META.strength, key: 'strength' };
    }
    if (key.includes('hik')) return { label: 'Hiking', icon: '🥾', cls: 'walking', key: 'hiking' };
    if (key.includes('swim')) return { label: 'Swimming', icon: '🏊', cls: 'other', key: 'swim' };
    return { label: type ? titleCase(String(type).replace(/_/g, ' ')) : 'Activity', icon: '❤️', cls: 'other', key: 'other' };
  }

  function renderDetailTable() {
    const body = $('#detail-body');
    const table = $('#detail-table');
    const empty = $('#detail-empty');
    const count = $('#detail-count');
    if (!body || !table || !empty) return;

    const rows = [...(Array.isArray(state.history) ? state.history : [])].reverse();
    if (count) count.textContent = rows.length ? `${rows.length} days · newest first` : '';
    if (!rows.length) {
      body.innerHTML = '';
      table.classList.add('hidden');
      empty.classList.remove('hidden');
      return;
    }
    empty.classList.add('hidden');
    table.classList.remove('hidden');

    const unit = (value, digits, suffix) => {
      const n = toNum(value);
      if (n == null) return '—';
      return `${fmtNum(n, digits)} ${suffix}`;
    };
    const signed = (value, sign) => {
      const n = toNum(value);
      return n == null ? '—' : `${sign}${fmtNum(n)}`;
    };

    body.innerHTML = rows.map((r) => {
      const cells = [
        esc(fmtDateShort(r.date)),
        fmtNum(r.resting_hr),
        fmtNum(r.min_hr),
        fmtNum(r.max_hr),
        esc((r.hrv_status || '—').toString().toUpperCase()),
        fmtNum(r.hrv_last_night_avg, 1),
        fmtNum(r.hrv_weekly_avg, 1),
        r.body_battery_current == null ? '—' : `${fmtNum(r.body_battery_current)}/100`,
        fmtNum(r.body_battery_high),
        fmtNum(r.body_battery_low),
        signed(r.body_battery_charged, '+'),
        signed(r.body_battery_drained, '−'),
        fmtNum(r.stress_avg),
        fmtNum(r.stress_max),
        fmtNum(r.sleep_score),
        esc(fmtHoursMins(r.sleep_duration_sec)),
        esc(fmtHoursMins(r.sleep_deep_sec)),
        esc(fmtHoursMins(r.sleep_light_sec)),
        esc(fmtHoursMins(r.sleep_rem_sec)),
        esc(fmtHoursMins(r.sleep_awake_sec)),
        fmtNum(r.steps),
        r.distance_m == null ? '—' : `${(Number(r.distance_m) / 1000).toFixed(2)} km`,
        fmtNum(r.calories_active),
        fmtNum(r.calories_total),
        unit(r.spo2_avg, 1, '%'),
        unit(r.respiration_avg, 1, 'br/min'),
        unit(r.vo2_max, 1, 'mL/kg/min'),
        r.training_readiness == null ? '—' : `${fmtNum(r.training_readiness)}/100`,
      ];
      return `<tr>${cells.map((value, index) => `<td${index === 0 ? '' : ' class="num"'}><span class="cell">${value}</span></td>`).join('')}</tr>`;
    }).join('');
  }

  function renderActivities() {
    const body = $('#activities-body');
    const empty = $('#activities-empty');
    const table = $('#activities-table');
    const count = $('#activities-count');
    if (!body || !empty || !table) return;

    const items = Array.isArray(state.activities) ? state.activities : [];
    if (count) count.textContent = items.length ? `${items.length} most recent` : '';

    if (!items.length) {
      body.innerHTML = '';
      table.classList.add('hidden');
      empty.classList.remove('hidden');
      return;
    }
    empty.classList.add('hidden');
    table.classList.remove('hidden');

    body.innerHTML = items.map((act) => {
      const meta = activityMeta(act.activity_type);
      const dist = act.distance_m == null ? '—' : `${(Number(act.distance_m) / 1000).toFixed(2)} km`;
      const paceVal = fmtPace(act.avg_pace_sec_per_km);
      const paceHtml = paceVal == null
        ? '—'
        : `${esc(paceVal)}<span class="pace-note">/km</span>`;
      const hr = act.avg_hr == null ? '—' : `${Math.round(Number(act.avg_hr))} bpm`;
      const maxHr = act.max_hr == null ? '—' : `${Math.round(Number(act.max_hr))} bpm`;
      const kcal = act.calories == null ? '—' : `${fmtNum(act.calories)} kcal`;
      const elev = act.elevation_gain_m == null ? '—' : `↑ ${Math.round(Number(act.elevation_gain_m))} m`;
      const time = fmtTime(act.start_time);
      const when = `${fmtDateShort(act.date)}${time ? `, ${time}` : ''}`;
      return `<tr>
        <td data-label="Date" class="num date-col"><span class="cell">${esc(when)}</span></td>
        <td data-label="Activity"><span class="cell activity-cell">
          <span class="type-chip type-${meta.cls}"><span class="chip-icon" aria-hidden="true">${meta.icon}</span>${esc(meta.label)}</span>
          <span class="activity-name">${esc(act.name || 'Activity')}</span>
        </span></td>
        <td data-label="Distance" class="num"><span class="cell">${esc(dist)}</span></td>
        <td data-label="Duration" class="num"><span class="cell">${esc(fmtDuration(act.duration_sec))}</span></td>
        <td data-label="Pace" class="num"><span class="cell">${paceHtml}</span></td>
        <td data-label="Avg HR" class="num"><span class="cell">${esc(hr)}</span></td>
        <td data-label="Max HR" class="num"><span class="cell">${esc(maxHr)}</span></td>
        <td data-label="Calories" class="num"><span class="cell">${esc(kcal)}</span></td>
        <td data-label="Elevation" class="num"><span class="cell">${esc(elev)}</span></td>
      </tr>`;
    }).join('');
  }

  // ---------------------------------------------------------------------------
  // Notes
  // ---------------------------------------------------------------------------

  function renderNotes() {
    const list = $('#notes-list');
    const empty = $('#notes-empty');
    if (!list || !empty) return;
    const notes = Array.isArray(state.notes) ? state.notes : [];
    if (!notes.length) {
      list.innerHTML = '';
      empty.classList.remove('hidden');
      return;
    }
    empty.classList.add('hidden');
    list.innerHTML = notes.map((note) => {
      const pills = [];
      if (note.mood != null) pills.push(`Mood ${note.mood}/5`);
      if (note.energy != null) pills.push(`Energy ${note.energy}/5`);
      return `<li class="note-item">
        <div class="note-head">
          <span>${esc(relTime(note.created_at) || fmtDateShort(note.date))}</span>
          ${pills.map((p) => `<span class="note-pill">${esc(p)}</span>`).join('')}
          <span class="note-source">${esc(note.source || 'web')}</span>
        </div>
        <p>${esc(note.text)}</p>
      </li>`;
    }).join('');
  }

  function syncPillPickers() {
    $all('.pill-picker').forEach((picker) => {
      const field = picker.dataset.field;
      $all('.pill-opt', picker).forEach((btn) => {
        const selected = noteState[field] === Number(btn.dataset.value);
        btn.classList.toggle('is-selected', selected);
        btn.setAttribute('aria-pressed', selected ? 'true' : 'false');
      });
    });
  }

  // ---------------------------------------------------------------------------
  // Toasts / offline banner / busy state
  // ---------------------------------------------------------------------------

  function showToast(message, type) {
    const region = $('#toast-region');
    if (!region) return;
    const toast = document.createElement('div');
    toast.className = `toast${type === 'error' ? ' toast-error' : ''}`;
    toast.setAttribute('role', type === 'error' ? 'alert' : 'status');
    toast.textContent = message;
    region.appendChild(toast);
    while (region.children.length > 4) region.removeChild(region.firstElementChild);
    window.setTimeout(() => {
      toast.classList.add('toast-leaving');
      window.setTimeout(() => toast.remove(), 240);
    }, 3600);
  }

  function showOffline(message) {
    const banner = $('#offline-banner');
    const msg = $('#offline-message');
    if (msg) msg.textContent = message || 'Start the backend with `cd backend && uvicorn app.main:app --reload`.';
    if (banner) banner.classList.remove('hidden');
  }

  function hideOffline() {
    const banner = $('#offline-banner');
    if (banner) banner.classList.add('hidden');
  }

  function updateButtons() {
    const syncBtn = $('#sync-btn');
    if (syncBtn) {
      syncBtn.disabled = state.busy.sync;
      syncBtn.classList.toggle('is-busy', state.busy.sync);
      const label = syncBtn.querySelector('.btn-label');
      if (label) label.textContent = state.busy.sync ? 'Syncing…' : 'Sync';
    }

    const evalBtn = $('#evaluate-btn');
    if (evalBtn) {
      evalBtn.disabled = state.busy.evaluate;
      evalBtn.classList.toggle('is-busy', state.busy.evaluate);
      const label = evalBtn.querySelector('.btn-label');
      if (label) label.textContent = state.busy.evaluate ? 'Evaluating…' : 'Evaluate';
    }

    $all('[data-action="evaluate"]').forEach((btn) => {
      btn.disabled = state.busy.evaluate;
      btn.classList.toggle('is-busy', state.busy.evaluate);
      const label = btn.querySelector('.btn-label');
      if (label) {
        const suffix = btn.dataset.rangeLabel ? ` ${btn.dataset.rangeLabel}` : '';
        label.textContent = state.busy.evaluate ? 'Evaluating…' : `Evaluate${suffix || ' now'}`;
      }
    });

    const noteBtn = $('#note-submit');
    if (noteBtn) {
      noteBtn.disabled = state.busy.note;
      noteBtn.classList.toggle('is-busy', state.busy.note);
      const label = noteBtn.querySelector('.btn-label');
      if (label) label.textContent = state.busy.note ? 'Saving…' : 'Save note';
    }

    const retryBtn = $('#retry-btn');
    if (retryBtn) retryBtn.disabled = state.busy.refresh;
  }

  // ---------------------------------------------------------------------------
  // Data loading & actions
  // ---------------------------------------------------------------------------

  function renderAll() {
    renderHeader();
    renderKpis();
    renderEvaluation();
    renderCharts();
    renderDetailTable();
    renderActivities();
    renderNotes();
    updateButtons();
  }

  async function refreshAll(options) {
    const opts = options || {};
    const seq = (state.refreshSeq += 1);
    const range = state.range;
    state.busy.refresh = true;
    updateButtons();

    try {
      const [health, today, history, activities, notes] = await Promise.all([
        api('/api/health'),
        api('/api/today'),
        api(`/api/history?days=${range}`),
        api('/api/activities?limit=20'),
        api('/api/notes?days=7'),
      ]);
      if (seq !== state.refreshSeq) return;

      state.health = health;
      state.today = today;
      state.history = Array.isArray(history) ? history : [];
      state.activities = Array.isArray(activities) ? activities : [];
      state.notes = Array.isArray(notes) ? notes : [];
      state.evaluation = today && today.evaluation ? today.evaluation : null;

      hideOffline();
      renderAll();
    } catch (err) {
      if (seq !== state.refreshSeq) return;
      state.health = null;
      renderHeader();
      updateButtons();
      showOffline(err && err.message ? err.message : 'Could not reach the backend.');
      if (!opts.silent) showToast((err && err.message) || 'Could not reach the backend.', 'error');
    } finally {
      if (seq === state.refreshSeq) {
        state.busy.refresh = false;
        updateButtons();
      }
    }
  }

  function setRange(days) {
    if (!ALLOWED_RANGES.includes(days) || days === state.range) return;
    state.range = days;
    $all('.seg-btn').forEach((btn) => {
      const active = Number(btn.dataset.range) === days;
      btn.classList.toggle('is-active', active);
      btn.setAttribute('aria-pressed', active ? 'true' : 'false');
    });
    renderHeader();
    if (state.evaluation == null) renderEvaluation(); // update "Evaluate last N days" copy
    updateButtons();
    refreshAll({ silent: true });
  }

  async function handleSync() {
    if (state.busy.sync) return;
    state.busy.sync = true;
    updateButtons();
    try {
      const result = await api(`/api/sync?days=${state.range}`, { method: 'POST' });
      showToast(`Synced ${result.synced_days} day${result.synced_days === 1 ? '' : 's'} · ${result.synced_activities} activit${result.synced_activities === 1 ? 'y' : 'ies'}`);
      await refreshAll({ silent: true });
    } catch (err) {
      showToast((err && err.message) || 'Sync failed.', 'error');
      if (err && err.isNetwork) showOffline(err.message);
    } finally {
      state.busy.sync = false;
      updateButtons();
    }
  }

  async function handleEvaluate() {
    if (state.busy.evaluate) return;
    state.busy.evaluate = true;
    updateButtons();
    try {
      const evaluation = await api('/api/evaluate', {
        method: 'POST',
        body: JSON.stringify({ days: state.range }),
      });
      state.evaluation = evaluation;
      if (state.today) state.today.evaluation = evaluation;
      renderEvaluation();
      updateButtons();
      showToast(`AI brief ready — ${evaluation.readiness_label || 'Steady'} (${evaluation.provider || 'AI'})`);
      const card = $('#ai-card');
      if (card && typeof card.scrollIntoView === 'function') {
        card.scrollIntoView({ behavior: 'smooth', block: 'nearest' });
      }
    } catch (err) {
      showToast((err && err.message) || 'Evaluation failed.', 'error');
      if (err && err.isNetwork) showOffline(err.message);
    } finally {
      state.busy.evaluate = false;
      updateButtons();
    }
  }

  async function handleNoteSubmit(event) {
    event.preventDefault();
    const input = $('#note-text');
    if (!input) return;
    const text = input.value.trim();
    if (!text) {
      input.focus();
      return;
    }
    if (state.busy.note) return;
    state.busy.note = true;
    updateButtons();
    try {
      const body = { text, source: 'web' };
      if (noteState.mood != null) body.mood = noteState.mood;
      if (noteState.energy != null) body.energy = noteState.energy;
      await api('/api/notes', { method: 'POST', body: JSON.stringify(body) });

      input.value = '';
      noteState.mood = null;
      noteState.energy = null;
      syncPillPickers();

      const [today, notes] = await Promise.all([api('/api/today'), api('/api/notes?days=7')]);
      state.today = today;
      state.notes = Array.isArray(notes) ? notes : [];
      state.evaluation = today && today.evaluation ? today.evaluation : state.evaluation;
      hideOffline();
      renderKpis();
      renderEvaluation();
      renderNotes();
      showToast('Note saved');
    } catch (err) {
      showToast((err && err.message) || 'Could not save note.', 'error');
      if (err && err.isNetwork) showOffline(err.message);
    } finally {
      state.busy.note = false;
      updateButtons();
    }
  }

  // ---------------------------------------------------------------------------
  // Init
  // ---------------------------------------------------------------------------

  function init() {
    $all('.seg-btn').forEach((btn) => {
      btn.addEventListener('click', () => setRange(Number(btn.dataset.range)));
    });

    const syncBtn = $('#sync-btn');
    if (syncBtn) syncBtn.addEventListener('click', handleSync);
    const evalBtn = $('#evaluate-btn');
    if (evalBtn) evalBtn.addEventListener('click', handleEvaluate);
    const retryBtn = $('#retry-btn');
    if (retryBtn) retryBtn.addEventListener('click', () => refreshAll());

    const aiCard = $('#ai-card');
    if (aiCard) {
      aiCard.addEventListener('click', (event) => {
        const btn = event.target.closest ? event.target.closest('[data-action="evaluate"]') : null;
        if (btn) handleEvaluate();
      });
    }

    const noteForm = $('#note-form');
    if (noteForm) noteForm.addEventListener('submit', handleNoteSubmit);

    $all('.pill-picker .pill-opt').forEach((btn) => {
      btn.addEventListener('click', () => {
        const picker = btn.closest('.pill-picker');
        if (!picker) return;
        const field = picker.dataset.field;
        const value = Number(btn.dataset.value);
        noteState[field] = noteState[field] === value ? null : value;
        syncPillPickers();
      });
    });

    syncPillPickers();
    updateButtons();
    refreshAll();

    // Gentle auto-refresh: keep the dashboard current without fighting user actions.
    window.setInterval(() => {
      if (document.hidden) return;
      if (state.busy.sync || state.busy.evaluate || state.busy.note || state.busy.refresh) return;
      refreshAll({ silent: true });
    }, 60000);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
