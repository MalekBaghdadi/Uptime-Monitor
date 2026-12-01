#!/usr/bin/env bash
# setup.sh - prepares a fresh Ubuntu 24.04 server and starts the uptime monitor
# behind Nginx, with HTTPS from Let's Encrypt, a nightly backup and a weekly cleanup.
# Safe to run more than once. Run it as a normal user with sudo, not as root.

set -euo pipefail

SWAP_FILE="/swapfile"
SWAP_SIZE="2G"
REPO_URL="https://github.com/MalekBaghdadi/Uptime-Monitor.git"
REPO_DIR="$HOME/uptime-monitor"
DOMAIN="uptime-monitor-mb.duckdns.org"   # must already point at this server (DuckDNS)

log() {
  echo "==> $1"
}

# apt-get that never asks questions and waits if another apt is running.
# NEEDRESTART_MODE=a restarts services by itself instead of showing a menu.
apt_get() {
  sudo NEEDRESTART_MODE=a DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 "$@"
}

if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as a normal user with sudo, not as root." >&2
  exit 1
fi

current_user="$(id -un)"

log "Updating package lists"
apt_get update

log "Installing package updates"
apt_get -y -o Dpkg::Options::=--force-confold upgrade

# ---- Swap file ----
if [ -f "$SWAP_FILE" ]; then
  log "Swap file already exists, skipping creation"
else
  log "Creating a ${SWAP_SIZE} swap file"
  sudo fallocate -l "$SWAP_SIZE" "$SWAP_FILE"
  sudo chmod 600 "$SWAP_FILE"
  sudo mkswap "$SWAP_FILE"
fi

active_swap="$(swapon --show=NAME --noheadings)"
if grep -qx "$SWAP_FILE" <<< "$active_swap"; then
  log "Swap is already on"
else
  log "Turning swap on"
  sudo swapon "$SWAP_FILE"
fi

if grep -q "^${SWAP_FILE} " /etc/fstab; then
  log "Swap is already in /etc/fstab"
else
  log "Making swap survive reboots"
  echo "${SWAP_FILE} none swap sw 0 0" | sudo tee -a /etc/fstab > /dev/null
fi

# ---- Docker ----
if command -v docker > /dev/null; then
  log "Docker is already installed, skipping"
else
  log "Installing Docker from Docker's official apt repository"
  apt_get install -y ca-certificates curl
  sudo install -m 0755 -d /etc/apt/keyrings
  sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  sudo chmod a+r /etc/apt/keyrings/docker.asc

  sudo tee /etc/apt/sources.list.d/docker.sources > /dev/null <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF

  apt_get update
  apt_get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi

sudo systemctl enable --now docker

# ---- Let your user run docker without sudo ----
user_groups="$(id -nG "$current_user")"
if grep -qw docker <<< "$user_groups"; then
  log "$current_user is already in the docker group"
else
  log "Adding $current_user to the docker group (takes effect at next login)"
  sudo usermod -aG docker "$current_user"
fi

# ---- Get the code ----
apt_get install -y git

if [ -d "$REPO_DIR/.git" ]; then
  log "Repo already cloned, pulling the latest changes"
  git -C "$REPO_DIR" pull --ff-only
else
  log "Cloning the repo"
  git clone "$REPO_URL" "$REPO_DIR"
fi

# ---- Secrets file (it is not in git) ----
if [ -f "$REPO_DIR/.env" ]; then
  log ".env already exists, keeping it"
else
  log "Creating .env with a random database password"
  db_password="$(openssl rand -hex 24)"
  # Write to a temp file, then move it: .env is either complete or missing.
  sed "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=${db_password}/" "$REPO_DIR/.env.example" > "$REPO_DIR/.env.tmp"
  chmod 600 "$REPO_DIR/.env.tmp"
  mv "$REPO_DIR/.env.tmp" "$REPO_DIR/.env"
fi

# ---- Start the stack ----
# sudo here, because the docker group only works after you log in again.
log "Building and starting the stack (the first build is slow)"
(cd "$REPO_DIR" && sudo docker compose up -d --build)

# ---- Nginx (reverse proxy on port 80) ----
log "Installing Nginx (already there = no change)"
apt_get install -y nginx

log "Installing the Nginx site config from the repo"
sudo cp "$REPO_DIR/deploy/nginx/uptime-monitor.conf" /etc/nginx/sites-available/uptime-monitor
sudo ln -sf /etc/nginx/sites-available/uptime-monitor /etc/nginx/sites-enabled/uptime-monitor
sudo rm -f /etc/nginx/sites-enabled/default   # Nginx's "Welcome" page
sudo cp "$REPO_DIR/deploy/nginx/hide-version.conf" /etc/nginx/conf.d/hide-version.conf

# Check the config before using it. If it's broken, set -e stops the script here
# and the running Nginx keeps its old config.
sudo nginx -t
sudo systemctl enable --now nginx   # start now and at every boot
sudo systemctl reload nginx         # apply the new config

# ---- HTTPS (Let's Encrypt) ----
log "Installing certbot (already there = no change)"
apt_get install -y certbot python3-certbot-nginx

# The repo config is HTTP-only. certbot adds the HTTPS part to the live config
# and the HTTP -> HTTPS redirect. --keep-until-expiring reuses a certificate that
# is still valid, so rerunning this script doesn't ask Let's Encrypt for a new one.
# The renewal timer (certbot.timer) comes with the certbot package.
log "Getting or reinstalling the HTTPS certificate for $DOMAIN"
sudo certbot --nginx -d "$DOMAIN" --non-interactive --agree-tos \
  --register-unsafely-without-email --redirect --keep-until-expiring

# ---- Scheduled jobs (cron) ----
log "Installing cron (already there = no change)"
apt_get install -y cron

# Files in /etc/cron.d are read by cron, which notices changes by itself.
# Each line: minute hour day month weekday, then the user, then the command.
# The output goes to the system journal with a tag (logger), so no log file grows.
log "Installing the cron jobs (backup daily, cleanup weekly)"
sudo tee /etc/cron.d/uptime-monitor > /dev/null <<EOF
# Installed by setup.sh. Change setup.sh, not this file. Times are UTC.
# Output: sudo journalctl -t uptime-backup   (or -t uptime-cleanup)
# min hour day month weekday  user  command
15 3 * * *  $current_user  bash $REPO_DIR/scripts/backup.sh 2>&1 | logger -t uptime-backup
45 3 * * 0  root  bash $REPO_DIR/scripts/cleanup.sh 2>&1 | logger -t uptime-cleanup
EOF

log "Installed versions"
sudo docker --version
sudo docker compose version
sudo nginx -v
certbot --version

if [ -f /var/run/reboot-required ]; then
  log "A reboot is needed to finish the updates. Run: sudo reboot"
fi

log "Done"