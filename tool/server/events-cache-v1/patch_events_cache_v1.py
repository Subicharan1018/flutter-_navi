"""events-cache-v1: the first request after the events cache expires no longer waits ~6 s.

What was measured (three days of the shuffle server's slow-request log): /predict/discovery
and /rotation/back, plus /catalog/songs and /weekly/exploration, each took 5.5-7.7 s in
bursts, every burst starting the moment the app opened Home and fired several of them at
once. They all read navivibe.discover._all_events(), which keeps every user's play events
for EVENTS_TTL_S (600 s) and, when the copy is older, reloads all of it from the per-user
SQLite files before answering, with no lock. So the first request after each expiry waited
for the full reload, and the others it arrived with each waited too (or reloaded again).

This patch changes only _all_events():

  * a copy that is still fresh is returned as before;
  * a copy that has expired is returned immediately and renewed in one background thread
    (a lock lets only one reload run at a time; a failed reload keeps the old copy and tries
    again in 60 s);
  * the very first load after a restart still has to happen once, but every request that
    arrives meanwhile waits for that one load instead of starting its own.

Nothing else changes: same data, same 600 s freshness target. A listener's newest plays can
show up in these lists up to one reload later than before (a play made just before an
expiry is picked up by the next refresh instead of the current request).

usage: python patch_events_cache_v1.py <navivibe dir>
exit 0: patched or already patched; exit 2: not the expected file (nothing written).
"""
import os
import sys

MARK = "# events-cache-v1"

EDITS = [
    (
        "import math\n"
        "import re\n"
        "import time\n",
        "import logging\n"
        "import math\n"
        "import re\n"
        "import threading\n"
        "import time\n",
    ),
    (
        "def _all_events(engine, now: float) -> list:\n"
        "    if now - _events[\"at\"] > EVENTS_TTL_S:\n"
        "        from navivibe.recsys.data import load_all\n"
        "        _events[\"events\"], _ = load_all(engine.cat)\n"
        "        _events[\"at\"] = now\n"
        "    return _events[\"events\"]\n",
        "# events-cache-v1: one reload at a time; an expired copy is served while it is renewed.\n"
        "_events_lock = threading.Lock()\n"
        "_EVENTS_RETRY_S = 60            # after a failed reload, try again in this long\n"
        "\n"
        "\n"
        "def _events_reload(engine, now: float) -> None:\n"
        "    from navivibe.recsys.data import load_all\n"
        "    events, _ = load_all(engine.cat)\n"
        "    _events[\"events\"] = events\n"
        "    _events[\"at\"] = now\n"
        "\n"
        "\n"
        "def _events_refresh_in_background(engine, now: float) -> None:\n"
        "    \"\"\"Renew the copy in a thread. The caller holds _events_lock; this releases it.\"\"\"\n"
        "    def run():\n"
        "        try:\n"
        "            _events_reload(engine, now)\n"
        "        except Exception:\n"
        "            logging.getLogger(\"navivibe.discover\").exception(\n"
        "                \"events refresh failed; keeping the old copy\")\n"
        "            _events[\"at\"] = now - EVENTS_TTL_S + _EVENTS_RETRY_S\n"
        "        finally:\n"
        "            _events_lock.release()\n"
        "    threading.Thread(target=run, name=\"events-refresh\", daemon=True).start()\n"
        "\n"
        "\n"
        "def _all_events(engine, now: float) -> list:\n"
        "    if now - _events[\"at\"] <= EVENTS_TTL_S:\n"
        "        return _events[\"events\"]\n"
        "    if _events[\"at\"] > 0.0:          # a copy exists: answer now, renew it behind the request\n"
        "        if _events_lock.acquire(blocking=False):\n"
        "            _events_refresh_in_background(engine, now)\n"
        "        return _events[\"events\"]\n"
        "    with _events_lock:               # nothing loaded yet: everyone waits for ONE load\n"
        "        if _events[\"at\"] == 0.0:\n"
        "            _events_reload(engine, now)\n"
        "    return _events[\"events\"]\n",
    ),
]


def main(root: str) -> int:
    path = os.path.join(root, "discover.py")
    with open(path, encoding="utf-8", newline="") as f:
        text = f.read()
    if MARK in text:
        print(f"   {path}: already")
        return 0
    for old, new in EDITS:
        if text.count(old) != 1:
            print(f"!! {path}: not the file this patch expects; nothing changed.")
            return 2
        text = text.replace(old, new)
    with open(path, "w", encoding="utf-8", newline="") as f:
        f.write(text)
    print(f"   {path}: patched")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
