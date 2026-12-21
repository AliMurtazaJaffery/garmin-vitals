#!/usr/bin/env bash
# install_services.sh — make Garmin Vitals permanent on this Mac:
#   1. Build + install /Applications/GarminVitalsBar.app (ad-hoc signed menu bar app)
#   2. Install two per-user LaunchAgents (start at login + keep alive):
#        com.garminvitals.backend  — FastAPI backend for the desktop app on HOST:PORT from .env
#        com.garminvitals.menubar  — GarminVitalsBar.app menu bar client
#
# Usage:
#   macos-app/scripts/install_services.sh              # build, install app, start services
#   macos-app/scripts/install_services.sh --no-build   # reuse installed /Applications app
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
BACKEND_LABEL="com.garminvitals.backend"
MENUBAR_LABEL="com.garminvitals.menubar"
BACKEND_PLIST="$LAUNCH_AGENTS/$BACKEND_LABEL.plist"
MENUBAR_PLIST="$LAUNCH_AGENTS/$MENUBAR_LABEL.plist"
UID_NUM="$(id -u)"
NO_BUILD=0

for arg in "$@"; do
  case "$arg" in
    --no-build) NO_BUILD=1 ;;
    -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown argument: $arg" >&2; exit 1 ;;
  esac
done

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
# 2. Stop any previous copies of the services / stray manual runs
# ---------------------------------------------------------------------------
echo "==> stopping old services / stray processes"
launchctl bootout "gui/$UID_NUM/$MENUBAR_LABEL" 2>/dev/null || true
launchctl bootout "gui/$UID_NUM/$BACKEND_LABEL" 2>/dev/null || true
pkill -f "GarminVitalsBar.app/Contents/MacOS/GarminVitalsBar" 2>/dev/null || true
pkill -f "uvicorn app.main:app" 2>/dev/null || true
pkill -f "$VENV_PY -m app.main" 2>/dev/null || true
sleep 1

mkdir -p "$LAUNCH_AGENTS" "$LOG_DIR"

# ---------------------------------------------------------------------------
# 3. Write LaunchAgents
# ---------------------------------------------------------------------------
echo "==> writing $BACKEND_PLIST"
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

plutil -lint "$BACKEND_PLIST" >/dev/null
plutil -lint "$MENUBAR_PLIST" >/dev/null
chmod 644 "$BACKEND_PLIST" "$MENUBAR_PLIST"

# ---------------------------------------------------------------------------
# 4. Bootstrap now (also auto-loads at every future login)
# ---------------------------------------------------------------------------
echo "==> starting services"
launchctl bootstrap "gui/$UID_NUM" "$BACKEND_PLIST"
launchctl bootstrap "gui/$UID_NUM" "$MENUBAR_PLIST"
launchctl kickstart -k "gui/$UID_NUM/$BACKEND_LABEL" >/dev/null 2>&1 || true
launchctl kickstart -k "gui/$UID_NUM/$MENUBAR_LABEL" >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# 5. Verify
# ---------------------------------------------------------------------------
echo "==> waiting for backend health…"
HEALTH_URL="http://127.0.0.1:8000/api/health"
# Respect HOST/PORT in .env if customized.
ENV_HOST="$(grep -E '^HOST=' "$REPO_ROOT/.env" | tail -1 | cut -d= -f2- | tr -d '[:space:]' || true)"
ENV_PORT="$(grep -E '^PORT=' "$REPO_ROOT/.env" | tail -1 | cut -d= -f2- | tr -d '[:space:]' || true)"
if [ -n "$ENV_PORT" ]; then HEALTH_URL="http://127.0.0.1:${ENV_PORT}/api/health"; fi
if [ "${ENV_HOST:-127.0.0.1}" = "0.0.0.0" ]; then HEALTH_URL="http://127.0.0.1:${ENV_PORT:-8000}/api/health"; fi

OK=0
for _ in $(seq 1 25); do
  if curl -fsS -m 2 "$HEALTH_URL" >/dev/null 2>&1; then OK=1; break; fi
  sleep 0.5
done
if [ "$OK" = "1" ]; then
  echo "    backend: $(curl -fsS -m 2 "$HEALTH_URL")"
else
  echo "    warning: backend did not answer at $HEALTH_URL yet — check $LOG_DIR/backend.err.log" >&2
fi
sleep 1
if pgrep -f "GarminVitalsBar.app/Contents/MacOS/GarminVitalsBar" >/dev/null 2>&1; then
  echo "    menubar app: running (look for the heart icon in the menu bar)"
else
  echo "    warning: menu bar app is not running yet — check $LOG_DIR/menubar.err.log" >&2
fi

cat <<EOF

Done — Garmin Vitals is now permanent.

  App:        $APP_DEST
  Backend:    http://127.0.0.1:${ENV_PORT:-8000} (JSON API used by the app)
  Agents:     $BACKEND_PLIST
              $MENUBAR_PLIST
  Logs:       $LOG_DIR/
  Repo:       $REPO_ROOT

Useful commands:
  launchctl print gui/$UID_NUM/$BACKEND_LABEL | head -30
  launchctl print gui/$UID_NUM/$MENUBAR_LABEL | head -30
  launchctl kickstart -k gui/$UID_NUM/$BACKEND_LABEL     # restart backend (after editing .env)
  tail -f "$LOG_DIR/backend.err.log"
  tail -f "$LOG_DIR/menubar.err.log"
  "$SCRIPT_DIR/uninstall_services.sh" [--remove-app]       # undo everything
EOF
