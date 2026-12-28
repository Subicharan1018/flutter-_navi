"""search-first-v1: a person's search comes before the server's own work; the charts run starts at 06:00 IST.

Anchored patches to tgfetch/bot_pace.py, sources/deezload.py, finder.py, worker.py, trending.py and doctor.py, and to the
tests that spell out the old behaviour; each anchor must be found exactly once, or nothing is written. README.md is brought
up to date when its lines are the expected ones, and left alone when not. Needs bot-breaker-v1 and server-fixes-v1.
usage: python patch_tgfetch.py <tg-fetcher root>   exit 0 patched/already patched; exit 2 not the expected file.
"""
import sys
from pathlib import Path

BP = "tgfetch/bot_pace.py"
DZ = "tgfetch/sources/deezload.py"
FI = "tgfetch/finder.py"
WK = "tgfetch/worker.py"
TR = "tgfetch/trending.py"
DR = "tgfetch/doctor.py"
T_TR = "tests/test_trending.py"
T_FB = "tests/test_fallbacks.py"
T_WK = "tests/test_worker.py"

P = [
    # ── bot_pace.py: persons first; an answer ends the rest ──────────────────
    (BP, "import asyncio\nimport os\nimport time\n\n_lock = None\n",
     "import asyncio\nimport os\nimport time\n\nfrom tgfetch import search_first as sf      # search-first-v1\n\n_lock = None\n"),
    (BP, "def rest_message(left: float) -> str:\n",
     "def answered() -> None:\n"
     "    \"\"\"search-first-v1: the bot answered a search (a person's: background work is not asking), so the rest is over.\"\"\"\n"
     "    global _fails, _rest_until\n"
     "    if resting():\n"
     "        _log.info(\"bot-breaker: the music bot answered a search: the rest is over\")\n"
     "    _fails, _rest_until = 0, 0.0\n\n\n"
     "def rest_message(left: float) -> str:\n"),
    (BP,
     "    if _lock is None:\n        _lock = asyncio.Lock()\n    async with _lock:\n        pause = _next_at - time.monotonic()\n"
     "        if pause > 0:\n            await asyncio.sleep(pause)\n        _next_at = time.monotonic() + gap\n",
     "    if _lock is None:\n        _lock = sf.FirstLock()\n"
     "    while True:                              # search-first-v1: a person who came during the pause takes this turn\n"
     "        async with _lock:\n            pause = _next_at - time.monotonic()\n"
     "            if pause > 0:\n                await asyncio.sleep(pause)\n"
     "            if sf.is_person() or not _lock.person_waiting():\n"
     "                _next_at = time.monotonic() + gap\n                return\n"),

    # ── deezload.py ──────────────────────────────────────────────────────────
    (DZ, "from tgfetch.config import Settings\n",
     "from tgfetch import search_first as sf      # search-first-v1\nfrom tgfetch.config import Settings\n"),
    (DZ, "        self._lock = asyncio.Lock()\n", "        self._lock = sf.FirstLock()              # search-first-v1: persons first\n"),
    (DZ, "        self._pick_lock = asyncio.Lock()\n", "        self._pick_lock = sf.FirstLock()         # search-first-v1\n"),
    (DZ, "        left = bot_pace.resting()\n",
     "        # search-first-v1: the rest is for background work; a person's own request is always really asked.\n"
     "        left = 0 if sf.is_person() else bot_pace.resting()\n"),
    (DZ, "            if pause > 0:\n                await asyncio.sleep(pause)\n            began = time.monotonic()\n            try:\n                async with self._lock:\n",
     "            if pause > 0:\n"
     "                if sf.is_search() and pause > sf.SEARCH_FLOOD_S:       # search-first-v1: say so, don't sleep it\n"
     "                    raise SourceError(f\"Telegram rate limit: wait {int(pause) + 1}s\")\n"
     "                await asyncio.sleep(pause)\n            began = time.monotonic()\n            try:\n                async with self._lock:\n"),
    (DZ, "                    raise SourceError(f\"Telegram rate limit: wait {e.seconds}s\") from e\n                self._flood_until",
     "                    raise SourceError(f\"Telegram rate limit: wait {e.seconds}s\") from e\n"
     "                if sf.is_search() and e.seconds > sf.SEARCH_FLOOD_S:   # search-first-v1\n"
     "                    self._flood_until = max(self._flood_until, time.monotonic() + e.seconds + 1)\n"
     "                    raise SourceError(f\"Telegram rate limit: wait {e.seconds}s\") from e\n"
     "                self._flood_until"),
    (DZ, "f\"{prefix} {query}\".strip(), **extra)\n",
     "f\"{prefix} {query}\".strip(), **extra)\n        bot_pace.answered()                     # search-first-v1\n"),

    # ── finder.py: a person's search is bounded ──────────────────────────────
    (FI, "import asyncio\nimport logging\nfrom dataclasses", "import asyncio\nimport logging\nimport time\nfrom dataclasses"),
    (FI, "from tgfetch.rank import WEAK, Candidate, score_candidate\n",
     "from tgfetch import search_first as sf      # search-first-v1\nfrom tgfetch.rank import WEAK, Candidate, score_candidate\n"),
    (FI, "    errors: list[SourceError] = field(default_factory=list)\n",
     "    errors: list[SourceError] = field(default_factory=list)\n"
     "    answered: int = 0                    # search-first-v1: requests the bot answered (an empty answer is one)\n"),
    (FI, "                    sleep=asyncio.sleep) -> FindResult:\n",
     "                    sleep=asyncio.sleep, max_silent: int = 0, within_s: float | None = None) -> FindResult:\n"
     "    \"\"\"search-first-v1: `max_silent` unanswered requests in a row, a long FloodWait or `within_s` seconds end it (0 / None:\n"
     "    every form is tried).\"\"\"\n"
     "    deadline = None if within_s is None else time.monotonic() + within_s\n"
     "    silent = 0\n\n"
     "    async def ask(request):\n"
     "        if deadline is None:\n"
     "            return await request\n"
     "        try:\n"
     "            return await asyncio.wait_for(request, max(0.0, deadline - time.monotonic()))\n"
     "        except asyncio.TimeoutError:\n"
     "            raise SourceError(\"The music bot didn't answer in time — try again\") from None\n\n"),
    (FI, "    for n, variant in enumerate(variants, 1):\n",
     "    for n, variant in enumerate(variants, 1):\n"
     "        if (max_silent and silent >= max_silent) or (deadline is not None and time.monotonic() >= deadline) or \\\n"
     "                (max_silent and res.errors and sf.flood_s(res.errors[-1]) is not None):\n"
     "            break\n"),
    (FI, "                    found = await source.search(variant)\n", "                    found = await ask(source.search(variant))\n"),
    (FI, "                    found = await more(variant)\n", "                    found = await ask(more(variant))\n"),
    (FI, "                res.errors.append(e)\n", "                res.errors.append(e)\n                silent += 1\n"),
    (FI, "            pages += 1\n", "            pages += 1\n            res.answered += 1\n            silent = 0\n"),

    # ── worker.py ────────────────────────────────────────────────────────────
    (WK, "from tgfetch import request_race        # request-race-v1\n",
     "from tgfetch import request_race        # request-race-v1\nfrom tgfetch import search_first as sf  # search-first-v1\n"),
    (WK, "    async def run_search(self, row: dict) -> None:\n        sid, query",
     "    async def run_search(self, row: dict) -> None:\n"
     "        with sf.person():                # search-first-v1: someone is looking at the screen\n"
     "            await self._run_search(row)\n\n"
     "    async def _run_search(self, row: dict) -> None:\n        sid, query"),
    (WK, "max_variants=SEARCH_VARIANTS, on_step=step)\n",
     "max_variants=SEARCH_VARIANTS, on_step=step,\n"
     "                                    max_silent=sf.MAX_SILENT, within_s=sf.try_s(row))      # search-first-v1\n"),
    (WK, "            if failure and found.best < WEAK and row.get(\"attempts\", 1) < SEARCH_MAX_ATTEMPTS:\n"
         "                self._requeue_search(row, str(failure))\n                return\n"
         "            if not ranked:\n                if failure:\n                    raise failure\n",
     "            if failure and found.best < WEAK and row.get(\"attempts\", 1) < SEARCH_MAX_ATTEMPTS \\\n"
     "                    and self._requeue_search(row, failure):\n                return\n"
     "            if not ranked:\n                if failure:\n"
     "                    db.finish_search(self.conn, sid, \"failed\",      # search-first-v1: in words a person can use\n"
     "                                     error=sf.reason(failure, self.source, answered=bool(found.answered)))\n"
     "                    return\n"),
    (WK, "    def _requeue_search(self, row: dict, reason: str) -> None:\n        \"\"\"Back in the queue after a jittered delay; `note` is what the app shows.\"\"\"\n"
         "        attempt = row.get(\"attempts\", 1)\n        delay = backoff(attempt, SEARCH_RETRY_BASE_S, cap=300)\n",
     "    def _requeue_search(self, row: dict, reason: Exception) -> bool:\n"
     "        \"\"\"Back in the queue after a jittered delay; `note` is what the app shows. False (search-first-v1): no time left\n"
     "        for another try, so the search ends now.\"\"\"\n"
     "        attempt = row.get(\"attempts\", 1)\n"
     "        delay = sf.retry_in(row, backoff(attempt, SEARCH_RETRY_BASE_S, cap=300), reason)\n"
     "        if delay is None:\n            return False\n"),
    (WK, "(try {attempt} of {SEARCH_MAX_ATTEMPTS}): {reason}\")\n",
     "(try {attempt} of {SEARCH_MAX_ATTEMPTS}): {reason}\")\n        return True\n"),
    (WK, "        if e.retryable and is_transient(str(e)) and attempts < SEARCH_MAX_ATTEMPTS:\n"
         "            self._requeue_search(row, str(e))\n            return\n"
         "        why = f\"{e} (tried {attempts} time{'s' if attempts != 1 else ''})\" if is_transient(str(e)) else str(e)\n"
         "        db.finish_search(self.conn, row[\"id\"], \"failed\", error=why)\n",
     "        if e.retryable and is_transient(str(e)) and attempts < SEARCH_MAX_ATTEMPTS and self._requeue_search(row, e):\n"
     "            return\n"
     "        db.finish_search(self.conn, row[\"id\"], \"failed\", error=sf.reason(e, self.source))    # search-first-v1\n"),
    (WK, "    async def run_job(self, job: dict) -> None:\n        jid = job[\"id\"]\n",
     "    async def run_job(self, job: dict) -> None:\n"
     "        with sf.person(sf.job_kind(job)):        # search-first-v1: a song someone just tapped\n"
     "            await self._run_job(job)\n\n"
     "    async def _run_job(self, job: dict) -> None:\n        jid = job[\"id\"]\n"),

    # ── trending.py: 06:00, and hands off a silent bot ───────────────────────
    (TR, "snapshotted once a day around\n04:00 IST,", "snapshotted once a day around\n06:00 IST,"),
    (TR, "One Telegram action at a time (a search or a download), PACE_S apart; a rate\nlimit backs everything off for an hour.",
     "One Telegram action at a time (a search or a download), PACE_S apart; a rate\nlimit backs everything off for an hour. "
     "A bot that is silent or resting is left\nalone at the first unanswered search (half an hour, then an hour, then two), the\n"
     "songs keep their attempts, and the run goes on the same day (search-first-v1)."),
    (TR, "# the daily 04:00 run\n", "# the daily 06:00 run\n"),
    (TR, "RUN_AT = (4, 0)                 # IST, after the 03:00 play import and 03:30 retrain\n",
     "RUN_AT = (6, 0)                 # IST (search-first-v1: was 04:00), after the play import, the retrain and the doctor\n"),
    (TR, "from tgfetch import db, extras, library_sweep, signing\n", "from tgfetch import bot_pace, db, extras, library_sweep, search_first as sf, signing\n"),
    (TR, "        self._next_action_at = 0.0\n\n    # ── fetching charts",
     "        self._next_action_at = 0.0\n"
     "        self._spellings = sf.Spellings()     # search-first-v1\n        self._quiet_s = sf.QUIET_S\n\n    # ── fetching charts"),
    (TR, "                (song[\"status\"] == \"failed\" and song[\"attempts\"] < MAX_ATTEMPTS * 2) or \\\n",
     "                (song[\"status\"] == \"failed\" and song[\"attempts\"] < MAX_ATTEMPTS * 2) or \\\n"
     "                (song[\"status\"] == \"failed\" and song[\"job_id\"] is None) or \\\n"),
    (TR, "            self._set_song(e.key, status=\"queued\" if song[\"deezer_id\"] else \"match\", reason=None,\n"
         "                           run_date=date, job_id=None)\n",
     "            # search-first-v1: failed without a download = the bot never answered for it: that was not its fault\n"
     "            tried = 0 if song[\"status\"] == \"failed\" and song[\"job_id\"] is None else song[\"attempts\"]\n"
     "            self._set_song(e.key, status=\"queued\" if song[\"deezer_id\"] else \"match\", reason=None,\n"
     "                           run_date=date, job_id=None, attempts=tried)\n"),
    (TR, "        \"\"\"Today's charts first, then by best rank across charts.\"\"\"\n        r = self.conn.execute(\n",
     "        \"\"\"Today's charts first, then by best rank across charts; songs the bot was silent on go last (search-first-v1).\"\"\"\n"
     "        rows = self.conn.execute(\n"),
    (TR, "ORDER BY s.run_date DESC, best, s.created_at LIMIT 1\").fetchone()\n        return dict(r) if r else None\n",
     "ORDER BY s.run_date DESC, best, s.created_at\").fetchall()\n"
     "        r = min(rows, key=lambda s: self._spellings.silences(s[\"key\"]), default=None)\n        return dict(r) if r else None\n"),
    (TR, "    def _known_deezer_id(self, song: dict) -> str | None:\n",
     "    def _leave_bot_alone(self, e: SourceError) -> str:\n"
     "        \"\"\"search-first-v1: the bot is silent or resting, or Telegram holds us back. Nothing is asked until the pause is\n"
     "        over; the songs stay as they are, attempts included.\"\"\"\n"
     "        if re.search(r\"rate limit|flood\", str(e), re.I):\n"
     "            self._flood(str(e))\n"
     "            return \"bot_waiting\"\n"
     "        pause = max(self._quiet_s, bot_pace.resting())\n"
     "        self._quiet_s = min(self._quiet_s * 2, sf.QUIET_MAX_S)\n"
     "        self._next_action_at = self.clock() + pause\n"
     "        log.warning(\"trending: the music bot isn't answering; going on in %.0f min\", pause / 60)\n"
     "        return \"bot_waiting\"\n\n"
     "    def _known_deezer_id(self, song: dict) -> str | None:\n"),
    (TR, "        cand, errors, answered = None, 0, 0\n        for q in match_queries(song[\"title\"], song[\"artist\"]):\n"
         "            try:\n                cand = best_candidate(song, [asdict(c) for c in await self.source.search(q)])\n"
         "                answered += 1\n            except SourceError as e:\n",
     "        cand, errors, answered = None, 0, 0\n"
     "        for q in self._spellings.left(song[\"key\"], match_queries(song[\"title\"], song[\"artist\"])):\n"
     "            try:\n                cand = best_candidate(song, [asdict(c) for c in await self.source.search(q)])\n"
     "                answered += 1\n"
     "                self._spellings.answered(song[\"key\"], q)\n                self._quiet_s = sf.QUIET_S\n"
     "            except SourceError as e:\n"
     "                if sf.not_reached(e):            # search-first-v1: stop at the first sign of it\n"
     "                    self._spellings.silent(song[\"key\"], q)\n                    return self._leave_bot_alone(e)\n"),
    (TR, "        # Only a song the bot never answered for counts as a failure (tried\n",
     "        self._spellings.forget(song[\"key\"])\n        # Only a song the bot never answered for counts as a failure (tried\n"),
    (TR, "            attempts = song[\"attempts\"] + 1\n            if j.get(\"batch_id\")",
     "            # search-first-v1: a download the bot never took up is not the song's failure\n"
     "            attempts = song[\"attempts\"] + (0 if sf.not_reached(j[\"error\"] or \"\") else 1)\n            if j.get(\"batch_id\")"),
    (TR, "                self._set_song(song[\"key\"], status=\"queued\", attempts=attempts, job_id=None)\n                return\n"
         "            self._set_song(song[\"key\"], status=\"failed\"",
     "                self._set_song(song[\"key\"], status=\"queued\", attempts=max(attempts, 1), job_id=None)\n                return\n"
     "            self._set_song(song[\"key\"], status=\"failed\""),
    (TR, "        if any(rows.get(s) for s in PENDING):\n            return None\n",
     "        # search-first-v1: a day that is over is summed up even when the bot never answered for some songs\n"
     "        waiting = rows.pop(\"match\", 0) if date < today_ist(self.clock()) else 0\n"
     "        if any(rows.get(s) for s in PENDING):\n            return None\n"),
    (TR, "            parts.append(f\"{rows['failed']} failed\")\n",
     "            parts.append(f\"{rows['failed']} failed\")\n"
     "        if waiting:\n            parts.append(f\"{waiting} waiting for the music bot\")\n"),
    (TR, "        \"\"\"Charts the daily run still owes today (after 04:00 IST).\"\"\"\n",
     "        \"\"\"Charts the daily run still owes today (after 06:00 IST).\"\"\"\n"),
    (TR, "    sub.add_parser(\"enable\")\n    sub.add_parser(\"disable\")\n",
     "    sub.add_parser(\"enable\", help=\"daily run on (06:00 IST)\")\n    sub.add_parser(\"disable\", help=\"daily run off\")\n"),
    (DR, "# after the 04:00 trending run\n", "# before the 06:00 trending run (search-first-v1)\n"),

    # ── tests that spell out what changed ────────────────────────────────────
    (T_TR, "ist(2026, 10, 18, 3, 0))               # before 04:00, daily run off\n",
     "ist(2026, 10, 18, 3, 0))               # before 06:00, daily run off\n"),
    (T_TR, "# e.g. the 04:00 run in progress\n", "# e.g. the 06:00 run in progress\n"),
    (T_TR, "    clock = Clock(ist(2026, 10, 18, 3, 59))\n", "    clock = Clock(ist(2026, 10, 18, 5, 59))\n"),
    (T_TR, "    assert t.due_charts() == []                          # before 04:00 IST\n    clock.t = ist(2026, 10, 18, 4, 0)\n",
     "    assert t.due_charts() == []                          # before 06:00 IST\n    clock.t = ist(2026, 10, 18, 6, 0)\n"),
    # The first unanswered request ends the step; the song's next spelling is asked after the pause, and it costs no attempt.
    (T_TR, "    assert asyncio.run(t.step()) == \"matched\"\n    assert src.queries == [\"pesamale\", \"pesamale Siri Xander\"]\n",
     "    assert asyncio.run(t.step()) == \"bot_waiting\"        # search-first-v1\n"
     "    assert src.queries == [\"pesamale\"] and song(conn, \"saavn:s2\")[\"attempts\"] == 0\n"
     "    t.clock.t += tr.PACE_S * 2\n    assert asyncio.run(t.step()) is None                 # the bot is left alone\n"
     "    t.clock.t = t._next_action_at\n"
     "    assert asyncio.run(t.step()) == \"matched\"\n    assert src.queries == [\"pesamale\", \"pesamale Siri Xander\"]\n"),
    (T_TR, "    assert asyncio.run(t.step()) == \"matched\"\n"
           "    assert src.queries == [\"pesamale\", \"pesamale Siri Xander\", \"Siri Xander pesamale\"]\n",
     "    assert asyncio.run(t.step()) == \"bot_waiting\"        # search-first-v1\n"
     "    assert src.queries == [\"pesamale\", \"pesamale Siri Xander\"]\n"
     "    t.clock.t = t._next_action_at\n"
     "    assert asyncio.run(t.step()) == \"matched\"\n"
     "    assert src.queries == [\"pesamale\", \"pesamale Siri Xander\", \"Siri Xander pesamale\"]\n"),
    (T_TR, "                          SourceError(\"The music bot didn't answer in time\"),\n"
           "                          SourceError(\"The music bot didn't answer in time\")])\n"
           "    t = make(conn, alerts, source=src)\n"
           "    asyncio.run(t.snapshot([tr.BY_KEY[\"tamil\"]], max_downloads=1))\n"
           "    assert asyncio.run(t.step()) == \"not_found\"\n",
     "                          *[SourceError(\"The music bot didn't answer in time\")] * 6])\n"
     "    t = make(conn, alerts, source=src)\n"
     "    asyncio.run(t.snapshot([tr.BY_KEY[\"tamil\"]], max_downloads=1))\n"
     "    for _ in range(6):                                   # search-first-v1: both other spellings, three times each\n"
     "        assert asyncio.run(t.step()) == \"bot_waiting\"\n"
     "        t.clock.t = t._next_action_at\n"
     "    assert asyncio.run(t.step()) == \"not_found\" and src.answers == []\n"),
    (T_TR, "    assert asyncio.run(t.step()) == \"search_failed\"\n"
           "    assert song(conn, \"saavn:s2\")[\"status\"] == \"match\" and song(conn, \"saavn:s2\")[\"attempts\"] == 1\n",
     "    assert asyncio.run(t.step()) == \"bot_waiting\"        # search-first-v1: and the song keeps its attempts\n"
     "    assert song(conn, \"saavn:s2\")[\"status\"] == \"match\" and song(conn, \"saavn:s2\")[\"attempts\"] == 0\n"),
    (T_TR, "    clock.t += tr.FLOOD_BACKOFF_S\n    assert asyncio.run(t.step()) == \"search_failed\"\n",
     "    clock.t += tr.FLOOD_BACKOFF_S\n    assert asyncio.run(t.step()) == \"bot_waiting\"\n"),
    (T_FB, "    assert \"didn't answer\" in s[\"error\"] and f\"tried {worker_mod.SEARCH_MAX_ATTEMPTS} times\" in s[\"error\"]\n",
     "    assert s[\"error\"] == \"The music bot isn't answering right now. Try again later.\"      # search-first-v1\n"),
    (T_WK, "    assert s[\"status\"] == \"failed\" and \"didn't answer in time\" in s[\"error\"] and \"tried\" in s[\"error\"]\n",
     "    assert s[\"status\"] == \"failed\" and s[\"error\"] == \"The music bot stopped answering before the search was finished. Try again later.\"  # search-first-v1\n"),
]

SOFT = [
    ("README.md", "snapshotted daily from 04:00 IST (after NaviVibe's 03:00 play\nimport and 03:30 retrain)",
     "snapshotted daily from 06:00 IST (after NaviVibe's 03:00 play\nimport and 03:30 retrain)"),
    ("README.md", "# daily 04:00 IST run on", "# daily 06:00 IST run on"),
]


def main(root: str) -> int:
    base = Path(root)
    texts: dict[str, str] = {}
    for rel, old, new in P:
        text = texts.get(rel)
        if text is None:
            text = (base / rel).read_text(encoding="utf-8")
        if new in text:
            texts[rel] = text
            continue
        if text.count(old) != 1:
            print(f"!! {rel}: expected anchor not found exactly once:\n{old[:160]!r}")
            return 2
        texts[rel] = text.replace(old, new)
    for rel, old, new in SOFT:
        if rel in texts or (base / rel).exists():
            text = texts.get(rel) or (base / rel).read_text(encoding="utf-8")
            texts[rel] = text.replace(old, new)
    for rel, text in texts.items():
        with open(base / rel, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
    print("search-first-v1: " + ", ".join(sorted(Path(r).name for r in texts)) + " patched")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
