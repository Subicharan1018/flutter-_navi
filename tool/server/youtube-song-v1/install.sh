#!/usr/bin/env bash
# youtube-song-v1: a link to one YouTube video finds that song in the usual lossless sources. Only the video's title, channel
# and length are read; nothing is downloaded from YouTube. No new setting, no new Python package.
#   tg-fetcher   new tgfetch/youtube_song.py; anchored patches to links.py, api.py, worker.py, search_owned.py, request_race.py.
#                Needs search-first-v1 (install that one first).
#
# Run on the server as the user that owns tg-fetcher (no sudo), from the folder this file is in:
#     bash install.sh            (tests on a scratch copy, then installs)
#     bash install.sh --check    (only the scratch tests: nothing live is touched)
# Safe to re-run. Backs up, patches, tests the live tree, puts everything back if a test fails.
# Prints the sudo line only after "Done". Nothing is restarted here.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TG=${TG:-/opt/tg-fetcher}
PY=$TG/venv/bin/python
STAMP=$(date +%Y%m%d-%H%M%S)
BK=$TG/backups/youtube-song-v1-$STAMP
NEW="tgfetch/youtube_song.py tests/test_youtube_song_v1.py"
PATCHED="tgfetch/links.py tgfetch/api.py tgfetch/worker.py tgfetch/search_owned.py tgfetch/request_race.py
         tests/test_sfv1_youtube.py"
PATCHED=$(echo $PATCHED)

[ -x "$PY" ] || { echo "!! $PY not found"; exit 1; }
[ "$(id -un)" != root ] || { echo "!! run as the user that owns tg-fetcher, not root"; exit 1; }
[ -f "$TG/tgfetch/search_first.py" ] || { echo "!! install search-first-v1 first"; exit 1; }
for f in $PATCHED; do
  [ -f "$TG/$f" ] || { echo "!! $TG/$f not found (install server-fixes-v1 and request-race-v1 first)"; exit 1; }
done

copy_files() {
  for f in $NEW; do cp "$HERE/files/$f" "$1/$f"; done
}

echo "== 1/4 tests on a scratch copy first (nothing live is touched)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/tg"
(cd "$TG" && tar cf - --exclude=./venv --exclude=./session --exclude=./data --exclude=./.git \
   --exclude=./backups --exclude='*/__pycache__' --exclude=./.pytest_cache --exclude='./.env*' \
   --exclude=./spike-out .) | tar xf - -C "$T/tg"
"$PY" -I "$HERE/patch_tgfetch.py" "$T/tg"
"$PY" -I "$HERE/patch_tgfetch.py" "$T/tg" >/dev/null       # a second run changes nothing
copy_files "$T/tg"
if (cd "$T/tg" && HUMAN_CHECK_FILE="$T/flag.json" "$PY" -m pytest -q -p no:cacheprovider > "$T/.tg.log" 2>&1); then
  echo "   tg-fetcher: $(tail -1 "$T/.tg.log")"
else
  tail -30 "$T/.tg.log"; echo "!! scratch tests failed: nothing installed"; exit 1
fi
[ "${1:-}" = "--check" ] && { echo "Check passed; nothing installed."; exit 0; }

echo "== 2/4 back up what runs now -> $BK"
mkdir -p "$BK/tg/tgfetch" "$BK/tg/tests"
for f in $PATCHED; do cp -a "$TG/$f" "$BK/tg/$f"; done
: > "$BK/new-tg.txt"
for f in $NEW; do
  if [ -e "$TG/$f" ]; then cp -a "$TG/$f" "$BK/tg/$f"; else echo "$f" >> "$BK/new-tg.txt"; fi
done
cat > "$BK/rollback.sh" <<EOS
#!/usr/bin/env bash
# Puts back the files youtube-song-v1 replaced on $STAMP. Restart tg-fetcher afterwards.
set -euo pipefail
cp -a "$BK/tg/." "$TG/"
while read -r f; do if [ -n "\$f" ]; then rm -f "$TG/\$f"; fi; done < "$BK/new-tg.txt"
echo "youtube-song-v1 rolled back"
EOS
restore() {
  echo "!! a test failed on the live tree: putting the old files back"
  bash "$BK/rollback.sh"; exit 1
}

echo "== 3/4 patch the live code, add the new files"
"$PY" -I "$HERE/patch_tgfetch.py" "$TG" || restore
copy_files "$TG" || restore
"$PY" -m py_compile $(for f in $PATCHED $NEW; do echo "$TG/$f"; done) || restore

echo "== 4/4 tests on the live tree"
if (cd "$TG" && HUMAN_CHECK_FILE="$T/flag-live.json" "$PY" -m pytest -q -p no:cacheprovider > "$T/.live.log" 2>&1); then
  echo "   tg-fetcher: $(tail -1 "$T/.live.log")"
else
  tail -30 "$T/.live.log"; restore
fi

cat <<EOS

Done. Backup: $BK

Restart to load it (needs sudo):
    sudo systemctl restart tg-fetcher
    sleep 20; curl -s http://127.0.0.1:5510/health; echo

Rollback:
    bash $BK/rollback.sh && sudo systemctl restart tg-fetcher
EOS
