#!/usr/bin/env bash
# reshuffle-v2: Reshuffle stops counting the songs you rejected as listened to,
# and ranks your favourites up again. Normal playback is unchanged.
# Patches navivibe/recsys/recommender.py and navivibe/server.py.
#
# Run on the server as subi (no sudo), from the folder this file is in:
#     bash install.sh --check     # tests on a scratch copy, changes nothing
#     bash install.sh
# Safe to re-run. Backs up, patches, tests the live tree and puts the files back
# if a test fails. Prints the restart.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SHUF=${SHUF:-/opt/shuffle-server}
PY=$SHUF/venv/bin/python
FILES="navivibe/recsys/recommender.py navivibe/server.py"
STAMP=$(date +%Y%m%d-%H%M%S)
BK=$SHUF/backups/reshuffle-v2-$STAMP
TEST=navivibe/tests/test_reshuffle_v2.py
TESTS="$TEST navivibe/tests/test_reshuffle_v1.py navivibe/tests/test_v3.py"

for f in $FILES; do [ -f "$SHUF/$f" ] || { echo "!! $SHUF/$f not found"; exit 1; }; done
[ -x "$PY" ] || { echo "!! $PY not found"; exit 1; }

echo "== 1/4 tests on a scratch copy first (nothing live is touched)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cp -a "$SHUF/navivibe" "$T/navivibe"
"$PY" -I "$HERE/patch_reshuffle_v2.py" "$T/navivibe"
cp "$HERE/tests/test_reshuffle_v2.py" "$T/$TEST"
(cd "$T" && PYTHONPATH="$T" "$PY" -m pytest $TESTS -q -p no:cacheprovider | tail -3)
[ "${1:-}" = "--check" ] && { echo "check passed; nothing changed"; exit 0; }

echo "== 2/4 back up what runs now -> $BK"
mkdir -p "$BK/navivibe/recsys"
for f in $FILES; do cp -a "$SHUF/$f" "$BK/$f"; done

restore() {
  echo "!! a test failed on the live tree: putting the files back"
  for f in $FILES; do cp -a "$BK/$f" "$SHUF/$f"; done
  rm -f "$SHUF/$TEST"
  exit 1
}

echo "== 3/4 patch the live code"
"$PY" -I "$HERE/patch_reshuffle_v2.py" "$SHUF/navivibe"
cp "$HERE/tests/test_reshuffle_v2.py" "$SHUF/$TEST"

echo "== 4/4 tests on the live tree"
(cd "$SHUF" && PYTHONPATH="$SHUF" "$PY" -m pytest $TESTS -q -p no:cacheprovider | tail -3) || restore

cat <<EOS

Done. Backup: $BK

Restart the shuffle server so it loads the patch (needs sudo):
    sudo systemctl restart navivibe
    sleep 30; curl -s http://127.0.0.1:5500/ready; echo

Rollback:
    cp -a $BK/navivibe/recsys/recommender.py $SHUF/navivibe/recsys/recommender.py
    cp -a $BK/navivibe/server.py $SHUF/navivibe/server.py
    rm -f $SHUF/$TEST
    sudo systemctl restart navivibe
EOS
