# Garmin Vitals

A local-first personal health dashboard and AI recovery evaluator for a Garmin watch + Mac + iPhone.

- **`backend/`** — Python + FastAPI + SQLite + `garminconnect` + AI evaluator (**OpenCode Go** by default; optional Ollama / Gemini / OpenAI / Anthropic).
- **`web/`** — Dark-mode responsive dashboard (pure HTML + CSS + vanilla JS + Chart.js via CDN) served by FastAPI. Works on Mac and iPhone over local Wi-Fi / Tailscale.
- **`macos-app/`** — Native SwiftUI menu bar app (`MenuBarExtra` popover + expanded dashboard `Window` with Swift Charts) talking to the same local API. Includes Garmin sign-in/reconnect sheets and an **Ask Garmin Vitals** chat panel powered by **OpenCode Go** (streaming answers grounded in your real data).

Your health data stays in local SQLite. It goes to Garmin Connect only to fetch your watch data, and is sent to an LLM provider only when you run an evaluation or send a chat message. The app is informational only and is **not medical advice**.

---

## Repository structure

```text
garmin-vitals/
├── README.md
├── opencode.json            # Registers the local garmin-vitals MCP server for OpenCode
├── .env.example
├── .gitignore
├── backend/
│   ├── requirements.txt
│   ├── app/
│   │   ├── __init__.py
│   │   ├── main.py          # FastAPI app, routes, static Web UI serving
│   │   ├── config.py        # Settings from .env
│   │   ├── db.py            # SQLite schema & CRUD helpers
│   │   ├── garmin_sync.py   # garminconnect token cache + data sync
│   │   ├── garmin_auth.py   # UI sign-in / MFA flow (tokens saved to .garmin_tokens)
│   │   ├── evaluator.py     # AI Recovery Brief evaluator (OpenCode Go default; Ollama / Gemini / OpenAI / Anthropic)
│   │   ├── chat.py          # OpenCode Go streaming chat (key storage, models, grounded snapshot)
│   │   └── mcp_server.py    # MCP stdio server — exposes the data/tools to OpenCode
│   └── scripts/
│       └── garmin_login.py  # Optional CLI login (the app has a built-in sign-in sheet)
├── web/
│   ├── index.html           # Single-page dark-mode dashboard
│   ├── styles.css           # Custom polish & responsive layout
│   └── app.js               # Fetches API, renders KPI cards, charts, activities, AI brief
└── macos-app/
    ├── Package.swift        # Swift Package Manager executable (macOS 14+)
    ├── scripts/
    │   ├── build_app.sh              # release build → GarminVitalsBar.app (icon + ad-hoc sign)
    │   ├── make_icon.swift           # draws the 1024px app icon with AppKit
    │   ├── install_services.sh       # install /Applications app + LaunchAgents (auto-start)
    │   └── uninstall_services.sh     # stop & remove the LaunchAgents / app
    └── Sources/
        └── GarminVitalsBar/
            ├── GarminVitalsBarApp.swift  # @main + MenuBarExtra + Dashboard Window
            ├── Models.swift              # Codable structs matching backend API
            ├── APIClient.swift           # Async URLSession client + AppStore
            ├── MenuBarView.swift         # Compact popover with today's vitals & actions
            ├── GarminLoginView.swift     # In-app Garmin sign-in / MFA sheet + connect banner
            ├── ChatView.swift            # Ask Garmin Vitals chat panel + Connect OpenCode Go sheet
            └── DashboardView.swift       # Expanded window with trends, activities, AI brief, chat
```

At runtime the backend also creates (all git-ignored):

- `data/garmin_vitals.db` — SQLite database (WAL mode)
- `data/chat_config.json` — saved OpenCode Go API key + model (mode `600`, written by the app's Connect sheet)
- `.garmin_tokens/` — cached Garmin OAuth/session tokens (live mode only)
- `macos-app/build/` — local release `.app` bundle produced by `build_app.sh` (installed copy lives in `/Applications/GarminVitalsBar.app`)

---

## Requirements

- macOS 14+ (Sonoma/Sequoia or newer; Apple Silicon recommended)
- Python 3.10+ (3.13 tested)
- Swift 5.9+ toolchain (Xcode 15+ **or** Command Line Tools; see the [Swift build note](#swift-build-note) below if you only have Command Line Tools)
- Optional: [Ollama](https://ollama.com) for fully local LLM briefs (or any of the cloud API keys)
- **OpenCode Go** subscription + Console API key for AI briefs and chat (default); optional Ollama / Gemini / OpenAI / Anthropic keys instead if you switch `LLM_PROVIDER`

---

## Quick start

Garmin Vitals shows your real Garmin Connect data. Connect your Garmin account once (from the macOS app's sign-in sheet, or the optional CLI), then Sync. Both AI features — the **AI Recovery Brief** and the **Ask Garmin Vitals** chat — use **OpenCode Go** by default with a Console API key you paste in the app; no Ollama is required.

```bash
# 1. Go to the project root (the folder containing backend/, web/, macos-app/)
cd garmin-vitals

# 2. Create your local config (LLM_PROVIDER=opencode-go is the default)
cp .env.example .env

# 3. Create a virtualenv and install backend dependencies
python3 -m venv backend/.venv
source backend/.venv/bin/activate
pip install -r backend/requirements.txt

# 4. Run the API + Web UI
cd backend
uvicorn app.main:app --reload
```

Open <http://127.0.0.1:8000/> in your browser.

5. **Connect your Garmin account and sync.** The easiest way is the macOS menu bar app (below): click **Connect Garmin**, enter your Garmin email/password (and MFA code if asked), then click **Sync**. Or use the CLI login in [Connecting Garmin](#connecting-garmin), then `curl -X POST "http://127.0.0.1:8000/api/sync?days=14"`. Until you sync, the dashboard simply shows empty states ("No vitals yet").

6. **Connect OpenCode Go for AI.** In the macOS dashboard, the **AI Recovery Brief** section shows an **Add OpenCode Go key** button when no key is connected (the chat panel has **Connect OpenCode Go** too). Create a personal key in [OpenCode Console](https://opencode.ai/console) → **API keys** (permission **Models only**), paste it in the sheet, pick a model, and press **Evaluate** or start chatting. See [Ask AI chat (OpenCode Go)](#ask-ai-chat-opencode-go).

Once connected, the UI shows:

- **Top bar** — `LIVE` status pill, last-synced time, `7D | 14D | 30D` range selector, **Sync**, **Evaluate**
- **Today KPI grid** — Body Battery, Sleep Score (+ Deep/Light/REM/Awake bar and durations), HRV (+ status badge + nightly/weekly values), Resting HR (+ 7-day delta), Stress (avg/max), Steps (+ distance), Training Readiness / VO₂ Max (falls back to the latest reading in range when today has none), Calories (active/total), SpO₂ and Respiration
- **AI Recovery Brief** — readiness badge (`Push` / `Steady` / `Recover`), summary, Observations, Recommendations, provider/model + timestamp — written by your OpenCode Go model (when no key is connected, this section shows an **Add OpenCode Go key** button instead)
- **Trends** — Chart.js line charts for HRV & Resting HR and Body Battery / Stress, plus stacked sleep-stage bars
- **Daily Vitals Detail** — pick any day in the selected range to see every stored Garmin field in one panel: resting/min/max HR, HRV status + last-night/weekly averages, Body Battery current/high/low/charged/drained, stress avg/max, steps, distance, active/total calories, sleep score + duration/deep/light/REM/awake, SpO₂, respiration, VO₂ max and training readiness (missing fields show `—`). The Web UI has the same breakdown as a scrollable table (newest first).
- **Recent Activities** — your synced Garmin runs, walks, rides and strength sessions with start time, distance, duration, pace, avg HR, max HR, calories and elevation
- **Quick Note** — one-line input + mood/energy pills (1–5) posting to `POST /api/notes`

The macOS menu bar app works against the same server (see below). The dashboard auto-refreshes every 60 seconds and on every button press.

**Ask AI chat:** open the dashboard's **Ask Garmin Vitals** panel (or **Ask AI** in the menu bar popover) and start asking questions about your data — answers stream in live using the same OpenCode Go key/model. See [Ask AI chat (OpenCode Go)](#ask-ai-chat-opencode-go).

Want it to live in the menu bar permanently and start at every login? Skip the manual Terminal steps next time and run `macos-app/scripts/install_services.sh` — see [Permanent install](#permanent-install-menu-bar-app--auto-start-backend).

---

## Run the macOS menu bar app

Start the backend first (see above), then in a second terminal:

```bash
cd macos-app
swift run
```

- A heart icon with a compact number (Body Battery, or resting HR) appears in the menu bar.
- Click it to open the 340 pt popover: 2×2 KPI grid (Body Battery, Sleep Score, HRV, Stress) + Resting HR & Steps row, mini AI readiness strip, and buttons: **Sync**, **Evaluate**, **Open Dashboard**, **Open Web UI**, **Quit**.
- **Open Dashboard** opens the full window (min 760×540) with range picker (7D/14D/30D), KPI cards, the AI brief, a **Daily Vitals Detail** panel (day picker + every stored Garmin field), Swift Charts (HRV & Resting HR, Body Battery & Stress, stacked Sleep Stages), recent activities (time, distance, duration, pace, avg/max HR, calories, elevation) and a quick-note composer.
- The gear icon opens a **Settings sheet** where you can change the backend URL (default `http://127.0.0.1:8000`). The URL is persisted in `UserDefaults`.
- **Garmin account, entirely in the UI:** the footer's **Garmin / Connect Garmin** button (and the person icon in the dashboard) opens a sign-in sheet for your Garmin email + password, followed by a verification-code step when Garmin asks for MFA. If **Sync** fails because the token expired, the sheet opens automatically and retries the sync after you sign in. No Terminal or CLI login is ever required. When no token is saved, a "Garmin not connected" banner offers **Connect**.
- **Ask Garmin Vitals chat:** a chat panel in the dashboard with streaming replies, suggested prompts (sleep, readiness, training, HRV/stress), a **model dropdown pill** (click it at the top of the chat — or in the AI Recovery Brief header — to switch models instantly) + Go-usage badge, Stop/Clear controls and inline errors. If OpenCode Go isn't connected, it shows a **Connect OpenCode Go** button that opens a sheet (API key + model picker + usage meters, plus **Open OpenCode Console** and **Disconnect**). The popover's **Ask AI about your data** button opens the dashboard and focuses the chat input.
- The app auto-refreshes every **5 minutes** in the background via a `Task` timer, and refreshes when the popover opens if data is stale.
- If the backend is not running, the app shows a friendly "Backend offline" banner with a **Retry** button instead of failing silently.

Prefer to just compile?

```bash
cd macos-app
swift build
```

<a id="swift-build-note"></a>
### Swift build note (Command Line Tools only)

On a machine with **full Xcode**, `swift build` / `swift run` work as-is.

If you only have **Command Line Tools** and see this error while building:

```text
error: external macro implementation type 'SwiftUIMacros.StateMacro' could not be found for macro 'State()';
plugin for module 'SwiftUIMacros' not found
```

your default SDK's SwiftUI exposes `@State`/`@Environment` as macros, but the macro plugin is not shipped in Command Line Tools. Build against an older installed SDK that still uses SwiftUI property wrappers (macOS 15.2 SDK works):

```bash
cd macos-app
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.2.sdk swift build
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.2.sdk swift run
```

(Installing full Xcode, or selecting it with `sudo xcode-select -s /Applications/Xcode.app`, also fixes the default toolchain.)

---

## Permanent install (menu bar app + auto-start backend)

For everyday use you don't need to open Terminal at all. The helper scripts install a real `.app` bundle and two per-user LaunchAgents so **both the menu bar app and the backend start automatically at every login and stay alive**.

```bash
cd macos-app
./scripts/install_services.sh
```

What this does:

1. **`build_app.sh --install`**
   - Runs `swift build -c release` (auto-falls back to an older installed SDK if the SwiftUIMacros plugin is missing, so it works on Command Line Tools–only Macs too).
   - Wraps the binary into `GarminVitalsBar.app` with `Info.plist` (`LSUIElement=true` → menu bar only, no Dock icon), a generated `AppIcon.icns`, and an ad-hoc code signature.
   - Copies it to `/Applications/GarminVitalsBar.app` (2.6 MB).
2. **Writes `~/Library/LaunchAgents/`**
   - `com.garminvitals.backend.plist` — runs `backend/.venv/bin/python -m app.main` from `backend/` (honours `HOST`/`PORT` and all other settings in the repo-root `.env`). `RunAtLoad` + `KeepAlive`.
   - `com.garminvitals.menubar.plist` — runs `/Applications/GarminVitalsBar.app/Contents/MacOS/GarminVitalsBar` in the Aqua GUI session. `RunAtLoad` + `KeepAlive`.
3. **Bootstraps both immediately** into your login session and verifies `/api/health`. From then on they start at every login (no Terminal window, no `swift run`).

The scripts must be run as your normal desktop user (not `sudo`). Keep the repo where it is — the agents reference its absolute path; if you move the repo, re-run `install_services.sh`.

### Day-to-day commands

```bash
# Check status (state / pid / runs)
launchctl print gui/$(id -u)/com.garminvitals.backend  | grep -E "state|pid|runs"
launchctl print gui/$(id -u)/com.garminvitals.menubar  | grep -E "state|pid|runs"

# Restart backend after editing .env (or to pick up new code)
launchctl kickstart -k gui/$(id -u)/com.garminvitals.backend

# Restart the menu bar app after rebuilding it
./scripts/build_app.sh --install
launchctl kickstart -k gui/$(id -u)/com.garminvitals.menubar

# Logs
tail -f ~/Library/Logs/GarminVitals/backend.log       # API access log
tail -f ~/Library/Logs/GarminVitals/backend.err.log   # startup / errors
tail -f ~/Library/Logs/GarminVitals/menubar.err.log

# Uninstall
./scripts/uninstall_services.sh                 # stop + remove LaunchAgents
./scripts/uninstall_services.sh --remove-app    # also delete /Applications/GarminVitalsBar.app
./scripts/uninstall_services.sh --remove-app --remove-logs
```

Opening `http://127.0.0.1:8000/` in a browser or launching the app manually still works too — the backend is the same service.

---

## Connecting Garmin

This integration talks to **Garmin Connect** (the cloud), not to the watch over Bluetooth. Your watch syncs to the Garmin Connect app on your phone, Garmin Connect syncs to the cloud, and this backend pulls the cloud data with your Garmin account.

### Your Garmin Forerunner 170 — getting data ready

The Forerunner 170 records everything this dashboard displays: **HRV Status**, **Training Readiness**, **Training Status / acute load**, **Sleep Score + sleep stages**, **Body Battery**, **Stress**, **Resting HR**, **VO₂ Max**, **Pulse Ox (SpO₂)**, **respiration**, **steps/calories** and **activities** (runs, walks, rides, strength, etc.).

1. **Pair the watch** with the Garmin Connect app on your iPhone (Bluetooth), and keep the app installed.
2. **Wear it overnight** with sleep tracking on — HRV, sleep stages, sleep score, Body Battery, respiration and SpO₂ are overnight metrics. Also enable **Pulse Ox** in the watch/app settings if you want SpO₂.
3. **Sync the watch** (open Garmin Connect app → sync, or hold the watch's sync action) and confirm today's data shows up at <https://connect.garmin.com>. Only what has reached Garmin Connect can be pulled here.
4. **Expect a baseline period:** Garmin needs about **3 weeks of consistent overnight wear** before **HRV Status** gets its personal baseline and **Training Readiness** produces full scores. Early on those two may be blank — the app handles that gracefully (HRV shows "—", the Training Readiness card hides when neither readiness nor VO₂ Max is available). Everything else works from the first synced night/day.
5. If HRV Status or Training Readiness widgets are paused in Garmin Connect, open **Garmin Connect → Performance Stats** and resume them.

### Sync steps

**Everyday path — no command line needed:**

1. Click the heart icon in the menu bar → **Connect Garmin** (footer or banner) or the person icon in the dashboard. If a token is missing/expired, **Sync** opens this sheet for you automatically.
2. Enter your Garmin email + password. If Garmin asks for 2FA, the same sheet switches to a **Verification code** step (authenticator app, SMS or email).
3. On success the sheet closes, tokens are saved to `.garmin_tokens/`, and (when triggered by Sync) the sync retries automatically.
4. Click **Sync** anytime for fresh readings. `days` is 14 by default; a sync takes roughly **a minute** for 14 days because each metric is fetched per day with polite pauses. Then click **Evaluate** or ask OpenCode for the analysis.

No password is stored on disk — the backend only uses it for that sign-in request and saves Garmin session tokens (owner-only permissions, git-ignored). Your account email is remembered in `.garmin_tokens/email.txt` (non-secret) just to prefill the form next time. If tokens later expire, Sync returns `401`, and the app reopens the Garmin sheet asking you to reconnect.

**Optional: headless/CLI login.** You can instead put credentials in `.env` and run the CLI once:

```bash
cd backend
.venv/bin/python scripts/garmin_login.py
# Prompts for email/password if blank in .env; prompts "Garmin MFA/2FA code:" when needed.
# ✓ Logged in. Garmin tokens saved to: .../.garmin_tokens
```

If the backend service is already running, restart it so it picks up any `.env` edits, then click Sync:

```bash
launchctl kickstart -k gui/$(id -u)/com.garminvitals.backend
```

The backend API can also be called directly for setup/automation:

```bash
# Sign in (returns {"status":"mfa_required","login_id":"..."} when Garmin wants a code)
curl -X POST http://127.0.0.1:8000/api/garmin/login \
  -H "Content-Type: application/json" -d '{"email":"you@example.com","password":"…"}'
# Finish the MFA step
curl -X POST http://127.0.0.1:8000/api/garmin/login/mfa \
  -H "Content-Type: application/json" -d '{"login_id":"...","code":"123456"}'
# Connection state
curl http://127.0.0.1:8000/api/garmin/status
# Sync
curl -X POST "http://127.0.0.1:8000/api/sync?days=14"
# {"synced_days":14,"synced_activities":5,"synced_at":"..."}
```

How sync works (`backend/app/garmin_sync.py`):

- Loads cached tokens with `Garmin().login(token_dir)` — passwords are never hardcoded or needed at runtime.
- Fetches each metric independently (`get_stats`, `get_sleep_data`, `get_hrv_data`, `get_body_battery`, `get_stress_data`, `get_training_readiness`, `get_activities`), each wrapped in its own `try/except`. If your watch does not expose a field on a given day (e.g. training readiness before the HRV baseline, or SpO₂ if Pulse Ox is off), that column is `None` and the rest of the day still syncs. The UI hides or shows "—" gracefully for missing values.
- Pauses `0.2s` between per-day requests to avoid rate limiting.
- If tokens are missing/expired, `POST /api/sync` returns **`401`** with a message telling the user to reconnect; the macOS app catches this and opens the Garmin sign-in sheet automatically.

> Tip: the database starts empty and only ever contains data pulled from your Garmin account. To start fresh, stop the backend and delete `data/garmin_vitals.db*`; tokens are separate in `.garmin_tokens/`.

---

## Switching the AI provider

By default `LLM_PROVIDER=opencode-go`. Both the **AI Recovery Brief** and **Ask Garmin Vitals** chat then use the OpenCode Go key + model saved from the app's Connect sheet (or the `OPENCODE_API_KEY` / `OPENCODE_GO_MODEL` env fallback). If no key is connected, the app shows an **Add OpenCode Go key** button instead of an Evaluate action and no request is sent.

Other providers can still power the **AI Recovery Brief** (chat always uses OpenCode Go) by setting `LLM_PROVIDER` in `.env` and restarting the backend. All providers use plain `httpx` calls — no provider SDKs.

| `LLM_PROVIDER` | Required configuration | Notes |
| --- | --- | --- |
| `opencode-go` (default) | OpenCode Go key + model (Connect sheet, saved in `data/chat_config.json`) | OpenAI-compatible `https://opencode.ai/inference/go`; same key/model powers chat and AI briefs; draws from your Go allowance. |
| `ollama` | `OLLAMA_BASE_URL`, `OLLAMA_MODEL` | Local & private. `POST {OLLAMA_BASE_URL}/api/chat` with `format: "json"`. |
| `gemini` | `GEMINI_API_KEY`, `GEMINI_MODEL` | Gemini REST `generateContent` with `responseMimeType: application/json`. |
| `openai` | `OPENAI_API_KEY`, `OPENAI_MODEL` | `POST https://api.openai.com/v1/chat/completions` with `response_format: {"type":"json_object"}`. |
| `anthropic` | `ANTHROPIC_API_KEY`, `ANTHROPIC_MODEL` | `POST https://api.anthropic.com/v1/messages` (JSON-only system prompt). |

### Ollama (free, local, private)

```bash
brew install ollama            # or download from https://ollama.com
ollama serve                   # keep running in its own terminal
ollama pull llama3.2           # or any model you like
```

`.env`:

```dotenv
LLM_PROVIDER=ollama
OLLAMA_BASE_URL=http://127.0.0.1:11434
OLLAMA_MODEL=llama3.2
```

Restart the backend and click **Evaluate**. (The first request after `ollama pull` can take a little longer while the model loads.)

### Cloud providers (Gemini / OpenAI / Anthropic)

```dotenv
LLM_PROVIDER=gemini
GEMINI_API_KEY=...
GEMINI_MODEL=gemini-2.5-flash
```

```dotenv
LLM_PROVIDER=openai
OPENAI_API_KEY=sk-...
OPENAI_MODEL=gpt-4o-mini
```

```dotenv
LLM_PROVIDER=anthropic
ANTHROPIC_API_KEY=sk-ant-...
ANTHROPIC_MODEL=claude-3-5-haiku-latest
```

With a cloud provider selected, the compact JSON payload of your selected vitals range, up to 10 recent activities and recent notes is sent to that provider when you press **Evaluate**.

### Evaluation behavior

`evaluate_vitals(days)` sends the model a strict system prompt: act as a grounded, non-medical recovery & energy assistant, reference only numbers in the payload, never diagnose, and return strict JSON:

```json
{
  "readiness_label": "Push | Steady | Recover",
  "summary": "2-3 sentence overview grounded in the user's actual numbers.",
  "observations": ["Short trend bullet 1", "Short trend bullet 2", "Short trend bullet 3"],
  "recommendations": ["Actionable suggestion for focus/work", "Actionable suggestion for training/recovery"]
}
```

- Markdown code fences around the JSON are stripped automatically.
- If the model returns invalid JSON, the app falls back cleanly by placing the raw text into `summary`.
- If a provider is unreachable/misconfigured, the API returns `502` with a helpful `detail` message and the UI surfaces it as a toast/banner.
- Results are saved in the `evaluations` table; `GET /api/evaluations/latest` and `GET /api/today` return the newest one.

---

## Ask AI chat (OpenCode Go)

The macOS dashboard has an **Ask Garmin Vitals** chat panel (and the popover has an **Ask AI about your data** button). Answers stream in live and are grounded in a compact snapshot of your real SQLite data: daily vitals for the selected range (7/14/30 days), up to 10 recent activities, recent notes and your latest evaluation. The model is instructed to cite your numbers, say when data is missing, stay concise, and never diagnose medical conditions.

It uses **OpenCode Go's OpenAI-compatible inference API** (`https://opencode.ai/inference/go/openai/v1/chat/completions`) with your Go subscription allowance — no Ollama and no extra billing. Requests send `User-Agent: GarminVitals/1.0` and a stable `x-opencode-session` header per conversation, as Go requires.

### Connect (one time, no command line)

1. Open [opencode.ai/console](https://opencode.ai/console) → **API keys** → **Create API key**.
   - Name it e.g. `Garmin Vitals`, leave **For: Me**, permission **Models only**.
   - **Expiration:** for a personal Mac, **90 days** is a good balance; or choose **Never** / the longest your workspace allows if you'd rather not rotate it. Console API keys are not OAuth tokens, so they cannot be refreshed programmatically — if one expires or is revoked, create a new key in Console and paste it into the app's Connect sheet (it replaces the saved key and keeps your model choice).
2. In the dashboard's **Ask Garmin Vitals** panel click **Connect OpenCode Go** (or the key button in the chat header). Paste the `oc_sk_…` key, pick a model (default **DeepSeek V4.1 Flash 1214**, id `deepseek-v4.1-flash`; the list is fetched live from `GET https://opencode.ai/inference/go/v1/models`), and click **Connect**.
3. The key is validated against `GET /inference/go/v1/usage` and saved **only on this Mac** in git-ignored `data/chat_config.json` (permissions `600`). It is never returned by the API, written to logs, or committed to git. The sheet shows 5-hour / weekly / monthly Go usage meters and a **Disconnect** button.
4. Ask away. Every question rebuilds the snapshot from SQLite; changing the 7D/14D/30D range changes the next message's window. **Clear** starts a new conversation (`ses_…` session id).

**Switching models:** click the model pill (e.g. **DeepSeek V4.1 Flash 1214** ▾) at the top of the **Ask Garmin Vitals** panel or in the **AI Recovery Brief** header. Pick any model from Go's live list; the selection is saved immediately to `data/chat_config.json` without re-entering your key, and applies to future chat messages **and** AI Recovery Briefs. **Refresh model list** reloads the catalog; **Load models** retries if the list didn't load the first time.

The same saved key + model also power the **AI Recovery Brief** (`POST /api/evaluate`) through the non-streaming OpenCode Go endpoint.

Environment fallback (if you prefer `.env`): `OPENCODE_API_KEY` (or `OPENCODE_GO_API_KEY`) and `OPENCODE_GO_MODEL`; `OPENCODE_GO_BASE_URL` and `CHAT_CONFIG_PATH` exist for tests/advanced setups.

### What gets sent & privacy

- Only when you send a chat message: the message, last 20 turns of conversation history, and the compact health snapshot (vitals for the selected range, recent activities, notes, latest evaluation). Garmin credentials/tokens in `.garmin_tokens/` are never sent.
- Model retention varies by model in Go's catalog; the default DeepSeek V4.1 Flash is listed as 0-day retention (ZDR) at the time of writing. Check the Console Go page for the current list.
- Actionable error messages appear right in the chat: 401 rejected/revoked key (open settings to update it), 403 key not covered by an active Go subscription or model restricted by workspace privacy settings, 429 usage/rate limit (reset times come from the usage endpoint), 402 balance.

### Chat API endpoints

| Method & path | Purpose |
| --- | --- |
| `GET /api/chat/status` | `{ configured, provider, model, source, key_hint, usage, default_model }` — no secret; includes Go usage meters when configured. |
| `GET /api/chat/models` | `{ models: [{ id, name, family, context, description, zdr }], fallback, default_model }` for the model picker. |
| `POST /api/chat/config` | Body `{ "api_key": "oc_sk_…", "model": "deepseek-v4.1-flash" }` — validates the key/subscription/model, saves locally, returns status. 401/403/400/502 on problems. Omit `api_key` to change only the model. |
| `DELETE /api/chat/config` | Forget the saved key/model (`env` fallback still applies if set). |
| `POST /api/chat` | Non-streaming: body `{ "messages": [{role, content}], "days": 14, "session_id": "ses_…" }` → `{ reply, model, provider, session_id, usage }`. |
| `POST /api/chat/stream` | Same body; returns SSE `data:` events: `{"type":"delta","text":…}`, then `{"type":"done","reply",…,"usage"}`, or `{"type":"error","message","status"}`. |

---

## Use it from OpenCode (MCP) — no Ollama needed

Instead of configuring an LLM provider for the dashboard's **Evaluate** button, you can let **OpenCode itself** read and analyze your Garmin Vitals data with whatever model OpenCode is already using. This is done with a local **MCP server** (`backend/app/mcp_server.py`), registered in the repo-root `opencode.json`:

```json
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "servers": {
      "garmin-vitals": {
        "type": "local",
        "command": [".venv/bin/python", "-m", "app.mcp_server"],
        "cwd": "backend"
      }
    }
  }
}
```

OpenCode starts the server automatically when this folder is open (config changes apply live; no restart needed). Check the connection:

```sh
cd "/Users/alimurtaza/Desktop/Projects/garmin stat"
opencode mcp list        # garmin-vitals should show as connected
```

The `mcp` Python package is in `backend/requirements.txt` (re-run `pip install -r backend/requirements.txt` if you set up the venv before this was added).

### Tools exposed

| Tool | What it does |
| --- | --- |
| `get_overview` | Compact snapshot: LLM provider, Garmin connection, row counts, latest vitals, latest evaluation. Start here. |
| `get_today` | Latest day's vitals + today's notes + latest evaluation (same as `GET /api/today`). |
| `get_history` (`days`, optional `fields`) | Daily vitals, ascending by date (1–365 days). Pass `fields` to slim columns for context. |
| `get_activities` (`limit`) | Recent activities with distance, pace, HR, calories, elevation. |
| `get_notes` (`days`) | Recent notes with mood/energy/source/text. |
| `get_latest_evaluation` / `list_evaluations` | Stored AI evaluations. |
| `add_note` (`text`, `mood`, `energy`, `source`) | Save a note for today. |
| `sync_data` (`days`) | Pull the latest `days` from Garmin Connect using cached tokens; returns `{ok: false, error}` if you need to reconnect in the app. |
| `run_evaluation` (`days`) | Run the backend's configured `LLM_PROVIDER` evaluator and store it. |

The server reads/writes the same SQLite DB as the FastAPI backend, so it works even while the backend restarts. `LLM_PROVIDER` and other `.env` settings apply. Tools return structured JSON.

### Example prompts to OpenCode

- “Use `garmin-vitals` to call `get_overview`, then review my last 14 days of HRV, resting HR and sleep. What stands out?”
- “Look at my recent activities and vitals and suggest whether today should be a Push, Steady or Recover day. Explain which numbers drove your call.”
- “Add a note: ‘Felt flat after intervals’, mood 2, energy 2 — then check whether that matches the last 3 days of trend data.”
- “Compare my weekly HRV average against how much sleep I’m getting and give me a practical plan for the next 3 days.”

The dashboard **Evaluate** button uses `LLM_PROVIDER` in `.env` (default `opencode-go`, using the key + model saved in the app; other providers optional). Chat always uses OpenCode Go.

To disable OpenCode integration, delete the `garmin-vitals` entry from `opencode.json` (or set `"disabled": true` inside it).

---

## API reference

All responses are JSON. The server binds to `127.0.0.1:8000` by default (`HOST`/`PORT` in `.env`).

| Method & Path | Purpose |
| --- | --- |
| `GET /` | Serves `web/index.html` (static assets at `/static/...`). |
| `GET /api/health` | `{ status, last_sync, llm_provider, has_garmin_tokens }`. |
| `GET /api/garmin/status` | `{ has_tokens, email, pending_login }` — non-secret account state for the sign-in sheet. |
| `POST /api/garmin/login` | Body: `{ "email": "...", "password": "..." }`. Signs in to Garmin Connect from the UI. Returns `{ "status": "ok" }` (tokens saved) or `{ "status": "mfa_required", "login_id": "...", "message": "..." }`. Errors: 400 bad credentials/code, 429 rate-limited, 502 Garmin unreachable. |
| `POST /api/garmin/login/mfa` | Body: `{ "login_id": "...", "code": "123456" }`. Completes an MFA sign-in and saves tokens. Returns `{ "status": "ok" }`; a wrong code returns 400 and keeps the pending session for retry (10-minute TTL). |
| `GET /api/today` | `{ date, vitals, notes, evaluation }` — latest `daily_vitals` row + today's notes + latest evaluation. |
| `GET /api/history?days=14` | Array of `daily_vitals` ordered ascending by date (7, 14, 30, 90 supported). |
| `GET /api/activities?limit=20` | Recent activities ordered descending by `start_time`. |
| `POST /api/sync?days=14` | Fetches the last `days` from Garmin Connect using cached tokens and upserts them into SQLite. Returns `{ synced_days, synced_activities, synced_at }`. Returns **401** when the Garmin token is missing/expired so the app can prompt for sign-in. |
| `POST /api/evaluate` | Body: `{ "days": 7 }`. Runs the configured LLM on vitals + up to 10 activities + notes, saves it in `evaluations`, and returns it. |
| `GET /api/evaluations/latest` | Most recent evaluation row (with parsed `observations`/`recommendations` arrays), or `null`. |
| `POST /api/notes` | Body: `{ "text": "...", "mood": 4, "energy": 3, "source": "iphone" }` (`mood`/`energy` optional 1–5). Inserts a note for today and returns it. |
| `GET /api/notes?days=7` | Recent notes, newest first. |
| `GET /api/chat/status` | OpenCode Go chat state (configured, model, masked key hint, usage meters). |
| `GET /api/chat/models` | OpenCode Go chat model list for the picker. |
| `POST /api/chat/config` | Validate + save an OpenCode Go API key and/or model locally (`data/chat_config.json`, 0600). |
| `DELETE /api/chat/config` | Disconnect / remove the saved chat key. |
| `POST /api/chat` | Grounded non-streaming chat completion over the last `days`. |
| `POST /api/chat/stream` | Grounded streaming chat completion (SSE: delta / done / error). |

The Web UI is also at `http://127.0.0.1:8000/` and interactive API docs at `http://127.0.0.1:8000/docs`.

### curl examples

```bash
curl http://127.0.0.1:8000/api/health
curl http://127.0.0.1:8000/api/today
curl "http://127.0.0.1:8000/api/history?days=14"
curl "http://127.0.0.1:8000/api/activities?limit=20"

# Sync from Garmin Connect (401 = reconnect needed; connect via the app or /api/garmin/login)
curl -X POST "http://127.0.0.1:8000/api/sync?days=14"

# Garmin connection state / in-app sign-in endpoints
curl http://127.0.0.1:8000/api/garmin/status
# curl -X POST http://127.0.0.1:8000/api/garmin/login -H "Content-Type: application/json" -d '{"email":"...","password":"..."}'
# curl -X POST http://127.0.0.1:8000/api/garmin/login/mfa -H "Content-Type: application/json" -d '{"login_id":"...","code":"123456"}'

# Run the AI evaluation for the last 7 days
curl -X POST http://127.0.0.1:8000/api/evaluate \
  -H "Content-Type: application/json" \
  -d '{"days": 7}'

curl http://127.0.0.1:8000/api/evaluations/latest

# Add a note (same as the iPhone Shortcut)
curl -X POST http://127.0.0.1:8000/api/notes \
  -H "Content-Type: application/json" \
  -d '{"text": "Slept great, legs feel fresh", "mood": 4, "energy": 4, "source": "iphone"}'

curl "http://127.0.0.1:8000/api/notes?days=7"

# OpenCode Go chat status / models (no key exposed)
curl http://127.0.0.1:8000/api/chat/status
curl http://127.0.0.1:8000/api/chat/models
curl -X POST http://127.0.0.1:8000/api/chat/stream \
  -H "Content-Type: application/json" \
  -d '{"messages":[{"role":"user","content":"How did I sleep this week?"}],"days":14,"session_id":"ses_demo1"}'
```

---

## Connecting your iPhone 16 Pro Max (local Wi-Fi / Tailscale)

The Web UI is responsive and designed to work in mobile Safari.

1. **Bind the backend to your LAN/Tailscale interface.** In `.env`:

   ```dotenv
   HOST=0.0.0.0
   ```

   Restart the backend. (`CORS_ORIGINS=*` is already the default so the API accepts requests from the phone on your local network.)

2. **Find your Mac's address:**

   ```bash
   ipconfig getifaddr en0        # local Wi-Fi IP, e.g. 192.168.1.42
   tailscale ip -4               # if you use Tailscale, e.g. 100.101.102.103
   ```

   Make sure macOS Firewall allows incoming connections for Python if prompted.

3. **Open the Web UI on the iPhone:** `http://<mac-ip>:8000/` (e.g. `http://192.168.1.42:8000/`). Optional: Share → **Add to Home Screen** for a full-screen app icon.

4. **Action Button Shortcut → `POST /api/notes`.** In the Shortcuts app:

   1. Create a new shortcut named e.g. **Vibe Check**.
   2. Add **Dictate Text** (or **Ask for Input**) to capture what you want to say.
   3. Add **Get Contents of URL**:
      - URL: `http://<mac-ip>:8000/api/notes`
      - Method: `POST`
      - Headers: `Content-Type: application/json`
      - Request Body: `JSON`
        - `text` (Text) → the dictated text
        - `mood` (Number) → e.g. `4` (optional)
        - `energy` (Number) → e.g. `3` (optional)
        - `source` (Text) → `iphone`
   4. Assign the shortcut to the **Action Button** (Settings → Action Button → Shortcut → choose your shortcut).
   5. (Optional) Test from your Mac first:

      ```bash
      curl -X POST "http://<mac-ip>:8000/api/notes" \
        -H "Content-Type: application/json" \
        -d '{"text": "Mid-day check-in from Shortcuts", "mood": 4, "energy": 3, "source": "iphone"}'
      ```

   Notes appear in the Web UI's Quick Note list and in `GET /api/today`, and are included in the context for the next AI evaluation.

> On macOS, local network prompts may ask you to allow incoming connections for your Python/uvicorn process the first time.

---

## Configuration reference (`.env`)

| Variable | Default | Description |
| --- | --- | --- |
| `HOST` | `127.0.0.1` | Bind address. Use `0.0.0.0` to reach the Web UI from your iPhone over Wi-Fi/Tailscale. |
| `PORT` | `8000` | API + Web UI port. |
| `DB_PATH` | `./data/garmin_vitals.db` | SQLite database path, resolved relative to the repo root. |
| `GARMIN_TOKEN_DIR` | `./.garmin_tokens` | Where the cached Garmin session tokens live. |
| `GARMIN_EMAIL` / `GARMIN_PASSWORD` | empty | Optional; used only by `scripts/garmin_login.py` if you don't want to type them at the prompt. The in-app sign-in never stores them. |
| `LLM_PROVIDER` | `opencode-go` | `opencode-go` \| `ollama` \| `gemini` \| `openai` \| `anthropic` (AI Recovery Brief). Chat always uses `opencode-go`. |
| `OLLAMA_BASE_URL` / `OLLAMA_MODEL` | `http://127.0.0.1:11434` / `llama3.2` | Local Ollama settings. |
| `GEMINI_API_KEY` / `GEMINI_MODEL` | empty / `gemini-2.5-flash` | Gemini settings. |
| `OPENAI_API_KEY` / `OPENAI_MODEL` | empty / `gpt-4o-mini` | OpenAI settings. |
| `ANTHROPIC_API_KEY` / `ANTHROPIC_MODEL` | empty / `claude-3-5-haiku-latest` | Anthropic settings. |
| `OPENCODE_API_KEY` | empty (optional) | Fallback OpenCode Go key (`oc_sk_…`, permission Models only) used for AI briefs and chat. Normally set via the app's **Connect OpenCode Go** sheet, which saves to `data/chat_config.json` (git-ignored, mode 600). Also accepts `OPENCODE_GO_API_KEY`. |
| `OPENCODE_GO_MODEL` | `deepseek-v4.1-flash` | Default OpenCode Go model for chat and AI briefs (overridden by the saved model in the app). |
| `OPENCODE_GO_BASE_URL` | `https://opencode.ai/inference/go` | Advanced/testing override for the Go inference base URL. |
| `CHAT_CONFIG_PATH` | `./data/chat_config.json` | Where the locally saved chat key/model live (advanced override). |
| `CORS_ORIGINS` | `*` | Comma-separated allowed origins, or `*` for any (local SwiftUI / Web / LAN testing). |

Notes:

- `.env` lives at the **repo root**, so it applies whether you start `uvicorn app.main:app` from `backend/` or from the repo root. Relative paths (`DB_PATH`, `GARMIN_TOKEN_DIR`) are resolved against the repo root.
- Real environment variables override `.env`.
- Restart `uvicorn` (or rely on `--reload` for code changes; `.env` changes need a restart) after editing values.

### SQLite schema (summary)

`backend/app/db.py` creates, in WAL mode with `sqlite3.Row`:

- `daily_vitals` (`date` PK, resting/min/max HR, HRV status + last-night/weekly averages, Body Battery current/high/low/charged/drained, stress avg/max, sleep score + duration/deep/light/REM/awake seconds, steps, calories total/active, distance, SpO2, respiration, VO2 max, training readiness, `raw_json`, `synced_at`)
- `activities` (`activity_id` PK, `start_time`, `date`, `name`, `activity_type`, duration, distance, avg/max HR, calories, avg pace sec/km, elevation gain, `raw_json`, `synced_at`)
- `evaluations` (`id` PK, `created_at`, `range_days`, `provider`, `model`, readiness label, summary, observations/recommendations JSON, raw response)
- `notes` (`id` PK, `created_at`, `date`, `source`, mood, energy, text) — ready for the iPhone Action Button workflow

Dates are stored as `YYYY-MM-DD`; timestamps as UTC ISO-8601 (`2026-01-31T07:15:00Z`).

---

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| macOS app / Web UI says backend offline | Start the server: `cd backend && source .venv/bin/activate && uvicorn app.main:app --reload`. Confirm `curl http://127.0.0.1:8000/api/health`. In the macOS app, open the gear sheet and confirm the server URL. |
| `Address already in use` on port 8000 | Another process is using the port. Stop it (`lsof -i :8000`) or change `PORT` in `.env` and update the macOS app's Settings sheet. |
| `swift build` fails with `external macro implementation type 'SwiftUIMacros.StateMacro' could not be found` | Command Line Tools only + newer SDK. Use `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.2.sdk swift build` (or install full Xcode). See [Swift build note](#swift-build-note). |
| AI Recovery Brief shows "Add OpenCode Go key" | No OpenCode Go key is connected. Click **Add OpenCode Go key**, paste a Console API key (`oc_sk_…`, Models only) with an active Go subscription, pick a model, then press **Evaluate**. |
| Need to rotate/update the OpenCode Go key | Open the dashboard key button (AI brief or chat header) → paste the new `oc_sk_…` key → **Save & Test**. The saved key is replaced in place and applies to both chat and AI briefs; **Disconnect** removes it. Console API keys can't be auto-refreshed, so when one expires create a new key in [OpenCode Console](https://opencode.ai/console) → API keys. |
| Chat says "Connect OpenCode Go to start chatting" | Click the **Connect OpenCode Go** button and paste a Console API key (`oc_sk_…`, Models only) from a workspace with an active Go subscription. |
| Chat error 401 / "rejected the API key" | The key was revoked, expired, or mistyped. Create a new key in Console and update it in the chat settings sheet. |
| Chat error 403 / not covered by Go / model restricted | Use a personal API key from the workspace that has the Go subscription (Go Teams: any member's personal key). If OpenCode mentions region/privacy restrictions, adjust the workspace's privacy settings or pick another model in the sheet. |
| Chat error 429 / usage limit reached | You hit Go's 5-hour, weekly, or monthly allowance. The settings sheet shows usage meters; the message includes reset info when available. Switch models or wait for the reset. |
| Model picker is empty or shows fallback list | The public Go models endpoint (`https://opencode.ai/inference/go/v1/models`) couldn't be reached; a built-in fallback list is shown. You can retry by reopening the sheet. |
| `LLM_PROVIDER=ollama` → 502 / "is Ollama running" | Run `ollama serve`, `ollama pull llama3.2`, verify `curl http://127.0.0.1:11434/api/tags`. Or switch `LLM_PROVIDER=opencode-go` and connect an OpenCode Go key in the app. |
| `GEMINI_API_KEY is not set` / `OPENAI_API_KEY is not set` / `ANTHROPIC_API_KEY is not set` | Add the key to `.env` and restart the backend, or switch `LLM_PROVIDER` (default `opencode-go`). |
| Garmin token expired / Sync asks you to reconnect | The menu bar app opens the **Garmin Verification/Reconnect** sheet automatically when Sync returns 401. Enter your password (and MFA code if asked). No Terminal needed. The CLI equivalent is `.venv/bin/python scripts/garmin_login.py` from `backend/`. |
| Sign-in sheet shows "Garmin rejected that email or password" | Double-check credentials at <https://connect.garmin.com>. Accounts created with "Sign in with Apple/Google" need a Garmin email/password set first. If you hit rate limiting ("Too many Garmin sign-in attempts"), wait a few minutes. |
| Sign-in sheet says verification session expired | Pending MFA sessions last 10 minutes and are kept in memory; choose **Start over** and enter your password again. |
| Forerunner 170: HRV Status or Training Readiness is empty | Normal for the first ~3 weeks of overnight wear while Garmin builds your HRV baseline. Keep wearing the watch overnight; everything else (sleep, Body Battery, stress, resting HR, steps, activities) syncs immediately. |
| Live sync returns `synced_days: 0` | Token may be stale, or the watch hasn't uploaded. Click Sync again; if it returns 401, reconnect via the Garmin sheet (or `.venv/bin/python scripts/garmin_login.py`). Check backend logs — individual endpoints that your watch doesn't expose are skipped by design. Also confirm the watch synced to the Garmin Connect app/cloud first. |
| "Garmin not connected" banner won't go away | Click **Connect** and finish sign-in; then Sync. Confirm the backend is reachable (`curl http://127.0.0.1:8000/api/health`) and restart the menu bar app if needed: `launchctl kickstart -k gui/$(id -u)/com.garminvitals.menubar`. |
| Charts area is blank in the Web UI | Chart.js loads from jsDelivr CDN. Offline, the dashboard shows a fallback message; KPI cards, AI brief, activities and notes still work. The macOS app uses native Swift Charts and works fully offline. |
| Forerunner fields show "—" or a card is hidden | Normal when a metric is not reported for that day. Training Readiness and VO₂ Max share a card, and VO₂ Max falls back to the most recent reading in the selected range. Garmin only records VO₂ Max on days it calculates it (e.g. outdoor runs). **SpO₂** is fetched from Garmin's dedicated Pulse Ox endpoint and only appears if Pulse Ox is enabled on the watch; **respiration** comes from daily stats/sleep. |
| Want a clean slate | Stop the backend, delete `data/garmin_vitals.db*` (the DB stays empty until you Sync), then start it again. Delete `.garmin_tokens/` to disconnect Garmin or force the app to ask for sign-in again. |
| iPhone can't connect | Ensure `.env` has `HOST=0.0.0.0`, restart the server, use the Mac's LAN/Tailscale IP (not `127.0.0.1`), and allow Python through the macOS firewall. |

---

## Privacy, safety & future extensions

- **Local-first:** SQLite, the Web UI and the macOS app all run on your machine. Your Garmin data is sent to Garmin Connect only to fetch watch data, and to OpenCode Go (or another AI provider you configure) only when you run an evaluation or send a chat message; `ollama` stays fully local.
- **Secrets:** `.env`, `data/chat_config.json`, `.garmin_tokens/`, databases and build artifacts are git-ignored. Never commit them. OpenCode Go keys are stored only locally (mode `600`) and shown only as a masked hint; Garmin passwords are never stored.

### Where credentials are stored

| Credential | Where | Notes |
| --- | --- | --- |
| Garmin email + password | Not stored by the app flow. Typed in the sign-in sheet / CLI prompt. Optional `.env` fallback (`GARMIN_EMAIL`, `GARMIN_PASSWORD`) is only used by the CLI login script. | `.env` is git-ignored and not committed. In-app sign-in keeps them in memory for that request only. |
| Garmin session tokens | `.garmin_tokens/garmin_tokens.json` | Written by `garminconnect` with `0600` permissions inside a `0700` directory, git-ignored. These are refreshable session tokens; sync uses them without your password. Delete `.garmin_tokens/` to disconnect Garmin. |
| Garmin account email (form prefill) | `.garmin_tokens/email.txt` | Non-secret, `0600`, git-ignored. |
| OpenCode Go API key + selected model | `data/chat_config.json` | Written by the app's Connect sheet with `0600` permissions, git-ignored (explicit `.gitignore` rule + `data/` ignore). API responses expose only a masked hint (`oc_sk_••••abcd`), never the key. `OPENCODE_API_KEY` in `.env` is an optional git-ignored fallback. |

These are local files protected by your macOS user account's file permissions (not the macOS Keychain). Never commit `.env`, `data/`, or `.garmin_tokens/`.

**How OpenCode Go is called:** the local backend makes HTTPS requests to `https://opencode.ai/inference/go` with `Authorization: Bearer <key>`, `Content-Type: application/json`, `User-Agent: GarminVitals/1.0` and a `x-opencode-session: ses_…` header: `GET /v1/usage` (validate key + usage meters), `GET /v1/models` (model list, public), and `POST /openai/v1/chat/completions` (streaming for chat, non-streaming for the AI Recovery Brief). Keys never reach the browser or leave your Mac except in those Authorization headers to OpenCode Go.
- **Not medical advice:** the AI brief is a recovery/energy reflection, not a diagnosis. The system prompt explicitly forbids medical diagnosis.

Hooks kept clean for future phases:

- **iPhone Action Button voice check-in:** the notes table + `POST /api/notes` are already shaped for a Shortcut that dictates text and posts JSON.
- **Live BLE heart rate:** a Python `bleak` worker or Swift `CoreBluetooth` listener reading Garmin "Broadcast Heart Rate" could publish into the same API/model.
- **Bio-aware focus automation:** later, trigger macOS Focus modes or subtle break nudges from stress/HR spikes in the menu bar app.
- **MCP server (implemented):** the SQLite vitals DB is exposed to OpenCode via `backend/app/mcp_server.py` — see [Use it from OpenCode (MCP)](#use-it-from-opencode-mcp--no-ollama-needed).

---

## Development notes

- Always run the API from `backend/` (`cd backend && uvicorn app.main:app --reload`); the Web UI is served from `web/` via an absolute path, so the directory you start uvicorn from doesn't affect static files, but the documented commands assume `backend/`.
- Quick endpoint smoke test while the server runs:

  ```bash
  for path in /api/health /api/today "/api/history?days=14" "/api/activities?limit=20" /api/evaluations/latest "/api/notes?days=7"; do
    echo "== $path"; curl -s "http://127.0.0.1:8000$path" | head -c 300; echo
  done
  curl -s -X POST "http://127.0.0.1:8000/api/sync?days=14"; echo
  curl -s -X POST http://127.0.0.1:8000/api/evaluate -H "Content-Type: application/json" -d '{"days": 7}'; echo
  curl -s -X POST http://127.0.0.1:8000/api/notes -H "Content-Type: application/json" -d '{"text": "Smoke test note", "mood": 4, "energy": 3, "source": "web"}'; echo
  ```
