#!/usr/bin/env bash
# Runs ON THE MAC (VPN off). Gets a free Let's Encrypt certificate on the server
# and turns on https with a redirect from http. Log: deploy/https-report.log
set -uo pipefail

SERVER=root@31.129.97.49
IP=31.129.97.49
DOMAIN=anyaansu-facilitator.su

cd "$(dirname "$0")/.." || exit 1
REPORT="deploy/https-report.log"

ssh -o ConnectTimeout=30 "$SERVER" "bash -s" <<EOF 2>&1 | tee "$REPORT"
set -u
for host in $DOMAIN www.$DOMAIN; do
  got=\$(getent ahostsv4 \$host | awk 'NR==1{print \$1}')
  echo "DNS \$host -> \$got"
  if [ "\$got" != "$IP" ]; then
    echo "RESULT: DNS ещё не обновился для \$host. Подожди 30-60 минут и запусти снова."
    exit 2
  fi
done
certbot --nginx -d $DOMAIN -d www.$DOMAIN --non-interactive --agree-tos \
  --register-unsafely-without-email --redirect || { echo "RESULT: certbot FAILED"; exit 1; }
systemctl list-timers certbot.timer --no-pager | head -3
echo "https /ru -> \$(curl -s -o /dev/null -w '%{http_code}' https://$DOMAIN/ru)"
echo "RESULT: OK, https работает"
EOF
echo
echo ">>> Закончено. Включай VPN и пиши Claude."
