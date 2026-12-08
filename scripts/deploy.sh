#!/usr/bin/env bash
#
# Re-apply / refresh the Gitea stack on this host from the repo's ./docker files.
# Idempotent: safe to re-run. Intended to run on the EC2 instance (e.g. over an
# SSM Session Manager shell) with this repository checked out.
#
#   bash scripts/deploy.sh
#
# The database .env is created once and never overwritten, so re-running this
# script cannot change the live DB password.
#
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(dirname "$HERE")"
DOCKER_DIR="$REPO/docker"
DEPLOY_DIR="/home/ssm-user/gitea"

echo "==> Preparing $DEPLOY_DIR"
sudo install -d -m 0755 -o ssm-user -g ssm-user "$DEPLOY_DIR" "$DEPLOY_DIR/logs"
sudo cp "$DOCKER_DIR/docker-compose.yml" "$DOCKER_DIR/Caddyfile" "$DEPLOY_DIR/"

# Seed .env only if it does not exist yet (never clobber a live DB password).
if [[ ! -f "$DEPLOY_DIR/.env" ]]; then
  if [[ -f "$DOCKER_DIR/.env" ]]; then
    sudo cp "$DOCKER_DIR/.env" "$DEPLOY_DIR/.env"
  else
    echo "ERROR: no .env found." >&2
    echo "Copy docker/.env.example to docker/.env and set a strong password first." >&2
    exit 1
  fi
else
  echo "==> Keeping existing $DEPLOY_DIR/.env (not overwriting)"
fi

echo "==> Installing fail2ban filters and jails"
sudo install -d -m 0755 /etc/fail2ban/filter.d /etc/fail2ban/jail.d
sudo install -m 0644 "$DOCKER_DIR/fail2ban/gitea-caddy.conf"         /etc/fail2ban/filter.d/gitea-caddy.conf
sudo install -m 0644 "$DOCKER_DIR/fail2ban/gitea-requests.conf"      /etc/fail2ban/filter.d/gitea-requests.conf
sudo install -m 0644 "$DOCKER_DIR/fail2ban/gitea-jail.conf"          /etc/fail2ban/jail.d/gitea.conf
sudo install -m 0644 "$DOCKER_DIR/fail2ban/gitea-requests-jail.conf" /etc/fail2ban/jail.d/gitea-requests.conf

# Ensure the Caddy access log exists before fail2ban reads it, otherwise the
# gitea-* jails fail with "no log file".
sudo touch "$DEPLOY_DIR/logs/access.log"
sudo systemctl restart fail2ban

echo "==> Starting the stack"
sudo -u ssm-user docker compose --project-directory "$DEPLOY_DIR" up -d

echo ""
echo "=== Deployed ==="
sudo -u ssm-user docker compose --project-directory "$DEPLOY_DIR" ps
echo ""
echo "fail2ban jails:"
sudo fail2ban-client status gitea-login 2>/dev/null | head -4 || true
sudo fail2ban-client status gitea-requests 2>/dev/null | head -4 || true
