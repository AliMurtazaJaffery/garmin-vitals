#!/usr/bin/env bash
# Create an online SQLite backup inside the running container.
# Usage: ./deploy/backup.sh [--keep 14]
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_DIR"

docker compose -f deploy/docker-compose.yml exec -T garmin-vitals \
  python scripts/backup_db.py "$@"
