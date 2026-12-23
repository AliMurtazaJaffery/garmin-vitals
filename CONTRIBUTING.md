# Contributing to Garmin Vitals

Thanks for wanting to improve Garmin Vitals! This is a private, single-server personal health project — contributions that keep it private, honest and useful are very welcome.

## Ground rules

- **Never commit real health data, credentials or keys.** `.env`, `data/`, `.garmin_tokens/`, `*.db` and `data/chat_config.json` are git-ignored — keep it that way. Use fake/synthetic values in tests, issues, screenshots and PRs.
- **Be honest about metrics.** This project is informational only and must never diagnose, treat or give medical advice. Keep AI prompts and UI copy grounded and non-medical.
- **Don't break the data archive.** Syncs merge into existing rows and never delete history. Schema changes must be additive (`db.init_db()` upgrades existing installs automatically).
- **Keep dependencies light.** The backend uses plain `httpx` calls rather than provider SDKs; the PWA has no build step.

## Getting set up

See the **Quick start** in [README.md](README.md), and [AGENTS.md](AGENTS.md) for the full architecture, API and schema reference.

```bash
cp .env.example .env
python3 -m venv backend/.venv
backend/.venv/bin/pip install -r backend/requirements.txt

# Backend (terminal 1)
cd backend && .venv/bin/uvicorn app.main:app --reload

# macOS app (terminal 2)
cd macos-app && swift run

# PWA locally
open http://127.0.0.1:8000/app/
```

## Before opening a PR

Run the same checks CI runs:

```bash
backend/.venv/bin/python -m py_compile backend/app/*.py backend/scripts/*.py
for f in backend/app/pwa/js/*.js backend/app/pwa/app.js backend/app/pwa/sw.js; do node --check "$f"; done
```

For macOS app changes:

```bash
cd macos-app
swift build
./scripts/build_app.sh --install   # if you want to install/refresh the app locally
```

On Command Line Tools–only Macs, prefix the Swift commands with `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.2.sdk` (see README / AGENTS.md).

If you touch the PWA, also open `/app/` in a browser and check the affected tabs for console errors — and bump the cache name in `backend/app/pwa/sw.js` when you change the app shell so installed phones pick up the update.

## Pull requests

- Keep changes focused; describe **what** changed and **why**, and mention any watch/account limitations you hit.
- Update `README.md` for user-facing features and `AGENTS.md` for architecture/API changes.
- Note anything you couldn't test (for example a specific watch model or deployment path).
- By contributing, you agree your changes are licensed under the project's [MIT License](LICENSE).

## Ideas / roadmap

Open an issue to discuss before starting anything large. Useful areas:

- More chart/AI insights and better trend summaries.
- Additional watch/device compatibility (graceful `—` handling for metrics a watch doesn't report).
- Accessibility and PWA polish.
- Documentation, translations and deployment recipes (other free hosts, Raspberry Pi, etc.).

Please follow the [Code of Conduct](CODE_OF_CONDUCT.md) in all project spaces.
