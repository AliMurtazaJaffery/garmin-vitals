# Always-on iPhone setup — Oracle Cloud Always Free + Tailscale + PWA

This guide turns Garmin Vitals into an always-on personal health server you can open from your **iPhone 16 Pro Max** (Home Screen app) without keeping your Mac or a laptop awake — for **$0/month** beyond the OpenCode Go subscription you already use.

**Architecture**

```text
iPhone 16 Pro Max  ──Tailscale (WireGuard)──▶  Oracle Cloud Always Free ARM VM
   Safari / Home Screen PWA                       │
   https://<vm>.<tailnet>.ts.net/app/             ├─ Docker: FastAPI backend + SQLite + PWA (/app/)
                                                  ├─ systemd timer: Garmin sync every 30 min
                                                  ├─ systemd timer: nightly SQLite backup
                                                  └─ Tailscale Serve: private HTTPS → 127.0.0.1:8000
```

- **Nothing is exposed to the public internet.** Docker publishes the backend on `127.0.0.1:8000` only; Tailscale Serve gives it a private HTTPS URL that only devices signed in to your tailnet can reach.
- **`APP_ACCESS_TOKEN`** adds an optional second lock on `/api/*` for any non-loopback request. The PWA asks for it once and stores it on the phone.
- **Garmin tokens + OpenCode Go key stay on the VM** (`chmod 600`, git-ignored). AI calls still go to OpenCode Go (or another provider you configure) only when you Evaluate / Analyze / chat.
- **Informational only** — not medical advice or diagnosis.

> Your existing macOS app keeps working on `http://127.0.0.1:8000` (loopback bypasses the token gate). This guide adds the phone setup alongside it.

---

## What you need

1. An **Oracle Cloud Free Tier** account (credit card for identity verification only; Always Free resources are not charged).
2. The repo pushed to a **private** GitHub/GitLab repo (or you can `rsync` the folder from your Mac — both are shown below). Your working tree currently has uncommitted changes, so commit & push first if using git.
3. **Tailscale** account (free personal plan) + the Tailscale app on the iPhone.
4. **OpenCode Go API key** (`oc_sk_…`, permission **Models only**) from <https://opencode.ai/console> → API keys.
5. Optional: your existing local `.garmin_tokens/` and `data/garmin_vitals.db` copied up to skip the first full backfill. Otherwise you sign in to Garmin on the VM once and backfill there.

---

## Step 1 — Create the Oracle Cloud Always Free VM

1. Sign in to <https://cloud.oracle.com> → **Compute → Instances → Create instance**.
2. **Name:** `garmin-vitals`.
3. **Image:** **Ubuntu 24.04** (or 22.04) — the standard Canonical image.
4. **Shape:** **Ampere → VM.Standard.A1.Flex** (ARM, Always Free).
   - Recommended: **1 OCPU, 6 GB memory** (well within the Always Free 4 OCPU / 24 GB allowance).
   - If ARM capacity is unavailable in your region/AD, try another availability domain, or use **VM.Standard.E2.1.Micro** (AMD, 1/8 OCPU, 1 GB) — add 2 GB swap on that shape:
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

> The Oracle Security List can stay closed except SSH (22). Tailscale makes **outbound** connections only, so no inbound ports are required for the phone app.

---

## Step 2 — Install Docker, git and helpers on the VM

Run on the VM (as `ubuntu`):

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl git openssl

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

**Option A — private git repo (recommended for updates):**

```bash
sudo mkdir -p /opt/garmin-vitals
sudo chown ubuntu:ubuntu /opt/garmin-vitals
git clone https://github.com/<you>/<private-repo>.git /opt/garmin-vitals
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

# Generate a strong phone/API access token, then paste it into APP_ACCESS_TOKEN
openssl rand -hex 24
nano .env
```

Recommended values:

```dotenv
HOST=127.0.0.1                 # compose overrides to 0.0.0.0 inside the container
PORT=8000
APP_ACCESS_TOKEN=<paste the openssl rand -hex 24 output>
LLM_PROVIDER=opencode-go
```

- Leave `GARMIN_EMAIL` / `GARMIN_PASSWORD` blank if you prefer typing them for the one-time sign-in (or fill them for the CLI script only).
- You can also set `OPENCODE_API_KEY=oc_sk_…` here instead of connecting in the app; normally you connect the key in the PWA Settings sheet, which saves `data/chat_config.json`.
- Optional location for weather/air quality: `WEATHER_LAT` / `WEATHER_LON` (or pick a city in the PWA Settings → Environment Location).

Create the mounted data directories:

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

---

## Step 6 — Connect Garmin once, then backfill history

**Sign in on the VM** (tokens are saved to `.garmin_tokens/` on the host and persist across restarts):

```bash
cd /opt/garmin-vitals
docker compose -f deploy/docker-compose.yml exec garmin-vitals \
  python scripts/garmin_login.py
```

Enter your Garmin email + password; if Garmin asks for a verification code, enter it at the prompt. You should see `✓ Logged in. Garmin tokens saved`.

> Alternative: if your Mac already has valid `.garmin_tokens/`, you can copy them up instead of signing in again:
> ```bash
> rsync -av -e "ssh -i ~/.ssh/<your-key>" .garmin_tokens/ ubuntu@<VM_PUBLIC_IP>:/opt/garmin-vitals/.garmin_tokens/
> docker compose -f deploy/docker-compose.yml restart garmin-vitals
> ```

**Backfill the whole archive** (about a minute, mostly Garmin login/token refresh):

```bash
./deploy/sync.sh 14 --full
```

Or do it from the PWA later: **Settings → Sync → Backfill All Garmin History**. Normal syncs refresh the last 14 days and merge into SQLite; nothing is deleted.

> Optional shortcut: if you want to reuse your Mac's existing archive, stop the container, copy `data/garmin_vitals.db` (plus `-wal` / `-shm` if present) to the VM's `data/` directory, and start it again. Then a normal `./deploy/sync.sh` is enough.

Check the archive:

```bash
curl -s http://127.0.0.1:8000/api/insights | head -c 400; echo
curl -s http://127.0.0.1:8000/api/garmin/status; echo
```

---

## Step 7 — Schedule automatic sync + nightly backups

The repo includes systemd units (`deploy/systemd/`):

| Unit | Schedule | Action |
| --- | --- | --- |
| `garmin-vitals-sync.timer` → `.service` | every 30 min (`RandomizedDelaySec=60`) | `./deploy/sync.sh` → `sync_job.py` (last 14 days) |
| `garmin-vitals-backup.timer` → `.service` | daily 03:30 + up to 5 min jitter | `./deploy/backup.sh` → online SQLite backup, keeps 14 |

Install and start them:

```bash
cd /opt/garmin-vitals
sudo cp deploy/systemd/garmin-vitals-*.service deploy/systemd/garmin-vitals-*.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now garmin-vitals-sync.timer garmin-vitals-backup.timer

systemctl list-timers 'garmin-vitals*' --all
```

Run the sync once immediately and watch logs:

```bash
sudo systemctl start garmin-vitals-sync.service
journalctl -u garmin-vitals-sync.service -n 40 --no-pager
```

Backups land in `/opt/garmin-vitals/data/backups/garmin_vitals-YYYYMMDD-HHMMSS.db`. Test one now:

```bash
./deploy/backup.sh
ls -lh data/backups/
```

**Restore a backup** (if ever needed):

```bash
cd /opt/garmin-vitals
docker compose -f deploy/docker-compose.yml stop garmin-vitals
rm -f data/garmin_vitals.db-wal data/garmin_vitals.db-shm
cp data/backups/garmin_vitals-<timestamp>.db data/garmin_vitals.db
docker compose -f deploy/docker-compose.yml start garmin-vitals
```

> If you prefer cron instead of systemd, the same scripts work: `*/30 * * * * /opt/garmin-vitals/deploy/sync.sh >> /var/log/garmin-sync.log 2>&1`.

---

## Step 8 — Private HTTPS with Tailscale Serve

On the VM:

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
```

Open the printed login URL in a browser and authorize the VM into your tailnet.

Then enable **MagicDNS** and **HTTPS certificates** in the Tailscale Admin Console → **DNS** (one-time). Then:

```bash
sudo tailscale serve --bg 8000
tailscale serve status
```

You'll get a private HTTPS URL like:

```text
https://garmin-vitals.<your-tailnet>.ts.net/
```

Test from the VM and from another device in your tailnet:

```bash
curl -s -o /dev/null -w "%{http_code}\n" https://garmin-vitals.<your-tailnet>.ts.net/app/
curl -s https://garmin-vitals.<your-tailnet>.ts.net/api/health
# → 401 {"detail":"Access token required."}  (expected when APP_ACCESS_TOKEN is set)
```

Tailscale Serve terminates HTTPS with a real trusted certificate and proxies to `http://127.0.0.1:8000` — the port is never exposed publicly.

> Useful commands: `tailscale status`, `sudo tailscale serve status`, `sudo tailscale serve reset` (stop serving), `sudo tailscale up --ssh` (optional Tailscale SSH).

---

## Step 9 — Set up the iPhone 16 Pro Max

1. **Install Tailscale** from the App Store and sign in with the same account/tailnet. Turn the VPN connection **on** (toggle in the app or add the Tailscale widget/Control Center).
2. Open Safari and go to the URL from Step 8:
   ```text
   https://garmin-vitals.<your-tailnet>.ts.net/app/
   ```
   (The root `/` also redirects to `/app/`.)
3. If `APP_ACCESS_TOKEN` is set, the app shows an **Access token** gate. Paste the token from `.env` (on the VM: `grep ^APP_ACCESS_TOKEN= /opt/garmin-vitals/.env`). It is stored in the browser on that phone and re-sent automatically.
4. Confirm the **Today** tab loads your real data (it may show yesterday/today's latest synced values).
5. Tap **Share → Add to Home Screen**, name it **Garmin Vitals**, and tap **Add**. Launch it from the Home Screen for a full-screen, standalone app with an icon.
6. In the PWA go to **Settings** (gear) → **OpenCode Go** → paste your `oc_sk_…` key, pick a model, tap **Connect** (validates the key and shows your Go usage meters). This saves `data/chat_config.json` on the VM.
7. In **Settings** you can also:
   - check archive dates / sync status,
   - run **Sync** / **Backfill All Garmin History**,
   - set the **Environment location** city,
   - sync **activity details** (GPS routes, splits, HR zones) and environment data,
   - **Forget token** on this phone.
8. Try the AI tabs:
   - **AI** → **Evaluate** for the AI Recovery Brief (context-window pills `7D`…`All`, default `All`).
   - **AI** → ask a question (e.g. "How did I sleep this week?") — replies stream in, grounded in your archive; name a period like "in November" or "last 30 days" to override the window for that turn.
   - **Settings → OpenCode Go** shows remaining 5-hour / weekly / monthly Go usage.

**PWA notes for iPhone**
- Keep it in Safari's Home Screen container; it runs standalone (`display: standalone`) and caches the app shell for fast launch. Data always comes live from your VM over Tailscale.
- If the app looks stale after an update, close it from the app switcher and reopen, or delete the Home Screen icon and re-add it.
- Tailscale must be connected when you open the app (it's a private tailnet address). Battery impact of an idle Tailscale VPN is small.
- `APP_ACCESS_TOKEN` is stored in Safari's local storage for that site; tapping **Forget token** in Settings clears it and brings the gate back.
- Rotate the token any time by editing `.env` on the VM and restarting the container (`docker compose -f deploy/docker-compose.yml up -d`), then re-enter it on the phone.

---

## Step 10 — Verify the always-on loop

From the VM:

```bash
# Container healthy + only bound locally
docker compose -f /opt/garmin-vitals/deploy/docker-compose.yml ps
ss -ltnp | grep 8000          # should show 127.0.0.1:8000

# Timers active
systemctl list-timers 'garmin-vitals*' --all

# Trigger a sync and inspect the archive growth
./deploy/sync.sh
curl -s http://127.0.0.1:8000/api/health; echo
```

From the phone (with Tailscale on), in the PWA:
- **Today** shows the latest day and sync time.
- **Settings** shows archive coverage, activities count, tokens saved.
- Add a **Note** (Notes tab) and confirm it appears after relaunch.
- Ask the AI a quick question to confirm OpenCode Go works from the VM.

**Reboot test (optional but recommended):** `sudo reboot`, wait ~1 minute, then confirm from the phone that the PWA opens and a manual **Sync** succeeds. Docker restarts the container and systemd timers resume automatically.

---

## Security checklist

- [ ] Oracle Security List has **no** ingress rule for 8000 (only SSH 22, ideally restricted to your IP).
- [ ] Docker port mapping is `127.0.0.1:8000:8000` (default in `deploy/docker-compose.yml`).
- [ ] `.env` is `chmod 600` and `APP_ACCESS_TOKEN` is a random 48-hex-char string.
- [ ] `.garmin_tokens/` is `chmod 700`; token files are `600`; never commit or share them.
- [ ] `data/chat_config.json` (OpenCode Go key) is `600`, git-ignored, never logged.
- [ ] Tailscale is the only path to the app; no public reverse proxy, no `0.0.0.0` publishing.
- [ ] Backups (`data/backups/`) stay on the VM; download a copy occasionally if you care about the archive.
- [ ] Remember this is **informational only** — not a medical device or diagnosis.

---

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| Build fails or container restarts with permission errors on `data/` or `.garmin_tokens/` | UID mismatch. Check `id -u` / `id -g` (Oracle Ubuntu is usually 1000:1000). Run compose with `GV_UID=$(id -u) GV_GID=$(id -g) docker compose -f deploy/docker-compose.yml up -d --build`, or `sudo chown -R 1000:1000 /opt/garmin-vitals/{data,.garmin_tokens}`. |
| `curl http://127.0.0.1:8000/api/health` connection refused | Check `docker compose -f deploy/docker-compose.yml logs --tail 100 garmin-vitals`; confirm the image built and the container is `Up`. Re-run `docker compose -f deploy/docker-compose.yml up -d --build`. |
| Sync returns 401 / Garmin token expired | Re-run sign-in: `docker compose -f deploy/docker-compose.yml exec garmin-vitals python scripts/garmin_login.py`. The phone's **Sync** button shows a message prompting reconnect. |
| Garmin asks for MFA during CLI sign-in | The script prompts `Garmin MFA/2FA code:` — enter the code from your authenticator/SMS/email. Pending sign-ins last only for that CLI session; just rerun if it times out. |
| Sync seems slow (~1+ min) | Garmin's login/token refresh can take 60–80 s before data calls start. Let the systemd job or Settings → Sync finish; check `journalctl -u garmin-vitals-sync.service -n 50`. |
| `tailscale serve` gives no HTTPS URL / cert error | Enable **MagicDNS** and **HTTPS** in the Tailscale Admin Console → DNS, then rerun `sudo tailscale serve --bg 8000` and `tailscale serve status`. Update Tailscale on the VM if the command syntax differs (`tailscale serve --bg http://127.0.0.1:8000`). |
| Phone can't open the `.ts.net` URL | Tailscale VPN is off on the iPhone, or the phone is signed into a different tailnet. Open Tailscale app → connect, confirm the VM appears in the device list. |
| PWA keeps asking for the access token | Wrong/old token. On the VM `grep ^APP_ACCESS_TOKEN= /opt/garmin-vitals/.env`, then re-enter it. After changing `.env`, restart: `docker compose -f deploy/docker-compose.yml up -d` (recreates the container with new env). |
| PWA shows "Backend offline" | VM or container is down: `docker compose -f deploy/docker-compose.yml ps`, `sudo systemctl status docker`, then restart compose. Also check Tailscale is connected and `tailscale serve status`. |
| AI says "Connect OpenCode Go" after setting a key | The key was saved on a different origin/device? Connect it in the PWA Settings on the VM-backed URL; it writes `data/chat_config.json` on the VM. Check `curl -s http://127.0.0.1:8000/api/chat/status` on the VM. |
| AI 401 / 403 / 429 | 401 = key rejected/revoked/expired → create a new Console key and reconnect. 403 = key not covered by Go / model restricted. 429 = Go usage limit (settings shows reset times). |
| `garmin_login.py` fails on headless VM with browser/MFA issues | Make sure `GARMIN_EMAIL`/`GARMIN_PASSWORD` match (or type interactively) and enter the emailed/SMS code promptly. You can also copy `.garmin_tokens/` from your Mac (Step 6) and restart the container. |
| Timer didn't run a sync | `systemctl status garmin-vitals-sync.timer`; check that the repo is at `/opt/garmin-vitals` and user is `ubuntu` (units are hard-coded). Copy/edit units if paths differ, then `sudo systemctl daemon-reload`. |
| Need to update the app on the VM | `git pull` (Option A) or re-run the `rsync` (Option B), then `docker compose -f deploy/docker-compose.yml up -d --build`. The database and tokens are mounted outside the image and stay intact. |
| Start over completely | `docker compose -f deploy/docker-compose.yml down`; delete `data/` and `.garmin_tokens/` to wipe everything, then repeat from Step 4. To reset just the phone token, change `APP_ACCESS_TOKEN` and restart compose. |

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
./deploy/sync.sh 14 --full     # entire available history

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
