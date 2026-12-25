#!/usr/bin/env bash
# Runs ON THE SERVER as root, installed as /usr/local/bin/anyaansu-deploy.
# GitHub Actions starts it over SSH (user "deploy", which can run nothing else).
# Pulls origin/prod, builds, restarts. If anything fails, puts the previous version back.
# After editing this file, reinstall it with deploy/setup-autodeploy.sh.
set -Eeuo pipefail

APP_DIR=/var/www/anyaansu-facilitator
APP_USER=anyaansu
SERVICE=anyaansu.service
BACKUP=/var/www/.anyaansu-previous
URL=http://127.0.0.1:3000/ru

exec 9>/run/anyaansu-deploy.lock
flock -w 900 9 || { echo "Another deploy is still running"; exit 1; }

cd "$APP_DIR"
as_app() { runuser -u "$APP_USER" -- env HOME="/home/$APP_USER" NEXT_TELEMETRY_DISABLED=1 "$@"; }

healthy() {
  for _ in $(seq 1 30); do
    if systemctl is-active --quiet "$SERVICE" && curl -fsS -m 5 -o /dev/null "$URL"; then return 0; fi
    sleep 2
  done
  return 1
}

OLD=$(as_app git rev-parse HEAD)

rollback() {
  trap - ERR
  set +e
  echo "DEPLOY FAILED, restoring $OLD"
  as_app git reset --hard "$OLD"
  for d in .next node_modules; do
    if [ -d "$BACKUP/$d" ]; then rm -rf "${APP_DIR:?}/$d"; mv "$BACKUP/$d" "$APP_DIR/$d"; fi
  done
  systemctl restart "$SERVICE"
  if healthy; then echo "Previous version is running"; else echo "WARNING: previous version did not start"; fi
  exit 1
}

echo "== Fetch"
as_app git fetch --prune origin prod
NEW=$(as_app git rev-parse FETCH_HEAD)
echo "$OLD -> $NEW"

echo "== Back up the current version"
rm -rf "$BACKUP"
mkdir -m 700 "$BACKUP"
cp -a .next node_modules "$BACKUP/"

trap rollback ERR

echo "== Build"
as_app git checkout -q -f -B prod "$NEW"
as_app npm ci --no-audit --no-fund
as_app env NEXT_PRIVATE_BUILD_WORKER=0 npm run build

echo "== Restart"
systemctl restart "$SERVICE"
healthy

echo "DEPLOY OK: $(as_app git log -1 --oneline)"
