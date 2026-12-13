#!/usr/bin/env bash
# power-guard-v1: installs the power-cut watcher. Run on the server:  sudo bash install.sh
# Adds three files and one service; changes no existing setting. Undo: sudo bash uninstall.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)

[ "$(id -u)" = 0 ] || { echo "!! run with sudo: sudo bash install.sh"; exit 1; }
[ -r /sys/class/power_supply/ACAD/online ] || { echo "!! no charger sensor at /sys/class/power_supply/ACAD: nothing installed"; exit 1; }
command -v rtcwake >/dev/null || { echo "!! rtcwake is missing: nothing installed"; exit 1; }

echo "== tests (pretend charger, nothing sleeps)"
bash "$HERE/test.sh" || { echo "!! tests failed: nothing installed"; exit 1; }

install -m 755 "$HERE/files/power-guard" /usr/local/bin/power-guard
install -m 644 "$HERE/files/power-guard.service" /etc/systemd/system/power-guard.service
[ -e /etc/default/power-guard ] || install -m 644 "$HERE/files/power-guard.default" /etc/default/power-guard
systemctl daemon-reload
systemctl enable --now power-guard
sleep 2
systemctl is-active power-guard
/usr/local/bin/power-guard status
cat <<EOS

Done. Check the phone alert:   sudo power-guard notify "test"
Watch it:                      journalctl -u power-guard -f
Then the real test, with you there: unplug the charger.
Undo:                          sudo bash uninstall.sh
EOS
