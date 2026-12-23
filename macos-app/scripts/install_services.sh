#!/usr/bin/env bash
# install_services.sh — install the Garmin Vitals macOS menu bar app.
#
# Default (recommended): online-only client. Installs /Applications/GarminVitalsBar.app
# and its per-user LaunchAgent; does NOT start or require a local backend. Any old
# com.garminvitals.backend LaunchAgent from a previous local install is retired.
# The app connects to the canonical always-on VM server over Tailscale.
#
# Usage:
#   macos-app/scripts/install_services.sh
#   macos-app/scripts/install_services.sh --server-url https://<vm>.<tailnet>.ts.net
#   macos-app/scripts/install_services.sh --no-build
#   macos-app/scripts/install_services.sh --with-local-backend   # local development only
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MACOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$MACOS_DIR/.." && pwd)"
BACKEND_DIR="$REPO_ROOT/backend"
VENV_PY="$BACKEND_DIR/.venv/bin/python"
APP_DEST="/Applications/GarminVitalsBar.app"
APP_BIN="$APP_DEST/Contents/MacOS/GarminVitalsBar"
LAUNCH_AGENTS="$HOME/Library/LaunchAgents"
LOG_DIR="$HOME/Library/Logs/GarminVitals"
BUNDLE_ID="com.garminvitals.menubar"
BASE_URL_KEY="garminVitalsBaseURL"
BACKEND_LABEL="com.garminvitals.backend"
MENUBAR_LABEL="com.garminvitals.menubar"
BACKEND_PLIST="$LAUNCH_AGENTS/$BACKEND_LABEL.plist"
MENUBAR_PLIST="$LAUNCH_AGENTS/$MENUBAR_LABEL.plist"
UID_NUM="$(id -u)"
NO_BUILD=0
LOCAL_BACKEND=0
SERVER_URL=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-build) NO_BUILD=1; shift ;;
    --with-local-backend) LOCAL_BACKEND=1; shift ;;
    --server-url)
      if [ "$#" -lt 2 ]; then
        echo "error: --server-url needs a URL" >&2
        exit 1
      fi
      SERVER_URL="$2"
      shift 2
      ;;
    --server-url=*)
      SERVER_URL="${1#*=}"
      shift
      ;;
    -h|--help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

if [ -n "$SERVER_URL" ]; then
  case "$SERVER_URL" in
    http://*|https://*) ;;
    *)
      echo "error: --server-url must start with http:// or https://" >&2
      exit 1
      ;;
  esac
  while [ "${SERVER_URL%/}" != "$SERVER_URL" ]; do SERVER_URL="${SERVER_URL%/}"; done
fi

if [ "$LOCAL_BACKEND" = "1" ]; then
  if [ ! -x "$VENV_PY" ]; then
    echo "error: backend virtualenv not found at $BACKEND_DIR/.venv" >&2
    echo "Create it first:" >&2
    echo "  cd \"$REPO_ROOT\" && python3 -m venv backend/.venv && backend/.venv/bin/pip install -r backend/requirements.txt" >&2
    exit 1
  fi
  if [ ! -f "$REPO_ROOT/.env" ]; then
    echo "error: $REPO_ROOT/.env is missing (copy .env.example to .env)" >&2
    exit 1
  fi
fi

# ---------------------------------------------------------------------------
# 1. Build + install the .app bundle
# ---------------------------------------------------------------------------
if [ "$NO_BUILD" = "0" ]; then
  "$SCRIPT_DIR/build_app.sh" --install
elif [ ! -x "$APP_BIN" ]; then
  echo "error: $APP_DEST not installed yet — run without --no-build first" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# 2. Stop previous menu bar app / handle old local backend
# ---------------------------------------------------------------------------
echo "==> stopping old menu bar app"
launchctl bootout "gui/$UID_NUM/$MENUBAR_LABEL" 2>/dev/null || true
pkill -f "GarminVitalsBar.app/Contents/MacOS/GarminVitalsBar" 2>/dev/null || true

if [ "$LOCAL_BACKEND" = "1" ]; then
  echo "==> local development mode: restarting local backend"
  launchctl bootout "gui/$UID_NUM/$BACKEND_LABEL" 2>/dev/null || true
  pkill -f "uvicorn app.main:app" 2>/dev/null || true
  pkill -f "$VENV_PY -m app.main" 2>/dev/null || true
else
  if [ -f "$BACKEND_PLIST" ] || launchctl print "gui/$UID_NUM/$BACKEND_LABEL" >/dev/null 2>&1; then
    echo "==> retiring previous local backend LaunchAgent ($BACKEND_LABEL)"
    launchctl bootout "gui/$UID_NUM/$BACKEND_LABEL" 2>/dev/null || true
    rm -f "$BACKEND_PLIST"
  fi
  # Stop a leftover backend launched from this repo's venv; the VM is canonical.
  pkill -f "$VENV_PY -m app.main" 2>/dev/null || true
fi
sleep 1

mkdir -p "$LAUNCH_AGENTS" "$LOG_DIR"

# ---------------------------------------------------------------------------
# 3. Save the canonical server URL for the app when supplied
# ---------------------------------------------------------------------------
if [ -n "$SERVER_URL" ]; then
  echo "==> saving server URL: $SERVER_URL"
  defaults write "$BUNDLE_ID" "$BASE_URL_KEY" -string "$SERVER_URL"
fi

# ---------------------------------------------------------------------------
# 4. Write LaunchAgents
# ---------------------------------------------------------------------------
if [ "$LOCAL_BACKEND" = "1" ]; then
  echo "==> writing $BACKEND_PLIST (local development backend)"
  cat > "$BACKEND_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$BACKEND_LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$VENV_PY</string>
        <string>-m</string>
        <string>app.main</string>
    </array>
    <key>WorkingDirectory</key>
    <string>$BACKEND_DIR</string>
    <key>EnvironmentVariables</key>
    <dict>
        <key>PYTHONUNBUFFERED</key>
        <string>1</string>
        <key>PYTHONIOENCODING</key>
        <string>utf-8</string>
    </dict>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>10</integer>
    <key>StandardOutPath</key>
    <string>$LOG_DIR/backend.log</string>
    <key>StandardErrorPath</key>
    <string>$LOG_DIR/backend.err.log</string>
</dict>
</plist>
PLIST
  plutil -lint "$BACKEND_PLIST" >/dev/null
  chmod 644 "$BACKEND_PLIST"
fi

echo "==> writing $MENUBAR_PLIST"
cat > "$MENUBAR_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$MENUBAR_LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$APP_BIN</string>
    </array>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>10</integer>
    <key>StandardOutPath</key>
    <string>$LOG_DIR/menubar.log</string>
    <key>StandardErrorPath</key>
    <string>$LOG_DIR/menubar.err.log</string>
</dict>
</plist>
PLIST
plutil -lint "$MENUBAR_PLIST" >/dev/null
chmod 644 "$MENUBAR_PLIST"

# ---------------------------------------------------------------------------
# 5. Bootstrap now (also auto-loads at every future login)
# ---------------------------------------------------------------------------
echo "==> starting services"
if [ "$LOCAL_BACKEND" = "1" ]; then
  launchctl bootstrap "gui/$UID_NUM" "$BACKEND_PLIST"
  launchctl kickstart -k "gui/$UID_NUM/$BACKEND_LABEL" >/dev/null 2>&1 || true
fi
launchctl bootstrap "gui/$UID_NUM" "$MENUBAR_PLIST"
launchctl kickstart -k "gui/$UID_NUM/$MENUBAR_LABEL" >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# 6. Verify
# ---------------------------------------------------------------------------
if [ "$LOCAL_BACKEND" = "1" ]; then
  echo "==> waiting for local development backend…"
  HEALTH_URL="http://127.0.0.1:8000/api/health"
  ENV_HOST="$(grep -E '^HOST=' "$REPO_ROOT/.env" | tail -1 | cut -d= -f2- | tr -d '[:space:]' || true)"
  ENV_PORT="$(grep -E '^PORT=' "$REPO_ROOT/.env" | tail -1 | cut -d= -f2- | tr -d '[:space:]' || true)"
  if [ -n "$ENV_PORT" ]; then HEALTH_URL="http://127.0.0.1:${ENV_PORT}/api/health"; fi
  OK=0
  for _ in $(seq 1 25); do
    if curl -fsS -m 2 "$HEALTH_URL" >/dev/null 2>&1; then OK=1; break; fi
    sleep 0.5
  done
  if [ "$OK" = "1" ]; then
    echo "    local backend: $(curl -fsS -m 2 "$HEALTH_URL")"
  else
    echo "    warning: local backend did not answer at $HEALTH_URL yet — check $LOG_DIR/backend.err.log" >&2
  fi
fi

if [ -n "$SERVER_URL" ]; then
  echo "==> checking server health: $SERVER_URL/api/health"
  if HEALTH_JSON="$(curl -fsS -m 8 "$SERVER_URL/api/health" 2>/dev/null)"; then
    echo "    server: $HEALTH_JSON"
  else
    echo "    note: couldn't reach $SERVER_URL/api/health right now — check Tailscale is connected and the VM is running; the app retries from Settings." >&2
  fi
fi

sleep 1
if pgrep -f "GarminVitalsBar.app/Contents/MacOS/GarminVitalsBar" >/dev/null 2>&1; then
  echo "    menubar app: running (look for the heart icon in the menu bar)"
else
  echo "    warning: menu bar app is not running yet — check $LOG_DIR/menubar.err.log" >&2
fi

echo
echo "Done — Garmin Vitals menu bar app installed."
echo
echo "  App:        $APP_DEST"
if [ -n "$SERVER_URL" ]; then
  echo "  Server:     $SERVER_URL (saved for $BUNDLE_ID)"
elif [ "$LOCAL_BACKEND" = "1" ]; then
  echo "  Server:     local development backend on 127.0.0.1:${ENV_PORT:-8000}"
else
  echo "  Server:     open the gear icon in the app and enter your VM's https://<vm>.<tailnet>.ts.net URL"
fi
echo "  Agent:      $MENUBAR_PLIST"
if [ "$LOCAL_BACKEND" = "1" ]; then
  echo "  Dev agent:  $BACKEND_PLIST"
fi
echo "  Logs:       $LOG_DIR/"
echo "  Repo:       $REPO_ROOT"
echo
echo "Useful commands:"
echo "  launchctl print gui/$UID_NUM/$MENUBAR_LABEL | head -30"
echo "  launchctl kickstart -k gui/$UID_NUM/$MENUBAR_LABEL"
echo "  tail -f \"$LOG_DIR/menubar.err.log\""
echo "  \"$SCRIPT_DIR/uninstall_services.sh\" [--remove-app]       # undo everything"
