#!/usr/bin/env bash
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SHUF=${SHUF:-/opt/shuffle-server}
if [[ $(id -u) == 0 ]]; then
  echo 'Run as the service account, not root.' >&2
  exit 1
fi
exec "$SHUF/venv/bin/python" -I -B "$HERE/install.py" --root "$SHUF" "$@"
