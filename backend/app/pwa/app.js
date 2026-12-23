/* Garmin Vitals PWA — event wiring, global actions and boot. */
(function () {
  'use strict';
  const GV = window.GV;

  // ---------- Global actions ----------
  GV.actions['tab'] = function (el) { GV.switchTab(el.dataset.tab || 'today'); };
  GV.actions['close-sheet'] = function () { GV.closeSheet(); };
  GV.actions['backdrop'] = function () { /* handled in click listener */ };
  GV.actions['retry-tab'] = function () { GV.loadTabData(GV.state.tab, true); };
  GV.actions['retry-analysis'] = function (el) {
    const key = el.dataset.key;
    const s = GV.state;
    if (!key || !s.analyses) return;
    const sheet = s.sheet;
    if (!sheet) return;
    s.analyses.delete(key);
    if (sheet.key && String(sheet.key).indexOf('activity-type|') === 0) {
      GV.closeSheet();
      s.analyses.delete(key);
      GV.openActivityTypeAnalysis(sheet.categoryKey, sheet.categoryLabel);
      return;
    }
    GV.openAnalysis({
      scope: sheet.scope, focus: sheet.focus, days: sheet.days,
      activity_id: sheet.activity_id, date: sheet.date,
      title: sheet.title, subtitle: sheet.subtitle,
    });
  };
  GV.actions['sync'] = function () { GV.doSync(false); };
  GV.actions['sync-full'] = function () {
    if (!window.confirm('Backfill your entire available Garmin history? This can take a few minutes.')) return;
    GV.doSync(true);
  };

  // ---------- Click handler ----------
  document.addEventListener('click', function (ev) {
    const el = ev.target.closest ? ev.target.closest('[data-action]') : null;
    if (!el) return;
    const action = el.dataset.action;
    if (el.disabled) return;
    if (action === 'backdrop') {
      if (ev.target === el) {
        ev.preventDefault();
        GV.closeSheet();
      }
      return;
    }
    if (action === 'open-settings') {
      ev.preventDefault();
      GV.openSettings();
      return;
    }
    const fn = GV.actions[action];
    if (!fn) return;
    ev.preventDefault();
    try {
      fn(el, ev);
    } catch (e) {
      if (!(e instanceof GV.AuthError)) GV.toast(e.message || 'Action failed', 'error');
    }
  });

  // ---------- Change handler ----------
  document.addEventListener('change', function (ev) {
    const el = ev.target;
    if (!el) return;

    if (el.id === 'current-date-input') {
      const s = GV.state;
      const days = GV.recordedDays();
      const val = el.value;
      if (!val || !days.includes(val)) {
        GV.toast('No recorded data for that day', 'error');
        GV.updateView();
        return;
      }
      s.currentDate = val;
      GV.updateView();
      GV.ensureBaselines(val);
      return;
    }

    if (el.id === 'detail-date-input') {
      const s = GV.state;
      const days = GV.recordedDays();
      const val = el.value;
      if (!val || !days.includes(val)) {
        GV.toast('No recorded data for that day', 'error');
        GV.updateView();
        return;
      }
      s.detailDate = val;
      GV.updateView();
      return;
    }

    if (el.dataset && el.dataset.change === 'ai-model') {
      GV.aiChangeModel(el.value);
      return;
    }

    if (el.id === 'ai-model-input') {
      GV.state.aiConfigModel = el.value;
      return;
    }
  });

  // ---------- Submit handler (token gate) ----------
  document.addEventListener('submit', function (ev) {
    if (ev.target && ev.target.id === 'gate-form') {
      ev.preventDefault();
      const input = document.getElementById('gate-token');
      GV.submitToken(input ? input.value : '');
    }
  });

  // ---------- Keyboard handling ----------
  document.addEventListener('keydown', function (ev) {
    const el = ev.target;
    if (ev.key === 'Escape') {
      if (GV.state.sheet) GV.closeSheet();
      return;
    }
    if (!el) return;
    if (el.id === 'chat-input' && ev.key === 'Enter' && !ev.shiftKey) {
      ev.preventDefault();
      const text = el.value.trim();
      if (text && !GV.state.chatStreaming) {
        el.value = '';
        GV.sendChat(text);
      }
      return;
    }
    if (el.id === 'env-city-input' && ev.key === 'Enter') {
      ev.preventDefault();
      const fn = GV.actions['set-environment-location'];
      if (fn) fn(el);
      return;
    }
    if (el.id === 'gate-token' && ev.key === 'Enter') {
      // let the form submit handler run
      return;
    }
  });

  // Auto-grow chat textarea as the user types.
  document.addEventListener('input', function (ev) {
    const el = ev.target;
    if (el && el.id === 'chat-input') {
      el.style.height = 'auto';
      el.style.height = Math.min(120, Math.max(42, el.scrollHeight)) + 'px';
    }
  }, true);

  // ---------- Boot ----------
  function start() {
    if (!GV || !GV.boot) return;
    GV.boot().catch((e) => {
      const root = document.getElementById('app');
      if (root) {
        root.innerHTML = '<div class="empty" style="margin:40px auto;max-width:340px">' +
          '<strong>Could not start Garmin Vitals</strong>' +
          String(e && e.message ? e.message : e) +
          '<div class="mt-12"><button class="btn" onclick="location.reload()">Reload</button></div></div>';
      }
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', start);
  } else {
    start();
  }
})();
