# Garmin Vitals — Developer & Agent Guide

> The concise user-facing README with screenshots lives in [README.md](README.md). This file keeps the detailed technical reference: architecture, data schema, APIs, MCP tools, operations, troubleshooting and agent notes.

## Agent quick reference

- **Purpose:** local-first macOS dashboard + AI analyst for Garmin health data — archive everything locally, analyze health/training, apply AI (OpenCode Go default) to improve recovery and performance.
- **Stack:** `backend/` Python 3.13 + FastAPI + SQLite + `garminconnect` + OpenCode Go; `macos-app/` SwiftUI menu bar app + dashboard window; installable mobile PWA served by the same backend at `/app/`.
- **Run/restart backend:** manual `cd backend && .venv/bin/uvicorn app.main:app --reload`, or `launchctl kickstart -k gui/$(id -u)/com.garminvitals.backend` after the permanent install.
- **Mobile PWA:** served by the same backend at `http://127.0.0.1:8000/app/` (`/` redirects there); source in `backend/app/pwa/` (`index.html`, `styles.css`, `app.js`, `js/*.js`, `sw.js`, manifest, icons). Set `APP_ACCESS_TOKEN` to require `Authorization: Bearer <token>` / `X-App-Token` / `?token=` on non-loopback `/api/*` calls (loopback stays open for the macOS app). Static shell itself always loads; the PWA shows a token gate on 401.
- **Always-on server deployment:** `deploy/` holds `Dockerfile`, `docker-compose.yml` (publishes only `127.0.0.1:8000`), `sync.sh`, `backup.sh`, systemd units/timers and `deploy/SETUP_GUIDE.md` (Oracle Cloud Always Free ARM VM + Tailscale Serve + iPhone Home Screen steps).
- **Backend helper scripts:** `backend/scripts/sync_job.py` (non-interactive scheduled sync), `backend/scripts/backup_db.py` (online SQLite backup into `data/backups/`).
- **Rebuild/restart macOS app:** `./macos-app/scripts/build_app.sh --install`, then `launchctl kickstart -k gui/$(id -u)/com.garminvitals.menubar`. The script auto-selects a compatible SDK on Command Line Tools–only Macs.
- **Install / uninstall services:** `macos-app/scripts/install_services.sh` / `uninstall_services.sh [--remove-app] [--remove-logs]`.
- **Private local files (git-ignored — never print keys or commit these):** `data/garmin_vitals.db` (SQLite archive), `.garmin_tokens/` (0600 tokens in 0700 dir), `data/chat_config.json` (0600 OpenCode Go key + selected model), `.env` (0600 config).
- **Quick verification:** `backend/.venv/bin/python -m py_compile backend/app/*.py`; `curl -s http://127.0.0.1:8000/api/health`; API smoke checks below; rebuild/install Swift app with `macos-app/scripts/build_app.sh --install`.
- **Data / AI design:** no vector RAG — deterministic SQLite queries build compact columnar snapshots (`daily_vitals.dates` + aligned `columns` + `stats`), every activity/note in the window, all-time weights, PRs, race predictions, averages and archive totals. AI defaults to the entire archive; natural-language date phrases override per chat turn; contextual **Analyze** buttons call `POST /api/analyze`.
- **Safety:** informational only — never diagnose or give medical advice. Never test Garmin login with fake credentials; use cached tokens or the user's real account. Never commit `.env`, databases, tokens, `data/`, or screenshots containing secrets.
- **Screenshots:** user-facing screenshots live in `docs/screenshots/` (six desktop macOS captures + `mobile-pwa.jpg`, used by the README). The current images use the author's own Garmin data; replace with anonymized/demo captures if desired.

---


A local-first personal health dashboard and AI recovery evaluator for Garmin watches + macOS.

- **`backend/`** — Python + FastAPI + SQLite + `garminconnect` + AI evaluator (**OpenCode Go** by default; optional Ollama / Gemini / OpenAI / Anthropic). Maintains a complete local history archive using Garmin's range endpoints.
- **`macos-app/`** — Native SwiftUI menu bar app (`MenuBarExtra` popover + expanded dashboard `Window` with Swift Charts) talking to the local API. Includes Garmin sign-in/reconnect sheets and an **Ask Garmin Vitals** chat panel powered by **OpenCode Go** (streaming answers grounded in your real data).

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
│   │   ├── main.py          # FastAPI JSON API & routes for the desktop app
│   │   ├── config.py        # Settings from .env
│   │   ├── db.py            # SQLite schema & CRUD helpers
│   │   ├── garmin_sync.py   # garminconnect token cache + range-based full-history sync
│   │   ├── garmin_auth.py   # UI sign-in / MFA flow (tokens saved to .garmin_tokens)
│   │   ├── evaluator.py     # AI Recovery Brief evaluator (OpenCode Go default; Ollama / Gemini / OpenAI / Anthropic)
│   │   ├── activity_analysis.py # Activity category grouping, stats + AI activity coaching
│   │   ├── baselines.py     # Personal trailing-90-day baselines + robust outlier flags
│   │   ├── insight_analysis.py # Contextual AI analysis for charts, averages, current values, history & activities
│   │   ├── chat.py          # OpenCode Go streaming chat (key storage, models, grounded snapshot)
│   │   ├── mcp_server.py    # MCP stdio server — exposes the data/tools to OpenCode
│   │   └── pwa/             # Mobile PWA shell + JS served at /app/ (index.html, styles.css, manifest, sw.js, js/*)
│   └── scripts/
│       ├── garmin_login.py  # Optional CLI login (the app has a built-in sign-in sheet)
│       ├── sync_job.py      # Non-interactive scheduled sync (systemd timer / cron)
│       └── backup_db.py     # Online SQLite backup into data/backups/
├── deploy/
│   ├── SETUP_GUIDE.md       # Step-by-step Oracle Always Free + Tailscale + iPhone PWA guide
│   ├── Dockerfile           # python:3.13-slim image for the backend + PWA
│   ├── docker-compose.yml   # Single service publishing 127.0.0.1:8000 only
│   ├── sync.sh / backup.sh  # Host wrappers used by systemd timers
│   └── systemd/             # garmin-vitals-sync/backup .service + .timer units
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
            ├── DashboardView.swift       # Expanded window with KPIs, charts, activities, AI brief, chat
            ├── HistoryCharts.swift       # Extra Swift Charts (steps, readiness, training load, weight)
            ├── HistoryRecordsView.swift  # History & Records — archive totals, PRs, race predictions, weight
            ├── AveragesView.swift        # Averages card with 3D…All interval tabs + total sleep vs target
            ├── CurrentValuesView.swift   # Current Values — complete latest snapshot per health stat
            ├── ActivitiesView.swift      # Activity Analysis — type tabs, breakdown, charts, AI coaching
            ├── AIAnalysisSheet.swift     # Reusable "Analyze with AI" result sheet
            ├── RangeTabs.swift           # Stock/crypto-style local interval tabs per section
            ├── MetricInfo.swift          # Metric explanations + reusable info-icon popover
            ├── OutlierBadge.swift        # Red baseline-outlier badge + hover baseline popover
            └── DetailedVitalsView.swift  # Daily Vitals Detail — every stored field for any day
```

At runtime the backend also creates (all git-ignored):

- `data/garmin_vitals.db` — SQLite history archive (WAL mode); keeps every synced day, body composition, personal records and activities
- `data/chat_config.json` — saved OpenCode Go API key + model (mode `600`, written by the app's Connect sheet)
- `.garmin_tokens/` — cached Garmin OAuth/session tokens (live mode only)
- `macos-app/build/` — local release `.app` bundle produced by `build_app.sh` (installed copy lives in `/Applications/GarminVitalsBar.app`)

---

## Architecture & deployment

```mermaid
flowchart LR
    subgraph Local["Local Mac — native, no Docker"]
        Mac["macOS menu bar app<br/>SwiftUI + Swift Charts"] --> Native["FastAPI backend<br/>Python venv + LaunchAgents"]
        Native <--> LocalDB[("SQLite archive<br/>data/garmin_vitals.db")]
    end

    subgraph VM["Optional always-on VM (Oracle Free ARM)"]
        Phone["iPhone PWA<br/>Home Screen"] -->|"HTTPS · Tailscale Serve"| Container["Docker container: garmin-vitals<br/>FastAPI + PWA"]
        Container <-->|"bind-mounted data/<br/>+ .garmin_tokens/"| VDB[("SQLite archive")]
        Timer["systemd timers<br/>sync 30 min · backup daily"] -.->|"docker compose exec"| Container
    end

    Agent["OpenCode MCP"] --> Native
    Native <-->|"Garmin Connect · Open-Meteo"| Net["External APIs"]
    Container <-->|"Garmin Connect · Open-Meteo"| Net
    Native -.->|"Evaluate · Analyze · Chat"| LLM["OpenCode Go<br/>or Ollama / Gemini / OpenAI / Anthropic"]
    Container -.->|"Evaluate · Analyze · Chat"| LLM
```

- **Stack:** Python 3.10+ (3.13 tested), FastAPI, SQLite, `garminconnect`, `httpx` backend; Swift 5.9+, SwiftUI, Swift Charts macOS app; vanilla JS/CSS/HTML PWA served by FastAPI (no build step, service worker app shell); optional Docker Compose + systemd on a free VM; Tailscale Serve for private HTTPS.
- **Local mode (macOS, no Docker):** `macos-app/scripts/install_services.sh` builds `GarminVitalsBar.app` and installs two per-user LaunchAgents (backend via `backend/.venv`, menu bar app) that start at login. The PWA is also served locally at `http://127.0.0.1:8000/app/`.
- **Hosted mode (optional always-on VM):** `deploy/Dockerfile` packages the same `backend/` code into a `python:3.13-slim` image and runs `uvicorn app.main:app --host 0.0.0.0 --port 8000`. `deploy/docker-compose.yml` builds from the repo root, reads `.env`, runs as uid/gid 1000, publishes only `127.0.0.1:8000:8000`, bind-mounts `../data` and `../.garmin_tokens`, adds a `/api/health` healthcheck and `restart: unless-stopped`. `deploy/sync.sh` and `deploy/backup.sh` run `docker compose exec -T garmin-vitals python scripts/sync_job.py` / `backup_db.py` so systemd timers drive the container while all data stays on the host. The step-by-step walkthrough is in `deploy/SETUP_GUIDE.md` (Oracle Cloud Always Free ARM VM + Tailscale Serve + iPhone Home Screen).

**Docker is not required for local macOS use** — it is only used for the optional always-on VM (or if you prefer a container locally).

---

## Requirements

- macOS 14+ (Sonoma/Sequoia or newer; Apple Silicon recommended)
- Python 3.10+ (3.13 tested)
- Swift 5.9+ toolchain (Xcode 15+ **or** Command Line Tools; see the [Swift build note](#swift-build-note) below if you only have Command Line Tools)
- Optional: [Ollama](https://ollama.com) for fully local LLM briefs (or any of the cloud API keys)
- **OpenCode Go** subscription + Console API key for AI briefs and chat (default); optional Ollama / Gemini / OpenAI / Anthropic keys instead if you switch `LLM_PROVIDER`
- Docker (optional only): needed for the always-on VM deployment or if you prefer containers; not needed for local macOS use.
- Node.js (optional tooling): only for `node --check` PWA JS syntax checks / CI.

---

## Quick start

Garmin Vitals shows your real Garmin Connect data. Connect your Garmin account once (from the macOS app's sign-in sheet, or the optional CLI), then Sync. Both AI features — the **AI Recovery Brief** and the **Ask Garmin Vitals** chat — use **OpenCode Go** by default with a Console API key you paste in the app; no Ollama is required.

```bash
# 1. Go to the project root (the folder containing backend/ and macos-app/)
cd garmin-vitals

# 2. Create your local config (LLM_PROVIDER=opencode-go is the default)
cp .env.example .env

# 3. Create a virtualenv and install backend dependencies
python3 -m venv backend/.venv
source backend/.venv/bin/activate
pip install -r backend/requirements.txt

# 4. Run the local API
cd backend
uvicorn app.main:app --reload
```

Keep the backend terminal running. In a second terminal, launch the macOS menu bar app (`cd macos-app && swift run`), or use the [permanent install](#permanent-install-menu-bar-app--auto-start-backend) to run both from login with no Terminal window.

5. **Connect your Garmin account and sync.** The easiest way is the macOS menu bar app (below): click **Connect Garmin**, enter your Garmin email/password (and MFA code if asked), then click **Sync**. Or use the CLI login in [Connecting Garmin](#connecting-garmin), then `curl -X POST "http://127.0.0.1:8000/api/sync?days=14"`. Until you sync, the dashboard simply shows empty states ("No vitals yet").

6. **Connect OpenCode Go for AI.** In the macOS dashboard, the **AI Recovery Brief** section shows an **Add OpenCode Go key** button when no key is connected (the chat panel has **Connect OpenCode Go** too). Create a personal key in [OpenCode Console](https://opencode.ai/console) → **API keys** (permission **Models only**), paste it in the sheet, pick a model, and press **Evaluate** or start chatting. See [Ask AI chat (OpenCode Go)](#ask-ai-chat-opencode-go).

Once connected, the macOS app shows a clean fixed header (`LIVE` status pill, last-synced time, **Sync**, Garmin account, Settings) and a **tab bar** that distributes the info into focused tabs so everything is one click away without crowding a single page. There is **no global interval picker**; intervals appear only inside the section that uses them, as compact stock/crypto-style text tabs:

- **Today** — Today at a Glance KPI cards: Body Battery, Sleep Score (+ Deep/Light/REM/Awake bar and durations), HRV (+ status badge + nightly/weekly values), Resting HR (+ 7-day delta), Stress (avg/max), Steps (+ distance), Training Readiness / VO₂ Max (falls back to the latest reading in range when today has none), Calories (active/total), SpO₂ and Respiration.
- **Current** — Current Values: vertically stacked, icon-accented section cards with metric tiles, per-metric icons, colour accents, progress bars and captions: **Recovery & Training** (Body Battery with high/low + battery bar, resting HR with day range, HRV last night/status/weekly + baseline, stress avg/max, training readiness with level/feedback, acute/chronic load, ACWR), **Sleep** (sleep score badge, stage distribution bar, duration vs target, quality, window, need, Deep/Light/REM/Awake, overnight HR/HRV/respiration/SpO₂), **Activity & Energy** (steps vs goal, distance, intensity minutes, active/total/resting calories, hydration, floors, Body Battery high/low) and **Cardio, Oxygen & Body** (VO₂ max, SpO₂, respiration avg/range, weight/BMI, fitness age). Every value shows `—` gracefully when not reported, and every tile has an info icon. Each section header has an **Analyze** button (sparkles) that opens a contextual AI analysis of that section's current values + last 14 days.
- **Averages** — Averages by Interval: a **single card with stock-style interval tabs** (`3D`, `7D`, `14D`, `30D`, `60D`, `90D`, `6M`, `1Y`, `All`) — tap a tab (e.g. 3D avg or 7D avg) to switch the card between intervals. The card shows **average sleep per night**, sleep score, sleep need, **Avg Total Sleep per day (overnight + naps) with a night/nap breakdown, daily target progress and accumulated total vs target**, average Deep/Light/REM/Awake, and a grid of other averages (HRV, resting HR, overnight HR/HRV/respiration, stress, Body Battery, steps, active calories, training readiness, VO₂ max, respiration, sleep Battery change, naps). Averages come from the local SQLite archive over recorded nights and are anchored to the latest recorded day. The card header has an **Analyze** button that sends that interval's averages + nightly data to AI for a sleep/recovery analysis.
- **Trends** — native Swift Charts with their own **interval tabs in the section header** (`3D`, `7D`…`All`, default 30D; Environment & Air lives in Today): HRV & Resting HR, Body Battery & Stress, stacked Sleep Stages (**hover any bar to see total sleep**, score and exact stage breakdown), daily Steps, Sleep Score & Training Readiness, Training Load (acute vs chronic) and Weight. Changing tabs only re-slices the loaded archive; everything else in the app stays put. **Every chart card has its own Analyze button** (sparkles) that sends that chart's data for the current interval to AI and opens the result sheet.
- **History** — two focused panels: **History & Records** (all-time archive totals, Garmin Personal Records, Race Predictions, Body & Weight history; header has **Analyze Archive**) and **Daily Vitals Detail** (pick any day from the whole local archive to see every stored Garmin field: HR/HRV/readiness/VO₂ max/fitness age, training status/load/ACWR, Body Battery, stress + duration breakdown, steps/goal/distance/floors/intensity/calories/hydration, sleep score/quality/window/need/stages/overnight HR/HRV/respiration/SpO₂/BB change, respiration range; missing fields show `—`).
- **Activities** — **Activity Analysis**: activity-type tabs (`All`, `Running`, `Tennis`, `Padel`, `Strength`, `Swimming`, `Walking`, …) filter the whole view. The selected type gets a summary card (sessions, total distance/time, active calories, avg session, avg HR, weighted pace for running/walking, avg/longest distance, elevation), session duration + average-HR charts (when 2+ sessions exist), an **Analyze with AI** button that sends that type's summary + sessions to your OpenCode Go model and shows a grounded Overview / Observations / Suggestions card, and the filtered session list with distance, duration, pace, HR, calories and elevation. **Every individual session row also has a sparkle Analyze button** for a single-activity AI breakdown (uses the activity's raw Garmin metrics when available). Selecting **All** also shows a **Breakdown by Activity Type** grid (per-type sessions, distance, time, calories, avg HR/pace; tap a card to filter). Every session remains visible in the archive.
- **AI** — its own **AI context window tabs** (`7D`, `14D`, `30D`, `60D`, `90D`, `6M`, `1Y`, `All`; default **All = your entire archive**) that control the default data window for both the **AI Recovery Brief** (the green **Evaluate** button sits in the AI Recovery Brief header, next to the model dropdown; readiness badge, summary, Observations, Recommendations, provider/model + timestamp) and the **Ask Garmin Vitals** chat panel. **You can also name a period in natural language in chat** — e.g. `in September`, `last 60 days`, `from 2026-11-01 to 2026-11-15`, `last week`, `all time` — which overrides the tabs for that turn; the assistant reply shows a small `Data: …` chip with the exact window used. The popover's **Ask AI about your data** switches to this tab and focuses the chat input.
- **Notes** — Quick Note composer (one-line input + mood/energy pills 1–5 posting to `POST /api/notes`) and your recent check-ins.

**AI sees your entire data efficiently:** both the chat and AI Recovery Brief receive a compact snapshot of the selected window: `daily_vitals` is encoded **columnar** (ordered `dates` + aligned column arrays + per-column count/avg/min/max/first/last stats, with all-null columns omitted), plus **every activity** in the window, an activity-type summary, notes in the window, all-time body composition/weigh-ins, personal records, race predictions, interval averages and archive totals. No embeddings/vector RAG are needed for this structured data; every request is built fresh from SQLite. `Analyze` buttons for charts/averages/current sections/history/activities send focused payloads from the same backend modules.

**Info icons everywhere:** every health stat (KPI cards, Averages cards, Current Values rows, Daily Vitals Detail items, chart titles, archive/record cards and the menu bar popover) has a small `ⓘ` button with a plain-language explanation of what the value means and how to read the number (e.g. Body Battery 0–100, HRV ms vs baseline, stress zones, sleep stages, ACWR, VO₂ max).

**Personal baseline outlier badges:** every latest reading shown in the **Today** KPI cards, **Current Values** tiles/header badge and menu bar popover is compared with the user's own trailing **90-day** baseline (excluding the reading day, minimum 14 readings). A value gets a small red `⚠` badge (`OutlierBadge.swift`) only when it is ≥ 2.5 robust SDs from the personal median (median + MAD, IQR/SD fallback) **and** outside the 2.5th–97.5th percentile. Hovering or clicking the badge shows **Unusually high / Unusually low**, the current value, a usual-range strip, median, sample count and window, percentile, and an informational-only footer. Intraday accumulating metrics (steps, distance, intensity minutes, calories, stress, Body Battery, hydration, floors, waking respiration/SpO₂) are not flagged on the current day — only completed days — while overnight/morning readings (sleep, HRV, resting HR, readiness) stay eligible today. Text/status fields and body-composition metrics (weight/BMI/body fat) are not included; sparse metrics simply stay silent until 14 prior readings exist. The backend lives in `app/baselines.py` and is exposed at `GET /api/baselines` (optional `?date=YYYY-MM-DD`).

The dashboard auto-refreshes every 5 minutes and whenever you press a button. The backend and app keep running in the background after the permanent install.

Want it to live in the menu bar permanently and start at every login? Skip the manual Terminal steps next time and run `macos-app/scripts/install_services.sh` — see [Permanent install](#permanent-install-menu-bar-app--auto-start-backend).

---

## Run the macOS menu bar app

Start the backend first (see above), then in a second terminal:

```bash
cd macos-app
swift run
```

- A heart icon with a compact number (Body Battery, or resting HR) appears in the menu bar.
- Click it to open the 340 pt popover: 2×2 KPI grid (Body Battery, Sleep Score, HRV, Stress) + Resting HR & Steps row, mini AI readiness strip, and buttons: **Sync**, **Evaluate**, **Open Dashboard**, and **Quit** in the footer.
- **Open Dashboard** opens the full window (min 760×540, max content width 1060) with a clean fixed header (Sync, Garmin account, Settings) and a tab bar: **Today** (KPI cards), **Current** (Current Values), **Averages** (single card with 3D…All interval tabs incl. total sleep vs target), **Trends** (Swift Charts with their own interval tabs, incl. Sleep Stages hover total sleep), **History** (History & Records + Daily Vitals Detail across the whole archive), **Activities** (activity-type tabs + breakdown + charts + AI analysis for the selected type and each individual session), **AI** (context-window tabs defaulting to All + AI Recovery Brief with its **Evaluate** button in the section header + Ask Garmin Vitals chat with natural-language date ranges) and **Notes** (quick-note composer + recent notes) — every chart, averages card, current-values section, archive panel and activity has an **Analyze** button, and every metric has an info icon.
- The gear icon opens a **Settings sheet** where you can change the backend URL (default `http://127.0.0.1:8000`), see the local archive coverage, and press **Backfill All Garmin History** to pull every available day, weigh-in, personal record, race prediction and activity. The URL is persisted in `UserDefaults`.
- **Garmin account, entirely in the UI:** the footer's **Garmin / Connect Garmin** button (and the person icon in the dashboard) opens a sign-in sheet for your Garmin email + password, followed by a verification-code step when Garmin asks for MFA. If **Sync** fails because the token expired, the sheet opens automatically and retries the sync after you sign in. No Terminal or CLI login is ever required. When no token is saved, a "Garmin not connected" banner offers **Connect**.
- **Ask Garmin Vitals chat:** a chat panel in the dashboard with streaming replies, suggested prompts (sleep, readiness, training, HRV/stress), a **model dropdown pill** (click it in the AI Recovery Brief header — next to the green **Evaluate** button — to switch models instantly) + Go-usage badge, Stop/Clear controls and inline errors. If OpenCode Go isn't connected, it shows a **Connect OpenCode Go** button that opens a sheet (API key + model picker + usage meters, plus **Open OpenCode Console** and **Disconnect**). The popover's **Ask AI about your data** button opens the dashboard, switches to the **AI** tab and focuses the chat input.
- The app auto-refreshes every **5 minutes** in the background via a `Task` timer, and refreshes when the popover opens if data is stale.
- If the backend is not running, the app shows a friendly "Backend offline" banner with a **Retry** button instead of failing silently.

### Environment & Air, activity details and best efforts

- **Environment & Air context** — Open-Meteo (free, no API key) supplies outdoor temperature, humidity, wind, rain, PM2.5 / US AQI and pollen (where available; pollen is Europe-only) joined to daily vitals, plus same-day correlations against stress, resting HR, HRV and sleep. Activity conditions use each activity's own GPS start coordinates. Location auto-detects (IP city, fallback to latest activity GPS), and can be changed to any city in **Settings / PWA Settings**.
- **Activity detail** — each session has a detail sheet with **GPS route map, laps/splits (with speed-per-lap chart), HR time-in-zones** and conditions at activity time. Laps, HR zones and GPS polyline sync once from Garmin and are stored locally (`GET /api/activities/{activity_id}`, `POST /api/activities/details/sync`).
- **Best efforts** — fastest continuous 1 km, 5 km, 10 km, half marathon and marathon computed locally from stored running laps, all-time and over the last 90 days (`GET /api/activities/best-efforts`).
- **Weather-adjusted pace** — each run/walk gets an `Adj Pace` estimate (heat-penalty based on activity conditions) with a hover detail and full conditions in the activity sheet.

### Mobile PWA (`/app/`)

The same backend serves a mobile-first, Home Screen–installable PWA at `/app/` (root `/` redirects there): **Today, Current** (with date navigator and section tabs), **Averages** (intervals + Avg Total Sleep vs target), **Trends** (SVG charts, tap sleep-stage bars for totals), **History**, **Activities** (type tabs, summary, charts, best efforts, detail sheet, per-type and per-session AI), **AI** (context-window pills defaulting to `All`, AI Recovery Brief with Evaluate/model picker, streaming chat via `/api/chat/stream` SSE, natural-language date ranges), **Notes** and **Settings** (archive/sync/backfill, Garmin token status, environment location, activity-details sync, OpenCode Go key/model/config, forget token).

- No build step; `sw.js` caches the app shell (bump the cache name when changing shell files).
- `APP_ACCESS_TOKEN` (optional) gates non-loopback `/api/*` calls; the PWA asks for it once on 401 and stores it in localStorage. Loopback (macOS app, scripts inside the server/container) bypasses it.
- Static shell always loads; unauthenticated API calls return `401 {"detail":"Access token required."}`.
- PWA source lives in `backend/app/pwa/` (`index.html`, `styles.css`, `app.js`, `js/core.js`, `js/today-current.js`, `js/averages-trends.js`, `js/history-activities.js`, `js/ai-notes-settings.js`, `js/app.js` equivalent is `app.js`, `sw.js`, `manifest.webmanifest`, `icons/`).

### Full history archive (SQLite)

Garmin Vitals keeps a permanent local archive of everything it has synced, so you can analyse long-term trends later even if Garmin Connect prunes data for your device:

- **Normal Sync** refreshes the latest 14 days and merges rows by date — it never deletes older days.
- **Backfill all history:** click the gear icon → **Backfill All Garmin History** (or run `curl -X POST "http://127.0.0.1:8000/api/sync?full=true"`). The backend searches backwards a year at a time (until two empty years are found), then pulls every available day via Garmin's range endpoints:
  - daily summaries: steps, distance, step goal, floors, calories (active/total/resting), heart rate min/max/resting, intensity minutes, stress avg/max + duration breakdown, Body Battery current/high/low/charged/drained, respiration avg/min/max, hydration
  - sleep: score, quality, need, start/end window, deep/light/REM/awake, overnight avg HR, HRV and respiration, overnight SpO₂, skin temperature, Body Battery change; plus HRV status, last-night/weekly averages, 5-min high, baseline range and feedback
  - training: Training Readiness score/level/feedback, Training Status (Productive, Maintaining, …), acute/chronic load, ACWR %, VO₂ max, fitness age
  - Health Status daily metrics (HRV/HR/respiration baselines, SpO₂, skin temp)
  - body composition/weigh-ins (weight, BMI, body fat %, etc. when recorded), personal records, race predictions and **every** activity your account has recorded
- **Where it lives:** `data/garmin_vitals.db` (git-ignored local SQLite, WAL mode, mode `0600`). Copy that file to back up your archive (stop the backend first); deleting it deletes your history. Existing rows are merged, never removed by a sync.
- **Fetching plenty from a small watch:** a range-based backfill is fast (about a dozen requests). In testing, the first run fetched **107 days, 31 activities, 3 weigh-ins and 12 personal records** in ~85 seconds — most of that time is the Garmin login/token refresh, not the data. Running Sync again later only refreshes recent days and keeps all prior history.
- **AI context:** the AI Recovery Brief and Ask Garmin Vitals chat default to the **entire local archive** (AI tab tabs can narrow to `7D`/`14D`/`30D`/`60D`/`90D`/`6M`/`1Y`); natural-language periods in chat override that for the turn. The snapshot is compact/columnar, so whole-archive requests stay efficient.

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

Launching the app manually (`open /Applications/GarminVitalsBar.app`) still works too — the backend is the same service.

---

## Connecting Garmin

This integration talks to **Garmin Connect** (the cloud), not to the watch over Bluetooth. Your watch syncs to the Garmin Connect app on your phone, Garmin Connect syncs to the cloud, and this backend pulls the cloud data with your Garmin account.

### Getting your watch's data ready (e.g. Forerunner 170)

Watches in the Forerunner line (tested with a Forerunner 170) record what this dashboard displays: **HRV Status**, **Training Readiness**, **Training Status / acute load**, **Sleep Score + sleep stages**, **Body Battery**, **Stress**, **Resting HR**, **VO₂ Max**, **Pulse Ox (SpO₂)**, **respiration**, **steps/calories** and **activities** (runs, walks, rides, strength, etc.).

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
# {
#   "synced_days": 14, "synced_activities": 5, "synced_weigh_ins": 0,
#   "synced_personal_records": 12, "synced_at": "...", "full": false,
#   "history_start": "2026-09-06", "history_end": "2026-12-21",
#   "total_days": 107, "total_activities": 31
# }
```

How sync works (`backend/app/garmin_sync.py`):

- Loads cached tokens with `Garmin().login(token_dir)` — passwords are never hardcoded or needed at runtime.
- Uses Garmin's **range endpoints**: `/v2/dailysummaries` (steps, floors, calories, heart rate, intensity minutes, stress breakdown, Body Battery, respiration, hydration), `get_sleep_daily` (sleep stages/score/need/overnight HR/HRV/respiration/SpO₂/skin temp), `get_hrv_data_range`, `get_max_metrics_range` (VO₂ max), `get_training_readiness_range`, `get_health_status_range`, `get_weekly_training_status` (status, acute/chronic load, ACWR), `get_body_composition`, `get_personal_record`, `get_race_predictions`, and `get_activities_by_date` (all pages for a full backfill). A full backfill is about a dozen requests, not one call per day per metric.
- Each range call is wrapped in its own `try/except`. If your watch or account doesn't expose a metric (e.g. SpO₂ with Pulse Ox off, VO₂ max before a run), that column stays empty/`None` for that day while everything else syncs. The UI shows "—" gracefully.
- A normal sync refreshes the last `days` window and **merges into existing rows** (non-null values overwrite, fields a failed source did not return are kept). A `full=true` backfill walks backwards a year at a time until two empty years, then backfills all available history. Nothing is deleted by syncing.
- Pauses `0.2s` between requests to avoid rate limiting. On this setup, the Garmin login/token refresh itself can take ~60–80 seconds, so a sync or backfill can take about a minute even though the data calls are quick.
- If tokens are missing/expired, `POST /api/sync` returns **`401`** with a message telling the user to reconnect; the macOS app catches this and opens the Garmin sign-in sheet automatically.

> Tip: the database starts empty and only ever contains data pulled from your Garmin account. To start fresh, stop the backend and delete `data/garmin_vitals.db*` (this deletes the local history archive; use **Backfill All Garmin History** to rebuild); tokens are separate in `.garmin_tokens/`. Back up your archive by copying `data/garmin_vitals.db` while the backend is stopped.

---

## Switching the AI provider

By default `LLM_PROVIDER=opencode-go`. Both the **AI Recovery Brief** and **Ask Garmin Vitals** chat then use the OpenCode Go key + model saved from the app's Connect sheet (or the `OPENCODE_API_KEY` / `OPENCODE_GO_MODEL` env fallback). If no key is connected, the app shows an **Add OpenCode Go key** button and no request is sent until you connect.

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

With a cloud provider selected, the compact columnar snapshot of your AI context window (entire archive by default; tabs can narrow to 7D–1Y) — daily vitals, every activity/note in the window, all-time body composition, personal records, race predictions, interval averages and archive totals — is sent to that provider when you press **Evaluate**.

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

The macOS dashboard has an **Ask Garmin Vitals** chat panel (and the popover has an **Ask AI about your data** button). Answers stream in live and are grounded in a compact snapshot of your real SQLite data: daily vitals for the AI context window (entire archive by default; `7D`–`1Y` tabs), every activity and note in that window, all-time body composition/weigh-ins, personal records, race predictions, interval averages, archive totals and your latest evaluation. The model is instructed to cite your numbers, say when data is missing, stay concise, and never diagnose medical conditions. You can also ask about a specific period in natural language and the snapshot is rebuilt for that period.

It uses **OpenCode Go's OpenAI-compatible inference API** (`https://opencode.ai/inference/go/openai/v1/chat/completions`) with your Go subscription allowance — no Ollama and no extra billing. Requests send `User-Agent: GarminVitals/1.0` and a stable `x-opencode-session` header per conversation, as Go requires.

### Connect (one time, no command line)

1. Open [opencode.ai/console](https://opencode.ai/console) → **API keys** → **Create API key**.
   - Name it e.g. `Garmin Vitals`, leave **For: Me**, permission **Models only**.
   - **Expiration:** for a personal Mac, **90 days** is a good balance; or choose **Never** / the longest your workspace allows if you'd rather not rotate it. Console API keys are not OAuth tokens, so they cannot be refreshed programmatically — if one expires or is revoked, create a new key in Console and paste it into the app's Connect sheet (it replaces the saved key and keeps your model choice).
2. In the dashboard's **Ask Garmin Vitals** panel click **Connect OpenCode Go** (or the key button in the chat header). Paste the `oc_sk_…` key, pick a model (default **DeepSeek V4.1 Flash 1214**, id `deepseek-v4.1-flash`; the list is fetched live from `GET https://opencode.ai/inference/go/v1/models`), and click **Connect**.
3. The key is validated against `GET /inference/go/v1/usage` and saved **only on this Mac** in git-ignored `data/chat_config.json` (permissions `600`). It is never returned by the API, written to logs, or committed to git. The sheet shows 5-hour / weekly / monthly Go usage meters and a **Disconnect** button.
4. Ask away. Every question rebuilds the snapshot from SQLite. The **AI context window** tabs at the top of the AI tab (`7D`, `14D`, `30D`, `60D`, `90D`, `6M`, `1Y`, `All`; default `All` = entire archive) set the default window for chat and AI Recovery Briefs. Name a period in your question (`in September`, `last 60 days`, `last week`, `from 2026-11-01 to 2026-11-15`, `all time`) to query that range for that turn; the reply shows a `Data: …` chip with the window used. **Clear** starts a new conversation (`ses_…` session id).

**Switching models:** click the model pill (e.g. **DeepSeek V4.1 Flash 1214** ▾) in the **AI Recovery Brief** header (next to the green **Evaluate** button). Pick any model from Go's live list; the selection is saved immediately to `data/chat_config.json` without re-entering your key, and applies to future chat messages **and** AI Recovery Briefs. **Refresh model list** reloads the catalog; **Load models** retries if the list didn't load the first time.

The same saved key + model also power the **AI Recovery Brief** (`POST /api/evaluate`) through the non-streaming OpenCode Go endpoint.

Environment fallback (if you prefer `.env`): `OPENCODE_API_KEY` (or `OPENCODE_GO_API_KEY`) and `OPENCODE_GO_MODEL`; `OPENCODE_GO_BASE_URL` and `CHAT_CONFIG_PATH` exist for tests/advanced setups.

### What gets sent & privacy

- Only when you send a chat message or press Evaluate/an Analyze button: the relevant message/conversation turns and a compact snapshot of your local SQLite data for the chosen window (daily vitals, activities, notes, all-time weights/records/race predictions/averages; for contextual Analyze buttons the focused chart/averages/section/activity data). Garmin credentials/tokens in `.garmin_tokens/` are never sent. The snapshot excludes raw Garmin JSON.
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
cd /path/to/garmin-vitals
opencode mcp list        # garmin-vitals should show as connected
```

The `mcp` Python package is in `backend/requirements.txt` (re-run `pip install -r backend/requirements.txt` if you set up the venv before this was added).

### Tools exposed

| Tool | What it does |
| --- | --- |
| `get_overview` | Compact snapshot: LLM provider, Garmin connection, row counts, latest vitals, latest evaluation. Start here. |
| `get_today` | Latest day's vitals + today's notes + latest evaluation (same as `GET /api/today`). |
| `get_history` (`days`, optional `fields`) | Daily vitals, ascending by date (1–3650 days; 3650 returns the entire archive). Pass `fields` to slim columns for context. |
| `get_insights` | All-time archive totals, body composition, personal records and race predictions. |
| `get_averages` | Average sleep, sleep score, HRV, resting HR, steps, readiness and more for 3D/7D/14D/30D/60D/90D/6M/1Y/All intervals. |
| `get_activities` (`limit`) | Activities with distance, pace, HR, calories, elevation (up to 500 — all stored activities). |
| `analyze_activities` (`category_key`) | AI analysis of activities for one category (`running`, `tennis`, `padel`, `strength`, `swimming`, `walking`, …) or `all` — returns summary, observations and recommendations plus local stats. |
| `analyze_insight` (`scope`, `focus`, `days`, optional `activity_id`) | Contextual AI analysis for `trend` (chart focus), `averages`, `current` (recovery/sleep/activity/cardio), `history` or a single `activity`. |
| `get_notes` (`days`) | Recent notes with mood/energy/source/text. |
| `get_latest_evaluation` / `list_evaluations` | Stored AI evaluations. |
| `add_note` (`text`, `mood`, `energy`, `source`) | Save a note for today. |
| `sync_data` (`days`, `full`) | Refresh the last `days` from Garmin Connect; `full=true` backfills the complete history archive. Returns `{ok: false, error}` if you need to reconnect in the app. |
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
| `GET /api/health` | `{ status, last_sync, llm_provider, has_garmin_tokens }`. |
| `GET /api/garmin/status` | `{ has_tokens, email, pending_login }` — non-secret account state for the sign-in sheet. |
| `POST /api/garmin/login` | Body: `{ "email": "...", "password": "..." }`. Signs in to Garmin Connect from the UI. Returns `{ "status": "ok" }` (tokens saved) or `{ "status": "mfa_required", "login_id": "...", "message": "..." }`. Errors: 400 bad credentials/code, 429 rate-limited, 502 Garmin unreachable. |
| `POST /api/garmin/login/mfa` | Body: `{ "login_id": "...", "code": "123456" }`. Completes an MFA sign-in and saves tokens. Returns `{ "status": "ok" }`; a wrong code returns 400 and keeps the pending session for retry (10-minute TTL). |
| `GET /api/today` | `{ date, vitals, notes, evaluation }` — latest `daily_vitals` row + today's notes + latest evaluation. |
| `GET /api/history?days=14` | Array of `daily_vitals` ordered ascending by date (any `days` 1–3650, or `days=0` for the entire local archive). |
| `GET /api/activities?limit=20` | Recent activities ordered descending by `start_time` (default 50, up to 2000 — `limit=500` returns all stored activities). |
| `GET /api/activities/best-efforts` | Fastest continuous 1 km, 5 km, 10 km, half marathon and marathon computed locally from stored running laps — `{ targets: [{ key, label, distance_m, all_time, recent }], recent_days: 90, running_activities, activities_with_splits }`. Requires synced activity details (`activity_details.splits_json`). |
| `POST /api/activities/details/sync` | Fetch per-activity splits/laps (`get_activity_splits`), HR time-in-zones (`get_activity_hr_in_timezones`) and GPS polyline (`get_activity_polyline`) from Garmin for activities missing them (optional `force=true`). Logs in with cached tokens like Sync; returns 401 when Garmin needs reconnecting. Also runs inside normal Sync / backfill for the synced window. |
| `GET /api/activities/{activity_id}` | Full detail for one activity: `{ activity, splits, hr_zones, track: [[lat, lon], ...], weather, details_synced_at, weather_synced_at, has_details, has_track }`. 404 if the activity is not in the local archive. |
| `GET /api/environment?days=400` | Open-Meteo environment context (free, no API key): `{ location, latest, days, correlations, pollen_available, pollen_note, activity_weather, coverage }`. Days join weather (`temp_mean_c/max/min`, `apparent_temp_mean_c`, `humidity_mean`, `precip_mm`, `wind_max_kmh`, `weather_code`), air quality (`pm25`, `pm10`, `european_aqi`, `us_aqi`), pollen (`pollen_index`, `pollen` species dict) with daily vitals (`stress_avg`, `resting_hr`, `sleep_score`, `hrv_last_night_avg`, `training_readiness`, `steps`). `correlations` are same-day Pearson r + high/low-half averages for PM2.5/AQI/temperature/pollen vs stress, resting HR, sleep score and HRV (min ~8 overlapping days). `activity_weather` lists recent activities with conditions and `heat_penalty_pct` / `adjusted_pace_sec_per_km`. |
| `POST /api/environment/sync?days=14` | Refresh Open-Meteo weather + air quality/pollen for the last `days` (or `start`/`end` YYYY-MM-DD, or the whole archive when omitted) and per-activity weather conditions. Returns `{ days_synced, first_date, last_date, activities_updated, location, pollen_available, warnings }`. Also called by normal Sync (synced window) and full backfill (whole archive). Query flags: `refresh_location=true` re-detects the automatic IP location now; `force=true` refreshes per-activity weather too. Location resolution order: `WEATHER_LAT`/`WEATHER_LON` → `WEATHER_CITY` (geocoded + cached) → user-chosen location (`source: user`) → automatic IP geolocation via ipwho.is / freeipapi.com (cached 24h, `source: ip`) → latest activity GPS start (`source: activity`). Activity weather always uses each activity's own GPS start coordinates (grouped by rounded lat/lon, home fallback). |
| `GET /api/environment/location/search?q=city` | City search for the location picker (Open-Meteo geocoding, keyless) → `{ query, results: [{ name, admin1, country, latitude, longitude, timezone, label }] }`. |
| `PUT /api/environment/location` | Body `{ "city": "Lahore" }` or `{ "latitude": 31.55, "longitude": 74.35, "name": "Lahore" }`. Stores an explicit location (`source: user`) that overrides IP auto-detection and clears existing daily environment rows. Call `POST /api/environment/sync` afterwards (the app does it automatically) to refill data for the new place. Returns `{ location }`. |
| `DELETE /api/environment/location` | Forget the stored location and auto-detect again (IP first, then activity GPS), clearing daily environment rows. Returns `{ location }`. |
| `POST /api/activities/analyze` | Body: `{ "category_key": "running" }` (or `tennis`, `padel`, `strength`, `swimming`, `walking`, `all`, …). Builds a compact payload from your local sessions of that type and asks the saved OpenCode Go model for `{ summary, observations, recommendations }`; returns `{ category_key, category_label, session_count, summary_stats, analysis, provider, model }`. Returns 400/401/402/403/429 when the OpenCode Go key is missing/limited, 404 when no sessions of that type exist. |
| `POST /api/analyze` | Body: `{ "scope": "trend"\|"averages"\|"current"\|"history"\|"activity", "focus": "...", "days": 0, "activity_id": null }`. Contextual AI analysis for a chart/trend, averages interval, current section, archive history or single activity. Trend `focus` values include `environment` (environment rows + correlations + activity weather). Returns `{ scope, focus, title, data_window, analysis: { summary, observations, recommendations }, provider, model }`. |
| `GET /api/insights` | `{ archive, body_composition, personal_records, race_predictions }`: all-time totals/coverage, weigh-ins, Garmin personal records and predicted race times. |
| `GET /api/averages` | Average sleep duration/score/stages, overnight HR/HRV, resting HR, steps, readiness and more for each rolling interval (`3D`, `7D`, `14D`, `30D`, `60D`, `90D`, `6M`, `1Y`, `All`) computed from the local archive. |
| `GET /api/baselines` | Personal 90-day baselines + robust outlier flags for the latest reading of each core metric (`metrics: { key: { value, date, label, unit, kind, digits, direction, status, is_outlier, side, median, usual_low, usual_high, percentile, robust_z, sample_count, window_start, window_end } }`). Status is `outlier`, `normal`, `insufficient` or `in_progress` (today's partial intraday metrics). Optional `?date=YYYY-MM-DD` evaluates as of an earlier day (400 for malformed dates). Computed on request from SQLite; no schema changes or external calls. |
| `POST /api/sync?days=14` | Range sync for the last `days` from Garmin Connect using cached tokens, merged into SQLite. Add `full=true` to discover and backfill the earliest available Garmin data (daily summaries, sleep, HRV, readiness, training status/load, health status, body composition, PRs, race predictions, all activities). Returns `{ synced_days, synced_activities, synced_weigh_ins, synced_personal_records, synced_at, full, history_start, history_end, total_days, total_activities }`. Returns **401** when the Garmin token is missing/expired so the app can prompt for sign-in. |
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

Interactive API docs (Swagger UI) are at `http://127.0.0.1:8000/docs`.

### curl examples

```bash
curl http://127.0.0.1:8000/api/health
curl http://127.0.0.1:8000/api/today
curl "http://127.0.0.1:8000/api/history?days=14"
curl "http://127.0.0.1:8000/api/history?days=0"      # entire local archive
curl "http://127.0.0.1:8000/api/activities?limit=500"
curl http://127.0.0.1:8000/api/insights
curl http://127.0.0.1:8000/api/averages
curl http://127.0.0.1:8000/api/baselines

# AI analysis for one activity type (uses your saved OpenCode Go key/model)
curl -X POST http://127.0.0.1:8000/api/activities/analyze \
  -H "Content-Type: application/json" -d '{"category_key":"running"}'

# Contextual AI analysis (chart/trend, averages, current values, history or single activity)
curl -X POST http://127.0.0.1:8000/api/analyze \
  -H "Content-Type: application/json" -d '{"scope":"trend","focus":"sleep_stages","days":30}'

# Sync from Garmin Connect (401 = reconnect needed; connect via the app or /api/garmin/login)
curl -X POST "http://127.0.0.1:8000/api/sync?days=14"

# Backfill every available Garmin day + all activities/records (~1 min; Garmin login is the slow part)
curl -X POST "http://127.0.0.1:8000/api/sync?full=true"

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

## Optional: iPhone Action Button voice check-in

The desktop app is the only UI, but the notes endpoint can still accept dictated check-ins from the iPhone Shortcuts app over local Wi-Fi/Tailscale.

1. **Bind the backend to your LAN/Tailscale interface.** In `.env`:

   ```dotenv
   HOST=0.0.0.0
   ```

   Restart the backend. (`CORS_ORIGINS=*` is already the default, though Shortcuts doesn't need CORS.)

2. **Find your Mac's address:**

   ```bash
   ipconfig getifaddr en0        # local Wi-Fi IP, e.g. 192.168.1.42
   tailscale ip -4               # if you use Tailscale, e.g. 100.101.102.103
   ```

   Make sure macOS Firewall allows incoming connections for Python if prompted.

3. **Create the Shortcut in the Shortcuts app.** Add a new shortcut named e.g. **Vibe Check**:
   1. Add **Dictate Text** (or **Ask for Input**) to capture what you want to say.
   2. Add **Get Contents of URL**:
      - URL: `http://<mac-ip>:8000/api/notes`
      - Method: `POST`
      - Headers: `Content-Type: application/json`
      - Request Body: `JSON`
        - `text` (Text) → the dictated text
        - `mood` (Number) → e.g. `4` (optional)
        - `energy` (Number) → e.g. `3` (optional)
        - `source` (Text) → `iphone`
   3. Assign the shortcut to the **Action Button** (Settings → Action Button → Shortcut → choose your shortcut).
   4. (Optional) Test from your Mac first:

      ```bash
      curl -X POST "http://<mac-ip>:8000/api/notes" \
        -H "Content-Type: application/json" \
        -d '{"text": "Mid-day check-in from Shortcuts", "mood": 4, "energy": 3, "source": "iphone"}'
      ```

4. Notes appear in `GET /api/today`, in the dashboard's notes area, and in the context for the next AI evaluation.

> On macOS, local network prompts may ask you to allow incoming connections for your Python/uvicorn process the first time.

---

## Configuration reference (`.env`)

| Variable | Default | Description |
| --- | --- | --- |
| `HOST` | `127.0.0.1` | Bind address. Keep `127.0.0.1` for the local desktop app; use `0.0.0.0` only if the optional iPhone Shortcut needs to reach `POST /api/notes` over Wi-Fi/Tailscale. |
| `PORT` | `8000` | Local API port. |
| `APP_ACCESS_TOKEN` | empty | Optional access token for the mobile PWA / API on a hosted server. When set, non-loopback `/api/*` calls must send `Authorization: Bearer <token>`, `X-App-Token`, or `?token=`; the PWA asks for it once and stores it. Loopback (macOS app, in-container scripts) bypasses it. |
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
| `OPENCODE_HIDDEN_MODELS` | empty | Comma-separated OpenCode Go model IDs to hide from the app's model dropdown (e.g. `gpt-5.6-luna,glm-5.3,deepseek-v4.1-flash-fast`). Backend restart required; refresh the model list in the app afterwards. |
| `CHAT_CONFIG_PATH` | `./data/chat_config.json` | Where the locally saved chat key/model live (advanced override). |
| `CORS_ORIGINS` | `*` | Comma-separated allowed origins, or `*` for any (optional; only affects browser-based API clients — the macOS app doesn't use CORS). |
| `WEATHER_LAT` / `WEATHER_LON` | empty | Optional explicit coordinates for the Open-Meteo environment location (highest priority). When empty, location is auto-detected: network IP geolocation (city-level, refreshed every 24h, stored in `app_meta.environment_location`) with the latest activity's GPS start as fallback, or a city chosen in the app's Settings (`source: user`). |
| `WEATHER_CITY` | empty | Optional city name override (e.g. `Rahim Yar Khan`) — geocoded once via Open-Meteo geocoding and cached in `app_meta.environment_city_cache`. Lower priority than `WEATHER_LAT`/`WEATHER_LON`. |
| `WEATHER_LOCATION_NAME` | empty | Optional display name for the environment location (e.g. `Rahim Yar Khan`); otherwise the IP/geocoded place name or the coordinates are shown. |

Notes:

- `.env` lives at the **repo root**, so it applies whether you start `uvicorn app.main:app` from `backend/` or from the repo root. Relative paths (`DB_PATH`, `GARMIN_TOKEN_DIR`) are resolved against the repo root.
- Real environment variables override `.env`.
- Restart `uvicorn` (or rely on `--reload` for code changes; `.env` changes need a restart) after editing values.

### SQLite schema (summary)

`backend/app/db.py` creates, in WAL mode with `sqlite3.Row`:

- `daily_vitals` (`date` PK + every stored Garmin field: resting/min/max HR; HRV status, last-night/weekly/5-min-high averages, baseline low/high, feedback; Body Battery current/high/low/charged/drained; stress avg/max + rest/low/medium/high/activity duration splits; sleep score/quality/start/end/need + duration/deep/light/REM/awake seconds + avg HR/HRV/respiration/SpO₂/skin temp/Battery change; steps + goal, distance, floors up/down, intensity moderate/vigorous/goal minutes; calories total/active/resting; hydration ml/goal; respiration avg/min/max; SpO₂; VO₂ max; fitness age; training readiness/level/feedback; training status; acute/chronic load; ACWR % and status; `raw_json` with every raw Garmin payload for the day; `synced_at`)
- `activities` (`activity_id` PK, `start_time`, `date`, `name`, `activity_type`, duration, distance, avg/max HR, calories, avg pace sec/km, elevation gain, full `raw_json`, `synced_at`)
- `body_composition` (`sample_id` PK, `calendar_date`, `measured_at`, weight kg, BMI, body fat/water %, bone/muscle mass, visceral fat, metabolic age, source, `raw_json`, `synced_at`)
- `personal_records` (`record_id` PK, Garmin `type_id`, label, value + unit, activity/date, status, `raw_json`, `synced_at`)
- `app_meta` (`key` PK, JSON `value`, `updated_at`) — race predictions, last full backfill timestamp
- `evaluations` (`id` PK, `created_at`, `range_days`, `provider`, `model`, readiness label, summary, observations/recommendations JSON, raw response)
- `notes` (`id` PK, `created_at`, `date`, `source`, mood, energy, text) — ready for the iPhone Action Button workflow

Schema upgrades are automatic: on startup `db.init_db()` creates missing tables and adds any new `daily_vitals` columns with `ALTER TABLE`, without touching existing rows.

Dates are stored as `YYYY-MM-DD`; timestamps as UTC ISO-8601 (`2026-01-31T07:15:00Z`).

---

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| macOS app says backend offline | Start the server: `cd backend && source .venv/bin/activate && uvicorn app.main:app --reload`. Confirm `curl http://127.0.0.1:8000/api/health`. In the macOS app, open the gear sheet and confirm the server URL. |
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
| HRV Status or Training Readiness is empty | Normal for the first ~3 weeks of overnight wear while Garmin builds your HRV baseline. Keep wearing the watch overnight; everything else (sleep, Body Battery, stress, resting HR, steps, activities) syncs immediately. |
| Live sync returns `synced_days: 0` | Token may be stale, or the watch hasn't uploaded. Click Sync again; if it returns 401, reconnect via the Garmin sheet (or `.venv/bin/python scripts/garmin_login.py`). Check backend logs — individual endpoints that your watch doesn't expose are skipped by design. Also confirm the watch synced to the Garmin Connect app/cloud first. |
| "Garmin not connected" banner won't go away | Click **Connect** and finish sign-in; then Sync. Confirm the backend is reachable (`curl http://127.0.0.1:8000/api/health`) and restart the menu bar app if needed: `launchctl kickstart -k gui/$(id -u)/com.garminvitals.menubar`. |
| Charts area is blank | The macOS app uses native Swift Charts and works fully offline; if a chart is empty, pick a wider interval tab in the Trends header or confirm that range has synced data. |
| Watch fields show "—" or a card is hidden | Normal when a metric is not reported for that day (or the watch lacks the sensor — e.g. Forerunner 170 has no skin-temperature sensor, so skin temperature is not shown in the dashboard). Training Readiness and VO₂ Max share a card, and VO₂ Max falls back to the most recent reading in the interval when today has none. Garmin only records VO₂ Max on days it calculates it (outdoor runs etc.). **SpO₂** only appears if Garmin reports it (Pulse Ox must be enabled on the watch; some accounts/watch combinations report no SpO₂ values). **Fitness age** only appears when Garmin reports it. Respiration comes from daily summaries/sleep. |
| Want more history / an older date is missing | Open the gear sheet → **Backfill All Garmin History** (or `curl -X POST "http://127.0.0.1:8000/api/sync?full=true"`). It fetches every day Garmin has (account history starts at the first watch day). Normal **Sync** only refreshes the latest 14 days and keeps all older rows. |
| Sync or backfill seems stuck | Garmin login/token refresh can take ~60–80 seconds on this network before any data call starts; the full backfill itself is only a dozen range calls. Leave the sheet open — the button shows **Backfilling…** and finishes with a count. If it fails, check `~/Library/Logs/GarminVitals/backend.err.log` or retry from Settings. |
| Want a clean slate | Stop the backend, delete `data/garmin_vitals.db*` (this deletes the entire local history archive — the DB stays empty until you Sync; use **Backfill All Garmin History** to rebuild from Garmin), then start it again. Delete `.garmin_tokens/` to disconnect Garmin or force the app to ask for sign-in again. |
| iPhone Shortcut can't connect | Ensure `.env` has `HOST=0.0.0.0`, restart the server, use the Mac's LAN/Tailscale IP (not `127.0.0.1`), and allow Python through the macOS firewall. |

---

## Privacy, safety & future extensions

- **Local-first:** SQLite, the local API and the macOS app all run on your Mac. The full history archive (daily metrics, raw Garmin payloads, activities, weigh-ins, personal records) stays in `data/garmin_vitals.db` on this Mac. Your Garmin data is sent to Garmin Connect only to fetch watch data, and to OpenCode Go (or another AI provider you configure) only when you run an evaluation or send a chat message; `ollama` stays fully local.
- **Secrets:** `.env`, `data/chat_config.json`, `.garmin_tokens/`, databases and build artifacts are git-ignored. Never commit them. OpenCode Go keys are stored only locally (mode `600`) and shown only as a masked hint; Garmin passwords are never stored.

### Where credentials are stored

| Credential | Where | Notes |
| --- | --- | --- |
| Garmin email + password | Not stored by the app flow. Typed in the sign-in sheet / CLI prompt. Optional `.env` fallback (`GARMIN_EMAIL`, `GARMIN_PASSWORD`) is only used by the CLI login script. | `.env` is git-ignored and not committed. In-app sign-in keeps them in memory for that request only. |
| Garmin session tokens | `.garmin_tokens/garmin_tokens.json` | Written by `garminconnect` with `0600` permissions inside a `0700` directory, git-ignored. These are refreshable session tokens; sync uses them without your password. Delete `.garmin_tokens/` to disconnect Garmin. |
| Garmin account email (form prefill) | `.garmin_tokens/email.txt` | Non-secret, `0600`, git-ignored. |
| OpenCode Go API key + selected model | `data/chat_config.json` | Written by the app's Connect sheet with `0600` permissions, git-ignored (explicit `.gitignore` rule + `data/` ignore). API responses expose only a masked hint (`oc_sk_••••abcd`), never the key. `OPENCODE_API_KEY` in `.env` is an optional git-ignored fallback. |

These are local files protected by your macOS user account's file permissions (not the macOS Keychain). Never commit `.env`, `data/`, or `.garmin_tokens/`.

**How OpenCode Go is called:** the local backend makes HTTPS requests to `https://opencode.ai/inference/go` with `Authorization: Bearer <key>`, `Content-Type: application/json`, `User-Agent: GarminVitals/1.0` and a `x-opencode-session: ses_…` header: `GET /v1/usage` (validate key + usage meters), `GET /v1/models` (model list, public), and `POST /openai/v1/chat/completions` (streaming for chat, non-streaming for the AI Recovery Brief). Keys never reach the macOS app UI or leave your Mac except in those Authorization headers to OpenCode Go.
- **Not medical advice:** the AI brief is a recovery/energy reflection, not a diagnosis. The system prompt explicitly forbids medical diagnosis.

Hooks kept clean for future phases:

- **iPhone Action Button voice check-in:** the notes table + `POST /api/notes` are already shaped for a Shortcut that dictates text and posts JSON.
- **Live BLE heart rate:** a Python `bleak` worker or Swift `CoreBluetooth` listener reading Garmin "Broadcast Heart Rate" could publish into the same API/model.
- **Bio-aware focus automation:** later, trigger macOS Focus modes or subtle break nudges from stress/HR spikes in the menu bar app.
- **MCP server (implemented):** the SQLite vitals DB is exposed to OpenCode via `backend/app/mcp_server.py` — see [Use it from OpenCode (MCP)](#use-it-from-opencode-mcp--no-ollama-needed).

---

## Development notes

- Always run the API from `backend/` (`cd backend && uvicorn app.main:app --reload`) or via the installed LaunchAgent; relative paths in `.env` still resolve against the repo root, but the documented commands assume `backend/`.
- Quick endpoint smoke test while the server runs:

  ```bash
  for path in /api/health /api/today "/api/history?days=14" "/api/history?days=0" "/api/activities?limit=500" /api/insights /api/averages /api/baselines /api/evaluations/latest "/api/notes?days=7"; do
    echo "== $path"; curl -s "http://127.0.0.1:8000$path" | head -c 300; echo
  done
  curl -s -X POST "http://127.0.0.1:8000/api/sync?days=14"; echo
  # Full history backfill (about a minute; most of it is Garmin login)
  curl -s -X POST "http://127.0.0.1:8000/api/sync?full=true"; echo
  curl -s -X POST http://127.0.0.1:8000/api/evaluate -H "Content-Type: application/json" -d '{"days": 7}'; echo
  curl -s -X POST http://127.0.0.1:8000/api/notes -H "Content-Type: application/json" -d '{"text": "Smoke test note", "mood": 4, "energy": 3, "source": "cli"}'; echo
  ```

---

## Additional notes & limitations (moved from README)

- **Where data lives:** `data/garmin_vitals.db` (git-ignored local SQLite, WAL mode). Copy it to back up while the backend is stopped, or run `backend/scripts/backup_db.py` / `deploy/backup.sh` for an online backup into `data/backups/`. Deleting the database deletes your archive; deleting `.garmin_tokens/` disconnects Garmin.
- **Watch sensor limits:** metrics your watch/account doesn't report simply show `—`. For example, a Forerunner 170 has no skin-temperature sensor and the dashboard does not show skin temperature; SpO₂ appears only when Pulse Ox is enabled and Garmin records it. Garmin needs about three weeks of consistent overnight wear before HRV Status and Training Readiness produce full scores.
- **Uninstall (macOS services):** `macos-app/scripts/uninstall_services.sh --remove-app` (add `--remove-logs` to remove logs too).
- **Environment data:** Open-Meteo is free and needs no API key. Pollen data covers Europe only; air quality and weather availability vary by location.
- **Screenshots use real data:** the images in `docs/screenshots/` and referenced by the README show the author's own Garmin metrics.
- **Privacy & safety:** see the Privacy section above. In short: data stays in local SQLite (or your own VM); Garmin passwords are never stored; tokens/keys are `0600` and git-ignored; AI requests send only the compact snapshot when you trigger Evaluate / Analyze / chat (Ollama stays local); the app is informational only, not medical advice.

## Pre-push checks & CI

Run the same checks CI runs before pushing:

```bash
backend/.venv/bin/python -m py_compile backend/app/*.py backend/scripts/*.py
for f in backend/app/pwa/js/*.js backend/app/pwa/app.js backend/app/pwa/sw.js; do
  node --check "$f"
done
```

GitHub Actions (`.github/workflows/ci.yml`) runs the Python compile and PWA JS syntax checks on Ubuntu and `swift build` in `macos-app/` on macOS. Pushing changes to `.github/workflows/` requires a `gh` token with the `workflow` scope: `gh auth refresh -h github.com -s workflow`.
