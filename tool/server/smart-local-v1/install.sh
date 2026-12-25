#!/usr/bin/env bash
# Run as the owner of the source tree. No service operations.
set -euo pipefail
cd "$(dirname "$0")"
ROOT=${SHUF:-/opt/shuffle-server}
PY=${PYTHON:-"$ROOT/venv/bin/python"}
patch_source() {
    "$PY" -B -I patch_smart_local.py "$1" --root "$ROOT"
}
case "${1:---check}" in
    --rollback) patch_source rollback; exit ;;
    --backup) patch_source backup; exit ;;
    --check|--install) ;;
    *) echo 'Usage: bash install.sh [--check|--backup|--install|--rollback]' >&2; exit 2 ;;
esac
patch_source check
SMART_LOCAL_SOURCE="$ROOT" OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=2 \
    "$PY" -I -B -m pytest -p no:cacheprovider -q test_smart_local.py
if [[ ${1:-} == --install ]]; then
    patch_source install
fi
