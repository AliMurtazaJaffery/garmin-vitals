# Garmin Vitals — Developer & Agent Guide

> The concise user-facing README with screenshots lives in [README.md](README.md). This file keeps the detailed technical reference: architecture, data schema, APIs, MCP tools, operations, troubleshooting and agent notes.

## Agent quick reference

- **Purpose:** single-server health dashboard + AI analyst for Garmin data — one always-on FastAPI + SQLite server holds the complete archive and serves the online macOS menu bar app, the installable iPhone PWA, and remote MCP for OpenCode.
- **Canonical server:** Oracle Cloud Always Free ARM VM running `deploy/docker-compose.yml` (single container, SQLite bind-mounted on the VM). Published only on `127.0.0.1:8000` and reached privately over Tailscale Serve HTTPS. There is no local Mac backend in production.
- **Stack:** `backend/` Python 3.10+ (3.13 in Docker) + FastAPI + SQLite + `garminconnect` + OpenCode Go (optional Ollama / Gemini / OpenAI / Anthropic for the AI Recovery Brief); `macos-app/` SwiftUI menu bar app + Swift Charts dashboard as an online-only thin client; mobile PWA served by the same server at `/app/`; MCP Streamable HTTP mounted at `/mcp`.
- **Server deployment:** `deploy/` holds `Dockerfile`, `docker-compose.yml`, `sync.sh`, `backup.sh`, systemd units/timers and `deploy/SETUP_GUIDE.md`. On the VM: `docker compose -f deploy/docker-compose.yml up -d --build`; sync every 30 min and nightly same-disk SQLite backup via systemd timers.
- **Run backend locally (development only):** `cd backend && .venv/bin/uvicorn app.main:app --reload`; optional local-dev LaunchAgent via `macos-app/scripts/install_services.sh --with-local-backend`.
- **macOS app thin client:** `./macos-app/scripts/install_services.sh --server-url https://<vm>.<tailnet>.ts.net` builds/installs `/Applications/GarminVitalsBar.app`, saves the URL, installs only `com.garminvitals.menubar`, and retires any old `com.garminvitals.backend` LaunchAgent.
- **MCP:** `backend/app/mcp_server.py` is mounted by `main.py` at `/mcp`; repo-root `opencode.json` connects OpenCode remotely to `{env:GARMIN_VITALS_URL}/mcp`.
- **Backend helpers:** `backend/scripts/garmin_login.py` (interactive CLI login/MFA), `sync_job.py` (scheduled non-interactive sync), `backup_db.py` (online SQLite backup into `data/backups/`).
- **Private server files (git-ignored — never print keys or commit these):** `data/garmin_vitals.db` (SQLite archive), `.garmin_tokens/` (0600 tokens in 0700 dir), `data/chat_config.json` (0600 OpenCode Go key + selected model), `.env` (0600 config), `data/backups/`.
- **Data / AI design:** no vector RAG — deterministic SQLite queries build compact columnar snapshots (`daily_vitals.dates` + aligned `columns` + `stats`), every activity/note in the window, all-time weights, PRs, race predictions, averages and archive totals. AI defaults to the entire archive; natural-language date phrases override per chat turn; contextual **Analyze** buttons call `POST /api/analyze`.
- **Auth / access:** Tailscale tailnet membership is the only access boundary. Do **not** add or recommend an API token gate or token UI; `APP_ACCESS_TOKEN` middleware code exists only as dormant legacy and is not configured or documented for use.
- **Safety:** informational only — never diagnose or give medical advice. Never test Garmin login with fake credentials; use cached tokens or the user's real account. Never commit `.env`, databases, tokens, `data/`, or screenshots containing secrets.
- **Screenshots:** user-facing screenshots live in `docs/screenshots/` (six desktop macOS captures + `mobile-pwa.jpg`, used by the README). The current images use the author's own Garmin data; replace with anonymized/demo captures if desired.

---

## Architecture & deployment

```mermaid
flowchart LR
    Mac["macOS menu bar app<br/>SwiftUI + Swift Charts<br/>(online thin client)"] -->|"HTTPS · Tailscale Serve"| Container
    Phone["iPhone PWA<br/>Home Screen"] -->|"HTTPS · Tailscale Serve"| Container
    Agent["OpenCode MCP<br/>(remote /mcp)"] -->|"HTTPS · Tailscale Serve"| Container

    subgraph VM["Always-on VM (Oracle Free ARM) — Docker Compose"]
        Container["garmin-vitals container<br/>FastAPI + PWA /app/ + MCP /mcp"]
        Container <-->|"bind-mounted data/<br/>+ .garmin_tokens/"| DB[("Single SQLite archive<br/>data/garmin_vitals.db")]
        Timer["systemd timers<br/>sync every 30 min · backup daily"] -.->|"docker compose exec"| Container
    end

    Container <-->|"Garmin Connect · Open-Meteo"| Net["External APIs"]
    Container -.->|"Evaluate · Analyze · Chat"| LLM["OpenCode Go<br/>or Ollama / Gemini / OpenAI / Anthropic"]
```

- **Single canonical server:** `deploy/Dockerfile` packages the `backend/` code into a `python:3.13-slim` image and runs `uvicorn app.main:app --host 0.0.0.0 --port 8000` inside the container. `deploy/docker-compose.yml` builds from the repo root, reads `.env`, runs as uid/gid 1000 (`GV_UID`/`GV_GID` override), publishes only `127.0.0.1:8000:8000`, bind-mounts `../data` and `../.garmin_tokens`, adds a `/api/health` healthcheck and `restart: unless-stopped`.
- **Private HTTPS:** Tailscale Serve on the VM terminates HTTPS with a trusted `.ts.net` certificate and proxies to loopback `127.0.0.1:8000`. No public port; tailnet membership is the access boundary. There is no separate API token UI/configuration.
- **Automation on the VM:** `deploy/sync.sh` and `deploy/backup.sh` run `docker compose exec -T garmin-vitals python scripts/sync_job.py` / `backup_db.py`, driven by `deploy/systemd/garmin-vitals-sync.timer` (every 30 min) and `garmin-vitals-backup.timer` (daily 03:30, same-disk backups in `data/backups/`).
- **macOS app:** thin client; stores only the server URL (`UserDefaults` key `garminVitalsBaseURL`, or `GARMIN_VITALS_URL` env fallback). Default is unconfigured until a URL is entered in Settings (or passed to `install_services.sh --server-url`). `install_services.sh` installs only the menu bar LaunchAgent by default and retires any old local backend LaunchAgent.
- **Mobile PWA:** served statically by the same container at `/app/` (root `/` redirects there). No build step; `sw.js` caches the app shell (bump cache name when shell files change). Data always comes live from the server.
- **MCP:** `backend/app/mcp_server.py` defines an `MCPServer`; `main.py` mounts its Streamable HTTP session manager at `/mcp` and runs its lifespan alongside FastAPI. `opencode.json` points OpenCode remotely at `{env:GARMIN_VITALS_URL}/mcp` with `oauth: false`.
- **Local development mode:** Docker is not needed to develop the backend (`python3 -m venv backend/.venv` + `uvicorn app.main:app --reload`), and `install_services.sh --with-local-backend` can optionally install a local `com.garminvitals.backend` LaunchAgent for development. This is not the production path.
- **Fresh archive on VM:** the canonical server starts with an empty database; sign in to Garmin on the VM and run a full backfill (`./deploy/sync.sh 0 --full`). Old local Mac notes/evaluations/databases/tokens are not migrated.

---

## Repository structure

```text
garmin-vitals/
├── README.md
├── opencode.json            # Remote OpenCode MCP config: {env:GARMIN_VITALS_URL}/mcp
├── AGENTS.md
├── .env.example
├── .gitignore
├── backend/
│   ├── requirements.txt
│   ├── app/
│   │   ├── __init__.py
│   │   ├── main.py          # FastAPI JSON API + PWA /app/ + MCP /mcp
│   │   ├── config.py        # Settings from repo-root .env
│   │   ├── db.py            # SQLite schema & CRUD helpers
│   │   ├── garmin_sync.py   # garminconnect token cache + range-based full-history sync
│   │   ├── garmin_auth.py   # UI sign-in / MFA flow (tokens saved to .garmin_tokens)
│   │   ├── evaluator.py     # AI Recovery Brief evaluator (OpenCode Go default; Ollama / Gemini / OpenAI / Anthropic)
│   │   ├── activity_analysis.py # Activity category grouping, stats + AI activity coaching
│   │   ├── activity_details.py  # Splits/laps, HR zones, GPS track, best efforts
│   │   ├── baselines.py     # Personal trailing-90-day baselines + robust outlier flags
│   │   ├── environment.py   # Open-Meteo weather/air/pollen context + correlations
│   │   ├── insight_analysis.py # Contextual AI analysis for charts, averages, current values, history & activities
│   │   ├── chat.py          # OpenCode Go streaming chat (key storage, models, grounded snapshot)
│   │   ├── mcp_server.py    # MCP server (stdio standalone; Streamable HTTP at /mcp via main.py)
│   │   └── pwa/             # Mobile PWA shell + JS served at /app/ (index.html, styles.css, app.js, sw.js, manifest, js/*)
│   └── scripts/
│       ├── garmin_login.py  # Optional CLI login (the app has a built-in sign-in sheet)
│       ├── sync_job.py      # Non-interactive scheduled sync (systemd timer / cron)
│       └── backup_db.py     # Online SQLite backup into data/backups/
├── deploy/
│   ├── SETUP_GUIDE.md       # Single-server VM + Tailscale + macOS app + PWA + MCP guide
│   ├── Dockerfile           # python:3.13-slim image for the backend + PWA + MCP
│   ├── docker-compose.yml   # Single service publishing 127.0.0.1:8000 only
│   ├── sync.sh / backup.sh  # Host wrappers used by systemd timers
│   └── systemd/             # garmin-vitals-sync/backup .service + .timer units
└── macos-app/
    ├── Package.swift        # Swift Package Manager executable (macOS 14+)
    ├── scripts/
    │   ├── build_app.sh              # release build → GarminVitalsBar.app (icon + ad-hoc sign)
    │   ├── make_icon.swift           # draws the 1024px app icon with AppKit
    │   ├── install_services.sh       # install /Applications app + menu bar LaunchAgent (thin client)
    │   └── uninstall_services.sh     # stop & remove LaunchAgents / app
    └── Sources/
        └── GarminVitalsBar/
            ├── GarminVitalsBarApp.swift  # @main + MenuBarExtra + Dashboard Window
            ├── Models.swift              # Codable structs matching server API
            ├── APIClient.swift           # Async URLSession client + AppStore
            ├── MenuBarView.swift         # Compact popover with today's vitals, actions, Settings
            ├── GarminLoginView.swift     # In-app Garmin sign-in / MFA sheet + connect banner
            ├── ChatView.swift            # Ask Garmin Vitals chat panel + Connect OpenCode Go sheet
            ├── DashboardView.swift       # Expanded window with KPIs, charts, activities, AI brief, chat
            ├── HistoryCharts.swift       # Extra Swift Charts (steps, readiness, training load, weight)
            ├── HistoryRecordsView.swift  # History & Records — archive totals, PRs, race predictions, weight
            ├── AveragesView.swift        # Averages card with 3D…All interval tabs + total sleep vs target
            ├── CurrentValuesView.swift   # Current Values — complete latest snapshot per health stat
            ├── ActivitiesView.swift      # Activity Analysis — type tabs, breakdown, charts, AI coaching
            ├── ActivityDetailView.swift  # Route map, splits, HR zones, weather conditions
            ├── AIAnalysisSheet.swift     # Reusable "Analyze with AI" result sheet
            ├── RangeTabs.swift           # Stock/crypto-style interval tabs per section
            ├── MetricInfo.swift          # Metric explanations + reusable info-icon popover
            ├── OutlierBadge.swift        # Red baseline-outlier badge + hover baseline popover
            └── DetailedVitalsView.swift  # Daily Vitals Detail — every stored field for any day
```

At runtime the server creates (all git-ignored):

- `data/garmin_vitals.db` — SQLite history archive (WAL mode); every synced day, body composition, personal records, race predictions, notes, evaluations and activities
- `data/chat_config.json` — saved OpenCode Go API key + model (mode `600`)
- `data/backups/` — nightly online SQLite backups (keeps 14)
- `.garmin_tokens/` — cached Garmin OAuth/session tokens (mode `0700` dir, `0600` files)

On the Mac, `macos-app/build/` holds the local release `.app` bundle produced by `build_app.sh` (installed copy at `/Applications/GarminVitalsBar.app`).

---

## Requirements

- **Server VM:** Oracle Cloud Always Free ARM VM (or any small always-on Linux box) with Docker + Docker Compose plugin, systemd, Tailscale.
- **Clients:** macOS 14+ (Swift 5.9+ toolchain; see [Swift build note](#swift-build-note)), iPhone with Tailscale app and Safari, optional OpenCode for MCP.
- **Development:** Python 3.10+ (3.13 tested), Node.js optional for `node --check` checks.
- **AI:** OpenCode Go subscription + Console API key (`oc_sk_…`, Models only) for AI Recovery Brief and chat (default). Optional Ollama / Gemini / OpenAI / Anthropic via `LLM_PROVIDER` for the AI Recovery Brief only.
- **Garmin Connect account** + watch syncing to Garmin Connect cloud.

---

## Quick start (production single-server)

1. **Deploy the VM** by following **[deploy/SETUP_GUIDE.md](deploy/SETUP_GUIDE.md)**. Summary:
   ```bash
   # On the VM (Ubuntu, /opt/garmin-vitals)
   cp .env.example .env && chmod 600 .env   # HOST=127.0.0.1, PORT=8000, LLM_PROVIDER=opencode-go
   mkdir -p data .garmin_tokens && chmod 700 .garmin_tokens
   docker compose -f deploy/docker-compose.yml up -d --build
   docker compose -f deploy/docker-compose.yml exec garmin-vitals python scripts/garmin_login.py
   ./deploy/sync.sh 0 --full
   ```
2. **Tailscale Serve** on the VM gives a private HTTPS URL: `sudo tailscale serve --bg 8000` → `https://garmin-vitals.<tailnet>.ts.net`.
3. **Install systemd timers** for 30-min sync + nightly backup (`deploy/systemd/`).
4. **Install the macOS menu bar app** as a thin client:
   ```bash
   ./macos-app/scripts/install_services.sh \
     --server-url https://garmin-vitals.<your-tailnet>.ts.net
   ```
   The app opens with a `LIVE` pill and VM data. Connect OpenCode Go in the app or PWA (saved on the VM).
5. **iPhone PWA:** open `https://garmin-vitals.<your-tailnet>.ts.net/app/` with Tailscale on; add to Home Screen.
6. **OpenCode MCP:** export `GARMIN_VITALS_URL=https://garmin-vitals.<your-tailnet>.ts.net` in the environment that launches OpenCode, then `opencode mcp list` from this repo.

---

## Server & deployment details

- **Start/rebuild on VM:** `docker compose -f deploy/docker-compose.yml up -d --build`; logs `docker compose -f deploy/docker-compose.yml logs -f --tail 100 garmin-vitals`.
- **Restart:** `docker compose -f deploy/docker-compose.yml restart garmin-vitals`.
- **Local backend dev:** `cd backend && uvicorn app.main:app --reload` (venv: `python3 -m venv backend/.venv && backend/.venv/bin/pip install -r backend/requirements.txt`). `.env` lives at repo root and relative paths resolve against repo root.
- **Healthcheck:** `curl -s http://127.0.0.1:8000/api/health` on the VM, or the `.ts.net` URL from a tailnet device.
- **PWA cache:** bump `CACHE` in `backend/app/pwa/sw.js` when changing shell files.

### macOS app install & operations

```bash
# build + install thin client and save server URL (retires old local backend agent)
./macos-app/scripts/install_services.sh --server-url https://garmin-vitals.<your-tailnet>.ts.net

# rebuild / reinstall without changing URL
./macos-app/scripts/build_app.sh --install
launchctl kickstart -k gui/$(id -u)/com.garminvitals.menubar

# status / logs
launchctl print gui/$(id -u)/com.garminvitals.menubar | grep -E "state|pid|runs"
tail -f ~/Library/Logs/GarminVitals/menubar.err.log

# uninstall
./macos-app/scripts/uninstall_services.sh [--remove-app] [--remove-logs]
```

- `install_services.sh` flags: `--server-url <url>`, `--no-build`, `--with-local-backend` (local development only).
- Default app state has no server URL; it shows a **Connect to your server** card and opens Settings on first launch. Enter `https://<vm>.<tailnet>.ts.net` (or `http://127.0.0.1:8000` for local dev) in gear → Server Settings.
- The app stores the URL in `UserDefaults` and refreshes every 5 minutes; if the server is unreachable it shows a "Server offline" banner with Retry.

### Garmin sign-in & fresh full backfill

- **In-app/PWA path:** **Connect Garmin** opens an email/password sheet; MFA switches to a verification-code step. The password is sent only to the VM server for that request and never stored. Tokens persist in `.garmin_tokens/` on the VM.
- **CLI on VM:** `docker compose -f deploy/docker-compose.yml exec garmin-vitals python scripts/garmin_login.py` (prompts for MFA if needed). Optional `.env` fallback `GARMIN_EMAIL`/`GARMIN_PASSWORD` is used only by the CLI script.
- **Full backfill:** `./deploy/sync.sh 0 --full` or **Backfill All Garmin History** in Settings (or `POST /api/sync?full=true`). A full backfill searches backwards a year at a time until two empty years, then pulls every available day and all activities/records. Fresh VM archive means old local Mac notes/evaluations are not carried over.
- **Normal sync:** refreshes the latest 14 days and merges rows by date; never deletes older days.

### Garmin sync internals (`backend/app/garmin_sync.py`)

- Loads cached tokens with `Garmin().login(token_dir)` — passwords are never needed at runtime.
- Uses Garmin's range endpoints: `/v2/dailysummaries` (steps, floors, calories, heart rate, intensity minutes, stress breakdown, Body Battery, respiration, hydration), `get_sleep_daily` (sleep stages/score/need/overnight HR/HRV/respiration/SpO₂/skin temp), `get_hrv_data_range`, `get_max_metrics_range` (VO₂ max), `get_training_readiness_range`, `get_health_status_range`, `get_weekly_training_status` (status, acute/chronic load, ACWR), `get_body_composition`, `get_personal_record`, `get_race_predictions`, and `get_activities_by_date` (all pages for a full backfill). A full backfill is about a dozen requests, not one call per day per metric.
- Each range call is wrapped in its own `try/except`. Missing metrics (e.g. SpO₂ without Pulse Ox, VO₂ max before a run) stay empty/`None` for that day while everything else syncs. UI shows `—` gracefully.
- Existing rows are merged (non-null overwrite; fields a failed source did not return are kept). Syncing never deletes history.
- Pauses `0.2s` between requests to avoid rate limiting. Garmin login/token refresh can take ~60–80 seconds, so a sync/backfill can take about a minute even though data calls are quick.
- Missing/expired tokens make `POST /api/sync` return **401**; the macOS app opens the Garmin sign-in sheet automatically.

### Full history archive (SQLite)

- **Daily summaries:** steps, distance, step goal, floors, calories (active/total/resting), heart rate min/max/resting, intensity minutes, stress avg/max + duration breakdown, Body Battery current/high/low/charged/drained, respiration avg/min/max, hydration.
- **Sleep:** score, quality, need, start/end window, deep/light/REM/awake, overnight avg HR, HRV and respiration, overnight SpO₂, skin temperature, Body Battery change; plus HRV status, last-night/weekly averages, 5-min high, baseline range and feedback.
- **Training:** Training Readiness score/level/feedback, Training Status, acute/chronic load, ACWR %, VO₂ max, fitness age.
- **Health Status daily metrics** (HRV/HR/respiration baselines, SpO₂, skin temp).
- **Body composition/weigh-ins** (weight, BMI, body fat %, etc. when recorded), personal records, race predictions and **every** activity your account has recorded.
- **Where it lives:** `data/garmin_vitals.db` on the VM (git-ignored, WAL mode, mode `0600`). Delete `data/garmin_vitals.db*` to start fresh; delete `.garmin_tokens/` to disconnect Garmin. Backups: `./deploy/backup.sh` → `data/backups/` (same disk, keeps 14); restore by stopping the container, replacing the DB, removing `-wal`/`-shm`, then starting.
- **AI context:** AI Recovery Brief and chat default to the entire archive; AI tab tabs can narrow (`7D`–`1Y`), and natural-language periods in chat override the window for that turn. Snapshot is compact/columnar, so whole-archive requests stay efficient.

### Mobile PWA (`/app/`)

- Served by the same container at `/app/` (`/` redirects there): **Today, Current** (date navigator + section tabs), **Averages** (intervals + Avg Total Sleep vs target), **Trends** (SVG charts, tap sleep-stage bars for totals), **History**, **Activities** (type tabs, summary, charts, best efforts, detail sheet, per-type/session AI), **AI** (context-window pills defaulting to `All`, AI Recovery Brief with Evaluate/model picker, streaming chat via `/api/chat/stream` SSE, natural-language date ranges), **Notes**, **Settings** (archive/sync/backfill, Garmin status, environment location, activity-details sync, OpenCode Go key/model/config).
- No build step; `sw.js` caches the app shell (bump cache name when shell files change).
- PWA source: `backend/app/pwa/` (`index.html`, `styles.css`, `app.js`, `js/core.js`, `js/today-current.js`, `js/averages-trends.js`, `js/history-activities.js`, `js/ai-notes-settings.js`, `sw.js`, `manifest.webmanifest`, `icons/`).
- No API token gate: Tailscale is the access boundary.

---

## macOS dashboard behavior

- **Popover (340 pt):** 2×2 KPI grid (Body Battery, Sleep Score, HRV, Stress) + Resting HR & Steps, mini AI readiness strip, and **Sync**, **Evaluate**, **Open Dashboard**, **Quit**. First launch opens Settings to connect a server.
- **Dashboard header:** `LIVE`/`SETUP` status pill, last-synced time, latest data date, **Sync**, Garmin account button, Settings.
- **Tabs** (each section has its own stock/crypto-style interval tabs, no global picker):
  - **Today** — Today at a Glance KPI cards: Body Battery, Sleep Score (+ stage bar and durations), HRV (+ status/nightly/weekly), Resting HR (+ 7-day delta), Stress, Steps (+ distance), Training Readiness / VO₂ Max fallback, Calories, SpO₂, Respiration; plus Environment & Air card.
  - **Current** — Current Values: vertically stacked icon-accented section cards: **Recovery & Training** (Body Battery high/low + bar, resting HR range, HRV last night/status/weekly + baseline, stress avg/max, training readiness, acute/chronic load, ACWR), **Sleep** (score, stage distribution, duration vs target, quality, window, need, stages, overnight HR/HRV/respiration/SpO₂), **Activity & Energy** (steps vs goal, distance, intensity minutes, active/total/resting calories, hydration, floors, Body Battery high/low), **Cardio, Oxygen & Body** (VO₂ max, SpO₂, respiration avg/range, weight/BMI, fitness age). Every tile has an info icon; each section header has **Analyze**.
  - **Averages** — single card with interval tabs (`3D`, `7D`, `14D`, `30D`, `60D`, `90D`, `6M`, `1Y`, `All`): average sleep per night, sleep score/need, avg total sleep per day (overnight + naps) with target progress and accumulated total vs target, stage averages, plus grid of other averages. Header **Analyze** sends interval averages + nightly data.
  - **Trends** — native Swift Charts with interval tabs (default 30D): HRV & Resting HR, Body Battery & Stress, stacked Sleep Stages (hover bar for total sleep and exact stages), daily Steps, Sleep Score & Training Readiness, Training Load (acute vs chronic), Weight. Every chart card has an **Analyze** button.
  - **History** — **History & Records** (archive totals, Garmin Personal Records, Race Predictions, Body & Weight history; header **Analyze Archive**) and **Daily Vitals Detail** (pick any day from the archive to see every stored field; missing values show `—`).
  - **Activities** — Activity Analysis: type tabs (`All`, `Running`, `Tennis`, `Padel`, `Strength`, `Swimming`, `Walking`, …), selected-type summary card, duration/avg-HR charts (2+ sessions), summary **Analyze with AI**, filtered session list with per-session sparkle Analyze, and **Breakdown by Activity Type** on All. Every session remains in the archive.
  - **AI** — AI context-window tabs (`7D`, `14D`, `30D`, `60D`, `90D`, `6M`, `1Y`, `All`; default entire archive) controlling the AI Recovery Brief (Evaluate button + model dropdown in the section header; readiness badge, summary, Observations, Recommendations, provider/model/timestamp) and chat. Natural-language date ranges in chat override the tabs for that turn and show a `Data: …` chip. Chat streams, has suggested prompts, model pill, usage badge, Stop/Clear, inline errors.
  - **Notes** — quick note composer (text + mood/energy 1–5 posting to `POST /api/notes`) and recent check-ins.

**AI snapshot design:** columnar `daily_vitals` (`dates` + aligned `columns` + `stats`, all-null columns omitted), every activity/note in the window, activity-type summary, all-time body composition/weigh-ins, personal records, race predictions, interval averages, archive totals. Contextual Analyze sends focused chart/interval/section/history/activity payloads built by the same backend modules. No embeddings/vector RAG.

**Info icons:** every health stat has a `ⓘ` popover explaining the metric and how to read it.

**Personal baseline outlier badges:** latest readings in Today KPI cards, Current Values tiles/header, and popover are compared with the user's trailing **90-day** baseline (excluding reading day, min 14 readings). Flagged `⚠` only when ≥ 2.5 robust SDs from personal median (median + MAD, IQR/SD fallback) **and** outside the 2.5th–97.5th percentile. Intraday accumulating metrics aren't flagged today; overnight/morning readings can be. Body-composition/text metrics excluded. Backend: `app/baselines.py`, `GET /api/baselines` (optional `?date=YYYY-MM-DD`).

**Environment & Air, activity details and best efforts:**
- Open-Meteo (free, no API key) supplies temperature, humidity, wind, rain, PM2.5 / US AQI and pollen (Europe-only where available), joined to daily vitals and same-day correlations vs stress, resting HR, HRV, sleep. Activity weather uses each activity's GPS start coordinates. Location auto-detects (IP city, fallback latest activity GPS) or can be set to any city in Settings; stored on the server.
- Activity detail sheet: **GPS route map, laps/splits (speed-per-lap chart), HR time-in-zones**, conditions at activity time. Laps, HR zones and GPS polyline sync from Garmin and are stored on the server (`GET /api/activities/{activity_id}`, `POST /api/activities/details/sync`).
- Best efforts: fastest continuous 1 km, 5 km, 10 km, half marathon and marathon computed on the server from stored running laps, all-time and last 90 days (`GET /api/activities/best-efforts`).
- Weather-adjusted pace: `Adj Pace` estimate (heat-penalty based on activity conditions) with hover detail and full conditions in the activity sheet.

---

## Switching the AI provider

By default `LLM_PROVIDER=opencode-go`. The AI Recovery Brief and chat use the OpenCode Go key + model saved in the app's Connect sheet on the VM (`data/chat_config.json`, or `OPENCODE_API_KEY` / `OPENCODE_GO_MODEL` env fallback). If no key is connected, the app/PWA shows **Connect OpenCode Go** and sends no AI request.

Other providers can power only the **AI Recovery Brief** (chat always uses OpenCode Go) by setting `LLM_PROVIDER` in `.env` and restarting the server container. All providers use plain `httpx`.

| `LLM_PROVIDER` | Required configuration | Notes |
| --- | --- | --- |
| `opencode-go` (default) | OpenCode Go key + model (Connect sheet → `data/chat_config.json`) | OpenAI-compatible `https://opencode.ai/inference/go`; same key/model powers chat and AI briefs; draws from Go allowance. |
| `ollama` | `OLLAMA_BASE_URL`, `OLLAMA_MODEL` | Private/local if Ollama is reachable from the server. `POST {OLLAMA_BASE_URL}/api/chat` with `format: "json"`. |
| `gemini` | `GEMINI_API_KEY`, `GEMINI_MODEL` | Gemini REST `generateContent` with `responseMimeType: application/json`. |
| `openai` | `OPENAI_API_KEY`, `OPENAI_MODEL` | `POST https://api.openai.com/v1/chat/completions` with `response_format: {"type":"json_object"}`. |
| `anthropic` | `ANTHROPIC_API_KEY`, `ANTHROPIC_MODEL` | `POST https://api.anthropic.com/v1/messages` (JSON-only system prompt). |

### Evaluation behavior

`evaluate_vitals(days)` sends a strict system prompt: grounded, non-medical recovery & energy assistant, reference only numbers in the payload, never diagnose, return strict JSON:

```json
{
  "readiness_label": "Push | Steady | Recover",
  "summary": "2-3 sentence overview grounded in the user's actual numbers.",
  "observations": ["Short trend bullet 1", "Short trend bullet 2", "Short trend bullet 3"],
  "recommendations": ["Actionable suggestion for focus/work", "Actionable suggestion for training/recovery"]
}
```

- Markdown fences around JSON are stripped automatically; invalid JSON falls back by placing raw text into `summary`.
- Provider unreachable/misconfigured returns API `502` with a helpful `detail`; UI shows toast/banner.
- Results are saved in `evaluations`; `GET /api/evaluations/latest` and `GET /api/today` return the newest.

---

## Ask AI chat (OpenCode Go)

Streaming chat in the mac app and PWA; grounded in a compact snapshot rebuilt from the server's SQLite archive for the chosen window: daily vitals, every activity/note in the window, all-time body composition/weigh-ins, personal records, race predictions, interval averages, archive totals and latest evaluation. The model is instructed to cite numbers, say when data is missing, stay concise, and never diagnose.

Uses **OpenCode Go's OpenAI-compatible inference API** (`https://opencode.ai/inference/go/openai/v1/chat/completions`) with your Go allowance. Requests send `User-Agent: GarminVitals/1.0` and a stable `x-opencode-session` header per conversation.

### Connect (one time)

1. Open <https://opencode.ai/console> → **API keys** → **Create API key**. Name it e.g. `Garmin Vitals`, **For: Me**, permission **Models only**. Pick expiry/rotation policy; Console keys can't be auto-refreshed, so create a new key and paste it if one expires/revokes.
2. In the dashboard/PWA click **Connect OpenCode Go**. Paste the `oc_sk_…` key, pick a model (default **DeepSeek V4.1 Flash 1214**, id `deepseek-v4.1-flash`; live list from `GET https://opencode.ai/inference/go/v1/models`), and **Connect**.
3. The key is validated against `GET /inference/go/v1/usage` and saved **only on the VM** in git-ignored `data/chat_config.json` (`600`). It is never returned by the API, written to logs, or committed. The sheet shows 5-hour / weekly / monthly Go usage meters and **Disconnect**.
4. Every question rebuilds the snapshot from the VM's SQLite archive. **AI context window** tabs (`7D`…`All`, default `All`) set the default window; natural-language periods (`in September`, `last 60 days`, `last week`, `from 2026-11-01 to 2026-11-15`, `all time`) override for that turn and show a `Data: …` chip. **Clear** starts a new conversation (`ses_…`).

**Switching models:** click the model pill in the **AI Recovery Brief** header (next to **Evaluate**), pick from Go's live catalog; saved immediately to `data/chat_config.json` and applies to future chat and AI briefs. **Refresh model list** reloads; **Load models** retries.

Environment fallback: `OPENCODE_API_KEY` (or `OPENCODE_GO_API_KEY`) and `OPENCODE_GO_MODEL`; `OPENCODE_GO_BASE_URL` and `CHAT_CONFIG_PATH` for tests/advanced setups.

### What gets sent & privacy

- Only when sending chat or pressing Evaluate/an Analyze button: relevant conversation turns and a compact snapshot of the server archive for the chosen window (for contextual Analyze: focused chart/averages/section/activity data). Garmin credentials/tokens in `.garmin_tokens/` are never sent. Snapshot excludes raw Garmin JSON.
- Model retention varies by model in Go's catalog; default DeepSeek V4.1 Flash is listed as 0-day retention (ZDR) at time of writing. Check Console Go for current list.
- Errors surface in chat: 401 rejected/revoked key; 403 key not covered by active Go subscription or model restricted by workspace privacy; 429 usage/rate limit (reset times from usage endpoint); 402 balance.

### Chat API endpoints

| Method & path | Purpose |
| --- | --- |
| `GET /api/chat/status` | `{ configured, provider, model, source, key_hint, usage, default_model }` — no secret; usage meters when configured. |
| `GET /api/chat/models` | `{ models: [{ id, name, family, context, description, zdr }], fallback, default_model }`. |
| `POST /api/chat/config` | Body `{ "api_key": "oc_sk_…", "model": "deepseek-v4.1-flash" }` — validates key/subscription/model, saves on server, returns status. Omit `api_key` to change only model. |
| `DELETE /api/chat/config` | Forget saved key/model (`env` fallback remains). |
| `POST /api/chat` | Non-streaming: `{ "messages": [{role, content}], "days": 14, "session_id": "ses_…" }` → `{ reply, model, provider, session_id, usage }`. |
| `POST /api/chat/stream` | Same body; SSE `data:` events: `{"type":"delta","text":…}`, then `{"type":"done","reply",…,"usage"}`, or `{"type":"error","message","status"}`. |

---

## OpenCode MCP (remote `/mcp`)

`backend/app/mcp_server.py` exposes the server's SQLite archive and actions as MCP tools. The FastAPI container mounts it over **Streamable HTTP** at `/mcp`; OpenCode connects remotely through Tailscale Serve so it reads the live VM archive (never a stale Mac copy).

Repo-root `opencode.json`:

```json
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "servers": {
      "garmin-vitals": {
        "type": "remote",
        "url": "{env:GARMIN_VITALS_URL}/mcp",
        "oauth": false,
        "timeout": 120000
      }
    }
  }
}
```

On the Mac, set `GARMIN_VITALS_URL="https://<vm>.<tailnet>.ts.net"` in the environment that launches OpenCode, then from this repo:

```bash
opencode mcp list        # garmin-vitals should show connected
```

The server reads/writes the same SQLite DB as the FastAPI app and uses the same `.env`/settings. Standalone stdio is still possible for development from `backend/`: `.venv/bin/python -m app.mcp_server`.

### Tools exposed

| Tool | What it does |
| --- | --- |
| `get_overview` | Compact snapshot: LLM provider, Garmin connection, row counts, latest vitals, latest evaluation. Start here. |
| `get_today` | Latest day's vitals + today's notes + latest evaluation (`GET /api/today`). |
| `get_history` (`days`, optional `fields`) | Daily vitals ascending by date (1–3650 days; 3650 returns entire archive). Pass `fields` to slim columns. |
| `get_insights` | All-time archive totals, body composition, personal records and race predictions. |
| `get_averages` | Average sleep, sleep score, HRV, resting HR, steps, readiness and more for 3D/7D/14D/30D/60D/90D/6M/1Y/All. |
| `get_activities` (`limit`) | Activities with distance, pace, HR, calories, elevation (up to 500 — all stored activities). |
| `analyze_activities` (`category_key`) | AI analysis of activities for one category (`running`, `tennis`, `padel`, `strength`, `swimming`, `walking`, …) or `all` — summary, observations, recommendations + local stats. |
| `analyze_insight` (`scope`, `focus`, `days`, optional `activity_id`) | Contextual AI analysis for `trend`, `averages`, `current`, `history` or a single `activity`. |
| `get_notes` (`days`) | Recent notes with mood/energy/source/text. |
| `get_latest_evaluation` / `list_evaluations` | Stored AI evaluations. |
| `add_note` (`text`, `mood`, `energy`, `source`) | Save a note for today. |
| `sync_data` (`days`, `full`) | Refresh last `days` from Garmin Connect; `full=true` backfills complete archive. Returns `{ok: false, error}` if reconnect is needed. |
| `run_evaluation` (`days`) | Run server's configured `LLM_PROVIDER` evaluator and store it. |

### Example prompts to OpenCode

- "Use `garmin-vitals` to call `get_overview`, then review my last 14 days of HRV, resting HR and sleep. What stands out?"
- "Look at my recent activities and vitals and suggest whether today should be a Push, Steady or Recover day. Explain which numbers drove your call."
- "Add a note: 'Felt flat after intervals', mood 2, energy 2 — then check whether that matches the last 3 days of trend data."
- "Compare my weekly HRV average against how much sleep I'm getting and give me a practical plan for the next 3 days."

---

## API reference

All responses are JSON (`/api/health`, `/api/*`). Server listens on `127.0.0.1:8000` inside the VM; clients use the Tailscale Serve HTTPS URL. No API token is required.

| Method & Path | Purpose |
| --- | --- |
| `GET /api/health` | `{ status, last_sync, llm_provider, has_garmin_tokens }`. |
| `GET /api/garmin/status` | `{ has_tokens, email, pending_login }` — non-secret account state for the sign-in sheet. |
| `POST /api/garmin/login` | Body `{ "email": "...", "password": "..." }`. Returns `{ "status": "ok" }` (tokens saved) or `{ "status": "mfa_required", "login_id": "...", "message": "..." }`. Errors 400 bad credentials, 429 rate-limited, 502 Garmin unreachable. |
| `POST /api/garmin/login/mfa` | Body `{ "login_id": "...", "code": "123456" }`. Completes MFA and saves tokens. Wrong code returns 400 and keeps pending session (10-min TTL). |
| `GET /api/today` | `{ date, vitals, notes, evaluation }` — latest `daily_vitals` row + today's notes + latest evaluation. |
| `GET /api/history?days=14` | Array of `daily_vitals` ascending by date (any `days` 1–3650, `days=0` for entire archive). |
| `GET /api/activities?limit=20` | Recent activities descending by `start_time` (default 50, up to 2000; `limit=500` returns all stored activities). |
| `GET /api/activities/best-efforts` | Fastest continuous 1 km, 5 km, 10 km, half marathon and marathon computed on server from stored running laps — `{ targets: [{ key, label, distance_m, all_time, recent }], recent_days: 90, running_activities, activities_with_splits }`. Requires synced activity details (`activity_details.splits_json`). |
| `POST /api/activities/details/sync` | Fetch per-activity splits/laps (`get_activity_splits`), HR time-in-zones (`get_activity_hr_in_timezones`) and GPS polyline (`get_activity_polyline`) from Garmin for activities missing them (optional `force=true`). Uses cached tokens; returns 401 when reconnect needed. Also runs inside normal Sync / backfill for the synced window. |
| `GET /api/activities/{activity_id}` | Full detail for one activity: `{ activity, splits, hr_zones, track: [[lat, lon], ...], weather, details_synced_at, weather_synced_at, has_details, has_track }`. 404 if not in archive. |
| `GET /api/environment?days=400` | Open-Meteo environment context (free, no API key): `{ location, latest, days, correlations, pollen_available, pollen_note, activity_weather, coverage }`. Days join weather (`temp_mean_c/max/min`, `apparent_temp_mean_c`, `humidity_mean`, `precip_mm`, `wind_max_kmh`, `weather_code`), air quality (`pm25`, `pm10`, `european_aqi`, `us_aqi`), pollen (`pollen_index`, `pollen` species dict) with daily vitals (`stress_avg`, `resting_hr`, `sleep_score`, `hrv_last_night_avg`, `training_readiness`, `steps`). `correlations` are same-day Pearson r + high/low-half averages for PM2.5/AQI/temperature/pollen vs stress, resting HR, sleep score and HRV (min ~8 overlapping days). `activity_weather` lists recent activities with conditions and `heat_penalty_pct` / `adjusted_pace_sec_per_km`. |
| `POST /api/environment/sync?days=14` | Refresh Open-Meteo weather + air quality/pollen for last `days` (or `start`/`end` YYYY-MM-DD, or whole archive when omitted) and per-activity weather. Returns `{ days_synced, first_date, last_date, activities_updated, location, pollen_available, warnings }`. Also called by normal Sync and full backfill. Flags: `refresh_location=true` re-detects IP location; `force=true` refreshes per-activity weather too. Location resolution: `WEATHER_LAT`/`WEATHER_LON` → `WEATHER_CITY` (geocoded + cached) → user-chosen location (`source: user`) → automatic IP geolocation via ipwho.is / freeipapi.com (cached 24h, `source: ip`) → latest activity GPS start (`source: activity`). Activity weather always uses each activity's own GPS start coordinates (grouped by rounded lat/lon, home fallback). |
| `GET /api/environment/location/search?q=city` | City search for location picker (Open-Meteo geocoding, keyless) → `{ query, results: [{ name, admin1, country, latitude, longitude, timezone, label }] }`. |
| `PUT /api/environment/location` | Body `{ "city": "Lahore" }` or `{ "latitude": 31.55, "longitude": 74.35, "name": "Lahore" }`. Stores explicit location (`source: user`), clears existing daily environment rows. Call `POST /api/environment/sync` afterwards (app does it automatically). Returns `{ location }`. |
| `DELETE /api/environment/location` | Forget stored location and auto-detect again (IP first, then activity GPS), clearing daily environment rows. Returns `{ location }`. |
| `POST /api/activities/analyze` | Body `{ "category_key": "running" }` (or `tennis`, `padel`, `strength`, `swimming`, `walking`, `all`, …). Builds compact payload from sessions of that type and asks the saved OpenCode Go model for `{ summary, observations, recommendations }`; returns `{ category_key, category_label, session_count, summary_stats, analysis, provider, model }`. Returns 400/401/402/403/429 when key missing/limited, 404 when no sessions exist. |
| `POST /api/analyze` | Body `{ "scope": "trend"\|"averages"\|"current"\|"history"\|"activity", "focus": "...", "days": 0, "activity_id": null }`. Contextual AI analysis for chart/trend, averages interval, current section, archive history or single activity. Trend `focus` values include `environment` (environment rows + correlations + activity weather). Returns `{ scope, focus, title, data_window, analysis: { summary, observations, recommendations }, provider, model }`. |
| `GET /api/insights` | `{ archive, body_composition, personal_records, race_predictions }`: all-time totals/coverage, weigh-ins, personal records and predicted race times. |
| `GET /api/averages` | Average sleep duration/score/stages, overnight HR/HRV, resting HR, steps, readiness and more for each rolling interval (`3D`, `7D`, `14D`, `30D`, `60D`, `90D`, `6M`, `1Y`, `All`) computed from archive. |
| `GET /api/baselines` | Personal 90-day baselines + robust outlier flags for latest reading of each core metric (`metrics: { key: { value, date, label, unit, kind, digits, direction, status, is_outlier, side, median, usual_low, usual_high, percentile, robust_z, sample_count, window_start, window_end } }`). Status `outlier`, `normal`, `insufficient` or `in_progress` (today's partial intraday metrics). Optional `?date=YYYY-MM-DD` (400 malformed). Computed on request; no schema changes/external calls. |
| `POST /api/sync?days=14` | Range sync for last `days` from Garmin Connect using cached tokens, merged into SQLite. Add `full=true` to discover and backfill earliest available Garmin data. Returns `{ synced_days, synced_activities, synced_weigh_ins, synced_personal_records, synced_at, full, history_start, history_end, total_days, total_activities }`. Returns 401 when token missing/expired. |
| `POST /api/evaluate` | Body `{ "days": 7 }`. Runs configured LLM on vitals + up to 10 activities + notes, saves in `evaluations`, returns it. |
| `GET /api/evaluations/latest` | Most recent evaluation row (parsed `observations`/`recommendations` arrays), or `null`. |
| `POST /api/notes` | Body `{ "text": "...", "mood": 4, "energy": 3, "source": "iphone" }` (`mood`/`energy` optional 1–5). Inserts note for today and returns it. |
| `GET /api/notes?days=7` | Recent notes, newest first. |
| `GET /api/chat/status` | OpenCode Go chat state (configured, model, masked key hint, usage meters). |
| `GET /api/chat/models` | OpenCode Go chat model list for picker. |
| `POST /api/chat/config` | Validate + save OpenCode Go API key and/or model on server (`data/chat_config.json`, 0600). |
| `DELETE /api/chat/config` | Disconnect / remove saved chat key. |
| `POST /api/chat` | Grounded non-streaming chat completion over last `days`. |
| `POST /api/chat/stream` | Grounded streaming chat completion (SSE: delta / done / error). |

Interactive API docs (Swagger UI): `http://127.0.0.1:8000/docs` on the VM/local dev, or `https://<vm>.<tailnet>.ts.net/docs` over Tailscale.

### curl examples (VM loopback or replace host with your `.ts.net` URL)

```bash
curl http://127.0.0.1:8000/api/health
curl http://127.0.0.1:8000/api/today
curl "http://127.0.0.1:8000/api/history?days=14"
curl "http://127.0.0.1:8000/api/history?days=0"      # entire archive
curl "http://127.0.0.1:8000/api/activities?limit=500"
curl http://127.0.0.1:8000/api/insights
curl http://127.0.0.1:8000/api/averages
curl http://127.0.0.1:8000/api/baselines

# AI analysis for one activity type
curl -X POST http://127.0.0.1:8000/api/activities/analyze \
  -H "Content-Type: application/json" -d '{"category_key":"running"}'

# Contextual AI analysis
curl -X POST http://127.0.0.1:8000/api/analyze \
  -H "Content-Type: application/json" -d '{"scope":"trend","focus":"sleep_stages","days":30}'

# Sync from Garmin Connect
curl -X POST "http://127.0.0.1:8000/api/sync?days=14"

# Full backfill of every available Garmin day + all activities/records (~1 min)
curl -X POST "http://127.0.0.1:8000/api/sync?full=true"

# Garmin connection state
curl http://127.0.0.1:8000/api/garmin/status

# Run AI evaluation for last 7 days
curl -X POST http://127.0.0.1:8000/api/evaluate \
  -H "Content-Type: application/json" -d '{"days": 7}'
curl http://127.0.0.1:8000/api/evaluations/latest

# Add a note
curl -X POST http://127.0.0.1:8000/api/notes \
  -H "Content-Type: application/json" \
  -d '{"text": "Slept great, legs feel fresh", "mood": 4, "energy": 4, "source": "iphone"}'
curl "http://127.0.0.1:8000/api/notes?days=7"

# Chat status / streaming
curl http://127.0.0.1:8000/api/chat/status
curl http://127.0.0.1:8000/api/chat/models
curl -X POST http://127.0.0.1:8000/api/chat/stream \
  -H "Content-Type: application/json" \
  -d '{"messages":[{"role":"user","content":"How did I sleep this week?"}],"days":14,"session_id":"ses_demo1"}'

# MCP initialize over Streamable HTTP
curl -s -X POST http://127.0.0.1:8000/mcp \
  -H "Content-Type: application/json" -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"curl","version":"1.0"}}}'
```

---

## Optional: iPhone Action Button voice check-in

The PWA and macOS app are the primary UIs, but `POST /api/notes` also accepts dictated check-ins from the iPhone Shortcuts app over Tailscale.

1. With Tailscale connected on the iPhone, target the VM's private HTTPS URL (no inbound port/backend changes needed).
2. Create a Shortcut (e.g. **Vibe Check**):
   1. **Dictate Text** (or **Ask for Input**).
   2. **Get Contents of URL**:
      - URL: `https://<vm>.<tailnet>.ts.net/api/notes`
      - Method: `POST`
      - Headers: `Content-Type: application/json`
      - Request Body: `JSON`
        - `text` (Text) → dictated text
        - `mood` (Number) → e.g. `4` (optional)
        - `energy` (Number) → e.g. `3` (optional)
        - `source` (Text) → `iphone`
   3. Assign to the **Action Button** (Settings → Action Button → Shortcut).
3. Test from a tailnet device:
   ```bash
   curl -X POST "https://<vm>.<tailnet>.ts.net/api/notes" \
     -H "Content-Type: application/json" \
     -d '{"text": "Mid-day check-in from Shortcuts", "mood": 4, "energy": 3, "source": "iphone"}'
   ```
4. Notes appear in `GET /api/today`, the apps' notes areas, and the next AI evaluation context.

---

## Configuration reference (`.env` on the VM)

| Variable | Default | Description |
| --- | --- | --- |
| `HOST` | `127.0.0.1` | Bind address. Compose overrides to `0.0.0.0` **inside the container**; host publishing stays loopback-only (`127.0.0.1:8000`). |
| `PORT` | `8000` | API port inside the container. |
| `DB_PATH` | `./data/garmin_vitals.db` | SQLite database path, resolved relative to repo root. |
| `GARMIN_TOKEN_DIR` | `./.garmin_tokens` | Cached Garmin session tokens, resolved relative to repo root. |
| `GARMIN_EMAIL` / `GARMIN_PASSWORD` | empty | Optional; used only by `scripts/garmin_login.py` CLI fallback. The in-app sign-in never stores them. |
| `LLM_PROVIDER` | `opencode-go` | `opencode-go` \| `ollama` \| `gemini` \| `openai` \| `anthropic` (AI Recovery Brief). Chat always uses `opencode-go`. |
| `OLLAMA_BASE_URL` / `OLLAMA_MODEL` | `http://127.0.0.1:11434` / `llama3.2` | Ollama settings. |
| `GEMINI_API_KEY` / `GEMINI_MODEL` | empty / `gemini-2.5-flash` | Gemini settings. |
| `OPENAI_API_KEY` / `OPENAI_MODEL` | empty / `gpt-4o-mini` | OpenAI settings. |
| `ANTHROPIC_API_KEY` / `ANTHROPIC_MODEL` | empty / `claude-3-5-haiku-latest` | Anthropic settings. |
| `OPENCODE_API_KEY` | empty (optional) | Fallback OpenCode Go key (`oc_sk_…`, Models only). Normally saved via Connect sheet in `data/chat_config.json`. Also accepts `OPENCODE_GO_API_KEY`. |
| `OPENCODE_GO_MODEL` | `deepseek-v4.1-flash` | Default OpenCode Go model for chat and AI briefs (saved model in app overrides). |
| `OPENCODE_GO_BASE_URL` | `https://opencode.ai/inference/go` | Advanced/testing override for Go inference base URL. |
| `OPENCODE_HIDDEN_MODELS` | empty | Comma-separated Go model IDs to hide from dropdowns; server restart required. |
| `CHAT_CONFIG_PATH` | `./data/chat_config.json` | Where saved chat key/model live (advanced override). |
| `CORS_ORIGINS` | `*` | Comma-separated allowed origins or `*` (only affects browser API clients; mac app doesn't use CORS). |
| `WEATHER_LAT` / `WEATHER_LON` | empty | Optional explicit coordinates for Open-Meteo location (highest priority). When empty, auto-detected: IP geolocation (city-level, refreshed every 24h, stored in `app_meta.environment_location`) → latest activity GPS start; or city chosen in app Settings (`source: user`). |
| `WEATHER_CITY` | empty | Optional city name override (geocoded via Open-Meteo and cached in `app_meta.environment_city_cache`), lower priority than `WEATHER_LAT`/`WEATHER_LON`. |
| `WEATHER_LOCATION_NAME` | empty | Optional display name for environment location. |

Notes:
- `.env` lives at repo root and is read by local uvicorn or via compose `env_file`.
- Real environment variables override `.env`.
- Restart the server/container after editing `.env`.
- No API access token is configured for the canonical tailnet-only deployment; do not add a token UI or recommend generating one.

### SQLite schema (summary)

`backend/app/db.py` creates in WAL mode with `sqlite3.Row`:

- `daily_vitals` (`date` PK + every stored Garmin field: resting/min/max HR; HRV status, last-night/weekly/5-min-high averages, baseline low/high, feedback; Body Battery current/high/low/charged/drained; stress avg/max + rest/low/medium/high/activity duration splits; sleep score/quality/start/end/need + duration/deep/light/REM/awake seconds + avg HR/HRV/respiration/SpO₂/skin temp/Battery change; steps + goal, distance, floors up/down, intensity moderate/vigorous/goal minutes; calories total/active/resting; hydration ml/goal; respiration avg/min/max; SpO₂; VO₂ max; fitness age; training readiness/level/feedback; training status; acute/chronic load; ACWR % and status; `raw_json` with every raw Garmin payload for the day; `synced_at`)
- `activities` (`activity_id` PK, `start_time`, `date`, `name`, `activity_type`, duration, distance, avg/max HR, calories, avg pace sec/km, elevation gain, full `raw_json`, `synced_at`)
- `activity_details` (per-activity splits/laps JSON, HR zones JSON, GPS polyline, weather snapshot, sync timestamps)
- `body_composition` (`sample_id` PK, `calendar_date`, `measured_at`, weight kg, BMI, body fat/water %, bone/muscle mass, visceral fat, metabolic age, source, `raw_json`, `synced_at`)
- `personal_records` (`record_id` PK, Garmin `type_id`, label, value + unit, activity/date, status, `raw_json`, `synced_at`)
- `app_meta` (`key` PK, JSON `value`, `updated_at`) — race predictions, last full backfill timestamp, environment location/cache
- `evaluations` (`id` PK, `created_at`, `range_days`, `provider`, `model`, readiness label, summary, observations/recommendations JSON, raw response)
- `notes` (`id` PK, `created_at`, `date`, `source`, mood, energy, text)
- `activity_analyses` / `insight_analyses` caches where implemented

Schema upgrades are automatic: `db.init_db()` creates missing tables and adds new `daily_vitals` columns via `ALTER TABLE` without touching existing rows. Dates are `YYYY-MM-DD`; timestamps are UTC ISO-8601.

---

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| macOS app shows "Server offline" | Confirm Tailscale is connected on the Mac, test `https://<vm>.<tailnet>.ts.net/api/health` in a browser/curl, and verify the app's gear → Server Settings URL is the HTTPS `.ts.net` URL. On the VM check `docker compose -f deploy/docker-compose.yml ps` and `tailscale serve status`. |
| App says "No server configured" | Open the gear icon (or first-launch Settings prompt) and paste the VM URL, or reinstall with `./macos-app/scripts/install_services.sh --server-url https://<vm>.<tailnet>.ts.net`. |
| App still talks to local backend | Run `./macos-app/scripts/install_services.sh --server-url ...` to retire `com.garminvitals.backend`; confirm `launchctl print gui/$(id -u)/com.garminvitals.backend` fails. |
| `Address already in use` on port 8000 (local dev) | Another process uses the port (`lsof -i :8000`) or change `PORT` in `.env` and restart. On the VM, publishing is loopback-only as configured in compose. |
| `swift build` fails with `external macro implementation type 'SwiftUIMacros.StateMacro' could not be found` | Command Line Tools only + newer SDK. Use `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.2.sdk swift build` (or install full Xcode). See [Swift build note](#swift-build-note). |
| VM container unhealthy / health refused | `docker compose -f deploy/docker-compose.yml logs --tail 100 garmin-vitals`; check UID/GID ownership of `data/` and `.garmin_tokens/`; rebuild with `up -d --build`. |
| Sync returns 401 / Garmin token expired | Reconnect from the app/PWA Garmin sheet, or on the VM: `docker compose -f deploy/docker-compose.yml exec garmin-vitals python scripts/garmin_login.py`. |
| Sign-in sheet shows "Garmin rejected that email or password" | Check credentials at <https://connect.garmin.com>. Accounts created with Apple/Google sign-in need a Garmin email/password set first. If rate-limited, wait a few minutes. |
| Sign-in verification session expired | Pending MFA sessions last 10 minutes in memory; start over and enter password again, or use the CLI login prompt. |
| Live sync returns `synced_days: 0` | Token may be stale or watch hasn't uploaded. Confirm watch synced to Garmin Connect app/cloud first, click Sync again; if 401, reconnect. Individual endpoints not exposed by your watch are skipped by design. |
| "Garmin not connected" banner won't go away | Click **Connect** and finish sign-in; verify `GET /api/garmin/status` shows `has_tokens: true`; then Sync. |
| Charts area is blank | The app needs network access to the VM over Tailscale. Confirm Tailscale is connected and data for that interval is synced (`History` / wider tab). |
| Watch fields show "—" or a card is hidden | Normal when a metric isn't reported that day or watch lacks the sensor (Forerunner 170 has no skin-temperature sensor, so skin temp isn't shown). Training Readiness and VO₂ Max share a card; VO₂ Max falls back to latest reading in interval. SpO₂ only appears if Pulse Ox enabled and Garmin reports it. Fitness age only when Garmin reports it. Respiration comes from daily summaries/sleep. |
| Want more history / an older date is missing | Open gear/Settings → **Backfill All Garmin History**, or on VM `./deploy/sync.sh 0 --full`. Normal Sync only refreshes latest 14 days and keeps older rows. |
| Sync or backfill seems stuck | Garmin login/token refresh can take ~60–80 s before data calls start; full backfill is only a dozen range calls. Leave sheet open or check `journalctl -u garmin-vitals-sync.service -n 50 --no-pager`. |
| Want a clean slate | On VM: `docker compose -f deploy/docker-compose.yml down`; delete `data/garmin_vitals.db*` (deletes archive) or `.garmin_tokens/` (disconnects Garmin); start compose; sign in/backfill again. |
| HRV Status or Training Readiness is empty | Normal for first ~3 weeks of consistent overnight wear while Garmin builds HRV baseline; keep wearing overnight. Everything else syncs immediately. |
| AI Recovery Brief shows "Connect OpenCode Go" | No key connected on server. Click Connect in app/PWA, paste `oc_sk_…` Models-only Console key with active Go subscription, pick model. Or set `OPENCODE_API_KEY` in VM `.env` and restart compose. |
| Need to rotate/update the OpenCode Go key | Open dashboard key button → paste new `oc_sk_…` → **Save & Test**; replaces saved key on VM for chat + briefs. **Disconnect** removes it. Console keys can't be auto-refreshed; create a new one when expired. |
| Chat error 401 / "rejected the API key" | Key revoked, expired, or mistyped; create new Console key and update in settings sheet. |
| Chat error 403 / not covered by Go / model restricted | Use a personal key from a workspace with active Go subscription (Go Teams: any member's personal key). Adjust workspace privacy or pick another model. |
| Chat error 429 / usage limit | Hit Go 5-hour/weekly/monthly allowance; settings shows usage meters and reset info. Switch model or wait for reset. |
| Model picker empty / fallback list | Public Go models endpoint unreachable; built-in fallback list shown. Retry by reopening sheet. |
| `LLM_PROVIDER=ollama` → 502 / "is Ollama running" | Ensure Ollama reachable from the server container (`OLLAMA_BASE_URL`), model pulled, then restart; or switch to `opencode-go` and connect a key. |
| `GEMINI_API_KEY` / `OPENAI_API_KEY` / `ANTHROPIC_API_KEY is not set` | Add key to VM `.env` and restart container, or switch `LLM_PROVIDER` (default `opencode-go`). |
| Tailscale Serve gives no HTTPS URL / cert error | Enable **MagicDNS** and **HTTPS** in Tailscale Admin Console → DNS; rerun `sudo tailscale serve --bg 8000` (or `sudo tailscale serve --bg http://127.0.0.1:8000` on newer CLI syntax) and `tailscale serve status`. |
| Phone can't open `.ts.net` URL | Tailscale VPN off on iPhone or signed into different tailnet. Open Tailscale → connect; confirm VM appears in device list. |
| PWA looks stale after update | Close from app switcher and reopen, or remove/re-add the Home Screen icon. Bump `sw.js` cache name when changing shell files. |
| OpenCode MCP disconnected / tries localhost | Ensure `GARMIN_VITALS_URL` is set in the environment that launched OpenCode (`echo $GARMIN_VITALS_URL`), has no trailing slash, starts with `https://`, and is reachable from Mac. Restart OpenCode. Verify `opencode mcp list`. |
| MCP `/mcp` check fails on VM locally | Confirm container is up (`curl http://127.0.0.1:8000/api/health`) and test `initialize` POST as shown in API examples; check container logs for "MCP Streamable HTTP ready at /mcp". |
| Timer didn't run a sync | `systemctl status garmin-vitals-sync.timer`; confirm repo at `/opt/garmin-vitals` and user `ubuntu` (units hard-coded). Adjust units then `sudo systemctl daemon-reload`. |
| Need to update app on VM | `git pull` or re-rsync, then `docker compose -f deploy/docker-compose.yml up -d --build`. Database/tokens are bind-mounted and stay intact. |
| iPhone Shortcut can't connect | Use the VM's `https://<vm>.<tailnet>.ts.net/api/notes` URL with Tailscale connected; no `HOST=0.0.0.0` or port-forward needed. |

---

## Privacy, safety & future extensions

- **Server-side storage:** SQLite, FastAPI, PWA, MCP and AI config all live on your own always-on VM. The full history archive stays in `data/garmin_vitals.db` on that VM (bind-mounted outside the container image). Clients (macOS app, iPhone PWA, OpenCode) reach it only over private Tailscale Serve HTTPS. Your Garmin data goes to Garmin Connect only to fetch watch data, and to OpenCode Go (or another configured LLM provider) only when you run an evaluation or send a chat/AI analysis request; Ollama can stay on your own infrastructure.
- **Secrets:** `.env`, `data/chat_config.json`, `.garmin_tokens/`, databases, backups and build artifacts are git-ignored. Never commit them. OpenCode Go keys are stored on the VM (`600`) and shown by the API only as a masked hint; Garmin passwords are never stored.

### Where credentials are stored

| Credential | Where | Notes |
| --- | --- | --- |
| Garmin email + password | Not stored by app flow. Typed in sign-in sheet / CLI prompt. Optional `.env` fallback (`GARMIN_EMAIL`, `GARMIN_PASSWORD`) used only by CLI login script. | `.env` is git-ignored, not committed. In-app sign-in keeps them in memory only for that request. |
| Garmin session tokens | `.garmin_tokens/garmin_tokens.json` on VM | Written by `garminconnect` with `0600` inside `0700` dir, git-ignored. Refreshable session tokens; sync uses them without password. Delete to disconnect Garmin. |
| Garmin account email (form prefill) | `.garmin_tokens/email.txt` on VM | Non-secret, `0600`, git-ignored. |
| OpenCode Go API key + selected model | `data/chat_config.json` on VM | Written by Connect sheet with `0600`, git-ignored (explicit `.gitignore` rule + `data/` ignore). API returns only masked hint (`oc_sk_••••abcd`), never key. `OPENCODE_API_KEY` in `.env` optional fallback. |

These are files on the VM protected by host user permissions (not macOS Keychain). Never commit `.env`, `data/`, or `.garmin_tokens/`.

**How OpenCode Go is called:** the backend makes HTTPS requests to `https://opencode.ai/inference/go` with `Authorization: Bearer <key>`, `Content-Type: application/json`, `User-Agent: GarminVitals/1.0` and `x-opencode-session: ses_…`: `GET /v1/usage` (validate key + meters), `GET /v1/models` (public model list), and `POST /openai/v1/chat/completions` (streaming chat, non-streaming brief). Keys never reach client UIs or leave the VM except in those Authorization headers to OpenCode Go.

- **Not medical advice:** the AI brief is a recovery/energy reflection, not a diagnosis. The system prompt explicitly forbids medical diagnosis.

Hooks kept clean for future phases:

- **iPhone Action Button voice check-in:** notes table + `POST /api/notes` shaped for a Shortcut dictating text and posting JSON over Tailscale.
- **Live BLE heart rate:** a Python `bleak` worker or Swift `CoreBluetooth` listener reading Garmin "Broadcast Heart Rate" could publish into the same API/model.
- **Bio-aware focus automation:** trigger macOS Focus modes or subtle nudges from stress/HR spikes in the menu bar app.
- **MCP server:** implemented and mounted remotely at `/mcp` — see [OpenCode MCP](#opencode-mcp-remote-mcp).

---

## Development notes

- Run API locally from `backend/` (`cd backend && uvicorn app.main:app --reload`) or on the VM via compose. Repo-root `.env` relative paths resolve against repo root.
- Quick local endpoint smoke test while a dev server runs:
  ```bash
  for path in /api/health /api/today "/api/history?days=14" "/api/history?days=0" "/api/activities?limit=500" /api/insights /api/averages /api/baselines /api/evaluations/latest "/api/notes?days=7"; do
    echo "== $path"; curl -s "http://127.0.0.1:8000$path" | head -c 300; echo
  done
  curl -s -X POST "http://127.0.0.1:8000/api/sync?days=14"; echo
  curl -s -X POST "http://127.0.0.1:8000/api/sync?full=true"; echo
  curl -s -X POST http://127.0.0.1:8000/api/evaluate -H "Content-Type: application/json" -d '{"days": 7}'; echo
  curl -s -X POST http://127.0.0.1:8000/api/notes -H "Content-Type: application/json" -d '{"text": "Smoke test note", "mood": 4, "energy": 3, "source": "cli"}'; echo
  ```
- Pre-push checks & CI are below.

---

## Additional notes & limitations

- **Where data lives:** `data/garmin_vitals.db` on the VM (git-ignored SQLite, WAL mode). Back up online with `./deploy/backup.sh` (→ `data/backups/`, keeps 14) or `backend/scripts/backup_db.py`; copy the DB while the container is stopped for a cold backup. Deleting the DB deletes your archive; deleting `.garmin_tokens/` disconnects Garmin.
- **Watch sensor limits:** metrics not reported simply show `—`. Forerunner 170 has no skin-temperature sensor (skin temp not shown); SpO₂ appears only when Pulse Ox enabled and Garmin records it; Garmin needs ~3 weeks of consistent overnight wear before HRV Status and Training Readiness produce full scores.
- **Fresh backfill:** VM archive starts empty; old local Mac notes/evaluations/tokens/databases are intentionally not migrated. Sign in on VM and run `./deploy/sync.sh 0 --full`.
- **Uninstall Mac app services:** `macos-app/scripts/uninstall_services.sh --remove-app` (add `--remove-logs` to remove logs too).
- **Environment data:** Open-Meteo is free and needs no API key. Pollen data covers Europe only; air quality/weather availability varies by location.
- **Screenshots use real data:** images in `docs/screenshots/` referenced by the README show the author's own Garmin metrics.
- **Privacy & safety:** data stays on your own VM; Garmin passwords are never stored; tokens/keys are `0600` and git-ignored; AI requests send only the compact snapshot when you trigger Evaluate / Analyze / chat; the app is informational only, not medical advice.

## Pre-push checks & CI

Run the same checks CI runs before pushing:

```bash
backend/.venv/bin/python -m py_compile backend/app/*.py backend/scripts/*.py
for f in backend/app/pwa/js/*.js backend/app/pwa/app.js backend/app/pwa/sw.js; do
  node --check "$f"
done
```

GitHub Actions (`.github/workflows/ci.yml`) runs the Python compile and PWA JS syntax checks on Ubuntu and `swift build` in `macos-app/` on macOS. Pushing changes to `.github/workflows/` requires a `gh` token with the `workflow` scope: `gh auth refresh -h github.com -s workflow`.
