#!/usr/bin/env bash
# session-resume-v1: what was playing survives every device closing, and a restart
#   navivibe-session keeps each user's last song, position and queue on disk (paused),
#   stops the position at the host's last sign of life, notices a dead host in ~30 s,
#   refuses an idle device's stray updates, and (protocol 5) sends the queue only when
#   it changed. Protocol 1-4 clients keep working unchanged.
#
# Run on the server as the service's user (no sudo), from the folder this file is in:
#     bash install.sh --check     # scratch copy only: patch + run the tests, install nothing
#     bash install.sh             # the real thing
# Safe to re-run. Tests on a scratch copy first, backs up, patches, tests the live
# tree and puts everything back if a test fails. Prints the sudo line.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SHUF=${SHUF:-/opt/shuffle-server}
PY=$SHUF/venv/bin/python
STAMP=$(date +%Y%m%d-%H%M%S)
BK=$SHUF/backups/session-resume-v1-$STAMP
NEW_TEST=navivibe/tests/test_session_resume_v1.py
# Patched in place: the service, and the two older tests that state what this changes.
PATCHED="navivibe/session.py navivibe/tests/test_session_proto3.py navivibe/tests/test_session_queue_v1.py"
TESTS="navivibe/tests/test_session_sync.py navivibe/tests/test_session_proto3.py
       navivibe/tests/test_session_security.py navivibe/tests/test_session_queue_v1.py
       navivibe/tests/test_cross_device_v1.py $NEW_TEST"
CHECK=0; [ "${1:-}" = "--check" ] && CHECK=1

[ -x "$PY" ] || { echo "!! $PY not found"; exit 1; }
[ "$(id -un)" != root ] || { echo "!! run as the service's user, not root"; exit 1; }
for f in $PATCHED navivibe/tests/test_cross_device_v1.py; do
  [ -f "$SHUF/$f" ] || { echo "!! $SHUF/$f not found (session-queue-v1 and cross-device-v1 come first)"; exit 1; }
done

patch_tree() {  # $1 = the tree
  for f in $PATCHED; do "$PY" -I "$HERE/patch_session.py" "$1/$f" || return 1; done
  cp "$HERE/files/$NEW_TEST" "$1/$NEW_TEST"
}

echo "== 1/4 tests on a scratch copy first (nothing live is touched)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cp -a "$SHUF/navivibe" "$T/navivibe"
find "$T/navivibe" -name __pycache__ -prune -exec rm -rf {} +
patch_tree "$T" || { echo "!! the patch does not fit this session.py: nothing installed"; exit 1; }
if (cd "$T" && PYTHONPATH="$T" "$PY" -m pytest $TESTS -q -p no:cacheprovider > "$T/.tests.log" 2>&1); then
  tail -1 "$T/.tests.log"
else
  tail -30 "$T/.tests.log"; echo "!! scratch tests failed: nothing installed"; exit 1
fi
if [ "$CHECK" = 1 ]; then
  if grep -q "session-resume-v1" "$SHUF/navivibe/session.py"; then
    echo "== --check: already installed on the live file; the patch is a no-op here. Nothing changed."
  else
    echo "== --check: the patch applies cleanly and every test passes. Nothing was installed."
  fi
  exit 0
fi

echo "== 2/4 back up what runs now -> $BK"
mkdir -p "$BK/navivibe/tests"
for f in $PATCHED; do cp -a "$SHUF/$f" "$BK/$f"; done
if [ -e "$SHUF/$NEW_TEST" ]; then cp -a "$SHUF/$NEW_TEST" "$BK/$NEW_TEST"; else : > "$BK/test-was-new"; fi

restore() {
  echo "!! a step failed on the live tree: putting the old files back"
  for f in $PATCHED; do cp -a "$BK/$f" "$SHUF/$f"; done
  if [ -e "$BK/test-was-new" ]; then rm -f "$SHUF/$NEW_TEST"; else cp -a "$BK/$NEW_TEST" "$SHUF/$NEW_TEST"; fi
  echo "   restored from $BK (the running service never saw the change: it was not restarted)"
  exit 1
}

echo "== 3/4 patch the live code, add the tests"
patch_tree "$SHUF" || restore
"$PY" -m py_compile "$SHUF/navivibe/session.py" || restore

echo "== 4/4 tests on the live tree"
if (cd "$SHUF" && PYTHONPATH="$SHUF" "$PY" -m pytest $TESTS -q -p no:cacheprovider > "$T/.live.log" 2>&1); then
  tail -1 "$T/.live.log"
else
  tail -30 "$T/.live.log"; restore
fi

cat <<EOS

Done. Backup: $BK

Restart the session service so it remembers (needs sudo; every device
reconnects by itself within a few seconds):
    sudo systemctl restart navivibe-session
    sleep 3; curl -s http://127.0.0.1:5501/health; echo

The saved states are in $SHUF/session_state (0700; one small file per user:
song ids, titles, position). Another place: NAVIVIBE_SESSION_STATE_DIR in the unit.

Rollback:
    for f in $PATCHED; do cp -a $BK/\$f $SHUF/\$f; done
    rm -f $SHUF/$NEW_TEST
    sudo systemctl restart navivibe-session
EOS
