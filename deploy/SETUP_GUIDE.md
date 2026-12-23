# Single-server deployment — Oracle Always Free VM + Tailscale + macOS app + iPhone PWA + MCP

This guide makes **one always-on VM** the canonical Garmin Vitals server and database owner. It runs the FastAPI backend, SQLite archive, mobile PWA and remote MCP endpoint in a single Docker container, reached only through your private Tailscale tailnet. The macOS menu bar app becomes an **online-only thin client** pointed at that server, and OpenCode points at the remote `/mcp` endpoint so it reads the live VM archive.

**Cost:** $0/month for Oracle Always Free compute + Tailscale Free, beyond your existing OpenCode Go subscription.

**Architecture**

```text
Mac menu bar app  ──┐
iPhone PWA        ──┼── Tailscale Serve (private HTTPS) ──▶ Oracle Free ARM VM
OpenCode MCP      ──┘                                          │
                                                               ├─ Docker: FastAPI + SQLite + PWA /app/ + MCP /mcp
                                                               ├─ Bind mounts: data/, .garmin_tokens/
                                                               ├─ systemd timer: Garmin sync every 30 min
                                                               └─ systemd timer: nightly same-disk SQLite backup
```

- **One canonical database:** `data/garmin_vitals.db` on the VM serves the macOS app, iPhone PWA and MCP. No Mac backend and no second database.
- **Tailscale is the access boundary:** the container publishes only `127.0.0.1:8000`; Tailscale Serve gives it a private HTTPS URL reachable only by devices signed in to your tailnet. There is no separate API token UI or token setup.
- **Fresh archive on the VM:** sign in to Garmin on the VM and run a full backfill there. Old local Mac notes/evaluations/tokens/database are not migrated. Backups are a nightly online SQLite copy on the same VM disk (`data/backups/`, keeps 14).
- **Garmin tokens + OpenCode Go key stay on the VM** (`0600`, git-ignored) and are never committed. AI calls leave the VM only when you Evaluate / Analyze / chat.
- **Informational only** — not medical advice or diagnosis.

---

## What you need

1. An **Oracle Cloud Free Tier** account (credit card for identity verification only; Always Free resources are not charged).
2. A **Tailscale** account (free personal plan) with the Tailscale app on your iPhone and Mac.
3. The repo available to the VM (private GitHub repo clone, or `rsync` from your Mac — both shown below).
4. An **OpenCode Go API key** (`oc_sk_…`, permission **Models only**) from <https://opencode.ai/console> → API keys.
5. On the Mac: macOS 14+, Swift 5.9+ toolchain (Xcode or Command Line Tools), Tailscale connected, and OpenCode if you want MCP.

---

## Step 1 — Create the Oracle Cloud Always Free VM

1. Sign in to <https://cloud.oracle.com> → **Compute → Instances → Create instance**.
2. **Name:** `garmin-vitals`.
3. **Image:** **Ubuntu 24.04** (or 22.04).
4. **Shape:** **Ampere → VM.Standard.A1.Flex** (ARM, Always Free). Recommended: **1 OCPU, 6 GB memory** (well within the Always Free 4 OCPU / 24 GB allowance).
   - If ARM capacity is unavailable in your region/AD, try another availability domain, or use **VM.Standard.E2.1.Micro** (AMD, 1/8 OCPU, 1 GB) with 2 GB swap:
     ```bash
     sudo fallocate -l 2G /swapfile && sudo chmod 600 /swapfile && sudo mkswap /swapfile && sudo swapon /swapfile
     echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
     ```
5. **Networking:** keep the default VCN; **assign a public IPv4 address** (needed for outbound updates/SSH). Do **not** add ingress rules for port 8000 — none are needed.
6. **SSH keys:** paste your public key (`~/.ssh/id_ed25519.pub`) or let Oracle generate a key pair and download the private key. Note the public IP.
7. **Boot volume:** default (~50 GB) is fine (Always Free includes 200 GB total).
8. Click **Create** and wait for **RUNNING**. Connect from your Mac:
   ```bash
   ssh -i ~/.ssh/<your-key> ubuntu@<VM_PUBLIC_IP>
   ```

> The Oracle Security List can stay closed except SSH (22, ideally restricted to your IP). Tailscale makes **outbound** connections only, so no inbound ports are needed for the phone, Mac or MCP clients.

---

## Step 2 — Install Docker, git and helpers on the VM

Run on the VM (as `ubuntu`):

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl git

# Docker's official apt repo
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
  | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

# Use docker without sudo
sudo usermod -aG docker ubuntu
newgrp docker        # or exit SSH and reconnect
docker compose version
```

Docker is enabled at boot by default, and the compose service uses `restart: unless-stopped`, so both the engine and container come back after a VM reboot.

---

## Step 3 — Get the project onto the VM

**Option A — git repo (recommended for updates):**

```bash
sudo mkdir -p /opt/garmin-vitals
sudo chown ubuntu:ubuntu /opt/garmin-vitals
git clone https://github.com/<you>/garmin-vitals.git /opt/garmin-vitals
cd /opt/garmin-vitals
```

**Option B — copy directly from your Mac** (run on your Mac, from the repo root; includes uncommitted changes):

```bash
ssh -i ~/.ssh/<your-key> ubuntu@<VM_PUBLIC_IP> 'sudo mkdir -p /opt/garmin-vitals && sudo chown ubuntu:ubuntu /opt/garmin-vitals'
rsync -av \
  --exclude '.git' --exclude 'backend/.venv' --exclude 'macos-app/build' \
  --exclude 'data' --exclude '.garmin_tokens' --exclude '.env' \
  -e "ssh -i ~/.ssh/<your-key>" \
  ./ ubuntu@<VM_PUBLIC_IP>:/opt/garmin-vitals/
```

Both `/opt/garmin-vitals` and the systemd units in `deploy/systemd/` assume this path and user `ubuntu` (uid 1000). If your user/uid differs, adjust the unit files and set `GV_UID`/`GV_GID` when running compose.

---

## Step 4 — Configure `.env` on the VM

```bash
cd /opt/garmin-vitals
cp .env.example .env
chmod 600 .env
nano .env
```

Recommended values:

```dotenv
HOST=127.0.0.1                 # compose overrides to 0.0.0.0 inside the container
PORT=8000
LLM_PROVIDER=opencode-go
```

- Access is governed by Tailscale tailnet membership — do not expose port 8000 publicly.
- Leave `GARMIN_EMAIL` / `GARMIN_PASSWORD` blank; sign in once with `scripts/garmin_login.py` (or the app/PWA sign-in sheet) and cached tokens persist in `.garmin_tokens/`.
- You can also set `OPENCODE_API_KEY=oc_sk_…` in `.env`, or connect the key in the PWA/macOS settings sheet; that saves `data/chat_config.json` on the VM.
- Optional weather/air location override: `WEATHER_LAT` / `WEATHER_LON` (or set a city in Settings → Environment Location).

Create the bind-mounted data directories:

```bash
mkdir -p data .garmin_tokens
chmod 700 .garmin_tokens
```

---

## Step 5 — Build and start the container

```bash
cd /opt/garmin-vitals
docker compose -f deploy/docker-compose.yml up -d --build
docker compose -f deploy/docker-compose.yml ps
curl -s http://127.0.0.1:8000/api/health
```

Expected: container `running (healthy)` and health JSON like `{"status":"ok", ... "has_garmin_tokens":false}`.

What the compose file does:
- Builds `deploy/Dockerfile` (`python:3.13-slim` + `backend/requirements.txt` + backend code + PWA).
- Mounts `./data` → `/srv/garmin-vitals/data` (SQLite DB, chat config, backups) and `./.garmin_tokens` → `/srv/garmin-vitals/.garmin_tokens`.
- Publishes **only** `127.0.0.1:8000:8000` (not reachable from the internet).
- Runs as your host uid/gid (`${GV_UID:-1000}:${GV_GID:-1000}`), so files stay owned by `ubuntu`.
- Serves the API at `/api/*`, the mobile PWA at `/app/`, and remote MCP Streamable HTTP at `/mcp`.

---

## Step 6 — Connect Garmin once, then fresh full backfill

**Sign in on the VM** (tokens save to `.garmin_tokens/` on the host and persist across restarts):

```bash
cd /opt/garmin-vitals
docker compose -f deploy/docker-compose.yml exec garmin-vitals \
  python scripts/garmin_login.py
```

Enter your Garmin email + password; if Garmin asks for a verification code, enter it at the prompt. You should see `✓ Logged in. Garmin tokens saved`.

**Backfill the whole archive from scratch** (about a minute; most of it is Garmin login/token refresh):

```bash
./deploy/sync.sh 0 --full
```

Or do it from the PWA/app later: **Settings → Backfill All Garmin History**. Normal syncs refresh the last 14 days and merge into SQLite; nothing is deleted. This is a fresh canonical archive — old notes/evaluations from a local Mac database are not migrated.

Check the archive without printing secrets:

```bash
curl -s http://127.0.0.1:8000/api/health; echo
curl -s http://127.0.0.1:8000/api/garmin/status; echo
curl -s http://127.0.0.1:8000/api/insights | head -c 300; echo
```

---

## Step 7 — Schedule automatic sync + nightly same-disk backups

The repo includes systemd units (`deploy/systemd/`):

| Unit | Schedule | Action |
| --- | --- | --- |
| `garmin-vitals-sync.timer` → `.service` | every 30 min (`RandomizedDelaySec=60`) | `./deploy/sync.sh` → `sync_job.py` (last 14 days) |
| `garmin-vitals-backup.timer` → `.service` | daily 03:30 + up to 5 min jitter | `./deploy/backup.sh` → online SQLite backup into `data/backups/`, keeps 14 |

Install and start them:

```bash
cd /opt/garmin-vitals
sudo cp deploy/systemd/garmin-vitals-*.service deploy/systemd/garmin-vitals-*.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now garmin-vitals-sync.timer garmin-vitals-backup.timer

systemctl list-timers 'garmin-vitals*' --all
```

Run the sync once immediately and inspect logs:

```bash
sudo systemctl start garmin-vitals-sync.service
journalctl -u garmin-vitals-sync.service -n 40 --no-pager
```

Test a backup now:

```bash
./deploy/backup.sh
ls -lh data/backups/
```

Backups land in `/opt/garmin-vitals/data/backups/garmin_vitals-YYYYMMDD-HHMMSS.db` on the same VM disk. For now that is sufficient; download a copy occasionally if you want off-VM protection.

**Restore a backup** (if ever needed):

```bash
cd /opt/garmin-vitals
docker compose -f deploy/docker-compose.yml stop garmin-vitals
rm -f data/garmin_vitals.db-wal data/garmin_vitals.db-shm
cp data/backups/garmin_vitals-<timestamp>.db data/garmin_vitals.db
docker compose -f deploy/docker-compose.yml start garmin-vitals
```

> Prefer cron? The scripts work the same: `*/30 * * * * /opt/garmin-vitals/deploy/sync.sh >> /var/log/garmin-sync.log 2>&1`.

---

## Step 8 — Private HTTPS with Tailscale Serve

On the VM:

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
```

Open the printed login URL in a browser and authorize the VM into your tailnet.

Then enable **MagicDNS** and **HTTPS certificates** in the Tailscale Admin Console → **DNS** (one-time), and run:

```bash
sudo tailscale serve --bg 8000
tailscale serve status
```

You'll get a private HTTPS URL like:

```text
https://garmin-vitals.<your-tailnet>.ts.net/
```

Test from the VM:

```bash
curl -s -o /dev/null -w "%{http_code}\n" https://garmin-vitals.<your-tailnet>.ts.net/app/
curl -s https://garmin-vitals.<your-tailnet>.ts.net/api/health; echo
```

Tailscale Serve terminates HTTPS with a real trusted certificate and proxies to `http://127.0.0.1:8000`; no port is exposed publicly. Access is limited to devices signed in to your tailnet.

> Useful commands: `tailscale status`, `sudo tailscale serve status`, `sudo tailscale serve reset` (stop serving), `sudo tailscale up --ssh` (optional Tailscale SSH).

---

## Step 9 — Point the macOS menu bar app at the VM (online thin client)

On your Mac, connect Tailscale and make sure the server URL is reachable in Safari (`https://garmin-vitals.<your-tailnet>.ts.net/api/health`).

From the repo root:

```bash
./macos-app/scripts/install_services.sh \
  --server-url https://garmin-vitals.<your-tailnet>.ts.net
```

This script:
- builds and installs `/Applications/GarminVitalsBar.app` (SwiftUI + Swift Charts),
- saves the server URL in the app's preferences,
- installs **only** the menu bar LaunchAgent (`com.garminvitals.menubar`),
- retires any previous local `com.garminvitals.backend` LaunchAgent so the Mac no longer runs its own database/backend.

If you prefer to set the URL in the app: run `./macos-app/scripts/install_services.sh`, open the heart menu bar icon → gear → **Server URL**, paste the HTTPS URL, and **Save & Connect**. The app can also be rebuilt later with `./macos-app/scripts/build_app.sh --install` and restarted with `launchctl kickstart -k gui/$(id -u)/com.garminvitals.menubar`.

Verify:
- The menu bar shows a `LIVE` pill and the VM's last-synced time.
- **Today**, **Averages**, **Trends**, **History**, **Activities**, **AI** and **Notes** load real data.
- **Garmin** sign-in sheet works from the app if the token later expires (the password goes only to your VM backend; tokens stay on the VM).
- The AI key you connect in the app is saved on the VM (`data/chat_config.json`), shared with the PWA.

After you're satisfied the VM copy is canonical, you may delete old local-only dev data on the Mac (`data/`, `.garmin_tokens/`, `backend/.venv`) — this is optional and not needed for the thin client to work.

---

## Step 10 — Set up the iPhone Home Screen app (PWA)

1. Install **Tailscale** from the App Store, sign in with the same account/tailnet, and turn the VPN connection **on**.
2. In Safari, open:
   ```text
   https://garmin-vitals.<your-tailnet>.ts.net/app/
   ```
   (The root `/` also redirects to `/app/`.)
3. Confirm the **Today** tab loads your real data.
4. Tap **Share → Add to Home Screen**, name it **Garmin Vitals**, and tap **Add**. Launch it from the Home Screen for a full-screen standalone app.
5. Open **Settings** (gear) to:
   - check archive dates / sync status,
   - run **Sync** / **Backfill All Garmin History**,
   - set the **Environment location** city,
   - sync **activity details** (GPS routes, splits, HR zones) and environment data,
   - connect **OpenCode Go** (paste `oc_sk_…`, pick a model, **Connect**).
6. Try the AI tabs:
   - **AI → Evaluate**: AI Recovery Brief (context-window pills `7D`…`All`, default `All`).
   - **AI → chat**: ask a question, e.g. "How did I sleep this week?" — replies stream in grounded in the VM archive; name a period like "in November" or "last 30 days" to override the window for that turn.
   - **Settings → OpenCode Go** shows 5-hour / weekly / monthly Go usage.

**PWA notes for iPhone**
- It runs standalone (`display: standalone`) and caches only the app shell; data always comes live from your VM over Tailscale.
- If it looks stale after an update, close it from the app switcher and reopen, or remove and re-add the Home Screen icon.
- Tailscale must be connected while using the app; idle VPN battery impact is small.

---

## Step 11 — OpenCode remote MCP (VM `/mcp`)

The same FastAPI container mounts the MCP server over Streamable HTTP at `/mcp`. The checked-in `opencode.json` at the repo root points OpenCode at:

```json
{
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

On your Mac, export the VM URL in the environment that launches OpenCode (for example add to `~/.zshenv` or your shell profile):

```bash
export GARMIN_VITALS_URL="https://garmin-vitals.<your-tailnet>.ts.net"
```

Then from this repo:

```bash
opencode mcp list     # garmin-vitals should show as connected
```

Quick manual check (optional):

```bash
curl -s https://garmin-vitals.<your-tailnet>.ts.net/api/health; echo
curl -s -X POST https://garmin-vitals.<your-tailnet>.ts.net/mcp \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"curl","version":"1.0"}}}' | head -c 300; echo
```

Useful MCP prompts in OpenCode:
- "Use `garmin-vitals` to call `get_overview`, then review my last 14 days of HRV, resting HR and sleep."
- "Look at my recent activities and vitals and suggest Push, Steady or Recover for today."
- "Add a note: 'Felt flat after intervals', mood 2, energy 2 — then check whether that matches the last 3 days."

![Remote MCP](https://img.shields.io/badge/MCP-Streamable%20HTTP%20%C2%B7%20Tailscale-8A2BE2.svg)

---

## Step 12 — Verify the always-on loop

From the VM:

```bash
# Container healthy + only bound to loopback
docker compose -f /opt/garmin-vitals/deploy/docker-compose.yml ps
ss -ltnp | grep 8000          # should show 127.0.0.1:8000

# Timers active
systemctl list-timers 'garmin-vitals*' --all

# Trigger a sync and check health
./deploy/sync.sh
curl -s http://127.0.0.1:8000/api/health; echo

# Confirm MCP endpoint answers locally
curl -s -o /dev/null -w "%{http_code}\n" -X POST http://127.0.0.1:8000/mcp \
  -H "Content-Type: application/json" -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"local","version":"1.0"}}}'
```

From the Mac app: `LIVE` status, data loads, **Sync** succeeds, **Evaluate** works.
From the iPhone PWA (Tailscale on): Today shows data; Notes add works; AI chat answers.
From OpenCode: `opencode mcp list` shows `garmin-vitals` connected and `get_overview` returns the VM archive counts.

**Reboot test (recommended):** `sudo reboot`, wait ~1 minute, then confirm the PWA opens, the Mac app reconnects, and a manual **Sync** succeeds. Docker restarts the container and systemd timers resume automatically.

---

## Step 13 — Security checklist

- [ ] Oracle Security List has **no** ingress rule for 8000 (only SSH 22, ideally restricted to your IP).
- [ ] Docker port mapping is `127.0.0.1:8000:8000` (default in `deploy/docker-compose.yml`).
- [ ] Tailscale is the only path to the app/MCP: Tailscale Serve HTTPS, no public reverse proxy, no `0.0.0.0` publishing.
- [ ] `.env` is `chmod 600`; `.garmin_tokens/` is `chmod 700` with `600` token files; never commit or share them.
- [ ] `data/chat_config.json` (OpenCode Go key) is `600`, git-ignored, never logged.
- [ ] The repo is private or at least contains no `.env`, `data/`, `.garmin_tokens/` or personal health data.
- [ ] Backups (`data/backups/`) stay on the VM disk; download a copy occasionally if you care about the archive.
- [ ] Remember this is **informational only** — not a medical device or diagnosis.

---

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| Build fails or container restarts with permission errors on `data/` or `.garmin_tokens/` | UID mismatch. Check `id -u` / `id -g` (Oracle Ubuntu is usually 1000:1000). Run compose with `GV_UID=$(id -u) GV_GID=$(id -g) docker compose -f deploy/docker-compose.yml up -d --build`, or `sudo chown -R 1000:1000 /opt/garmin-vitals/{data,.garmin_tokens}`. |
| `curl http://127.0.0.1:8000/api/health` connection refused | Check `docker compose -f deploy/docker-compose.yml logs --tail 100 garmin-vitals`; confirm the image built and container is `Up`. Re-run `docker compose -f deploy/docker-compose.yml up -d --build`. |
| Sync returns 401 / Garmin token expired | Re-run sign-in: `docker compose -f deploy/docker-compose.yml exec garmin-vitals python scripts/garmin_login.py`, or use the app/PWA Garmin reconnect sheet. |
| Garmin asks for MFA during CLI sign-in | The script prompts `Garmin MFA/2FA code:` — enter the code from your authenticator/SMS/email. Pending sign-ins last only for that CLI session; rerun if it times out. |
| Sync seems slow (~1+ min) | Garmin's login/token refresh can take 60–80 s before data calls start. Let the timer or app finish; inspect `journalctl -u garmin-vitals-sync.service -n 50`. |
| `tailscale serve` gives no HTTPS URL / cert error | Enable **MagicDNS** and **HTTPS** in the Tailscale Admin Console → DNS, then rerun `sudo tailscale serve --bg 8000` and `tailscale serve status`. If your CLI uses newer syntax, try `sudo tailscale serve --bg http://127.0.0.1:8000`. |
| Mac app shows "Server offline" or "No server configured" | Confirm Tailscale is connected on the Mac, test `https://garmin-vitals.<your-tailnet>.ts.net/api/health`, and check the app's gear → Server URL (must be the HTTPS `.ts.net` URL). |
| iPhone can't open the `.ts.net` URL | Tailscale VPN is off on the iPhone or it's signed into a different tailnet. Open Tailscale → connect, confirm the VM appears in the device list. |
| Mac app keeps using old local backend | Run `./macos-app/scripts/install_services.sh --server-url https://garmin-vitals.<your-tailnet>.ts.net`; it retires `com.garminvitals.backend`. Verify `launchctl print gui/$(id -u)/com.garminvitals.backend` fails. |
| OpenCode MCP shows disconnected / tries localhost | Make sure `GARMIN_VITALS_URL` is set in the environment that launched OpenCode (`echo $GARMIN_VITALS_URL`), has no trailing slash, starts with `https://`, and is reachable in a browser on the Mac. Restart OpenCode after changing env vars. |
| AI says "Connect OpenCode Go" | Connect the key in PWA/macOS Settings (saves `data/chat_config.json` on the VM) or set `OPENCODE_API_KEY` in VM `.env` and restart compose. Check `curl -s http://127.0.0.1:8000/api/chat/status` on the VM. |
| AI 401 / 403 / 429 | 401 = key rejected/revoked/expired → create a new Console key and reconnect. 403 = key not covered by Go / model restricted. 429 = Go usage limit (settings shows reset times). |
| `garmin_login.py` fails on headless VM | Make sure `GARMIN_EMAIL`/`GARMIN_PASSWORD` match (or type them interactively) and enter the emailed/SMS code promptly. |
| Timer didn't run a sync | `systemctl status garmin-vitals-sync.timer`; check that the repo is at `/opt/garmin-vitals` and user is `ubuntu` (units are hard-coded). Edit units if paths differ, then `sudo systemctl daemon-reload`. |
| Need to update the app on the VM | `git pull` (Option A) or re-run the `rsync` (Option B), then `docker compose -f deploy/docker-compose.yml up -d --build`. Database and tokens are mounted outside the image and stay intact. |
| Start over completely | `docker compose -f deploy/docker-compose.yml down`; delete `data/` and `.garmin_tokens/` to wipe everything, then repeat from Step 4. |

---

## Quick reference (VM)

```bash
cd /opt/garmin-vitals

# Container
docker compose -f deploy/docker-compose.yml ps
docker compose -f deploy/docker-compose.yml logs -f --tail 100 garmin-vitals
docker compose -f deploy/docker-compose.yml up -d --build
docker compose -f deploy/docker-compose.yml restart garmin-vitals

# Garmin auth + sync
docker compose -f deploy/docker-compose.yml exec garmin-vitals python scripts/garmin_login.py
./deploy/sync.sh 14            # recent 14 days
./deploy/sync.sh 0 --full      # entire available history (fresh backfill)

# Backups
./deploy/backup.sh
ls -lh data/backups/

# Timers
systemctl list-timers 'garmin-vitals*' --all
journalctl -u garmin-vitals-sync.service -n 50 --no-pager
journalctl -u garmin-vitals-backup.service -n 50 --no-pager

# Tailscale
tailscale status
tailscale serve status
sudo tailscale serve --bg 8000
```

**Monthly cost:** Oracle Always Free compute + boot volume ($0), Tailscale Free ($0), OpenCode Go (your existing subscription), Garmin Connect (existing account).
