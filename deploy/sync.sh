#!/usr/bin/env bash
# Refresh the local Garmin archive from inside the running container.
# Usage: ./deploy/sync.sh [days]        (default 14)
#        ./deploy/sync.sh 0 --full     (full history backfill)
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_DIR"

if [ "$#" -eq 0 ]; then
  set -- 14
fi

docker compose -f deploy/docker-compose.yml exec -T garmin-vitals \
  python scripts/sync_job.py "$@"
