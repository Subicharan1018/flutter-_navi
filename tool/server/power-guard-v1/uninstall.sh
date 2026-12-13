#!/usr/bin/env bash
# Removes power-guard. Run with sudo.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "!! run with sudo"; exit 1; }
systemctl disable --now power-guard 2>/dev/null || true
rm -f /etc/systemd/system/power-guard.service /usr/local/bin/power-guard /etc/default/power-guard
systemctl daemon-reload
echo "power-guard removed (its log stays at /var/log/power-guard.log)"
