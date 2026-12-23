# Security Policy

Garmin Vitals is a local-first personal health project. Please help keep it that way.

## Reporting a vulnerability

**Do not open a public issue containing secrets or your health data.**

If you find a security issue (for example an authentication bypass, a way to reach the backend outside loopback/Tailscale, a stored XSS in the PWA, or a leak path for tokens/keys), report it privately:

- Use GitHub's **[Report a vulnerability](https://github.com/AliMurtazaJaffery/garmin-vitals/security/advisories/new)** (private security advisory) on this repository, or
- Contact the maintainer at the email listed on the GitHub profile [@AliMurtazaJaffery](https://github.com/AliMurtazaJaffery).

Please include the affected version/commit, a description of the issue, and reproduction steps using **fake** data. Never send real Garmin tokens, `.env` files, API keys, database backups or personal health records. I'll try to respond as soon as possible and credit reporters who want it.

## Scope

In scope:
- The FastAPI backend (`backend/app/`), including the access-token gate in `main.py`.
- The mobile PWA (`backend/app/pwa/`).
- The deployment files (`deploy/`, Docker, systemd units).
- The macOS app (`macos-app/`).

Out of scope:
- Vulnerabilities in Garmin Connect, OpenCode Go, Tailscale, Open-Meteo, Docker, or the host OS — report those upstream.
- Misconfiguration of your own server (for example exposing port 8000 publicly, skipping `APP_ACCESS_TOKEN` on a shared tailnet, or committing your `.env`).
- The fact that unencrypted local files are readable by anyone with access to your OS user account.

## How this project protects secrets

- `.env`, `data/`, `.garmin_tokens/` and all `*.db` files are git-ignored.
- Garmin passwords are never stored; only refreshable session tokens are saved (`0600` inside a `0700` directory).
- The OpenCode Go key is stored in `data/chat_config.json` (`0600`) and only ever returned masked (`oc_sk_••••…`) by the API.
- `APP_ACCESS_TOKEN` protects non-loopback `/api/*` requests when the backend is hosted on a server. Loopback requests (the local macOS app and scripts) are trusted, which is why the server must bind publicly only behind a private network such as Tailscale.
- Docker Compose publishes `127.0.0.1:8000` only — never expose it through a public reverse proxy or open firewall rule.

## Supported versions

The `main` branch receives fixes. There are no versioned releases yet.
