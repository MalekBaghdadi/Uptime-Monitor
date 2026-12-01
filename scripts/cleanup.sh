#!/usr/bin/env bash
# cleanup.sh - frees disk space: unnamed Docker images, old build cache, old system logs.
# cron runs it every Sunday as root (see setup.sh). By hand: sudo bash scripts/cleanup.sh
#
# Container logs are not handled here: docker-compose.yml caps them (max-size, max-file).
# Nginx logs are not either: Ubuntu's logrotate already rotates them daily.

set -euo pipefail

log() {
  echo "==> $1"
}

if [ "$(id -u)" -ne 0 ]; then
  echo "Run this as root: sudo bash $0" >&2
  exit 1
fi

log "Disk before"
df -h /

# Unnamed (<none>) images, like the old app image after a rebuild.
# Images that a container uses are never removed.
log "Removing unnamed Docker images"
docker image prune -f

# Build cache = leftovers from building images. -a: all unused cache, not only
# "dangling" bits. until=168h: keep what was used in the last 7 days, so normal
# rebuilds stay fast.
log "Removing Docker build cache not used in the last 7 days"
docker builder prune -af --filter until=168h

# The journal holds the system logs, including the backup and cleanup output.
log "Removing system logs older than 14 days"
journalctl --vacuum-time=14d

log "Disk after"
df -h /
docker system df

log "Done"