#!/usr/bin/env bash
# backup.sh - saves the database to ~/backups as gzipped SQL and keeps the newest 7.
# cron runs it every night (see setup.sh). Run it as your normal user, not root.
#
# Restore into an empty database:
#   gunzip -c FILE | docker compose exec -T postgres psql -U uptime -d DBNAME

set -euo pipefail
umask 077   # new files and folders: readable by you only (a dump holds all the data)

REPO_DIR="$HOME/uptime-monitor"
BACKUP_DIR="$HOME/backups"
KEEP=7

log() {
  echo "==> $1"
}

if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as your normal user, not as root." >&2
  exit 1
fi

mkdir -p "$BACKUP_DIR"
file="$BACKUP_DIR/uptimemonitor_$(date -u +%Y-%m-%d_%H%M%S).sql.gz"   # UTC time in the name
tmp="$file.tmp"

# If anything fails, delete the half-written file. After a success it's already moved.
trap 'rm -f "$tmp"' EXIT

log "Dumping the database to $file"
cd "$REPO_DIR"   # docker compose finds docker-compose.yml and .env here
# pg_dump runs inside the Postgres container: same version as the server, no password.
# Single quotes: the container fills in its own POSTGRES_USER and POSTGRES_DB.
docker compose exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB"' | gzip > "$tmp"
mv "$tmp" "$file"   # only a finished dump gets the real name

log "Size: $(du -h "$file" | cut -f1)"

# The names sort by date, so every line except the last $KEEP is an old backup.
# If the dump failed, set -e stopped the script above, so old backups are never deleted.
log "Keeping the newest $KEEP backups"
ls -1 "$BACKUP_DIR"/uptimemonitor_*.sql.gz | head -n -"$KEEP" | xargs -r rm -v --

log "Done"