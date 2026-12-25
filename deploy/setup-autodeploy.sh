#!/usr/bin/env bash
# Runs ON THE MAC. Lets GitHub Actions deploy to the server: installs
# server-deploy.sh and a "deploy" user whose SSH keys can only run that script.
# Safe to run again. Usage: setup-autodeploy.sh KEY.pub [KEY2.pub ...]
set -euo pipefail

SERVER=root@31.129.97.49
[ $# -ge 1 ] || { echo "Usage: $0 KEY.pub [KEY2.pub ...]"; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for key in "$@"; do
  ssh-keygen -lf "$key" >/dev/null
  printf 'restrict,command="sudo /usr/local/bin/anyaansu-deploy" %s\n' "$(cat "$key")"
done > "$TMP/anyaansu-deploy-keys"
cp "$HERE/server-deploy.sh" "$TMP/anyaansu-deploy"

scp -q "$TMP/anyaansu-deploy" "$TMP/anyaansu-deploy-keys" "$SERVER:/root/"
ssh "$SERVER" 'bash -s' <<'EOF'
set -euo pipefail
install -o root -g root -m 755 /root/anyaansu-deploy /usr/local/bin/anyaansu-deploy
id deploy >/dev/null 2>&1 || useradd --create-home --shell /bin/bash deploy
install -d -o deploy -g deploy -m 700 /home/deploy/.ssh
install -o deploy -g deploy -m 600 /root/anyaansu-deploy-keys /home/deploy/.ssh/authorized_keys
echo 'deploy ALL=(root) NOPASSWD: /usr/local/bin/anyaansu-deploy ""' > /root/anyaansu-sudoers
visudo -cf /root/anyaansu-sudoers
install -o root -g root -m 440 /root/anyaansu-sudoers /etc/sudoers.d/anyaansu-deploy
rm -f /root/anyaansu-deploy /root/anyaansu-deploy-keys /root/anyaansu-sudoers
echo "Auto-deploy access is ready"
EOF
