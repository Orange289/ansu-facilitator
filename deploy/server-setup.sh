#!/usr/bin/env bash
# Runs ON THE SERVER (as root). Installs Node.js, nginx and the site.
# Expects /root/site.bundle (git bundle of the prod branch) and /root/env.local.
# Safe to run again: every step checks what is already done.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

APP_DIR=/var/www/anyaansu-facilitator
APP_USER=anyaansu
DOMAIN=anyaansu-facilitator.su
REPO_URL=https://github.com/Orange289/ansu-facilitator.git

step() { echo; echo "===== [$(date -u +%H:%M:%S)] $* ====="; }

step "0. Server info"
grep PRETTY /etc/os-release || true
nproc; free -h | head -2; df -h / | tail -1

step "1. System packages"
apt-get update -q
apt-get install -y -q nginx git curl ca-certificates fail2ban certbot python3-certbot-nginx

step "2. Swap file (helps the build on 2 GB RAM)"
if ! swapon --show | grep -q /swapfile; then
  fallocate -l 2G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi
swapon --show

step "3. Node.js 22"
if ! node -v 2>/dev/null | grep -q '^v22\.'; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y -q nodejs
fi
echo "node $(node -v), npm $(npm -v)"

step "4. App user and code"
id "$APP_USER" >/dev/null 2>&1 || useradd --system --create-home --shell /usr/sbin/nologin "$APP_USER"
git config --global --add safe.directory "$APP_DIR" || true
if [ ! -d "$APP_DIR/.git" ]; then
  mkdir -p "$(dirname "$APP_DIR")"
  git clone -b prod /root/site.bundle "$APP_DIR"
else
  git -C "$APP_DIR" fetch /root/site.bundle prod
  git -C "$APP_DIR" checkout -B prod FETCH_HEAD
  git -C "$APP_DIR" reset --hard FETCH_HEAD
fi
git -C "$APP_DIR" remote set-url origin "$REPO_URL"
git -C "$APP_DIR" log -1 --oneline

if [ -f /root/env.local ]; then
  install -m 600 /root/env.local "$APP_DIR/.env.local"
  rm -f /root/env.local
fi
test -f "$APP_DIR/.env.local" && echo ".env.local in place" || echo "WARNING: .env.local missing (contact form will not work)"

step "5. Install dependencies and build"
cd "$APP_DIR"
npm ci --no-audit --no-fund
NEXT_TELEMETRY_DISABLED=1 NEXT_PRIVATE_BUILD_WORKER=0 npm run build
chown -R "$APP_USER:$APP_USER" "$APP_DIR"
chmod 600 "$APP_DIR/.env.local" 2>/dev/null || true

step "6. systemd service"
cat > /etc/systemd/system/anyaansu.service <<EOF
[Unit]
Description=anyaansu-facilitator Next.js site
After=network.target

[Service]
Type=simple
User=$APP_USER
WorkingDirectory=$APP_DIR
Environment=NODE_ENV=production
Environment=NEXT_TELEMETRY_DISABLED=1
ExecStart=$APP_DIR/node_modules/.bin/next start -H 127.0.0.1 -p 3000
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable anyaansu.service
systemctl restart anyaansu.service

step "7. nginx"
cat > /etc/nginx/sites-available/anyaansu <<EOF
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name $DOMAIN www.$DOMAIN _;

    client_max_body_size 10m;

    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
    }
}
EOF
ln -sf /etc/nginx/sites-available/anyaansu /etc/nginx/sites-enabled/anyaansu
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl enable nginx
systemctl reload nginx || systemctl restart nginx

step "8. SSH: keys only (bots keep guessing passwords)"
systemctl enable --now fail2ban || true
if [ -s /root/.ssh/authorized_keys ]; then
  printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' > /etc/ssh/sshd_config.d/00-keys-only.conf
  sshd -t && (systemctl reload ssh || systemctl reload sshd || true)
  echo "Password login over SSH disabled (Beget VNC console still works with the password)"
else
  echo "No authorized_keys found, leaving password login on"
fi

step "9. Checks"
ok=0
for i in $(seq 1 30); do
  if curl -fsS -o /dev/null http://127.0.0.1:3000/ru; then ok=1; break; fi
  sleep 2
done
systemctl is-active anyaansu.service nginx || true
echo "app  /ru  -> $(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/ru)"
echo "nginx /ru -> $(curl -s -o /dev/null -w '%{http_code}' -H "Host: $DOMAIN" http://127.0.0.1/ru)"
free -h | head -3
if [ "$ok" = 1 ]; then
  echo; echo "RESULT: OK, site is running on the server"
else
  echo; echo "RESULT: FAILED, app did not respond"
  journalctl -u anyaansu.service -n 50 --no-pager || true
  exit 1
fi
