# Garmin Vitals

**A private, single-server Garmin health dashboard and AI recovery analyst — for macOS and your iPhone.**

[![License](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Backend](https://img.shields.io/badge/backend-Python%203.10%2B%20%C2%B7%20FastAPI%20%C2%B7%20SQLite-3776AB.svg)](backend/requirements.txt)
[![macOS app](https://img.shields.io/badge/macOS%2014%2B-SwiftUI%20%C2%B7%20Swift%20Charts-000000.svg)](macos-app/Package.swift)
[![Mobile](https://img.shields.io/badge/iPhone-installable%20PWA-34C759.svg)](deploy/SETUP_GUIDE.md)
[![CI](https://github.com/AliMurtazaJaffery/garmin-vitals/actions/workflows/ci.yml/badge.svg)](https://github.com/AliMurtazaJaffery/garmin-vitals/actions/workflows/ci.yml)

Garmin Vitals runs one always-on server that keeps your complete Garmin Connect history in a single SQLite archive and serves every client from it: the native macOS menu bar app, the installable iPhone Home Screen app, and MCP tools for OpenCode. It turns your real numbers into a clean tabbed dashboard and layers AI recovery analysis on top.

> Informational only — not medical advice or diagnosis.

## Screenshots

| Today at a Glance | Current Values |
| :---: | :---: |
| ![Today at a Glance](docs/screenshots/today.jpg) | ![Current Values](docs/screenshots/current.jpg) |
| **Trends (per-chart AI Analyze)** | **Averages by Interval** |
| ![Trends](docs/screenshots/trends.jpg) | ![Averages by Interval](docs/screenshots/averages.jpg) |
| **Activities (type tabs, per-session AI)** | **AI Recovery Brief + Chat** |
| ![Activities](docs/screenshots/activities.jpg) | ![AI Recovery Brief and Chat](docs/screenshots/ai.jpg) |

**Mobile PWA (iPhone Home Screen, served by the same server at `/app/`):**

<p align="center">
  <img src="docs/screenshots/mobile-pwa.jpg" alt="Garmin Vitals mobile PWA" width="380">
</p>

<sub>Screenshots use the author's own Garmin data. Your archive stays on your own server.</sub>

## Why I built it

I wanted to analyze long-term trends and plan training without another subscription or another silo: one private server that holds my whole Garmin history, powers a real dashboard on my Mac and iPhone, and lets an LLM reason over my own data.

## Features

- **One canonical server, one archive** — a single FastAPI + SQLite instance on an always-on Oracle Always Free ARM VM, published only on loopback and reached privately over Tailscale Serve. Every client reads and writes the same database.
- **macOS menu bar app** — native SwiftUI popover + full dashboard window (Swift Charts), online thin client pointed at your server, auto-refresh, in-app Garmin sign-in/reconnect with MFA.
- **iPhone PWA** — installable Home Screen app with Today, Current, Averages, Trends, History, Activities, AI chat and Notes.
- **Whole history archive** — one fresh backfill pulls every available day, activity, sleep stage, HRV, Body Battery, stress, training load, VO₂ Max, respiration, SpO₂ (if recorded), weight, personal record and race prediction into SQLite.
- **AI over your archive** — AI Recovery Brief and streaming **Ask Garmin Vitals** chat grounded in a compact snapshot of your real data, with natural-language date ranges and **✨ Analyze** buttons on charts, averages, activities and individual sessions. Uses OpenCode Go by default (Ollama, Gemini, OpenAI or Anthropic optional for the brief).
- **Activities** — type tabs, summaries, charts and AI coaching; each session has a GPS route map, laps/splits, HR zones, conditions, weather-adjusted pace and server-computed best efforts (1 km → marathon).
- **Environment & Air** — weather, air quality and pollen joined to your vitals, with same-day correlations ([details](AGENTS.md#environment--air-activity-details-and-best-efforts)).
- **Personal baselines** — trailing-90-day outlier badges and an `ⓘ` explainer on every metric.
- **OpenCode MCP** — the same server exposes your archive and actions to [OpenCode](https://opencode.ai) at `/mcp` over MCP Streamable HTTP, so OpenCode reads the live VM archive instead of a stale local copy.
- **Private by design** — Tailscale tailnet membership is the access boundary (no public ports, no separate API token UI). Garmin passwords are never stored; tokens and API keys are `0600`, git-ignored files on the server; a daily same-disk SQLite backup runs on the VM.

## Architecture

```mermaid
flowchart LR
    Mac["macOS menu bar app<br/>SwiftUI + Swift Charts<br/>(online thin client)"] -->|"HTTPS · Tailscale Serve"| Container
    Phone["iPhone PWA<br/>Home Screen"] -->|"HTTPS · Tailscale Serve"| Container
    Agent["OpenCode MCP<br/>(remote /mcp)"] -->|"HTTPS · Tailscale Serve"| Container

    subgraph VM["Always-on VM (Oracle Free ARM) · Docker Compose"]
        Container["garmin-vitals container<br/>FastAPI + PWA /app/ + MCP /mcp"]
        Container <-->|"bind-mounted data/<br/>+ .garmin_tokens/"| DB[("Single SQLite archive<br/>data/garmin_vitals.db")]
        Timer["systemd timers<br/>sync every 30 min · backup daily"] -.->|"docker compose exec"| Container
    end

    Container <-->|"Garmin Connect · Open-Meteo"| Net["External APIs"]
    Container -.->|"Evaluate · Analyze · Chat"| LLM["OpenCode Go<br/>or Ollama / Gemini / OpenAI / Anthropic"]
```

- **Server:** `backend/` is packaged by `deploy/Dockerfile` (`python:3.13-slim`) and run by `deploy/docker-compose.yml`; the container publishes only `127.0.0.1:8000` and bind-mounts `data/` and `.garmin_tokens/`. Tailscale Serve terminates private HTTPS and proxies to that loopback port.
- **Clients:** the macOS app (`macos-app/`, SwiftUI + Swift Charts) stores only the server URL. The PWA is served by the same container at `/app/` (root `/` redirects there). OpenCode points at `https://<vm>.<tailnet>.ts.net/mcp`.
- **Automation:** systemd timers on the VM run a 30-minute Garmin sync and a daily online SQLite backup into `data/backups/`.
- **Local development:** the backend can still be run manually on a Mac from `backend/` with a Python venv; this is for development only, not the production client path.

## Quick start (single-server setup)

Requirements: an Oracle Cloud Always Free account, Tailscale account, this repo, and an OpenCode Go Console API key (`oc_sk_…`, Models only). The Mac needs macOS 14+ and a Swift 5.9+ toolchain.

1. **Provision the always-on VM** — create the Oracle Free ARM VM, install Docker + Tailscale, clone the repo to `/opt/garmin-vitals`, create `.env`, and start the container. Follow **[deploy/SETUP_GUIDE.md](deploy/SETUP_GUIDE.md)** step by step (Docker Compose build, Tailscale Serve HTTPS, 30-min sync timer, nightly backup timer).
2. **Connect Garmin and backfill on the VM** — sign in once with `scripts/garmin_login.py` inside the container (or the app/PWA sign-in sheet), then run a fresh full backfill (`./deploy/sync.sh 0 --full`) so the VM archive holds every available day and activity.
3. **Connect OpenCode Go** — in the PWA or macOS app, paste your Console API key, pick a model, and run **Evaluate** or start chatting. The key and selected model live on the VM.
4. **Install the macOS app as a thin client** — with Tailscale connected on the Mac:
   ```bash
   ./macos-app/scripts/install_services.sh \
     --server-url https://garmin-vitals.<your-tailnet>.ts.net
   ```
   This builds and installs `/Applications/GarminVitalsBar.app`, saves the server URL, installs only the menu bar LaunchAgent, and retires any old local backend LaunchAgent. You can also install without `--server-url` and paste the URL into the app's Settings.
5. **Open the iPhone PWA** — with Tailscale on, open `https://garmin-vitals.<your-tailnet>.ts.net/app/` in Safari, confirm your data loads, then **Share → Add to Home Screen**.
6. **Give OpenCode the live MCP archive** — export `GARMIN_VITALS_URL=https://garmin-vitals.<your-tailnet>.ts.net` in the shell that launches OpenCode, then run `opencode mcp list` from this repo. The checked-in `opencode.json` connects remotely to `{env:GARMIN_VITALS_URL}/mcp`.

## Documentation

- **[AGENTS.md](AGENTS.md)** — full technical reference: architecture, database schema, API endpoints, MCP tools, configuration, deployment, troubleshooting and limitations.
- **[deploy/SETUP_GUIDE.md](deploy/SETUP_GUIDE.md)** — VM deployment walkthrough: Docker Compose, Garmin sign-in + fresh backfill, timers, Tailscale Serve, macOS thin client, OpenCode remote MCP and iPhone Home Screen.
- **[.env.example](.env.example)** — server configuration options.
- **[CONTRIBUTING.md](CONTRIBUTING.md)** · **[SECURITY.md](SECURITY.md)** · **[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)**
- Running API docs (on the server or via its loopback URL): `http://127.0.0.1:8000/docs`.

## License

[MIT](LICENSE) © Ali Murtaza Jaffery

Garmin and Garmin Connect are trademarks of Garmin Ltd. This project is an independent, unofficial integration and is not affiliated with or endorsed by Garmin.
