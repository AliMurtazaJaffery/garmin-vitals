/* Garmin Vitals — mobile PWA core: state, API, formatting, shell, overlays. */
(function () {
  'use strict';

  const GV = window.GV || (window.GV = {});
  const TOKEN_KEY = 'gv_access_token';
  GV.TOKEN_KEY = TOKEN_KEY;

  GV.INFO = {
    body_battery: 'Body Battery (0–100) estimates available energy from HRV, resting HR, sleep and stress. Higher means more reserves; dips show when stress drained it.',
    hrv: 'Heart Rate Variability (ms) — higher night-time HRV versus your personal baseline usually signals good recovery. Status compares it with your 7-day baseline.',
    hrv_weekly: 'Your 7-day HRV average, used together with last night’s HRV to show the recovery trend.',
    resting_hr: 'Resting heart rate (bpm) is measured overnight. A lower value within your own range generally suggests better recovery.',
    stress: 'Garmin stress score (0–100) reflects HRV and movement. Low is calm, medium is typical daytime load, high means your body is under strain.',
    sleep_score: 'Garmin sleep score (0–100) combines sleep duration, stages, timing and restorative quality.',
    sleep_duration: 'Total overnight sleep, excluding daytime naps. Garmin reports it as time asleep, not time in bed.',
    sleep_need: 'Garmin Sleep Need is a personal nightly target adjusted for training load, HRV, stress and recent sleep debt. It is a guide, not a diagnosis.',
    sleep_stages: 'Sleep stages: Deep and REM are the most restorative; Light makes up most of the night. Awake time counts interruptions.',
    sleep_target: 'Garmin’s daily Sleep Need. Comparing average total sleep (overnight + naps) against this target shows whether you keep up day to day.',
    sleep_total: 'Average total sleep per day combines overnight sleep and recorded daytime naps. The accumulated footer adds them across the whole selected window.',
    naps: 'Daytime naps detected by the watch or logged manually. Naps are separate from overnight sleep and add to total daily sleep.',
    steps: 'Daily step count from the watch, compared with your Garmin daily step goal.',
    distance: 'Distance covered walking/running during the day, from steps and GPS activity.',
    calories: 'Active calories are burned through movement and exercise; total includes resting metabolism; resting is your basal burn.',
    intensity: 'Intensity minutes count moderate activity 1:1 and vigorous activity 2:1 toward Garmin’s weekly goal.',
    hydration: 'Logged water intake compared with your Garmin hydration goal.',
    floors: 'Floors climbed and descended during the day, tracked by the watch barometer.',
    training_readiness: 'Training Readiness (0–100) blends sleep, recovery time, HRV, acute load, sleep history and stress. Higher means more capacity for hard work today.',
    training_load: 'Acute load is the recent 7-day training load; chronic is the longer 28-day base. ACWR compares them — roughly 0.8–1.3 is a balanced build zone.',
    acwr: 'Acute:Chronic Workload Ratio compares short-term (7-day) with long-term (28-day) training load. Very high ratios can signal too-fast ramp-up.',
    vo2: 'VO₂ max estimates aerobic fitness (mL/kg/min). Garmin records it on outdoor runs or qualifying activities.',
    fitness_age: 'Garmin fitness age compares your VO₂ max and activity to an age-based fitness standard.',
    spo2: 'Blood oxygen saturation (SpO₂ %) measured overnight or during the day. Values are informational and vary with altitude and sensor fit.',
    respiration: 'Breathing rate in breaths per minute (br/min), typically measured overnight and during rest.',
    weight: 'Body weight from Garmin scale weigh-ins or manual entries. Trends matter more than single readings.',
    bmi: 'Body Mass Index from weight and height. It is a broad screening number, not a diagnosis.',
    sleep_bb: 'Body Battery change during sleep: how much energy the overnight rest restored.',
    overnight_hr: 'Average heart rate during sleep. Lower relative to your own baseline usually suggests better recovery.',
    overnight_hrv: 'Average HRV during sleep, reflecting overnight recovery of the nervous system.',
  };

  GV.state = {
    token: localStorage.getItem(TOKEN_KEY) || '',
    tab: 'today',
    health: null,
    online: true,
    healthError: null,
    syncing: false,
    evaluating: false,
    today: null,
    env: null,
    history: [],
    historyLoaded: false,
    insights: null,
    averages: null,
    activities: null,
    bestEfforts: null,
    notes: null,
    latestEval: null,
    evalLoaded: false,
    aiStatus: null,
    aiModels: null,
    chatMessages: [],
    chatSession: null,
    chatStreaming: false,
    chatAbort: null,
    chatConfigError: '',
    currentDate: null,
    currentSection: 'recovery',
    avgDays: 7,
    trendDays: 30,
    sleepBarDate: null,
    activityCategory: 'all',
    aiDays: 0,
    detailDate: null,
    noteMood: null,
    noteEnergy: null,
    loading: {},
    errors: {},
    baselineCache: new Map(),
    analyses: new Map(),
    activityDetails: new Map(),
    sheet: null,
    showTokenGate: false,
    tokenError: '',
    lastRefresh: 0,
  };

  GV.views = {};
  GV.loaders = {};
  GV.actions = {};
  GV.afterView = {};
  GV.sheets = {};
  GV.charts = {};

  // ---------- Escaping & formatting ----------
  function esc(v) {
    return String(v == null ? '' : v).replace(/[&<>"']/g, (c) => (
      { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]
    ));
  }
  GV.esc = esc;
  const DASH = '—';
  GV.DASH = DASH;
  GV.dash = DASH;

  GV.isNum = function (v) {
    return v !== null && v !== undefined && v !== '' && !Number.isNaN(Number(v));
  };

  GV.num = function (v, digits) {
    if (!GV.isNum(v)) return DASH;
    return Number(v).toLocaleString('en-US', {
      minimumFractionDigits: digits || 0,
      maximumFractionDigits: digits || 0,
    });
  };

  GV.fNum = function (v, digits, unit) {
    if (!GV.isNum(v)) return DASH;
    return GV.num(v, digits) + (unit ? ' ' + unit : '');
  };

  GV.fmtDur = function (sec) {
    if (!GV.isNum(sec)) return DASH;
    const totalMin = Math.round(Number(sec) / 60);
    if (totalMin <= 0) return '0m';
    const h = Math.floor(totalMin / 60);
    const m = totalMin % 60;
    if (h > 0) return h + 'h ' + m + 'm';
    return m + 'm';
  };

  GV.fmtMin = function (min) {
    if (!GV.isNum(min)) return DASH;
    return GV.fmtDur(Number(min) * 60);
  };

  GV.fmtClock = function (v) {
    if (!v) return DASH;
    const s = String(v);
    const m = s.match(/T(\d{2}:\d{2})/);
    if (m) return m[1];
    if (/^\d{2}:\d{2}/.test(s)) return s.slice(0, 5);
    return s;
  };

  GV.parseDate = function (s) {
    if (!s) return null;
    const [y, m, d] = String(s).slice(0, 10).split('-').map(Number);
    if (!y || !m || !d) return new Date(s);
    return new Date(y, m - 1, d);
  };

  GV.fmtDay = function (s) {
    if (!s) return DASH;
    const d = GV.parseDate(s);
    if (!d || isNaN(d)) return String(s);
    return d.toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric' });
  };

  GV.fmtShort = function (s) {
    if (!s) return '';
    const d = GV.parseDate(s);
    if (!d || isNaN(d)) return String(s).slice(0, 5);
    return d.toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
  };

  GV.fmtDateTime = function (iso) {
    if (!iso) return DASH;
    const d = new Date(String(iso).replace(' ', 'T'));
    if (isNaN(d)) return String(iso);
    return d.toLocaleString('en-US', { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
  };

  GV.relTime = function (iso) {
    if (!iso) return DASH;
    const d = new Date(String(iso).replace(' ', 'T'));
    if (isNaN(d)) return String(iso);
    const diff = Math.max(0, Date.now() - d.getTime());
    const mins = Math.floor(diff / 60000);
    if (mins < 1) return 'just now';
    if (mins < 60) return mins + 'm ago';
    const hrs = Math.floor(mins / 60);
    if (hrs < 24) return hrs + 'h ago';
    const days = Math.floor(hrs / 24);
    return days + 'd ago';
  };

  GV.fmtPace = function (secPerKm) {
    if (!GV.isNum(secPerKm) || Number(secPerKm) <= 0) return DASH;
    const total = Math.round(Number(secPerKm));
    const m = Math.floor(total / 60);
    const s = total % 60;
    return m + ':' + String(s).padStart(2, '0') + '/km';
  };

  GV.fmtRace = function (sec) {
    if (!GV.isNum(sec)) return DASH;
    const total = Math.round(Number(sec));
    const h = Math.floor(total / 3600);
    const m = Math.floor((total % 3600) / 60);
    const s = total % 60;
    if (h > 0) return h + ':' + String(m).padStart(2, '0') + ':' + String(s).padStart(2, '0');
    return m + ':' + String(s).padStart(2, '0');
  };

  GV.fmtKm = function (m, digits) {
    if (!GV.isNum(m)) return DASH;
    return GV.num(Number(m) / 1000, digits === undefined ? 2 : digits) + ' km';
  };

  GV.windowLabel = function (w) {
    if (!w) return '';
    if (w.label) return w.label;
    if (w.start_date && w.end_date) return GV.fmtShort(w.start_date) + ' – ' + GV.fmtShort(w.end_date);
    return '';
  };

  // ---------- Icons ----------
  const ICONS = {
    heart: '<path d="M20.8 4.6a5.5 5.5 0 0 0-7.8 0L12 5.7l-1-1.1a5.5 5.5 0 0 0-7.8 7.8l1 1.1L12 21l7.8-7.5 1-1.1a5.5 5.5 0 0 0 0-7.8z"/>',
    pulse: '<path d="M3 12h4l2.5-7 4 14 2.5-7H21"/>',
    chart: '<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/>',
    trend: '<path d="M3 17l6-6 4 4 8-8"/><path d="M15 7h6v6"/>',
    clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
    run: '<circle cx="13" cy="4" r="2"/><path d="M6 21l3-6 3 2 2-5 5 1"/><path d="M9 10l3-3 4 2 3 4"/>',
    spark: '<path d="M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8z"/><path d="M19 16l.8 2.2L22 19l-2.2.8L19 22l-.8-2.2L16 19l2.2-.8z"/>',
    note: '<path d="M5 4h14v16H5z"/><path d="M8 8h8M8 12h8M8 16h5"/>',
    gear: '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.9l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.9-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.2a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.9.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.9 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.2a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.9l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.9.3h.1a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.2a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.9-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.9v.1a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.2a1.7 1.7 0 0 0-1.4 1z"/>',
    sync: '<path d="M21 12a9 9 0 0 1-15.5 6.2L3 16"/><path d="M3 12a9 9 0 0 1 15.5-6.2L21 8"/><path d="M21 3v5h-5M3 21v-5h5"/>',
    moon: '<path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/>',
    bolt: '<path d="M13 2L4 14h7l-1 8 9-12h-7z"/>',
    send: '<path d="M22 2L11 13"/><path d="M22 2l-7 20-4-9-9-4z"/>',
    stop: '<rect x="6" y="6" width="12" height="12" rx="2"/>',
    x: '<path d="M18 6L6 18M6 6l12 12"/>',
    info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5M12 8h.01"/>',
    globe: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a15 15 0 0 1 0 18M12 3a15 15 0 0 0 0 18"/>',
    trophy: '<path d="M8 21h8M12 17v4M7 4h10v6a5 5 0 0 1-10 0z"/><path d="M7 6H4a3 3 0 0 0 3 3M17 6h3a3 3 0 0 1-3 3"/>',
    weight: '<circle cx="12" cy="5" r="2"/><path d="M6 21l2-9h8l2 9z"/>',
    drop: '<path d="M12 3s6 6.5 6 11a6 6 0 0 1-12 0c0-4.5 6-11 6-11z"/>',
    wind: '<path d="M3 8h11a3 3 0 1 0-3-3M3 12h15a3 3 0 1 1-3 3M3 16h8a2.5 2.5 0 1 1-2.5 2.5"/>',
    flame: '<path d="M12 3c2 4 6 6 6 11a6 6 0 0 1-12 0c0-2 1-4 2.5-6 .5 2 1.5 3 2.5 3 0-3 0-5 1-8z"/>',
    footsteps: '<path d="M8 3c2 0 3 2 3 5s0 5-2 5-3-2-3-5 0-5 2-5zM5 17c0-2 2-3 4-2s3 2 3 4-2 3-4 2-3-2-3-4zM16 3c2 0 3 2 3 5s0 5-2 5-3-2-3-5 0-5 2-5zM13 17c0-2 2-3 4-2s3 2 3 4-2 3-4 2-3-2-3-4z"/>',
    brain: '<path d="M9 4a3 3 0 0 0-3 3 3 3 0 0 0-2 5 3 3 0 0 0 2 5 3 3 0 0 0 6 1V4H9zM15 4a3 3 0 0 1 3 3 3 3 0 0 1 2 5 3 3 0 0 1-2 5 3 3 0 0 1-6 1V4h3z"/>',
  };
  GV.ic = function (name, size, cls) {
    const s = size || 16;
    return '<svg class="' + (cls || '') + '" width="' + s + '" height="' + s + '" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">' + (ICONS[name] || ICONS.info) + '</svg>';
  };

  // ---------- API ----------
  class AuthError extends Error {}
  GV.AuthError = AuthError;

  GV.authHeaders = function (extra) {
    const headers = Object.assign({ Accept: 'application/json' }, extra || {});
    if (GV.state.token) headers.Authorization = 'Bearer ' + GV.state.token;
    return headers;
  };

  GV.api = async function (path, opts) {
    opts = opts || {};
    const headers = GV.authHeaders(opts.headers);
    let body = opts.body;
    if (body !== undefined && !(body instanceof FormData)) {
      headers['Content-Type'] = 'application/json';
      body = JSON.stringify(body);
    }
    const res = await fetch(path, { method: opts.method || 'GET', headers, body, signal: opts.signal });
    if (!res.ok) {
      let detail = '';
      try {
        const j = await res.json();
        detail = typeof j.detail === 'string' ? j.detail : (j.detail ? JSON.stringify(j.detail) : '');
      } catch (e) { /* ignore */ }
      if (res.status === 401 && /access token/i.test(detail)) {
        GV.showTokenGate(detail);
        throw new AuthError(detail);
      }
      const err = new Error(detail || ('Request failed (' + res.status + ')'));
      err.status = res.status;
      throw err;
    }
    const ct = res.headers.get('content-type') || '';
    if (ct.includes('application/json')) return res.json();
    return res.text();
  };

  // ---------- Toasts ----------
  let toastTimer = null;
  GV.toast = function (msg, type) {
    let el = document.getElementById('toast');
    if (!el) {
      el = document.createElement('div');
      el.id = 'toast';
      document.body.appendChild(el);
    }
    el.textContent = msg;
    el.className = 'show' + (type === 'error' ? ' error' : '');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { el.className = ''; }, 3200);
  };

  // ---------- Shared UI pieces ----------
  GV.barHtml = function (value, max, cls) {
    if (!GV.isNum(value) || !GV.isNum(max) || Number(max) <= 0) return '';
    const pct = Math.max(0, Math.min(100, (Number(value) / Number(max)) * 100));
    return '<div class="bar ' + (cls || 'green') + '"><span style="width:' + pct.toFixed(1) + '%"></span></div>';
  };

  GV.stageBarHtml = function (row) {
    const deep = Number(row.sleep_deep_sec) || 0;
    const light = Number(row.sleep_light_sec) || 0;
    const rem = Number(row.sleep_rem_sec) || 0;
    const awake = Number(row.sleep_awake_sec) || 0;
    const total = deep + light + rem + awake;
    if (total <= 0) return '';
    const p = (v) => ((v / total) * 100).toFixed(1) + '%';
    return '<div class="stage-bar">' +
      (deep > 0 ? '<span class="stage-deep" style="width:' + p(deep) + '"></span>' : '') +
      (light > 0 ? '<span class="stage-light" style="width:' + p(light) + '"></span>' : '') +
      (rem > 0 ? '<span class="stage-rem" style="width:' + p(rem) + '"></span>' : '') +
      (awake > 0 ? '<span class="stage-awake" style="width:' + p(awake) + '"></span>' : '') +
      '</div>';
  };

  GV.stageLegendHtml = function () {
    return '<div class="legend">' +
      '<span><i class="stage-deep"></i>Deep</span>' +
      '<span><i class="stage-light"></i>Light</span>' +
      '<span><i class="stage-rem"></i>REM</span>' +
      '<span><i class="stage-awake"></i>Awake</span>' +
      '</div>';
  };

  GV.infoBtn = function (key) {
    if (!key || !GV.INFO[key]) return '';
    return '<button class="info-btn" data-action="info" data-key="' + esc(key) + '" aria-label="Info">i</button>';
  };

  GV.tile = function (o) {
    const accent = o.accent ? ' style="--accent:var(--' + o.accent + ')"' : '';
    const dot = o.accent ? '<span class="dot"></span>' : '';
    const value = o.value === undefined || o.value === null ? DASH : o.value;
    const isDash = String(value) === DASH || value === '';
    return '<div class="tile' + (o.wide ? ' wide' : '') + (o.full ? ' full' : '') + '"' + accent + '>' +
      '<div class="tile-label">' + dot + esc(o.label) + GV.infoBtn(o.info) + (o.badge || '') + '</div>' +
      '<div class="tile-value' + (isDash ? ' na' : '') + '">' + value + (o.unit ? '<small>' + esc(o.unit) + '</small>' : '') + '</div>' +
      (o.sub ? '<div class="tile-sub">' + o.sub + '</div>' : '') +
      (o.bar || '') +
      '</div>';
  };

  GV.outlierHtml = function (metricKey, date) {
    const map = GV.state.baselineCache.get(date);
    if (!map) return '';
    const m = map[metricKey];
    if (!m || !m.is_outlier) return '';
    const side = m.side === 'high' ? 'High' : (m.side === 'low' ? 'Low' : 'Outlier');
    return '<button class="outlier" data-action="baseline-info" data-date="' + esc(date) + '" data-key="' + esc(metricKey) + '" style="margin-left:4px">⚠ ' + side + '</button>';
  };

  GV.loadingHtml = function (text) {
    return '<div class="loading-block"><div class="spinner sm"></div><span>' + esc(text || 'Loading…') + '</span></div>';
  };

  GV.emptyHtml = function (title, sub) {
    return '<div class="empty"><strong>' + esc(title) + '</strong>' + (sub ? esc(sub) : '') + '</div>';
  };

  // ---------- Auth gate ----------
  GV.showTokenGate = function (detail) {
    const s = GV.state;
    if (s.showTokenGate) return;
    s.showTokenGate = true;
    s.token = '';
    localStorage.removeItem(TOKEN_KEY);
    s.tokenError = detail === 'Access token required.' ? 'Enter the access token configured on your server.' : (detail || 'Access token required.');
    s.loading = {};
    GV.renderAll();
  };

  GV.submitToken = function (raw) {
    const token = (raw || '').trim();
    if (!token) {
      const el = document.getElementById('gate-error');
      if (el) el.textContent = 'Enter the access token from your server .env.';
      return;
    }
    GV.state.token = token;
    localStorage.setItem(TOKEN_KEY, token);
    GV.state.showTokenGate = false;
    GV.state.tokenError = '';
    GV.state.loading = {};
    GV.state.health = null;
    GV.initAfterAuth();
  };

  // ---------- Data loading ----------
  GV.ensureHealth = async function (force) {
    if (!force && GV.state.health) return GV.state.health;
    try {
      const health = await GV.api('/api/health');
      GV.state.health = health;
      GV.state.online = true;
      GV.state.healthError = null;
      return health;
    } catch (e) {
      if (e instanceof AuthError) throw e;
      GV.state.online = false;
      GV.state.healthError = e.message;
      return null;
    }
  };

  GV.ensureHistory = async function (force) {
    if (!force && GV.state.historyLoaded) return GV.state.history;
    const rows = await GV.api('/api/history?days=0');
    GV.state.history = Array.isArray(rows) ? rows : [];
    GV.state.historyLoaded = true;
    return GV.state.history;
  };

  GV.ensureInsights = async function (force) {
    if (!force && GV.state.insights) return GV.state.insights;
    GV.state.insights = await GV.api('/api/insights');
    return GV.state.insights;
  };

  GV.recordedDays = function () {
    const rows = GV.state.history || [];
    return rows.filter((r) => {
      if (!r) return false;
      return r.sleep_score != null || (r.sleep_duration_sec || 0) > 0 || r.resting_hr != null ||
        r.hrv_last_night_avg != null || r.body_battery_current != null || r.stress_avg != null ||
        r.training_readiness != null || (r.steps || 0) > 0 || r.calories_total != null ||
        (r.nap_count || 0) > 0;
    }).map((r) => r.date).sort();
  };

  GV.latestRecordedDate = function () {
    const days = GV.recordedDays();
    if (days.length) return days[days.length - 1];
    if (GV.state.today && GV.state.today.vitals && GV.state.today.vitals.date) return GV.state.today.vitals.date;
    return new Date().toISOString().slice(0, 10);
  };

  GV.rowForDate = function (date) {
    const rows = GV.state.history || [];
    for (let i = rows.length - 1; i >= 0; i--) {
      if (rows[i].date === date) return rows[i];
    }
    if (GV.state.today && GV.state.today.vitals && GV.state.today.vitals.date === date) return GV.state.today.vitals;
    return { date };
  };

  GV.ensureBaselines = async function (date) {
    if (!date) return;
    const cached = GV.state.baselineCache.get(date);
    if (cached && cached.__loading) return;
    if (cached && Date.now() - (cached.__at || 0) < 120000) return;
    GV.state.baselineCache.set(date, { __loading: true, __at: Date.now() });
    try {
      const res = await GV.api('/api/baselines?date=' + encodeURIComponent(date));
      const map = Object.assign({}, res.metrics || {});
      map.__at = Date.now();
      GV.state.baselineCache.set(date, map);
      if (GV.state.tab === 'current' && GV.state.currentDate === date) GV.updateView();
    } catch (e) {
      GV.state.baselineCache.delete(date);
      if (e instanceof AuthError) return;
    }
  };

  GV.loadTabData = async function (tab, force) {
    const s = GV.state;
    if (s.loading[tab]) return;
    if (tab === 'current') {
      const need = force || !s.historyLoaded || !s.insights;
      if (need) {
        s.loading[tab] = true;
        if (s.tab === tab) GV.updateView();
      }
      try {
        await Promise.all([GV.ensureHistory(force), GV.ensureInsights(force)]);
        if (!s.currentDate) s.currentDate = GV.latestRecordedDate();
        const days = GV.recordedDays();
        if (s.currentDate && days.length && !days.includes(s.currentDate)) s.currentDate = days[days.length - 1];
        delete s.errors.current;
        s.loading[tab] = false;
        if (s.tab === tab) GV.updateView();
        GV.ensureBaselines(s.currentDate);
      } catch (e) {
        s.loading[tab] = false;
        if (e instanceof AuthError) return;
        s.errors[tab] = e.message || 'Could not load data';
        if (s.tab === tab) GV.updateView();
      }
      return;
    }

    const loader = GV.loaders[tab];
    if (!loader) return;
    try {
      const didLoad = await loader(force);
      delete s.errors[tab];
      if (didLoad === true && s.tab === tab) GV.updateView();
    } catch (e) {
      if (e instanceof AuthError) return;
      s.errors[tab] = e.message || 'Could not load data';
      if (s.tab === tab) GV.updateView();
    }
  };

  GV.switchTab = function (tab) {
    const s = GV.state;
    if (s.tab === tab && !s.sheet) return;
    s.tab = tab;
    s.sheet = null;
    GV.updateOverlay();
    window.scrollTo(0, 0);
    GV.updateChrome();
    GV.updateView();
    GV.loadTabData(tab, false);
  };

  // ---------- Shell / rendering ----------
  function tokenGateHtml() {
    const s = GV.state;
    return '<div class="gate-screen">' +
      '<div class="brand-heart" style="width:54px;height:54px;border-radius:16px">' + GV.ic('heart', 26) + '</div>' +
      '<h1>Garmin Vitals</h1>' +
      '<p>This server is protected with an access token. Enter the token from your server’s <code>.env</code> file (<code>APP_ACCESS_TOKEN</code>).</p>' +
      '<form id="gate-form" autocomplete="off">' +
      '<input id="gate-token" type="password" placeholder="Access token" autocomplete="current-password" autocapitalize="off" spellcheck="false">' +
      '<button class="btn primary" type="submit">Unlock</button>' +
      '</form>' +
      '<div class="gate-error" id="gate-error">' + esc(s.tokenError || '') + '</div>' +
      '</div>';
  }

  function shellHtml() {
    return '<header class="topbar" id="topbar"></header>' +
      '<nav class="tabs" id="tabs"></nav>' +
      '<main id="view" tabindex="-1"></main>' +
      '<div id="overlay"></div>' +
      '<div id="toast"></div>';
  }

  GV.renderAll = function () {
    const root = document.getElementById('app');
    if (!root) return;
    if (GV.state.showTokenGate) {
      root.innerHTML = tokenGateHtml();
      const input = document.getElementById('gate-token');
      if (input) setTimeout(() => input.focus(), 60);
      return;
    }
    root.innerHTML = shellHtml();
    GV.updateChrome();
    GV.updateView();
    GV.updateOverlay();
  };

  const TABS = [
    { key: 'today', label: 'Today', icon: 'heart' },
    { key: 'current', label: 'Current', icon: 'pulse' },
    { key: 'averages', label: 'Averages', icon: 'chart' },
    { key: 'trends', label: 'Trends', icon: 'trend' },
    { key: 'history', label: 'History', icon: 'clock' },
    { key: 'activities', label: 'Activities', icon: 'run' },
    { key: 'ai', label: 'AI', icon: 'spark' },
    { key: 'notes', label: 'Notes', icon: 'note' },
  ];

  GV.updateChrome = function () {
    const s = GV.state;
    const top = document.getElementById('topbar');
    const tabs = document.getElementById('tabs');
    if (!top || !tabs) return;
    const health = s.health;
    const live = s.online && !!health;
    let sub = 'Local health archive';
    if (health && health.last_sync) {
      sub = 'Synced ' + GV.relTime(health.last_sync);
    } else if (!s.online) {
      sub = 'Server unreachable';
    }
    top.innerHTML =
      '<div class="topbar-row">' +
        '<div class="brand">' +
          '<div class="brand-heart">' + GV.ic('heart', 15) + '</div>' +
          '<div style="min-width:0">' +
            '<div class="brand-title">Garmin Vitals</div>' +
            '<div class="brand-sub">' + esc(sub) + '</div>' +
          '</div>' +
        '</div>' +
        '<div class="topbar-actions">' +
          '<span class="status-pill ' + (live ? 'live' : 'offline') + '"><span class="dot"></span>' + (live ? 'LIVE' : 'OFFLINE') + '</span>' +
          '<button class="icon-btn green" data-action="sync" aria-label="Sync" ' + (s.syncing ? 'disabled' : '') + '>' + GV.ic('sync', 17, s.syncing ? 'rotating' : '') + '</button>' +
          '<button class="icon-btn" data-action="open-settings" aria-label="Settings">' + GV.ic('gear', 17) + '</button>' +
        '</div>' +
      '</div>';
    tabs.innerHTML = TABS.map((t) => (
      '<button class="tab' + (s.tab === t.key ? ' active' : '') + '" data-action="tab" data-tab="' + t.key + '">' +
        GV.ic(t.icon, 13) + '<span>' + t.label + '</span>' +
      '</button>'
    )).join('');
  };

  GV.updateView = function () {
    const s = GV.state;
    const view = document.getElementById('view');
    if (!view) return;
    const renderer = GV.views[s.tab];
    let html = '';
    if (s.errors[s.tab]) {
      html = '<div class="empty"><strong>Could not load this tab</strong>' + esc(s.errors[s.tab]) +
        '<div class="mt-12"><button class="btn" data-action="retry-tab">Retry</button></div></div>';
    } else if (renderer) {
      try {
        html = renderer();
      } catch (e) {
        html = '<div class="empty"><strong>Something went wrong</strong>' + esc(e.message || String(e)) + '</div>';
      }
    }
    view.innerHTML = html;
    const after = GV.afterView[s.tab];
    if (after) { try { after(); } catch (e) { /* ignore */ } }
  };

  // ---------- Overlay (sheets) ----------
  GV.showSheet = function (sheet) {
    GV.state.sheet = sheet;
    GV.updateOverlay();
  };
  GV.closeSheet = function () {
    GV.state.sheet = null;
    GV.updateOverlay();
  };

  GV.updateOverlay = function () {
    const el = document.getElementById('overlay');
    const s = GV.state;
    if (!el) return;
    if (!s.sheet) { el.innerHTML = ''; document.body.style.overflow = ''; return; }
    const renderer = GV.sheets[s.sheet.type];
    let inner = '';
    if (renderer) {
      try { inner = renderer(s.sheet); } catch (e) { inner = '<div class="sheet"><p>Sheet error: ' + esc(e.message) + '</p></div>'; }
    } else {
      inner = '<div class="sheet"><p>Unknown panel.</p></div>';
    }
    el.innerHTML = inner;
    document.body.style.overflow = 'hidden';
  };

  // Shared sheet frame
  GV.sheetFrame = function (title, bodyHtml, opts) {
    opts = opts || {};
    const center = opts.center ? ' center' : '';
    return '<div class="overlay-backdrop' + center + '" data-action="backdrop">' +
      '<div class="sheet" role="dialog" aria-modal="true">' +
        '<div class="sheet-grabber"></div>' +
        '<div class="sheet-head"><h2>' + esc(title) + '</h2>' +
          '<button class="close-btn" data-action="close-sheet" aria-label="Close">✕</button>' +
        '</div>' +
        bodyHtml +
      '</div>' +
    '</div>';
  };

  GV.analysisResultHtml = function (res) {
    const a = res.analysis || {};
    const obs = Array.isArray(a.observations) ? a.observations : [];
    const recs = Array.isArray(a.recommendations) ? a.recommendations : [];
    const metaBits = [];
    if (res.provider) metaBits.push(res.provider);
    if (res.model) metaBits.push(res.model);
    const wlabel = GV.windowLabel(res.data_window);
    if (wlabel) metaBits.push(wlabel);
    return '<div class="analysis-summary">' + esc(a.summary || res.summary || 'No summary returned.') + '</div>' +
      (obs.length ? '<div class="analysis-block"><h3>Observations</h3><ul>' + obs.map((o) => '<li>' + esc(o) + '</li>').join('') + '</ul></div>' : '') +
      (recs.length ? '<div class="analysis-block"><h3>Suggestions</h3><ul>' + recs.map((o) => '<li>' + esc(o) + '</li>').join('') + '</ul></div>' : '') +
      '<div class="analysis-meta">' + esc(metaBits.join(' · ')) + '<br>Informational only — not medical advice.</div>';
  };

  GV.analysisKey = function (target) {
    return [target.scope, target.focus, target.days, target.activity_id || '', target.date || ''].join('|');
  };

  GV.openAnalysis = function (target) {
    const s = GV.state;
    const key = GV.analysisKey(target);
    s.sheet = Object.assign({ type: 'analysis', key }, target);
    if (!s.analyses.has(key)) {
      s.analyses.set(key, { loading: true });
      GV.updateOverlay();
      GV.api('/api/analyze', {
        method: 'POST',
        body: {
          scope: target.scope,
          focus: target.focus,
          days: target.days || 0,
          activity_id: target.activity_id || null,
          date: target.date || null,
        },
      }).then((res) => {
        s.analyses.set(key, { result: res });
        if (s.sheet && s.sheet.key === key) GV.updateOverlay();
      }).catch((err) => {
        s.analyses.set(key, { error: err.message || 'Analysis failed' });
        if (s.sheet && s.sheet.key === key) GV.updateOverlay();
      });
    }
    GV.updateOverlay();
  };

  GV.openActivityTypeAnalysis = function (categoryKey, label) {
    const s = GV.state;
    const key = 'activity-type|' + categoryKey;
    s.sheet = {
      type: 'analysis',
      key,
      categoryKey,
      categoryLabel: label || categoryKey,
      title: (label || categoryKey) + ' · Activity Analysis',
      subtitle: 'AI coaching for your sessions of this type',
    };
    if (!s.analyses.has(key)) {
      s.analyses.set(key, { loading: true });
      GV.updateOverlay();
      GV.api('/api/activities/analyze', { method: 'POST', body: { category_key: categoryKey } })
        .then((res) => {
          s.analyses.set(key, {
            result: {
              scope: 'activity_type',
              focus: categoryKey,
              title: (res.category_label || label || categoryKey) + ' · Activity Analysis',
              data_window: res.session_count != null ? { label: res.session_count + ' session' + (res.session_count === 1 ? '' : 's') } : null,
              analysis: res.analysis,
              provider: res.provider,
              model: res.model,
            },
          });
          if (s.sheet && s.sheet.key === key) GV.updateOverlay();
        })
        .catch((err) => {
          s.analyses.set(key, { error: err.message || 'Analysis failed' });
          if (s.sheet && s.sheet.key === key) GV.updateOverlay();
        });
    }
    GV.updateOverlay();
  };

  GV.sheets.analysis = function (sheet) {
    const entry = GV.state.analyses.get(sheet.key);
    let body = '';
    if (!entry || entry.loading) {
      body = '<div class="loading-block"><div class="spinner sm"></div><span>Analyzing your data…</span></div>';
    } else if (entry.error) {
      body = '<div class="empty"><strong>Analysis failed</strong>' + esc(entry.error) +
        '<div class="mt-12"><button class="btn" data-action="retry-analysis" data-key="' + esc(sheet.key) + '">Retry</button></div></div>';
    } else {
      body = GV.analysisResultHtml(entry.result || {});
    }
    const sub = sheet.subtitle ? '<p class="hint" style="margin-top:-6px">' + esc(sheet.subtitle) + '</p>' : '';
    return GV.sheetFrame(sheet.title || 'AI Analysis', sub + body);
  };

  GV.sheets.info = function (sheet) {
    const text = GV.INFO[sheet.key] || 'No extra details available for this metric.';
    return GV.sheetFrame(sheet.title || 'About this metric',
      '<p style="font-size:14px;color:var(--text);line-height:1.5">' + esc(text) + '</p>');
  };

  GV.sheets.baseline = function (sheet) {
    const map = GV.state.baselineCache.get(sheet.date) || {};
    const m = map[sheet.key];
    if (!m) return GV.sheetFrame('Baseline', '<p>No baseline information for this day.</p>');
    const unit = m.unit || '';
    const fmt = (v) => GV.isNum(v) ? GV.num(v, m.digits == null ? 1 : m.digits) + (unit ? ' ' + unit : '') : DASH;
    const sideText = m.side === 'high' ? 'Unusually high' : (m.side === 'low' ? 'Unusually low' : 'Outside usual range');
    const body =
      '<div class="eval-strip" style="margin-bottom:12px">' +
        '<span class="badge rose">⚠ ' + esc(sideText) + '</span>' +
        '<div class="eval-text"><b>' + fmt(m.value) + '</b> vs your usual range ' + fmt(m.usual_low) + ' – ' + fmt(m.usual_high) + '</div>' +
      '</div>' +
      '<div class="detail-group">' +
        detailRow('Metric', esc(m.label || sheet.key)) +
        detailRow('Date', esc(m.date || sheet.date)) +
        detailRow('Median', fmt(m.median)) +
        detailRow('Usual range', fmt(m.usual_low) + ' – ' + fmt(m.usual_high)) +
        detailRow('Percentile', GV.isNum(m.percentile) ? GV.num(m.percentile, 0) + '%' : DASH) +
        detailRow('Robust z-score', GV.isNum(m.robust_z) ? GV.num(m.robust_z, 2) : DASH) +
        detailRow('Samples', GV.isNum(m.sample_count) ? GV.num(m.sample_count, 0) : DASH) +
        detailRow('Window', (m.window_start || DASH) + ' → ' + (m.window_end || DASH)) +
      '</div>' +
      '<p class="hint">Your personal baseline uses the trailing 90 days (excluding this day, at least 14 readings). An outlier is ≥ 2.5 robust SDs from your median and outside the usual percentile band. This is informational, not a medical assessment.</p>';
    return GV.sheetFrame('Personal Baseline · ' + (m.label || ''), body);
  };

  function detailRow(label, value) {
    const na = value === DASH || value === '' || value == null;
    return '<div class="detail-row"><span class="dl">' + esc(label) + '</span><span class="dv' + (na ? ' na' : '') + '">' + (na ? DASH : value) + '</span></div>';
  }
  GV.detailRow = detailRow;

  // ---------- Sync / reset ----------
  GV.resetData = function () {
    const s = GV.state;
    s.today = null;
    s.env = null;
    s.history = [];
    s.historyLoaded = false;
    s.insights = null;
    s.averages = null;
    s.activities = null;
    s.bestEfforts = null;
    s.notes = null;
    s.evalLoaded = false;
    s.baselineCache = new Map();
    s.analyses = new Map();
    s.activityDetails = new Map();
    s.sleepBarDate = null;
    s.currentDate = null;
    s.detailDate = null;
  };

  GV.afterView.ai = function () {
    const box = document.getElementById('chat-messages');
    if (box) box.scrollTop = box.scrollHeight;
  };

  GV.boot = async function () {
    // Service worker (best effort)
    if ('serviceWorker' in navigator) {
      navigator.serviceWorker.register('/app/sw.js', { scope: '/app/' }).catch(() => {});
    }
    const s = GV.state;
    if (s.showTokenGate) { GV.renderAll(); return; }
    GV.renderAll();
    try {
      await GV.ensureHealth(true);
    } catch (e) {
      if (e instanceof AuthError) return;
    }
    GV.updateChrome();
    await GV.loadTabData(s.tab, true);
    GV.updateChrome();
    GV.state.lastRefresh = Date.now();

    // Auto refresh: every 5 minutes, and when returning to the app.
    setInterval(async () => {
      if (document.hidden || GV.state.chatStreaming || GV.state.syncing) return;
      try {
        await GV.ensureHealth(true);
        await GV.loadTabData(GV.state.tab, true);
        GV.updateChrome();
      } catch (e) { /* ignore */ }
    }, 5 * 60 * 1000);

    document.addEventListener('visibilitychange', async () => {
      if (document.hidden) return;
      if (Date.now() - GV.state.lastRefresh < 45000) return;
      if (GV.state.chatStreaming || GV.state.syncing) return;
      GV.state.lastRefresh = Date.now();
      try {
        await GV.ensureHealth(true);
        await GV.loadTabData(GV.state.tab, true);
        GV.updateChrome();
      } catch (e) { /* ignore */ }
    });
  };

  GV.initAfterAuth = async function () {
    const s = GV.state;
    GV.renderAll();
    try {
      await GV.ensureHealth(true);
    } catch (e) {
      if (e instanceof AuthError) return;
    }
    GV.updateChrome();
    await GV.loadTabData(s.tab, true);
    GV.updateChrome();
  };

  // Sync (normal or full backfill)
  GV.doSync = async function (full) {
    const s = GV.state;
    if (s.syncing) return;
    s.syncing = true;
    GV.updateChrome();
    if (s.sheet && s.sheet.type === 'settings') GV.updateOverlay();
    try {
      const path = full ? '/api/sync?full=true' : '/api/sync?days=14';
      const res = await GV.api(path, { method: 'POST' });
      const msg = full
        ? 'Backfilled ' + (res.total_days == null ? 'all' : res.total_days) + ' days · ' + (res.total_activities == null ? 0 : res.total_activities) + ' activities'
        : 'Synced ' + (res.synced_days == null ? 0 : res.synced_days) + ' days · ' + (res.synced_activities == null ? 0 : res.synced_activities) + ' activities';
      GV.toast(msg);
      GV.resetData();
      await GV.ensureHealth(true);
      await GV.loadTabData(s.tab, true);
    } catch (e) {
      if (e instanceof AuthError) return;
      if (e.status === 401) {
        GV.toast('Garmin needs reconnecting — run the login script on the server.', 'error');
      } else {
        GV.toast(e.message || 'Sync failed', 'error');
      }
    } finally {
      s.syncing = false;
      GV.updateChrome();
      if (s.sheet && s.sheet.type === 'settings') GV.updateOverlay();
    }
  };
})();
