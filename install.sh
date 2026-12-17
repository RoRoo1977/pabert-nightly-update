#!/usr/bin/env bash
# Idempotent installation on a host. Usage: sudo bash install.sh [dockcheck-path]
# Does not touch existing keys in /etc/nightly-update.env.
set -euo pipefail
DC="${1:-/usr/bin/dockcheck.sh}"; DIR="$(cd "$(dirname "$0")" && pwd)/files"
install -m 750 "$DIR/nightly-update.sh" /usr/local/bin/nightly-update.sh
install -m 644 "$DIR/nightly-update.service" "$DIR/nightly-update.timer" /etc/systemd/system/
if [ ! -f /etc/nightly-update.env ]; then
  install -m 600 /dev/null /etc/nightly-update.env
  printf 'PUSHOVER_TOKEN=\nPUSHOVER_USER=\nDOCKCHECK=%s\nDC_USER=%s\n' "$DC" "${SUDO_USER:-root}" > /etc/nightly-update.env
  echo "NOTE: fill in PUSHOVER_TOKEN and PUSHOVER_USER in /etc/nightly-update.env"
fi
systemctl daemon-reload
if grep -qE '^PUSHOVER_TOKEN=.+' /etc/nightly-update.env; then
  systemctl enable --now nightly-update.timer
else
  echo "Timer NOT enabled (keys missing)."
fi
echo "$(hostname): ok"
