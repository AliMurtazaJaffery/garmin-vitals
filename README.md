# Garmin Vitals

**A private, local-first Garmin health dashboard and AI recovery analyst — for macOS and your iPhone.**

[![License](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Backend](https://img.shields.io/badge/backend-Python%203.10%2B%20%C2%B7%20FastAPI%20%C2%B7%20SQLite-3776AB.svg)](backend/requirements.txt)
[![macOS app](https://img.shields.io/badge/macOS%2014%2B-SwiftUI%20%C2%B7%20Swift%20Charts-000000.svg)](macos-app/Package.swift)
[![Mobile](https://img.shields.io/badge/iPhone-installable%20PWA-34C759.svg)](deploy/SETUP_GUIDE.md)
[![CI](https://github.com/AliMurtazaJaffery/garmin-vitals/actions/workflows/ci.yml/badge.svg)](https://github.com/AliMurtazaJaffery/garmin-vitals/actions/workflows/ci.yml)

Garmin Vitals pulls your Garmin Connect history into a local SQLite archive, turns it into a clean tabbed dashboard (native macOS menu bar app **and** an installable iPhone Home Screen app), and layers AI over your real data — so you can see long-term trends, understand your recovery and plan training with actual numbers.

> Informational only — not medical advice or diagnosis.

## Screenshots

| Today at a Glance | Current Values |
| :---: | :---: |
| ![Today at a Glance](docs/screenshots/today.jpg) | ![Current Values](docs/screenshots/current.jpg) |
| **Trends (per-chart AI Analyze)** | **Averages by Interval** |
| ![Trends](docs/screenshots/trends.jpg) | ![Averages by Interval](docs/screenshots/averages.jpg) |
| **Activities (type tabs, per-session AI)** | **AI Recovery Brief + Chat** |
| ![Activities](docs/screenshots/activities.jpg) | ![AI Recovery Brief and Chat](docs/screenshots/ai.jpg) |

**Mobile PWA (iPhone Home Screen, served by the same backend at `/app/`):**

<p align="center">
  <img src="docs/screenshots/mobile-pwa.jpg" alt="Garmin Vitals mobile PWA" width="380">
</p>

<sub>Screenshots use the author's own Garmin data. Your archive stays on your own machine or server.</sub>

## Why I built it

I wanted run analysis and longer-run planning without another subscription, a better way to see my Garmin data, and an LLM over my own history to understand recovery and long-term trends.

## Features

- **macOS menu bar app** — native SwiftUI popover + full dashboard window (Swift Charts), auto-refresh, in-app Garmin sign-in/reconnect with MFA.
- **iPhone PWA** — installable Home Screen app with Today, Current, Averages, Trends, History, Activities, AI chat and Notes. Run it locally or host it on a free always-on VM privately over Tailscale ([guide](deploy/SETUP_GUIDE.md)).
- **Whole history archive** — one backfill pulls every available day, activity, sleep stage, HRV, Body Battery, stress, training load, VO₂ Max, respiration, SpO₂ (if recorded), weight, personal record and race prediction into `data/garmin_vitals.db`.
- **AI over your archive** — AI Recovery Brief and streaming **Ask Garmin Vitals** chat grounded in a compact snapshot of your real data, with natural-language date ranges and **✨ Analyze** buttons on charts, averages, activities and individual sessions. Uses OpenCode Go by default (Ollama, Gemini, OpenAI or Anthropic optional for the brief).
- **Activities** — type tabs, summaries, charts and AI coaching; each session has a GPS route map, laps/splits, HR zones, conditions, weather-adjusted pace and locally computed best efforts (1 km → marathon).
- **Environment & Air** — weather, air quality and pollen joined to your vitals, with same-day correlations ([details](AGENTS.md#environment--air-activity-details-and-best-efforts)).
- **Personal baselines** — trailing-90-day outlier badges and an `ⓘ` explainer on every metric.
- **OpenCode MCP** — exposes your archive and AI tools to [OpenCode](https://opencode.ai) directly.
- **Private by design** — data stays in local SQLite; Garmin passwords are never stored; tokens and API keys are `0600`, git-ignored files.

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

**Docker is optional and only used for the always-on VM** — local macOS use runs natively (Python venv + LaunchAgents). The container is the same `backend/` code packaged with `python:3.13-slim`; it publishes only `127.0.0.1:8000` and keeps data on the host via bind mounts. See [AGENTS.md](AGENTS.md#architecture--deployment) for details.

## Quick start (macOS)

Requirements: macOS 14+, Python 3.10+, Swift 5.9+ (Xcode or Command Line Tools), a Garmin Connect account. Docker is **not** required.

```bash
git clone https://github.com/AliMurtazaJaffery/garmin-vitals.git
cd garmin-vitals
cp .env.example .env

python3 -m venv backend/.venv
backend/.venv/bin/pip install -r backend/requirements.txt

cd macos-app && ./scripts/install_services.sh
```

`install_services.sh` builds `GarminVitalsBar.app` into `/Applications`, installs auto-start LaunchAgents for the backend and menu bar app, and verifies `/api/health`. Prefer running manually? Run `cd backend && .venv/bin/uvicorn app.main:app --reload` and `cd macos-app && swift run` in two terminals.

**Then, in the app:**

1. **Connect Garmin** (heart icon → Connect Garmin) — enter your email/password and MFA code if asked; your password is never stored.
2. **Sync** — refreshes the latest 14 days.
3. **Backfill history** (gear icon → **Backfill All Garmin History**) — pulls every available day and activity.
4. **Connect AI** (AI tab → **Connect OpenCode Go**) — paste a Console API key (`oc_sk_…`, Models only) and pick a model, then **Evaluate** or start chatting.

The mobile PWA is served locally at <http://127.0.0.1:8000/app/>. For the iPhone/always-on setup, follow **[deploy/SETUP_GUIDE.md](deploy/SETUP_GUIDE.md)**.

## Documentation

- **[AGENTS.md](AGENTS.md)** — full technical reference: architecture, database schema, API endpoints, MCP tools, configuration, deployment, troubleshooting and limitations.
- **[deploy/SETUP_GUIDE.md](deploy/SETUP_GUIDE.md)** — Oracle Cloud Always Free VM + Docker Compose + Tailscale Serve + iPhone Home Screen guide.
- **[.env.example](.env.example)** — configuration options.
- **[CONTRIBUTING.md](CONTRIBUTING.md)** · **[SECURITY.md](SECURITY.md)** · **[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)**
- Running API docs: <http://127.0.0.1:8000/docs>.

## License

[MIT](LICENSE) © Ali Murtaza Jaffery

Garmin and Garmin Connect are trademarks of Garmin Ltd. This project is an independent, unofficial integration and is not affiliated with or endorsed by Garmin.
