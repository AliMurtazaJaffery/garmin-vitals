/* Garmin Vitals PWA — AI tab (brief + streaming chat), Notes, Settings and AI config sheets. */
(function () {
  'use strict';
  const GV = window.GV;
  const DASH = GV.DASH;

  const AI_RANGES = [
    { days: 7, label: '7D' }, { days: 14, label: '14D' }, { days: 30, label: '30D' },
    { days: 60, label: '60D' }, { days: 90, label: '90D' }, { days: 180, label: '6M' },
    { days: 365, label: '1Y' }, { days: 0, label: 'All' },
  ];

  const SUGGESTIONS = [
    'How has my sleep been this week?',
    'Should today be a Push, Steady or Recover day?',
    'What stands out in my HRV and resting HR over the last 30 days?',
    'Compare my training load and recovery this month',
  ];

  function rangeLabel(days) {
    const r = AI_RANGES.find((x) => x.days === Number(days));
    return r ? r.label : String(days) + 'D';
  }

  // ---------- Loaders ----------
  async function loadAiStatus() {
    const s = GV.state;
    try {
      const status = await GV.api('/api/chat/status');
      s.aiStatus = status;
      if (status && status.configured) s.aiConfigured = true;
    } catch (e) {
      if (e instanceof GV.AuthError) throw e;
    }
    if (!s.evalLoaded) {
      try {
        const ev = await GV.api('/api/evaluations/latest');
        s.latestEval = ev || null;
        s.evalLoaded = true;
      } catch (e) {
        if (e instanceof GV.AuthError) throw e;
      }
    }
  }

  GV.loaders.ai = async function (force) {
    const s = GV.state;
    if (!force && s.aiStatus && s.evalLoaded) return false;
    s.loading.ai = true;
    if (s.tab === 'ai') GV.updateView();
    try {
      await loadAiStatus();
      return true;
    } finally {
      s.loading.ai = false;
      if (s.tab === 'ai') GV.updateView();
    }
  };

  GV.loaders.notes = async function (force) {
    const s = GV.state;
    if (!force && s.notes) return false;
    s.loading.notes = true;
    if (s.tab === 'notes') GV.updateView();
    try {
      const rows = await GV.api('/api/notes?days=90');
      s.notes = Array.isArray(rows) ? rows : [];
      return true;
    } finally {
      s.loading.notes = false;
      if (s.tab === 'notes') GV.updateView();
    }
  };

  async function ensureAiModels(force) {
    const s = GV.state;
    if (!force && s.aiModels) return s.aiModels;
    s.aiModelsLoading = true;
    GV.updateOverlay();
    try {
      const data = await GV.api('/api/chat/models');
      s.aiModels = data && Array.isArray(data.models) ? data.models : [];
    } catch (e) {
      if (!(e instanceof GV.AuthError)) s.aiModelsError = e.message || 'Could not load models';
      s.aiModels = s.aiModels || [];
    } finally {
      s.aiModelsLoading = false;
      GV.updateOverlay();
    }
    return s.aiModels;
  }

  // ---------- AI tab ----------
  function usageMetersHtml(usage) {
    if (!usage) return '';
    const labels = { rolling: '5-hour', weekly: 'Weekly', monthly: 'Monthly' };
    let html = '';
    Object.keys(labels).forEach((k) => {
      const u = usage[k];
      if (!u) return;
      const pct = Math.max(0, Math.min(100, Number(u.percent) || 0));
      const reset = u.resetsAt ? ' · resets ' + GV.fmtDateTime(u.resetsAt) : '';
      html += '<div class="meter"><div class="meter-top"><span>' + labels[k] + ' usage' + reset + '</span><span>' + pct + '%</span></div>' +
        '<div class="meter-bar"><span style="width:' + pct + '%;background:' + (pct >= 90 ? 'var(--rose)' : pct >= 70 ? 'var(--amber)' : 'var(--green)') + '"></span></div></div>';
    });
    return html;
  }

  function readinessClass(label) {
    const l = String(label || '').toLowerCase();
    if (l.includes('push')) return 'green';
    if (l.includes('recover')) return 'rose';
    if (l.includes('steady')) return 'amber';
    return 'sky';
  }

  function modelSelectHtml(id) {
    const s = GV.state;
    const status = s.aiStatus || {};
    const current = status.model || '';
    const models = s.aiModels || [];
    let opts = '';
    const seen = {};
    if (current) {
      seen[current] = true;
      opts += '<option value="' + GV.esc(current) + '" selected>' + GV.esc(current) + '</option>';
    }
    models.forEach((m) => {
      if (seen[m.id]) return;
      seen[m.id] = true;
      opts += '<option value="' + GV.esc(m.id) + '">' + GV.esc(m.name || m.id) + '</option>';
    });
    return '<select id="' + id + '" data-change="ai-model" style="max-width:190px;padding:6px 9px;border-radius:10px;font-size:11.5px;width:auto">' + opts + '</select>';
  }

  function evalCardHtml() {
    const s = GV.state;
    const ev = s.latestEval;
    const status = s.aiStatus || {};
    const configured = !!status.configured;
    let head = '<div class="row-between mb-8" style="flex-wrap:wrap;gap:8px">' +
      '<div class="card-title" style="margin:0"><span class="title-icon">' + GV.ic('spark', 13) + '</span>AI Recovery Brief</div>' +
      '<div style="display:flex;align-items:center;gap:7px;flex-wrap:wrap">' +
        (configured ? modelSelectHtml('eval-model-select') : '') +
        '<button class="btn sm primary" data-action="evaluate" ' + (s.evaluating || !configured ? 'disabled' : '') + '>' +
          (s.evaluating ? 'Evaluating…' : 'Evaluate') + '</button>' +
      '</div></div>';

    if (!configured) {
      return '<div class="card">' + head +
        '<p>Connect OpenCode Go to generate a grounded AI Recovery Brief and use the chat.</p>' +
        '<p class="hint">Your key is validated and stored only on your server in <code>data/chat_config.json</code> (mode 600). It is never shown in the app.</p>' +
        '<div class="sheet-actions"><button class="btn primary" data-action="open-ai-config">Connect OpenCode Go</button>' +
        (status.key_hint ? '<span class="badge">saved key ' + GV.esc(status.key_hint) + '</span>' : '') + '</div>' +
      '</div>';
    }

    if (s.evalError) {
      head += '<div class="empty"><strong>Evaluation failed</strong>' + GV.esc(s.evalError) +
        '<div class="mt-12"><button class="btn" data-action="evaluate">Retry</button></div></div></div>';
      return '<div class="card">' + head + '</div>';
    }
    if (!ev) {
      return '<div class="card">' + head +
        '<div class="hint">No AI Recovery Brief yet. Pick a context window above and press <b>Evaluate</b>.</div>' +
      '</div>';
    }
    const cls = readinessClass(ev.readiness_label);
    const obs = Array.isArray(ev.observations) ? ev.observations : [];
    const recs = Array.isArray(ev.recommendations) ? ev.recommendations : [];
    let body = '<div class="eval-strip" style="margin-bottom:10px">' +
      '<span class="badge ' + cls + '">' + GV.esc(ev.readiness_label || 'Brief') + '</span>' +
      '<div class="eval-text" style="display:block;overflow:visible;-webkit-line-clamp:unset"><b>' + GV.esc(ev.summary || '') + '</b></div>' +
    '</div>';
    if (obs.length) {
      body += '<div class="analysis-block"><h3>Observations</h3><ul>' + obs.map((o) => '<li>' + GV.esc(o) + '</li>').join('') + '</ul></div>';
    }
    if (recs.length) {
      body += '<div class="analysis-block"><h3>Suggestions</h3><ul>' + recs.map((o) => '<li>' + GV.esc(o) + '</li>').join('') + '</ul></div>';
    }
    body += '<div class="analysis-meta">' + GV.esc([ev.provider, ev.model].filter(Boolean).join(' · ')) +
      (ev.created_at ? ' · ' + GV.fmtDateTime(ev.created_at) : '') +
      ' · informational only — not medical advice.</div>';
    return '<div class="card">' + head + body + '</div>';
  }

  function chatMessagesHtml() {
    const s = GV.state;
    const msgs = s.chatMessages || [];
    if (!msgs.length && !s.chatStreaming) {
      return '<div class="hint" style="margin-bottom:10px">Ask a question about your data. Answers stream live and cite your archive numbers. You can name a period such as “last 30 days”, “in November” or “all time”.</div>';
    }
    let html = '';
    msgs.forEach((m) => {
      if (m.role === 'user') {
        html += '<div class="bubble user">' + GV.esc(m.content) + '</div>';
      } else {
        const cls = m.error ? ' error' : ' assistant';
        let extra = '';
        if (m.window && (m.window.label || m.window.start_date)) {
          extra += '<span class="data-chip">Data: ' + GV.esc(GV.windowLabel(m.window)) + '</span>';
        }
        if (m.model) extra += '<br><span class="meta-chip">' + GV.esc(m.model) + (m.provider ? ' · ' + GV.esc(m.provider) : '') + '</span>';
        html += '<div class="bubble' + cls + '">' + GV.esc(m.content || '') + extra + '</div>';
      }
    });
    if (s.chatStreaming) {
      const text = s.streamingText || '';
      html += '<div class="bubble assistant">' + (text ? GV.esc(text) : '<span class="muted">Thinking…</span>') + '</div>';
    }
    return html;
  }

  function updateChatDom() {
    const box = document.getElementById('chat-messages');
    if (box) {
      box.innerHTML = chatMessagesHtml();
      box.scrollTop = box.scrollHeight;
    }
    const btn = document.getElementById('chat-send-btn');
    if (btn) {
      if (GV.state.chatStreaming) {
        btn.className = 'send-btn stop';
        btn.innerHTML = GV.ic('stop', 17);
        btn.setAttribute('aria-label', 'Stop');
        btn.dataset.action = 'stop-chat';
      } else {
        btn.className = 'send-btn';
        btn.innerHTML = GV.ic('send', 17);
        btn.setAttribute('aria-label', 'Send');
        btn.dataset.action = 'send-chat';
      }
    }
  }

  GV.updateAiChatDom = updateChatDom;

  function chatCardHtml() {
    const s = GV.state;
    const status = s.aiStatus || {};
    if (!status.configured) {
      return '<div class="card"><div class="card-title"><span class="title-icon">' + GV.ic('spark', 13) + '</span>Ask Garmin Vitals</div>' +
        '<p>Chat is available after you connect OpenCode Go.</p>' +
        '<button class="btn primary" data-action="open-ai-config">Connect OpenCode Go</button></div>';
    }
    const msgs = s.chatMessages || [];
    const suggestions = !msgs.length
      ? '<div class="suggestions">' + SUGGESTIONS.map((q) => '<button class="suggestion" data-action="chat-suggestion" data-text="' + GV.esc(q) + '">' + GV.esc(q) + '</button>').join('') + '</div>'
      : '';
    return '<div class="card">' +
      '<div class="row-between mb-8">' +
        '<div class="card-title" style="margin:0"><span class="title-icon">' + GV.ic('spark', 13) + '</span>Ask Garmin Vitals</div>' +
        '<div style="display:flex;gap:6px">' +
          (msgs.length ? '<button class="btn sm ghost" data-action="clear-chat">Clear</button>' : '') +
          '<button class="btn sm ghost" data-action="open-ai-config">' + GV.ic('gear', 12) + '</button>' +
        '</div>' +
      '</div>' +
      '<div class="chat-box" id="chat-messages">' + chatMessagesHtml() + '</div>' +
      suggestions +
      '<div class="chat-input">' +
        '<textarea id="chat-input" rows="1" placeholder="Ask about your sleep, recovery, training…"></textarea>' +
        '<button class="send-btn" id="chat-send-btn" data-action="' + (s.chatStreaming ? 'stop-chat' : 'send-chat') + '" aria-label="Send">' +
          (s.chatStreaming ? GV.ic('stop', 17) : GV.ic('send', 17)) +
        '</button>' +
      '</div>' +
      '<div class="hint mt-8">' + GV.esc([status.provider, status.model].filter(Boolean).join(' · ')) +
        ' · grounded snapshot of your archive · informational only, not medical advice.</div>' +
    '</div>';
  }

  GV.views.ai = function () {
    const s = GV.state;
    const status = s.aiStatus || {};
    const configured = !!status.configured;

    let html = '<div class="view-header"><div>' +
      '<div class="view-title">AI Analyst</div>' +
      '<div class="view-sub">Context window for briefs and chat · ' +
        (configured ? 'OpenCode Go connected' : 'OpenCode Go not connected') + '</div>' +
    '</div></div>';

    if (!s.aiStatus && s.loading.ai) return html + GV.loadingHtml('Checking AI connection…');

    // Context window pill tabs
    html += '<div class="pill-tabs">' + AI_RANGES.map((r) => (
      '<button class="pill-tab' + (r.days === s.aiDays ? ' active' : '') + '" data-action="ai-range" data-days="' + r.days + '">' + r.label + '</button>'
    )).join('') + '</div>';
    html += '<div class="hint" style="margin:-4px 2px 12px">Default context: <b>' +
      (s.aiDays === 0 ? 'entire archive' : 'last ' + rangeLabel(s.aiDays)) +
      '</b>. You can also name a period in chat to override it for that turn.</div>';

    if (configured && status.usage) {
      const u = status.usage;
      const bits = [];
      if (u.rolling) bits.push('5h ' + (u.rolling.percent || 0) + '%');
      if (u.weekly) bits.push('week ' + (u.weekly.percent || 0) + '%');
      if (u.monthly) bits.push('month ' + (u.monthly.percent || 0) + '%');
      if (bits.length) {
        html += '<div class="eval-strip" style="margin-bottom:12px">' +
          '<span class="badge green">' + GV.ic('spark', 11) + ' OpenCode Go</span>' +
          '<div class="eval-text"><b>' + escAttr(status.key_hint || 'Connected') + '</b> · ' + escAttr(bits.join(' · ')) + '</div>' +
          '<button class="btn sm" data-action="open-ai-config">Manage</button>' +
        '</div>';
      }
    } else if (!configured) {
      html += '<div class="eval-strip" style="margin-bottom:12px">' +
        '<span class="badge amber">' + GV.ic('spark', 11) + ' Not connected</span>' +
        '<div class="eval-text">Connect your OpenCode Go key (Models-only API key) to enable AI briefs and chat.</div>' +
        '<button class="btn sm ai" data-action="open-ai-config">Connect</button>' +
      '</div>';
    }

    html += evalCardHtml();
    html += chatCardHtml();
    return html;
  };

  function escAttr(v) { return GV.esc(v); }

  // ---------- AI actions ----------
  GV.actions['ai-range'] = function (el) {
    GV.state.aiDays = Number(el.dataset.days);
    GV.updateView();
  };

  GV.actions['evaluate'] = async function () {
    const s = GV.state;
    if (s.evaluating) return;
    s.evaluating = true;
    s.evalError = '';
    GV.updateView();
    try {
      const ev = await GV.api('/api/evaluate', { method: 'POST', body: { days: s.aiDays === 0 ? 0 : s.aiDays } });
      s.latestEval = ev;
      s.evalLoaded = true;
      s.evalError = '';
      GV.toast('Recovery brief updated');
      if (s.today) s.today.evaluation = ev;
    } catch (e) {
      if (e instanceof GV.AuthError) return;
      s.evalError = e.message || 'Evaluation failed';
    } finally {
      s.evaluating = false;
      GV.updateChrome();
      if (s.tab === 'ai') GV.updateView();
    }
  };

  async function ensureModelsForSelect() {
    const s = GV.state;
    if (s.aiModels) return;
    try {
      const data = await GV.api('/api/chat/models');
      s.aiModels = data && Array.isArray(data.models) ? data.models : [];
      if (s.tab === 'ai') GV.updateView();
      if (s.sheet && s.sheet.type === 'ai-config') GV.updateOverlay();
    } catch (e) { /* ignore */ }
  }

  GV.actions['open-ai-config'] = function () {
    GV.showSheet({ type: 'ai-config' });
    ensureModelsForSelect();
  };

  GV.actions['chat-suggestion'] = function (el) {
    const text = el.dataset.text || '';
    sendChat(text);
  };

  GV.actions['send-chat'] = function () {
    const input = document.getElementById('chat-input');
    const text = input ? input.value.trim() : '';
    if (!text) return;
    sendChat(text);
  };

  GV.actions['stop-chat'] = function () {
    const s = GV.state;
    if (s.chatAbort) {
      try { s.chatAbort.abort(); } catch (e) { /* ignore */ }
    }
  };

  GV.actions['clear-chat'] = function () {
    const s = GV.state;
    if (s.chatStreaming) return;
    s.chatMessages = [];
    s.chatSession = null;
    s.streamingText = '';
    s.chatError = '';
    GV.updateView();
  };

  async function sendChat(text) {
    const s = GV.state;
    if (s.chatStreaming) return;
    const input = document.getElementById('chat-input');
    if (input) input.value = '';
    const history = (s.chatMessages || []).filter((m) => !m.error).map((m) => ({ role: m.role, content: m.content }));
    history.push({ role: 'user', content: text });
    s.chatMessages.push({ role: 'user', content: text });
    s.chatStreaming = true;
    s.streamingText = '';
    s.chatError = '';
    GV.updateView();
    updateChatDom();

    const controller = new AbortController();
    s.chatAbort = controller;
    let finished = false;

    const pushError = (msg) => {
      s.chatMessages.push({ role: 'assistant', content: msg, error: true });
    };

    try {
      const res = await fetch('/api/chat/stream', {
        method: 'POST',
        headers: GV.authHeaders({ 'Content-Type': 'application/json' }),
        body: JSON.stringify({
          messages: history,
          days: s.aiDays === 0 ? 0 : s.aiDays,
          session_id: s.chatSession || undefined,
        }),
        signal: controller.signal,
      });
      if (!res.ok) {
        let detail = 'Chat request failed (' + res.status + ')';
        try {
          const j = await res.json();
          if (typeof j.detail === 'string') detail = j.detail;
        } catch (e) { /* ignore */ }
        if (res.status === 401 && /access token/i.test(detail)) {
          GV.showTokenGate(detail);
          return;
        }
        throw new Error(detail);
      }
      const reader = res.body.getReader();
      const decoder = new TextDecoder();
      let buf = '';
      while (true) {
        const chunk = await reader.read();
        if (chunk.done) break;
        buf += decoder.decode(chunk.value, { stream: true });
        let idx;
        while ((idx = buf.indexOf('\n\n')) >= 0) {
          const raw = buf.slice(0, idx);
          buf = buf.slice(idx + 2);
          const dataLines = raw.split('\n').filter((l) => l.startsWith('data:'));
          if (!dataLines.length) continue;
          const payload = dataLines.map((l) => l.slice(5).trim()).join('\n');
          let ev;
          try { ev = JSON.parse(payload); } catch (e) { continue; }
          if (ev.type === 'delta' && ev.text) {
            s.streamingText += ev.text;
            updateChatDom();
          } else if (ev.type === 'done') {
            finished = true;
            if (ev.session_id) s.chatSession = ev.session_id;
            const content = ev.reply || s.streamingText || '';
            s.chatMessages.push({
              role: 'assistant', content,
              window: ev.window || null,
              model: ev.model || null,
              provider: ev.provider || null,
            });
            s.streamingText = '';
            break;
          } else if (ev.type === 'error') {
            finished = true;
            pushError(ev.message || 'Chat failed');
            break;
          }
        }
        if (finished) break;
      }
      if (!finished && !s.streamingText && !controller.signal.aborted) {
        pushError('The response ended unexpectedly. Try again.');
      }
      if (controller.signal.aborted) {
        if (s.streamingText) {
          s.chatMessages.push({ role: 'assistant', content: s.streamingText });
        } else {
          pushError('Response stopped.');
        }
      }
    } catch (e) {
      if (e && e.name === 'AbortError') {
        if (s.streamingText) {
          s.chatMessages.push({ role: 'assistant', content: s.streamingText });
        } else {
          pushError('Response stopped.');
        }
      } else if (e instanceof GV.AuthError) {
        // gate already shown
      } else {
        pushError(e.message || 'Could not reach the server. Check your connection and try again.');
      }
    } finally {
      s.chatStreaming = false;
      s.streamingText = '';
      s.chatAbort = null;
      s.lastRefresh = Date.now();
      if (s.tab === 'ai') GV.updateView();
    }
  }
  GV.sendChat = sendChat;

  // ---------- Model change / AI config ----------
  async function changeModel(model) {
    if (!model) return;
    const s = GV.state;
    try {
      GV.toast('Switching model…');
      const status = await GV.api('/api/chat/config', { method: 'POST', body: { model } });
      s.aiStatus = status;
      s.evalError = '';
      GV.toast('Model set to ' + model);
      if (s.tab === 'ai') GV.updateView();
      if (s.sheet && s.sheet.type === 'ai-config') GV.updateOverlay();
    } catch (e) {
      if (e instanceof GV.AuthError) return;
      GV.toast(e.message || 'Could not switch model', 'error');
      if (s.tab === 'ai') GV.updateView();
      if (s.sheet && s.sheet.type === 'ai-config') GV.updateOverlay();
    }
  }

  GV.aiChangeModel = changeModel;

  GV.sheets['ai-config'] = function () {
    const s = GV.state;
    const status = s.aiStatus || {};
    const configured = !!status.configured;
    const models = s.aiModels || [];
    const current = s.aiConfigModel != null ? s.aiConfigModel : (status.model || status.default_model || '');
    let modelOptions = '';
    const seen = {};
    if (current && !models.some((m) => m.id === current)) {
      seen[current] = true;
      modelOptions += '<option value="' + GV.esc(current) + '" selected>' + GV.esc(current) + '</option>';
    }
    models.forEach((m) => {
      if (seen[m.id]) return;
      seen[m.id] = true;
      modelOptions += '<option value="' + GV.esc(m.id) + '"' + (m.id === current ? ' selected' : '') + '>' +
        GV.esc((m.name || m.id) + (m.family ? ' · ' + m.family : '')) + '</option>';
    });

    let body =
      '<p>Uses OpenCode Go with your subscription allowance. Create a personal <b>Models only</b> API key in <a href="https://opencode.ai/console" target="_blank" rel="noopener" style="color:var(--sky)">OpenCode Console</a>, paste it below, and pick a model. The key is validated and stored only on your server (<code>data/chat_config.json</code>, mode 600).</p>' +
      (configured && status.key_hint
        ? '<div class="eval-strip" style="margin-bottom:12px"><span class="badge green">Connected</span><div class="eval-text"><b>' + GV.esc(status.key_hint) + '</b> · ' + GV.esc(status.model || '') + '<br>Source: ' + GV.esc(status.source || 'saved') + '</div></div>'
        : '') +
      (s.aiConfigError ? '<div class="gate-error" style="margin-bottom:10px">' + GV.esc(s.aiConfigError) + '</div>' : '') +
      '<div class="field"><label>' + (configured ? 'Replace API key (optional)' : 'OpenCode Go API key') + '</label>' +
        '<input type="password" id="ai-key-input" placeholder="oc_sk_…" autocomplete="off" autocapitalize="off" spellcheck="false" value=""></div>' +
      '<div class="field"><label>Model</label>' +
        (s.aiModelsLoading
          ? '<div class="hint">Loading models…</div>'
          : '<select id="ai-model-input">' + (modelOptions || '<option value="">' + GV.esc(status.model || 'deepseek-v4.1-flash') + '</option>') + '</select>') +
        '<div class="hint mt-8">' + (models.length ? models.length + ' models available' : 'Model list not loaded yet — pull to retry.') + '</div>' +
      '</div>';
    if (configured && status.usage) {
      body += '<div class="field"><label>Go usage</label>' + usageMetersHtml(status.usage) + '</div>';
    }
    body += '<div class="sheet-actions">' +
      '<button class="btn primary" data-action="save-ai-config" ' + (s.aiSaving ? 'disabled' : '') + '>' +
        (s.aiSaving ? 'Testing…' : (configured ? 'Save & Test' : 'Connect')) + '</button>' +
      '<button class="btn" data-action="reload-ai-models">' + (s.aiModelsLoading ? 'Loading…' : 'Load models') + '</button>' +
      '<button class="btn" data-action="close-sheet">Close</button>' +
      (configured ? '<button class="btn rose" data-action="disconnect-ai">Disconnect</button>' : '') +
      '</div>';
    return GV.sheetFrame('OpenCode Go', body);
  };

  GV.actions['reload-ai-models'] = function () {
    GV.state.aiModels = null;
    ensureAiModels(true).then(() => {
      if (GV.state.tab === 'ai') GV.updateView();
      if (GV.state.sheet && GV.state.sheet.type === 'ai-config') GV.updateOverlay();
    });
  };

  GV.actions['save-ai-config'] = async function () {
    const s = GV.state;
    if (s.aiSaving) return;
    const keyEl = document.getElementById('ai-key-input');
    const modelEl = document.getElementById('ai-model-input');
    const apiKey = keyEl ? keyEl.value.trim() : '';
    const model = modelEl ? modelEl.value : '';
    const configured = !!(s.aiStatus && s.aiStatus.configured);
    if (!configured && !apiKey) {
      s.aiConfigError = 'Paste your OpenCode Go API key (starts with oc_sk_).';
      GV.updateOverlay();
      return;
    }
    s.aiSaving = true;
    s.aiConfigError = '';
    GV.updateOverlay();
    try {
      const payload = {};
      if (apiKey) payload.api_key = apiKey;
      if (model) payload.model = model;
      const status = await GV.api('/api/chat/config', { method: 'POST', body: payload });
      s.aiStatus = status;
      s.aiModelsError = '';
      s.aiConfigError = '';
      s.aiSaving = false;
      s.latestEval = s.latestEval || null;
      GV.toast('OpenCode Go connected');
      GV.closeSheet();
      if (s.tab === 'ai') GV.updateView();
    } catch (e) {
      if (e instanceof GV.AuthError) { s.aiSaving = false; return; }
      s.aiSaving = false;
      s.aiConfigError = e.message || 'Could not connect';
      GV.updateOverlay();
    }
  };

  GV.actions['disconnect-ai'] = async function () {
    const s = GV.state;
    if (!window.confirm('Disconnect OpenCode Go and remove the saved key from this server?')) return;
    try {
      const status = await GV.api('/api/chat/config', { method: 'DELETE' });
      s.aiStatus = status;
      s.aiConfigError = '';
      GV.toast('Disconnected OpenCode Go');
      GV.closeSheet();
      if (s.tab === 'ai') GV.updateView();
    } catch (e) {
      if (e instanceof GV.AuthError) return;
      s.aiConfigError = e.message || 'Could not disconnect';
      GV.updateOverlay();
    }
  };

  // ---------- NOTES ----------
  GV.loaders.notes = GV.loaders.notes;

  function moodPillsHtml(field, selected) {
    let html = '';
    for (let i = 1; i <= 5; i++) {
      html += '<button class="mood-pill' + (Number(selected) === i ? ' active' : '') + '" data-action="note-pill" data-field="' + field + '" data-value="' + i + '">' + i + '</button>';
    }
    return html;
  }

  GV.views.notes = function () {
    const s = GV.state;
    let html = '<div class="view-header"><div>' +
      '<div class="view-title">Notes</div>' +
      '<div class="view-sub">Quick check-ins stored alongside your Garmin data</div>' +
    '</div></div>';

    html += '<div class="card">' +
      '<div class="card-title"><span class="title-icon">' + GV.ic('note', 13) + '</span>Quick Note</div>' +
      '<div class="composer">' +
        '<textarea id="note-text" placeholder="How do you feel today? Sleep, energy, soreness, stress…" maxlength="2000"></textarea>' +
      '</div>' +
      '<div class="mood-row"><span class="label">Mood</span>' + moodPillsHtml('mood', s.noteMood) + '</div>' +
      '<div class="mood-row"><span class="label">Energy</span>' + moodPillsHtml('energy', s.noteEnergy) + '</div>' +
      '<div class="sheet-actions" style="margin-top:6px">' +
        '<button class="btn primary" data-action="save-note" ' + (s.savingNote ? 'disabled' : '') + '>' + (s.savingNote ? 'Saving…' : 'Save Note') + '</button>' +
        '<button class="btn ghost" data-action="clear-note-pills">Clear ratings</button>' +
      '</div>' +
      '<div class="hint mt-8">Notes are included as context for AI briefs and chat for the selected period. 1 = low, 5 = great.</div>' +
    '</div>';

    html += '<div class="section-head"><div><h2>Recent Notes</h2><div class="sub">Last 90 days</div></div>' +
      '<button class="btn sm" data-action="refresh-notes">' + GV.ic('sync', 12) + ' Refresh</button></div>';

    if (!s.notes && s.loading.notes) {
      html += GV.loadingHtml('Loading notes…');
      return html;
    }
    const notes = s.notes || [];
    if (!notes.length) {
      html += GV.emptyHtml('No notes yet', 'Write your first check-in above — it syncs with AI context automatically.');
      return html;
    }
    html += '<div class="stack">' + notes.map((n) => (
      '<div class="note-card">' +
        '<div class="note-meta"><span>' + GV.esc(GV.fmtDateTime(n.created_at)) + '</span>' +
          (n.mood != null ? '<span class="badge sky">Mood ' + GV.esc(n.mood) + '</span>' : '') +
          (n.energy != null ? '<span class="badge amber">Energy ' + GV.esc(n.energy) + '</span>' : '') +
          (n.source ? '<span class="badge">' + GV.esc(n.source) + '</span>' : '') +
        '</div>' +
        '<div class="note-text">' + GV.esc(n.text) + '</div>' +
      '</div>'
    )).join('') + '</div>';
    return html;
  };

  GV.actions['note-pill'] = function (el) {
    const s = GV.state;
    const field = el.dataset.field === 'energy' ? 'noteEnergy' : 'noteMood';
    const val = Number(el.dataset.value);
    s[field] = Number(s[field]) === val ? null : val;
    GV.updateView();
  };

  GV.actions['clear-note-pills'] = function () {
    GV.state.noteMood = null;
    GV.state.noteEnergy = null;
    GV.updateView();
  };

  GV.actions['refresh-notes'] = async function () {
    const s = GV.state;
    try {
      s.notes = await GV.api('/api/notes?days=90');
      GV.updateView();
    } catch (e) {
      if (!(e instanceof GV.AuthError)) GV.toast(e.message || 'Could not refresh notes', 'error');
    }
  };

  GV.actions['save-note'] = async function () {
    const s = GV.state;
    if (s.savingNote) return;
    const el = document.getElementById('note-text');
    const text = el ? el.value.trim() : '';
    if (!text) {
      GV.toast('Write something first', 'error');
      return;
    }
    s.savingNote = true;
    GV.updateView();
    try {
      const body = { text, source: 'pwa' };
      if (s.noteMood != null) body.mood = s.noteMood;
      if (s.noteEnergy != null) body.energy = s.noteEnergy;
      const created = await GV.api('/api/notes', { method: 'POST', body });
      s.notes = [created].concat(s.notes || []);
      if (s.today) {
        const todayStr = (s.today.vitals && s.today.vitals.date) || s.today.date || new Date().toISOString().slice(0, 10);
        if (created.date === todayStr) {
          s.today.notes = [created].concat(s.today.notes || []);
        }
      }
      s.noteMood = null;
      s.noteEnergy = null;
      GV.toast('Note saved');
    } catch (e) {
      if (e instanceof GV.AuthError) { s.savingNote = false; return; }
      GV.toast(e.message || 'Could not save note', 'error');
    } finally {
      s.savingNote = false;
      if (s.tab === 'notes') GV.updateView();
    }
  };

  // ---------- SETTINGS ----------
  GV.openSettings = async function () {
    const s = GV.state;
    GV.showSheet({ type: 'settings' });
    s.settingsLoading = true;
    GV.updateOverlay();
    try {
      const results = await Promise.all([
        GV.api('/api/garmin/status').catch(() => null),
        GV.api('/api/health').catch(() => null),
        GV.ensureInsights(false).catch(() => null),
        GV.api('/api/chat/status').catch(() => null),
      ]);
      s.garminStatus = results[0];
      if (results[1]) s.health = results[1];
      if (results[3]) s.aiStatus = results[3];
    } finally {
      s.settingsLoading = false;
      if (s.sheet && s.sheet.type === 'settings') GV.updateOverlay();
    }
  };

  GV.actions['open-settings'] = function () { GV.openSettings(); };

  GV.actions['sync-activity-details'] = async function () {
    const s = GV.state;
    if (s.syncing) return;
    s.syncing = true;
    GV.updateChrome();
    GV.updateOverlay();
    try {
      const res = await GV.api('/api/activities/details/sync', { method: 'POST' });
      const synced = res.synced != null ? res.synced : (res.updated != null ? res.updated : (res.synced_activities != null ? res.synced_activities : null));
      GV.toast(synced != null ? 'Activity details synced · ' + synced : 'Activity details synced');
      s.activityDetails = new Map();
      if (s.activities) {
        // reload activities on next visit
        s.activities = null;
      }
    } catch (e) {
      if (e instanceof GV.AuthError) return;
      if (e.status === 401) GV.toast('Garmin needs reconnecting — run the login script on the server.', 'error');
      else GV.toast(e.message || 'Could not sync activity details', 'error');
    } finally {
      s.syncing = false;
      GV.updateChrome();
      if (s.sheet && s.sheet.type === 'settings') GV.updateOverlay();
    }
  };

  GV.actions['sync-environment'] = async function () {
    const s = GV.state;
    try {
      GV.toast('Refreshing weather & air quality…');
      const res = await GV.api('/api/environment/sync?days=30', { method: 'POST' });
      GV.toast('Environment updated · ' + (res.days_synced != null ? res.days_synced : 0) + ' days');
      s.env = null;
      if (s.tab === 'today') GV.loadTabData('today', true);
    } catch (e) {
      if (e instanceof GV.AuthError) return;
      GV.toast(e.message || 'Could not refresh environment', 'error');
    }
  };

  GV.actions['set-environment-location'] = async function () {
    const s = GV.state;
    const input = document.getElementById('env-city-input');
    const city = input ? input.value.trim() : '';
    if (!city) { GV.toast('Enter a city name', 'error'); return; }
    s.envLocationBusy = true;
    GV.updateOverlay();
    try {
      const res = await GV.api('/api/environment/location', { method: 'PUT', body: { city } });
      s.env = null;
      s.today = null;
      GV.toast('Location set to ' + ((res.location && res.location.name) || city));
      await GV.api('/api/environment/sync?days=30', { method: 'POST' }).catch(() => null);
      if (s.tab === 'today') GV.loadTabData('today', true);
    } catch (e) {
      if (e instanceof GV.AuthError) return;
      GV.toast(e.message || 'Could not set location', 'error');
    } finally {
      s.envLocationBusy = false;
      if (s.sheet && s.sheet.type === 'settings') GV.updateOverlay();
    }
  };

  GV.actions['reset-environment-location'] = async function () {
    const s = GV.state;
    try {
      await GV.api('/api/environment/location', { method: 'DELETE' });
      s.env = null;
      s.today = null;
      GV.toast('Location reset to auto-detect');
      await GV.api('/api/environment/sync?days=30', { method: 'POST' }).catch(() => null);
      if (s.tab === 'today') GV.loadTabData('today', true);
      if (s.sheet && s.sheet.type === 'settings') GV.updateOverlay();
    } catch (e) {
      if (e instanceof GV.AuthError) return;
      GV.toast(e.message || 'Could not reset location', 'error');
    }
  };

  GV.actions['forget-token'] = function () {
    localStorage.removeItem(GV.TOKEN_KEY);
    GV.state.token = '';
    GV.toast('Saved access token forgotten');
    GV.closeSheet();
    GV.showTokenGate('Access token required.');
  };

  GV.actions['refresh-all'] = async function () {
    const s = GV.state;
    GV.resetData();
    s.latestEval = null;
    s.aiStatus = null;
    s.aiModels = null;
    s.chatError = '';
    GV.closeSheet();
    GV.toast('Refreshing…');
    await GV.ensureHealth(true).catch(() => null);
    GV.updateChrome();
    await GV.loadTabData(s.tab, true).catch(() => null);
  };

  GV.sheets.settings = function () {
    const s = GV.state;
    const health = s.health || {};
    const garmin = s.garminStatus || {};
    const arch = (s.insights && s.insights.archive) || {};
    const envLoc = s.env && s.env.location ? s.env.location : null;
    const ai = s.aiStatus || {};

    let body = '';
    body += '<div class="detail-group"><h3>Server & Archive</h3><div class="card flat" style="padding:4px 12px;margin-bottom:0">' +
      GV.detailRow('Status', s.online ? '<span style="color:var(--green)">Online</span>' : '<span style="color:var(--rose)">Offline</span>') +
      GV.detailRow('Last sync', GV.esc(health.last_sync ? GV.fmtDateTime(health.last_sync) : DASH)) +
      GV.detailRow('LLM provider', GV.esc(health.llm_provider || DASH)) +
      GV.detailRow('Archive', arch.total_days != null ? GV.esc((arch.first_date || DASH) + ' → ' + (arch.last_date || DASH) + ' · ' + arch.total_days + ' days') : DASH) +
      GV.detailRow('Activities', arch.total_activities != null ? GV.num(arch.total_activities, 0) : DASH) +
      GV.detailRow('Weigh-ins', arch.total_weigh_ins != null ? GV.num(arch.total_weigh_ins, 0) : DASH) +
      '</div></div>';

    body += '<div class="detail-group"><h3>Garmin Connect</h3><div class="card flat" style="padding:4px 12px;margin-bottom:0">' +
      GV.detailRow('Connection', garmin.has_tokens ? '<span style="color:var(--green)">Tokens saved</span>' : '<span style="color:var(--amber)">Not connected</span>') +
      GV.detailRow('Account', GV.esc(garmin.email || DASH)) +
      '</div>' +
      '<div class="hint" style="margin-top:6px">If Garmin asks to reconnect, run on the server: ' +
      '<code>docker compose exec garmin-vitals python scripts/garmin_login.py</code></div></div>';

    body += '<div class="detail-group"><h3>Sync & Refresh</h3>' +
      '<div class="sheet-actions" style="margin-top:0">' +
        '<button class="btn primary" data-action="sync" ' + (s.syncing ? 'disabled' : '') + '>' + GV.ic('sync', 13) + ' ' + (s.syncing ? 'Syncing…' : 'Sync last 14 days') + '</button>' +
        '<button class="btn" data-action="sync-full" ' + (s.syncing ? 'disabled' : '') + '>' + GV.ic('clock', 13) + ' Backfill all history</button>' +
        '<button class="btn" data-action="sync-activity-details" ' + (s.syncing ? 'disabled' : '') + '>' + GV.ic('run', 13) + ' Sync activity details</button>' +
        '<button class="btn" data-action="sync-environment">' + GV.ic('globe', 13) + ' Refresh environment</button>' +
        '<button class="btn" data-action="refresh-all">' + GV.ic('sync', 13) + ' Refresh app data</button>' +
      '</div>' +
      '<div class="hint mt-8">Normal sync refreshes the latest 14 days and merges into SQLite without deleting history. A full backfill can take a few minutes.</div>' +
      '</div>';

    body += '<div class="detail-group"><h3>Environment Location</h3>' +
      '<div class="card flat" style="padding:12px;margin-bottom:0">' +
        '<div class="hint" style="margin-bottom:8px">Current: <b>' + GV.esc(envLoc ? (envLoc.name || (envLoc.latitude + ', ' + envLoc.longitude)) + ' · ' + (envLoc.source || 'auto') : 'auto-detect (set after first refresh)') + '</b></div>' +
        '<div style="display:flex;gap:8px">' +
          '<input type="text" id="env-city-input" placeholder="City name (e.g. Lahore)" value="' + (envLoc && envLoc.source === 'user' && envLoc.name ? GV.esc(envLoc.name) : '') + '" style="flex:1">' +
          '<button class="btn" data-action="set-environment-location" ' + (s.envLocationBusy ? 'disabled' : '') + '>Set</button>' +
        '</div>' +
        (envLoc && envLoc.source === 'user' ? '<div class="mt-8"><button class="btn sm ghost" data-action="reset-environment-location">Reset to auto-detect</button></div>' : '') +
      '</div></div>';

    body += '<div class="detail-group"><h3>AI · OpenCode Go</h3><div class="card flat" style="padding:4px 12px;margin-bottom:0">' +
      GV.detailRow('Status', ai.configured ? '<span style="color:var(--green)">Connected</span>' : '<span style="color:var(--amber)">Not connected</span>') +
      GV.detailRow('Model', GV.esc(ai.model || DASH)) +
      GV.detailRow('Key', GV.esc(ai.key_hint || DASH)) +
      '</div>' +
      '<div class="sheet-actions"><button class="btn" data-action="open-ai-config">' + (ai.configured ? 'Manage OpenCode Go' : 'Connect OpenCode Go') + '</button></div>' +
      '</div>';

    body += '<div class="detail-group"><h3>Access & This Device</h3>' +
      '<div class="sheet-actions" style="margin-top:0">' +
        (s.token ? '<button class="btn rose" data-action="forget-token">Forget saved access token</button>' : '<span class="hint">No access token stored on this device.</span>') +
      '</div>' +
      '<div class="hint mt-8">The PWA is served by your own server at <code>/app/</code>. Add it to your iPhone Home Screen from Safari for a full-screen, offline-shell app.</div>' +
      '</div>';

    if (s.settingsLoading) {
      body = '<div class="loading-block"><div class="spinner sm"></div><span>Loading server info…</span></div>' + body;
    }
    return GV.sheetFrame('Settings', body);
  };
})();
