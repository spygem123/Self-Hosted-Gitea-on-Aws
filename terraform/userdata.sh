#!/bin/bash
# userdata.sh - runs as root on first boot (and only on first boot).
# Bootstraps a fully working, hardened Gitea stack with zero manual steps:
#   Docker + ssm-user + fail2ban + unattended-upgrades
#   Gitea + Postgres + Caddy reverse proxy (self-signed -> Let's Encrypt)
#
# NOTE: the embedded compose/Caddyfile/fail2ban configs mirror the ./docker
#       directory. They are inlined here so a fresh host bootstraps with no
#       external dependencies; keep the two in sync.
set -euo pipefail

# Update system packages
apt-get update -y
apt-get upgrade -y

# Install prerequisites
apt-get install -y ca-certificates curl gnupg

# Install Docker (official method)
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu \
  $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
  tee /etc/apt/sources.list.d/docker.list > /dev/null

apt-get update -y
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

# Enable Docker to start on boot
systemctl enable docker
systemctl start docker

# SSH is closed; admin access is via SSM Session Manager (ssm-user).
# SSM creates ssm-user on first connect, so create it now at boot and
# add it to the docker group so docker works over SSM without sudo.
if ! id -u ssm-user >/dev/null 2>&1; then
  useradd -m ssm-user
fi
usermod -aG docker ssm-user

# Grant ssm-user passwordless sudo (SSM agent usually does this, but our
# userdata creates the user first, so do it explicitly).
if [ ! -f /etc/sudoers.d/ssm-user ]; then
  echo 'ssm-user ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/ssm-user
  chmod 440 /etc/sudoers.d/ssm-user
fi

# Install fail2ban (SSH closed, so jails protect Gitea/Caddy instead).
apt-get install -y fail2ban
systemctl enable fail2ban
systemctl start fail2ban

# Auto security updates (unattended-upgrades).
# Patches itself daily so we don't rely only on the one-time apt upgrade above.
apt-get install -y unattended-upgrades
echo 'Unattended-Upgrade::Automatic-Reboot "true";' > /etc/apt/apt.conf.d/50unattended-upgrades
dpkg-reconfigure --frontend=noninteractive unattended-upgrades
systemctl enable unattended-upgrades

# ---------------------------------------------------------------------------
# Deploy the Gitea stack (Gitea + Postgres + Caddy)
# ---------------------------------------------------------------------------
mkdir -p /home/ssm-user/gitea/logs
cd /home/ssm-user/gitea

# --- .env (DB secrets) ---
# No secret is committed to the repo: generate a strong random password on
# first boot. Export DB_PASSWORD before this runs if you need a fixed value.
DB_PASSWORD="${DB_PASSWORD:-$(openssl rand -hex 24)}"
cat > .env <<ENVEOF
POSTGRES_USER=gitea
POSTGRES_PASSWORD=${DB_PASSWORD}
POSTGRES_DB=gitea
ENVEOF

# --- docker-compose.yml ---
cat > docker-compose.yml <<'COMPOSEEOF'
services:
  db:
    image: postgres:16-alpine
    restart: unless-stopped
    environment:
      - POSTGRES_USER=${POSTGRES_USER}
      - POSTGRES_PASSWORD=${POSTGRES_PASSWORD}
      - POSTGRES_DB=${POSTGRES_DB}
    volumes:
      - db-data:/var/lib/postgresql/data
    networks:
      - gitea

  gitea:
    image: gitea/gitea:1.22
    restart: unless-stopped
    depends_on:
      - db
    environment:
      - GITEA__server__ROOT_URL=https://example.com/
      - GITEA__server__DOMAIN=example.com
      - GITEA__server__START_SSH_SERVER=false
      - GITEA__server__DISABLE_SSH=true
      - GITEA__server__DISABLE_HTTP_GIT=false
      - GITEA__server__SSH_PORT=2222
      - GITEA__service__REQUIRE_SIGNIN_VIEW=false
      - GITEA__service__DISABLE_REGISTRATION=true
      - GITEA__service__ALLOW_ONLY_EXTERNAL_REGISTRATION=false
      - GITEA__security__REVERSE_PROXY_TRUSTED_PROXIES=172.16.0.0/12
      - GITEA__openid__ENABLE_OPENID_SIGNIN=false
      - GITEA__database__DB_TYPE=postgres
      - GITEA__database__HOST=db:5432
      - GITEA__database__NAME=${POSTGRES_DB}
      - GITEA__database__USER=${POSTGRES_USER}
      - GITEA__database__PASSWD=${POSTGRES_PASSWORD}
    volumes:
      - gitea-data:/data
    ports:
      - "127.0.0.1:3000:3000"
    networks:
      - gitea

  caddy:
    image: caddy:2
    restart: unless-stopped
    depends_on:
      - gitea
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy-data:/data
      - ./logs:/logs
    networks:
      - gitea

volumes:
  db-data:
  gitea-data:
  caddy-data:

networks:
  gitea:
    name: gitea
COMPOSEEOF

# --- Caddyfile ---
cat > Caddyfile <<'CADDYEOF'
# Caddy reverse proxy config
# Auto-HTTPS via Let's Encrypt for example.com + www, redirect www -> bare domain

{
    # Shared access log config, referenced by site blocks below.
    log {
        output file /logs/access.log {
            roll_size 10mb
            roll_keep 5
        }
        format console
    }
}

example.com {
    # Redirect only the exact root path to the user's profile page.
    # Everything else (repos, login, etc.) proxies to Gitea normally.
    @root path /
    redir @root /your-username permanent

    # Block AI crawlers (OpenAI, Anthropic, Perplexity, etc.) - 403
    @ai_bots {
        header User-Agent *GPTBot*
        header User-Agent *ChatGPT-User*
        header User-Agent *OAI-SearchBot*
        header User-Agent *ClaudeBot*
        header User-Agent *anthropic-ai*
        header User-Agent *CCBot*
        header User-Agent *PerplexityBot*
        header User-Agent *Bytespider*
        header User-Agent *Google-Extended*
        header User-Agent *Applebot-Extended*
        header User-Agent *cohere-ai*
        header User-Agent *Diffbot*
    }
    respond @ai_bots 403

    reverse_proxy gitea:3000
    log
}

www.example.com {
    redir https://example.com{uri} permanent
    log
}
CADDYEOF

# --- fail2ban configs ---
# NOTE: the whitelisted IP below (ignoreip) is the admin's home IP.
# If your ISP rotates it, update it or remove the ignoreip line.
tee /etc/fail2ban/filter.d/gitea-caddy.conf > /dev/null <<'F'
[Definition]
failregex = ^.*"remote_ip": "<HOST>".*"method": "POST".*"uri": "/user/login".*"status": 200.*$
ignoreregex =
F

tee /etc/fail2ban/filter.d/gitea-requests.conf > /dev/null <<'F'
[Definition]
failregex = ^.*"remote_ip": "<HOST>".*"method": "[A-Z]+".*$
ignoreregex =
F

tee /etc/fail2ban/jail.d/gitea.conf > /dev/null <<'J'
[gitea-login]
enabled = true
filter = gitea-caddy
logpath = /home/ssm-user/gitea/logs/access.log
maxretry = 5
findtime = 10m
bantime = 1h
J

tee /etc/fail2ban/jail.d/gitea-requests.conf > /dev/null <<'J'
[gitea-requests]
enabled = true
filter = gitea-requests
logpath = /home/ssm-user/gitea/logs/access.log
maxretry = 100
findtime = 30s
bantime = 15m
ignoreip = 127.0.0.1/8 203.0.113.10
J

# Ensure the Caddy access log exists before fail2ban reads it,
# otherwise the gitea-* jails fail with "no log file".
mkdir -p /home/ssm-user/gitea/logs
touch /home/ssm-user/gitea/logs/access.log
systemctl restart fail2ban

# --- Pull images and start the stack ---
cd /home/ssm-user/gitea
docker compose up -d

# Make the deploy dir owned by ssm-user so future SSM maintenance is painless.
chown -R ssm-user:ssm-user /home/ssm-user/gitea

echo "=== userdata.sh complete ==="
