# Garmin Vitals

**A private, local-first Garmin health dashboard and AI recovery analyst — for macOS and your iPhone.**

[![License](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Backend](https://img.shields.io/badge/backend-Python%203.10%2B%20%C2%B7%20FastAPI%20%C2%B7%20SQLite-3776AB.svg)](backend/requirements.txt)
[![macOS app](https://img.shields.io/badge/macOS%2014%2B-SwiftUI%20%C2%B7%20Swift%20Charts-000000.svg)](macos-app/Package.swift)
[![Mobile](https://img.shields.io/badge/iPhone-installable%20PWA-34C759.svg)](deploy/SETUP_GUIDE.md)
[![CI](https://github.com/AliMurtazaJaffery/garmin-vitals/actions/workflows/ci.yml/badge.svg)](https://github.com/AliMurtazaJaffery/garmin-vitals/actions/workflows/ci.yml)

Garmin Vitals pulls your Garmin Connect history into a local SQLite archive, turns it into a clean tabbed dashboard (native macOS menu bar app **and** an installable iPhone Home Screen app), and layers AI on top of your real data — so you can see long-term trends, understand your recovery, and plan training with actual numbers.

> Informational only — not medical advice or diagnosis.

## Screenshots

| Today at a Glance | Current Values |
| :---: | :---: |
| ![Today at a Glance](docs/screenshots/today.jpg) | ![Current Values](docs/screenshots/current.jpg) |
| **Trends (own interval tabs, per-chart AI Analyze)** | **Averages by Interval (single tabbed card)** |
| ![Trends](docs/screenshots/trends.jpg) | ![Averages by Interval](docs/screenshots/averages.jpg) |
| **Activities (type tabs, breakdown, per-session AI)** | **AI Recovery Brief + Chat** |
| ![Activities](docs/screenshots/activities.jpg) | ![AI Recovery Brief and Chat](docs/screenshots/ai.jpg) |

**Mobile PWA (iPhone Home Screen, served by the same backend at `/app/`):**

<p align="center">
  <img src="docs/screenshots/mobile-pwa.jpg" alt="Garmin Vitals mobile PWA" width="380">
</p>

<sub>Screenshots use the author's own Garmin data. Your archive stays on your own machine or server.</sub>

## Why I built it

I tried the paid tier of Strava and liked it — but didn't want another subscription. I also wanted a way to analyze my runs and plan for longer ones, and to put an LLM over my own health data so I could understand myself and plan better. The Garmin Connect app wasn't intuitive for me either: not enough analysis, and a lot of the data wasn't shown clearly.

Garmin Vitals is my answer to that: a local-first dashboard with the analysis I wanted, my Garmin data shown properly, and an LLM layered over the archive to help me understand my runs, recovery and long-term trends.

## What it does

- **Keeps your whole Garmin history locally** — one-time backfill pulls every available day, activity, sleep stage, HRV, Body Battery, stress, training load, VO₂ Max, respiration, SpO₂ (if recorded), weight, personal record and race prediction into `data/garmin_vitals.db`. Normal Sync refreshes the last 14 days by default and merges into existing rows; nothing is ever deleted by a sync.
- **Focused tabs** — Today, Current, Averages, Trends, History, Activities, AI and Notes. Intervals live only inside the sections that use them (compact stock-style tabs); there's no global picker cluttering the screen.
- **Current Values** — every latest metric in icon-accented cards grouped into Recovery & Training, Sleep, Activity & Energy and Cardio, Oxygen & Body, with a date navigator to browse any saved day in the archive.
- **Averages by interval** — 3D, 7D, 14D, 30D, 60D, 90D, 6M, 1Y and All, including average nightly sleep plus **Avg Total Sleep (overnight + naps)** broken down by night vs naps against your personal Sleep Need, and an accumulated total vs target.
- **Trends** — native charts (Swift Charts on macOS, hand-built SVG on mobile) with per-chart interval tabs: HRV & resting HR, Body Battery & stress, stacked sleep stages (tap/hover a bar for total sleep, score and stage breakdown), steps, sleep score & training readiness, training load (acute vs chronic) and weight.
- **History & Records** — all-time archive totals, Garmin personal records, race predictions, body & weight history, plus a Daily Vitals Detail view for any day with every stored field.
- **Activities** — filter by activity type (`All`, `Running`, `Tennis`, `Padel`, `Strength`, `Swimming`, `Walking`, …) with per-type summaries, charts and AI coaching. Each session has a detail sheet with **GPS route map, laps/splits, HR time-in-zones, weather at the time** and an individual AI breakdown. **Best efforts** (1 km, 5 km, 10 km, half, marathon) are computed locally from stored running laps for all-time and the last 90 days.
- **Environment & Air context** — outdoor temperature, humidity, wind, rain, PM2.5 / US AQI and pollen (where Open-Meteo provides it) joined to your daily vitals, plus same-day correlations against your stress, resting HR, HRV and sleep. Every run/walk gets a weather-adjusted pace estimate; location is auto-detected (IP city fallback to latest activity GPS) and can be changed to any city in Settings. Pollen data is available in Europe only.
- **AI over your entire archive** — the **AI Recovery Brief** and **Ask Garmin Vitals** chat get a compact columnar snapshot of your archive: daily vitals, every activity and note, all-time weights, records, race predictions, interval averages and archive totals. No vector database or RAG needed; the snapshot is rebuilt from SQLite for each request.
  - Narrow the context with `7D`…`All` tabs (default **All** = entire archive), or just name a period in chat: `in September`, `last 60 days`, `last week`, `from 2026-11-01 to 2026-11-15`, `all time`.
  - **✨ Analyze** buttons on every chart, averages card, Current header, archive panel, activity type and individual session run a focused AI analysis of that data.
  - Uses **OpenCode Go** by default (streaming chat + AI brief, key stored locally with `600` permissions). The AI brief can also be pointed at Ollama (free/local), Gemini, OpenAI or Anthropic via `LLM_PROVIDER`.
- **Notes & check-ins** — one-line notes with mood/energy 1–5, ready for an iPhone Shortcut or the mobile PWA. Notes are included in the AI context.
- **Personal baseline outlier badges** — latest readings on Today, Current Values and the macOS menu bar popover are compared with your own trailing 90-day history (median + MAD). A red `⚠` appears only when a reading is statistically unusual for you; hover/tap it for usual range, median, percentile and sample count. Partial-day values (steps, calories, stress, Body Battery, etc.) are not flagged until the day is complete. Informational only.
- **Explainable metrics** — every stat has an `ⓘ` explainer (Body Battery, HRV, stress zones, sleep stages, ACWR, VO₂ max, air quality, adjusted pace, best efforts, …).
- **macOS menu bar app + dashboard** — SwiftUI `MenuBarExtra` with a compact popover (Body Battery, Sleep Score, HRV, Stress, Resting HR, Steps, AI readiness strip), a full tabbed dashboard window, in-app Garmin sign-in/reconnect sheets with MFA, and auto-refresh.
- **Installable iPhone PWA** — the same backend serves a mobile-first app at `/app/` with Today, Current, Averages, Trends, History, Activities, AI chat and Notes. Host it on an always-on free cloud VM with scheduled syncs and reach it privately over Tailscale; add it to your Home Screen from Safari. Step-by-step guide: [`deploy/SETUP_GUIDE.md`](deploy/SETUP_GUIDE.md).
- **OpenCode MCP server** — exposes your archive and AI tools to [OpenCode](https://opencode.ai) directly (`get_overview`, `get_history`, `get_averages`, `get_activities`, `analyze_activities`, `analyze_insight`, `add_note`, `sync_data`, `run_evaluation`, …).
- **Private by design** — your Garmin password is never stored, tokens are refreshable session files (`0600`, git-ignored), and API keys live only on your own machine or server.

## Architecture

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

- **Backend:** Python 3.10+ (3.13 tested), FastAPI, SQLite, `garminconnect`, `httpx`.
- **macOS app:** Swift 5.9+, SwiftUI, Swift Charts (macOS 14+).
- **Mobile PWA:** vanilla JS/CSS/HTML served by FastAPI — no build step, Home Screen installable, offline app shell via service worker.
- **Docker (optional, VM only):** packages the same backend + PWA into a `python:3.13-slim` image. It publishes only `127.0.0.1:8000` on the host, bind-mounts `data/`, `.garmin_tokens/` and `.env` from the repo, and is driven by systemd timers (`docker compose exec`) for sync/backups. **Not needed for local macOS use.**

## Requirements

- **macOS app:** macOS 14+ (Apple Silicon recommended), Python 3.10+ and Swift 5.9+ (full Xcode or Command Line Tools). **No Docker required.**
- **Mobile PWA:** the backend runs on macOS/Linux/Docker; a phone browser (Safari on iPhone) + Tailscale for remote access.
- **Docker (optional):** only for the always-on VM or if you prefer a container locally.
- A Garmin Connect account with a watch that syncs to Garmin Connect.
- **OpenCode Go** subscription + Console API key (`Models only`) for the default AI brief and chat. Optional Ollama / Gemini / OpenAI / Anthropic keys can power the AI brief instead.

## Quick start (macOS)

```bash
# 1. Clone
git clone https://github.com/AliMurtazaJaffery/garmin-vitals.git
cd garmin-vitals

# 2. Local config (defaults work: LLM_PROVIDER=opencode-go)
cp .env.example .env

# 3. Backend virtualenv + dependencies
python3 -m venv backend/.venv
backend/.venv/bin/pip install -r backend/requirements.txt

# 4. Build the app and install auto-start services (no sudo)
cd macos-app
./scripts/install_services.sh
```

`install_services.sh` builds `GarminVitalsBar.app` into `/Applications`, installs two per-user LaunchAgents (backend API + menu bar app start at login and stay alive), starts both and checks `/api/health`. On Command Line Tools–only Macs the build script auto-selects a compatible SDK.

**Prefer to run manually?**

```bash
# Terminal 1 — backend
cd backend && .venv/bin/uvicorn app.main:app --reload

# Terminal 2 — macOS app
cd macos-app && swift run
```

The mobile PWA is then also available locally at <http://127.0.0.1:8000/app/> (or `http://<mac-ip>:8000/app/` on your local network).

### First run (inside the app)

1. **Connect Garmin** — click the heart icon in the menu bar → **Connect Garmin** (or the person icon in the dashboard). Enter your Garmin email/password; if MFA is requested, enter the code in the same sheet. Your password is never stored.
2. **Sync** — pulls the latest 14 days.
3. **Backfill history** — gear icon → **Backfill All Garmin History**. Pulls every available day and all activities/records (~1 minute; most of that is Garmin login).
4. **Connect AI** — open the **AI** tab → **Connect OpenCode Go**, paste a Console API key (`oc_sk_…`, Models only) and pick a model. Press **Evaluate** there for your AI Recovery Brief, or ask the chat anything.
5. **Explore** — Trends, Averages, History and Activities each have their own interval/category tabs and **✨ Analyze** buttons. Every stat has an `ⓘ` explainer.

## Always-on iPhone setup (free Oracle Cloud VM + Tailscale)

Your Mac doesn't need to stay awake. The complete walkthrough lives in **[`deploy/SETUP_GUIDE.md`](deploy/SETUP_GUIDE.md)**: create an Oracle Cloud Always Free ARM VM, run the backend with Docker Compose, schedule automatic Garmin syncs and nightly SQLite backups with the included systemd units, expose it privately through Tailscale Serve, then open the HTTPS URL in Safari on your iPhone and choose **Share → Add to Home Screen**.

- Only `127.0.0.1:8000` is published inside the VM — never the public internet.
- Optional `APP_ACCESS_TOKEN` in `.env` adds an access-token gate for non-loopback `/api/*` requests; the PWA asks for it once and stores it on your phone. Loopback calls (the macOS app, scripts in the container) bypass it.
- Uses `data/garmin_vitals.db`, `data/chat_config.json`, `data/backups/` and `.garmin_tokens/` on the host via bind mounts.
- **Docker is only part of this optional VM path** — the local Mac setup above runs natively (Python venv + LaunchAgents). The container is just the same `backend/` code packaged with `python:3.13-slim`; `deploy/sync.sh` and `deploy/backup.sh` call `docker compose exec` inside it so the archive stays in the host-mounted `data/` directory.

## Configuration

Copy `.env.example` to `.env` and edit as needed. All relative paths resolve against the repo root.

| Variable | Default | Purpose |
| --- | --- | --- |
| `HOST` / `PORT` | `127.0.0.1` / `8000` | Backend bind address/port. |
| `APP_ACCESS_TOKEN` | empty | Optional token for mobile/API access from non-loopback clients (`Authorization: Bearer <token>`, `X-App-Token` or `?token=`). |
| `DB_PATH` | `./data/garmin_vitals.db` | SQLite archive path. |
| `GARMIN_TOKEN_DIR` | `./.garmin_tokens` | Cached Garmin session tokens. |
| `LLM_PROVIDER` | `opencode-go` | AI brief provider: `opencode-go`, `ollama`, `gemini`, `openai`, `anthropic`. Chat always uses OpenCode Go. |
| `OPENCODE_API_KEY` / `OPENCODE_GO_MODEL` | empty / `deepseek-v4.1-flash` | Optional env fallback for the OpenCode Go key/model (normally saved from the app's Connect sheet). |
| `OPENCODE_HIDDEN_MODELS` | empty | Comma-separated model IDs to hide from the model picker. |
| `WEATHER_LAT` / `WEATHER_LON` / `WEATHER_CITY` | empty | Optional explicit location for weather/air quality. |
| `CORS_ORIGINS` | `*` | Allowed browser origins (the macOS app doesn't use CORS). |

See [`.env.example`](.env.example) for all options and comments.

## Privacy & safety

- **Local-first:** the SQLite archive, raw Garmin payloads, activities, weigh-ins and notes stay in `data/garmin_vitals.db` on your Mac or your own VM. Nothing is sent anywhere unless you run a sync (Garmin Connect / Open-Meteo) or trigger an AI evaluation/chat/analyze action.
- **Credentials:** Garmin passwords are never stored. Garmin session tokens live in `.garmin_tokens/` (git-ignored, `0600`, inside a `0700` directory). The OpenCode Go key lives in `data/chat_config.json` (git-ignored, `0600`) and is shown only as a masked hint in the API. `.env` is git-ignored.
- **AI data:** when you press Evaluate / Analyze or send a chat message, a compact snapshot of your local data for the selected window is sent to the selected AI provider. With Ollama it stays fully local.
- **Not medical advice:** Garmin Vitals is an informational recovery and training reflection tool, not a medical device. It does not diagnose or treat any condition. If something feels persistently off, talk to a qualified clinician.

## Notes & limitations

- **Where data lives:** `data/garmin_vitals.db` (git-ignored local SQLite, WAL mode). Back it up while the backend is stopped, or use the included online backup script. Deleting the database deletes your archive; deleting `.garmin_tokens/` disconnects Garmin.
- **Watch sensor limits:** metrics your watch/account doesn't report simply show `—`. For example, a Forerunner 170 has no skin-temperature sensor and the dashboard doesn't show skin temperature; SpO₂ appears only when Pulse Ox is enabled and Garmin actually records it. Garmin needs about three weeks of consistent overnight wear before HRV Status and Training Readiness produce full scores.
- **Uninstall (macOS services):** `macos-app/scripts/uninstall_services.sh --remove-app` (add `--remove-logs` to remove logs too).
- **Environment data:** Open-Meteo is free and needs no API key. Pollen data covers Europe only; air quality and weather availability vary by location.
- **Screenshots** in this README use the author's own Garmin data.

## Development & reference

- Full technical reference — database schema, every API endpoint, MCP tools, sync internals, AI provider details, deployment notes and troubleshooting — lives in **[AGENTS.md](AGENTS.md)**.
- Contributing guidelines: **[CONTRIBUTING.md](CONTRIBUTING.md)**.
- Security policy: **[SECURITY.md](SECURITY.md)**.
- HTTP API docs while the backend is running: <http://127.0.0.1:8000/docs>.
- Quick checks before pushing:

```bash
backend/.venv/bin/python -m py_compile backend/app/*.py backend/scripts/*.py
for f in backend/app/pwa/js/*.js backend/app/pwa/app.js backend/app/pwa/sw.js; do node --check "$f"; done
```

## License

[MIT](LICENSE) © Ali Murtaza Jaffery

Garmin and Garmin Connect are trademarks of Garmin Ltd. This project is an independent, unofficial integration and is not affiliated with or endorsed by Garmin.
