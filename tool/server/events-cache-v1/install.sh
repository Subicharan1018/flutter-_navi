#!/usr/bin/env bash
# events-cache-v1: the first request after the events cache expires no longer waits ~6 s.
# Patches navivibe/discover.py (only _all_events). Needs no new settings.
#
# Run on the server as the service user (no sudo), from the folder this file is in:
#     bash install.sh --check     # tests on a scratch copy, changes nothing
#     bash install.sh
# Safe to re-run. Backs up, patches, tests the live tree and puts the file back
# if a test fails. Prints the restart.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SHUF=${SHUF:-/opt/shuffle-server}
PY=$SHUF/venv/bin/python
FILES="navivibe/discover.py"
STAMP=$(date +%Y%m%d-%H%M%S)
BK=$SHUF/backups/events-cache-v1-$STAMP
TEST=navivibe/tests/test_events_cache_v1.py
# the new tests, plus every existing test that reads the events cache
OLD=$(cd "$SHUF" && grep -l "_all_events\|discover\._events" navivibe/tests/test_*.py 2>/dev/null | tr '\n' ' ')
TESTS="$TEST $OLD"

for f in $FILES; do [ -f "$SHUF/$f" ] || { echo "!! $SHUF/$f not found"; exit 1; }; done
[ -x "$PY" ] || { echo "!! $PY not found"; exit 1; }

echo "== 1/4 tests on a scratch copy first (nothing live is touched)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cp -a "$SHUF/navivibe" "$T/navivibe"
"$PY" -I "$HERE/patch_events_cache_v1.py" "$T/navivibe"
cp "$HERE/tests/test_events_cache_v1.py" "$T/$TEST"
(cd "$T" && PYTHONPATH="$T" "$PY" -m pytest $TESTS -q -p no:cacheprovider | tail -3)
[ "${1:-}" = "--check" ] && { echo "check passed; nothing changed"; exit 0; }

echo "== 2/4 back up what runs now -> $BK"
mkdir -p "$BK/navivibe"
for f in $FILES; do cp -a "$SHUF/$f" "$BK/$f"; done

restore() {
  echo "!! a test failed on the live tree: putting the file back"
  for f in $FILES; do cp -a "$BK/$f" "$SHUF/$f"; done
  rm -f "$SHUF/$TEST"
  exit 1
}

echo "== 3/4 patch the live code"
"$PY" -I "$HERE/patch_events_cache_v1.py" "$SHUF/navivibe"
cp "$HERE/tests/test_events_cache_v1.py" "$SHUF/$TEST"

echo "== 4/4 tests on the live tree"
(cd "$SHUF" && PYTHONPATH="$SHUF" "$PY" -m pytest $TESTS -q -p no:cacheprovider | tail -3) || restore

cat <<EOS

Done. Backup: $BK

Restart the shuffle server so it loads the patch (needs sudo):
    sudo systemctl restart navivibe
    sleep 30; curl -s http://127.0.0.1:5500/ready; echo

The first app open right after a restart still loads the events once (a few seconds);
after that, expiry no longer makes anyone wait.

Rollback:
    cp -a $BK/navivibe/discover.py $SHUF/navivibe/discover.py
    rm -f $SHUF/$TEST
    sudo systemctl restart navivibe
EOS
