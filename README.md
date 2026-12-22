# Garmin Vitals

**A private, local-first Garmin health dashboard for macOS — built to analyze your health, apply AI to it, and actually improve.**

Garmin Vitals pulls your Garmin Connect history into a local SQLite archive, turns it into a clean tabbed dashboard, and layers AI on top of your real data. See long-term trends, ask questions about your own numbers, and get practical recovery and training guidance — all from a native macOS menu bar app.

> Informational only — not medical advice or diagnosis.

## Why I built it

I trialled the paid version of Strava and liked it — but I didn't want to pay for it. I also wanted a way to analyze my runs and build a plan to prepare for longer runs if I wanted to, and to put an LLM over my own health data so I could understand myself better and plan things better. I also felt the Garmin Connect app wasn't very intuitive: it didn't have enough analysis, and a lot of the data wasn't displayed properly.

Garmin Vitals is my answer to all of that: a local-first dashboard with the analysis I wanted, my Garmin data shown clearly, and an LLM layered over my archive to help me analyze my runs, plan for longer runs, understand myself better and plan better.

## Screenshots

| Today at a Glance | Current Values |
| :---: | :---: |
| ![Today at a Glance](docs/screenshots/today.jpg) | ![Current Values](docs/screenshots/current.jpg) |
| **Trends (own interval tabs, per-chart AI Analyze)** | **Averages by Interval (single tabbed card)** |
| ![Trends](docs/screenshots/trends.jpg) | ![Averages by Interval](docs/screenshots/averages.jpg) |
| **Activities (type tabs, breakdown, per-session AI)** | **AI Recovery Brief + Chat** |
| ![Activities](docs/screenshots/activities.jpg) | ![AI Recovery Brief and Chat](docs/screenshots/ai.jpg) |

## What it does

- **Keeps your whole history locally** — one-time backfill pulls every available Garmin day + all activities, sleep stages, HRV, Body Battery, stress, training load, VO₂ max, respiration, SpO₂ (if recorded), weight, personal records and race predictions into `data/garmin_vitals.db` on your Mac. Normal Sync only refreshes the latest 14 days and never deletes older data.
- **Focused tabs instead of one endless page** — Today, Current, Averages, Trends, History, Activities, AI, Notes. Intervals live only inside the sections that use them (stock-style text tabs).
- **AI over your entire archive** — the AI Recovery Brief and Ask Garmin Vitals chat read a compact snapshot of your full archive by default. You can narrow the AI context window or just name a period in chat (`in September`, `last 60 days`, `last week`, `from 2026-11-01 to 2026-11-15`, `all time`).
- **Contextual Analyze buttons** — every Trends chart, the Averages card, each Current Values section, History & Records and every individual activity has a **✨ Analyze** button for a focused, data-backed AI takeaway.
- **Activity breakdown** — filter by Running, Tennis, Padel, Strength, Swimming, Walking, etc.; see totals, averages, charts and AI coaching per type.
- **Explainable metrics** — every health stat has an `ⓘ` button explaining what it means and how to read the number (Body Battery, HRV, stress zones, sleep stages, ACWR, VO₂ max, …).
- **Private by design** — data stays in local SQLite; Garmin credentials are never stored; keys are never committed.

## Requirements

- macOS 14+ (Apple Silicon recommended)
- Python 3.10+ (3.13 tested)
- Swift 5.9+ toolchain — full Xcode or Command Line Tools
- A Garmin Connect account with a watch that syncs to Garmin Connect
- **OpenCode Go** subscription + Console API key for AI (optional Ollama/Gemini/OpenAI/Anthropic keys can power the AI brief via `.env`; chat uses OpenCode Go)

## Quick start (for your own Mac)

```bash
# 1. Clone the repo (or your fork)
git clone <your-repo-url> garmin-vitals
cd garmin-vitals

# 2. Create local config (defaults work: LLM_PROVIDER=opencode-go)
cp .env.example .env

# 3. Create the backend virtualenv and install dependencies
python3 -m venv backend/.venv
backend/.venv/bin/pip install -r backend/requirements.txt

# 4. Build the app and install auto-start services (no sudo)
cd macos-app
./scripts/install_services.sh
```

`install_services.sh` builds `GarminVitalsBar.app` into `/Applications`, installs two per-user LaunchAgents (backend API + menu bar app start at login and stay alive), starts both, and checks `/api/health`. On Command Line Tools–only Macs the build script auto-selects a compatible SDK.

**Prefer to run manually instead of installing services?**

```bash
# Terminal 1 — backend
cd backend && .venv/bin/uvicorn app.main:app --reload

# Terminal 2 — macOS app
cd macos-app && swift run
```

### First run (inside the app)

1. **Connect Garmin** — click the heart icon in the menu bar → **Connect Garmin** (or the person icon in the dashboard). Enter your Garmin email/password; if MFA is requested, enter the code in the same sheet. Your password is never stored.
2. **Sync** — pulls the latest 14 days.
3. **Backfill history** — gear icon → **Backfill All Garmin History**. Pulls every available day and all activities/records (~1 minute; most of that is Garmin login).
4. **Connect AI** — open the **AI** tab → **Connect OpenCode Go**, paste a Console API key (`oc_sk_…`, Models only) and pick a model. Press **Evaluate** there for your AI Recovery Brief, or ask the chat anything.
5. **Explore** — Trends, Averages, History and Activities each have their own interval/category tabs and **✨ Analyze** buttons. Every stat has an `ⓘ` explainer.

## Notes

- **Where data lives:** `data/garmin_vitals.db` (local SQLite, git-ignored), Garmin session tokens in `.garmin_tokens/` (0600 in a 0700 dir), OpenCode Go key in `data/chat_config.json` (0600). Back up the database by copying it while the backend is stopped; deleting it deletes your archive.
- **Watch sensor limits:** metrics the watch/account doesn’t report simply show `—`. For example, Forerunner 170 has no skin-temperature sensor (skin temperature is not shown), and SpO₂ appears only when Pulse Ox is enabled and recorded.
- **Uninstall services:** `macos-app/scripts/uninstall_services.sh --remove-app` (add `--remove-logs` to remove logs too).

## Detailed technical reference

Full architecture, database schema, API/MCP reference, configuration, provider setup, troubleshooting and development notes live in [AGENTS.md](AGENTS.md).
