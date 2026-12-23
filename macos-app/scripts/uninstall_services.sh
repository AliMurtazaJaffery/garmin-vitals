#!/usr/bin/env bash
# uninstall_services.sh — stop and remove the Garmin Vitals LaunchAgents.
# Also removes any legacy local backend LaunchAgent if it is still present.
#   --remove-app   also delete /Applications/GarminVitalsBar.app
#   --remove-logs  also delete ~/Library/Logs/GarminVitals
set -euo pipefail

LAUNCH_AGENTS="$HOME/Library/LaunchAgents"
LOG_DIR="$HOME/Library/Logs/GarminVitals"
APP_DEST="/Applications/GarminVitalsBar.app"
UID_NUM="$(id -u)"
REMOVE_APP=0
REMOVE_LOGS=0

for arg in "$@"; do
  case "$arg" in
    --remove-app) REMOVE_APP=1 ;;
    --remove-logs) REMOVE_LOGS=1 ;;
    -h|--help) sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown argument: $arg" >&2; exit 1 ;;
  esac
done

echo "==> stopping services"
launchctl bootout "gui/$UID_NUM/com.garminvitals.menubar" 2>/dev/null || true
launchctl bootout "gui/$UID_NUM/com.garminvitals.backend" 2>/dev/null || true
pkill -f "GarminVitalsBar.app/Contents/MacOS/GarminVitalsBar" 2>/dev/null || true
pkill -f "uvicorn app.main:app" 2>/dev/null || true

rm -f "$LAUNCH_AGENTS/com.garminvitals.menubar.plist" "$LAUNCH_AGENTS/com.garminvitals.backend.plist"
echo "    removed LaunchAgents"

if [ "$REMOVE_APP" = "1" ]; then
  rm -rf "$APP_DEST"
  echo "    removed $APP_DEST"
fi
if [ "$REMOVE_LOGS" = "1" ]; then
  rm -rf "$LOG_DIR"
  echo "    removed $LOG_DIR"
fi
echo "Done. (Your data on the Garmin Vitals server/VM was not touched; local dev .env, data/ and .garmin_tokens/ were not touched.)"
