#!/usr/bin/env bash
# Runs power-guard against pretend charger and battery files, in dry-run: no root, nothing sleeps, no alert is sent.
HERE=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
failed=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; failed=1; sed 's/^/      /' "$T/out"; }

go() { # <seconds until the charger returns, or "never"> <battery> [VAR=value ...]
  local back=$1 bat=$2; shift 2
  echo 0 > "$T/ac"; echo "$bat" > "$T/bat"
  [ "$back" = never ] || (sleep "$back"; echo 1 > "$T/ac") &
  env AC_FILE="$T/ac" BAT_FILE="$T/bat" LOG_FILE="$T/log" ENV_FILE="$T/none" DRY_RUN=1 ONCE=1 \
    GRACE_S=4 FLICKER_S=1 POLL_S=1 WAKE_EVERY_S=900 AWAKE_CHECK_S=1 REMIND_AT_S="2" DRY_SLEEP_S=1 "$@" \
    timeout 30 bash "$HERE/files/power-guard" run > "$T/out" 2>&1
  local code=$?
  wait
  return $code
}
has() { grep -q "$1" "$T/out"; }

go 2 60 && has "Power cut" && has "did not sleep" && ! has "would sleep" && pass "power back within the grace time: no sleep" || fail "short cut"
go 9 60 && has "sleeps in about" && has "going to sleep" && has "would sleep" && has "awake: charger" && has "server is awake" \
  && pass "long cut: warns, sleeps, wakes until power returns" || fail "long cut"
go never 8 && has "would shut down" && ! has "would sleep" && pass "low battery: clean shutdown, no sleep" || fail "low battery"

# A flicker shorter than FLICKER_S is ignored.
echo 0 > "$T/ac"; echo 60 > "$T/bat"; (sleep 1; echo 1 > "$T/ac") &
env AC_FILE="$T/ac" BAT_FILE="$T/bat" LOG_FILE="$T/log" ENV_FILE="$T/none" DRY_RUN=1 ONCE=1 FLICKER_S=3 POLL_S=1 \
  timeout 7 bash "$HERE/files/power-guard" run > "$T/out" 2>&1
wait; ! has "Power cut" && pass "a flicker is ignored" || fail "flicker"

AC_FILE="$T/missing" LOG_FILE="$T/log" bash "$HERE/files/power-guard" status > "$T/out" 2>&1
has "connected" && ! has "disconnected" && pass "an unreadable charger file never counts as a power cut" || fail "unreadable"

# The settings reader takes only the two alert lines from the env file.
printf 'SECRET=abc\nNTFY_TOPIC="topic-x"\n' > "$T/env"
( set -- status; ENV_FILE="$T/env"; . "$HERE/files/power-guard" >/dev/null 2>&1; setting NTFY_TOPIC ) > "$T/out" 2>&1
[ "$(cat "$T/out")" = "topic-x" ] && pass "reads only the alert topic from the env file" || fail "env reader"

[ $failed = 0 ] && echo "all checks passed"
exit $failed
