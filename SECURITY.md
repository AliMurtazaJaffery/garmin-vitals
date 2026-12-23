# Security Policy

Garmin Vitals is a private, single-server personal health project. Please help keep it that way.

## Reporting a vulnerability

**Do not open a public issue containing secrets or your health data.**

If you find a security issue (for example an access-control bypass, a way to reach the backend outside the private Tailscale Serve proxy, a stored XSS in the PWA, or a leak path for tokens/keys), report it privately:

- Use GitHub's **[Report a vulnerability](https://github.com/AliMurtazaJaffery/garmin-vitals/security/advisories/new)** (private security advisory) on this repository, or
- Contact the maintainer at the email listed on the GitHub profile [@AliMurtazaJaffery](https://github.com/AliMurtazaJaffery).

Please include the affected version/commit, a description of the issue, and reproduction steps using **fake** data. Never send real Garmin tokens, `.env` files, API keys, database backups or personal health records. I'll try to respond as soon as possible and credit reporters who want it.

## Scope

In scope:
- The FastAPI backend (`backend/app/`), including the API routes and the MCP endpoint at `/mcp`.
- The mobile PWA (`backend/app/pwa/`).
- The deployment files (`deploy/`, Docker, systemd units, Tailscale Serve setup).
- The macOS app (`macos-app/`).

Out of scope:
- Vulnerabilities in Garmin Connect, OpenCode Go, Tailscale, Open-Meteo, Docker, or the host OS — report those upstream.
- Misconfiguration of your own server (for example publishing port 8000 publicly, exposing the VM without Tailscale, sharing your tailnet, or committing your `.env`).
- The fact that unencrypted server files are readable by anyone with access to your VM user account.

## How this project protects secrets

- `.env`, `data/`, `.garmin_tokens/`, `data/backups/` and all `*.db` files are git-ignored.
- Garmin passwords are never stored; only refreshable session tokens are saved on the VM (`0600` inside a `0700` directory).
- The OpenCode Go key is stored on the VM in `data/chat_config.json` (`0600`) and only ever returned masked (`oc_sk_••••…`) by the API.
- Access is limited to devices signed in to your Tailscale tailnet. The container publishes only `127.0.0.1:8000` on the VM, and Tailscale Serve terminates private HTTPS in front of it. There is no separate API token gate or token UI; never expose the backend through a public reverse proxy or open firewall rule.
- The macOS app is an online thin client and stores only the server URL locally.

## Supported versions

The `main` branch receives fixes. There are no versioned releases yet.
