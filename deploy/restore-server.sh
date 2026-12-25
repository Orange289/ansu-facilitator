#!/usr/bin/env bash
# Runs ON THE MAC. Copies the site to the new server and runs server-setup.sh there.
# Full log goes to deploy/setup-report.log
set -uo pipefail

SERVER=root@31.129.97.49
SSH_OPTS=(-o StrictHostKeyChecking=accept-new -o ConnectTimeout=30 -o ServerAliveInterval=30)

cd "$(dirname "$0")/.." || exit 1
REPORT="deploy/setup-report.log"
TMP=$(mktemp -d)
: > "$REPORT"

say() { echo ">>> $*" | tee -a "$REPORT"; }

say "Готовлю файлы сайта..."
git bundle create "$TMP/site.bundle" prod >>"$REPORT" 2>&1 || { say "ОШИБКА: не удалось собрать файлы"; exit 1; }

say "Копирую на сервер (может спросить пароль от ключа)..."
if ! scp "${SSH_OPTS[@]}" "$TMP/site.bundle" deploy/server-setup.sh "$SERVER:/root/" >>"$REPORT" 2>&1; then
  say "ОШИБКА: не удалось подключиться к серверу. VPN точно выключен?"
  exit 1
fi
if [ -f .env.local ]; then
  scp "${SSH_OPTS[@]}" .env.local "$SERVER:/root/env.local" >>"$REPORT" 2>&1 || say "ВНИМАНИЕ: .env.local не скопировался"
fi

say "Устанавливаю сайт на сервер, это займёт 5-15 минут. Не закрывай окно."
ssh "${SSH_OPTS[@]}" "$SERVER" 'bash /root/server-setup.sh' 2>&1 | tee -a "$REPORT"
status=${PIPESTATUS[0]}

rm -rf "$TMP"
echo
if [ "$status" = 0 ]; then
  say "ГОТОВО. Можно включать VPN и писать Claude."
else
  say "ЧТО-ТО ПОШЛО НЕ ТАК (код $status). Включи VPN и напиши Claude, отчёт сохранён."
fi
