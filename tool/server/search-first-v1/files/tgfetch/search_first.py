"""
tgfetch/search_first.py  (search-first-v1)
──────────────────────────────────────────
A person waiting at the phone comes before anything the server does by itself.

25, 26 and 27 Dec 2026: the daily charts run asked the silent bot for song after song. Three unanswered requests rested the
bot for an hour (bot-breaker-v1), and that rest refused EVERY request, the user's searches too.

  person()     marks the running task as a person's own request. It is asked even while background work rests, and goes ahead
               of the background requests waiting for the bot. Everything not marked is background work.
  FirstLock    the queue in front of the bot: persons first, then background, each in order.
  the words    how a person's search ends when the bot gives no answer.
  Spellings    what the charts job already asked for one song, so it carries on where the bot fell silent.

Politeness is the same for everybody: one request at a time, BOT_SEARCH_GAP_S apart, FloodWait respected.
"""

import asyncio
import contextvars
import math
import os
import re
import time
from collections import deque
from contextlib import contextmanager

GIVE_UP_S = float(os.getenv("SEARCH_GIVE_UP_S", "90"))   # a search with no answer ends about here
LAST_TRY_S = 30.0            # a retry gets at least this long, or is not started
MAX_SILENT = 2               # unanswered requests in a row (each has BOT_ATTEMPTS tries) that end a search's try
SEARCH_FLOOD_S = 30          # a FloodWait longer than this is told to the person, not slept
QUIET_S = 1800.0             # the charts job leaves a silent bot alone this long, then twice as long, up to …
QUIET_MAX_S = 7200.0
SPELLING_TRIES = 3           # a spelling the bot never answers, while it answers the song's other ones, is let go

NO_ANSWER = "The music bot isn't answering right now. Try again later."
STOPPED = "The music bot stopped answering before the search was finished. Try again later."
HUMAN = ("The music bot is waiting for a human check. Open its chat in Telegram, tap the verify button, "
         "then search again.")

_who: contextvars.ContextVar = contextvars.ContextVar("search_first_who", default=None)


# ── who is asking ────────────────────────────────────────────────────────────

@contextmanager
def person(kind: str | None = "search"):
    """`kind`: 'search' (someone is watching the screen), 'job' (a tapped song), None (background)."""
    token = _who.set(kind)
    try:
        yield
    finally:
        _who.reset(token)


def background():
    return person(None)


def is_person() -> bool:
    return _who.get() is not None


def is_search() -> bool:
    return _who.get() == "search"


def job_kind(job: dict) -> str | None:
    """'job' for a song someone has just tapped. Batch songs are background work, and so is a retry: nobody is waiting
    at the screen for a song that was put back in the queue."""
    return "job" if not job.get("batch_id") and not job.get("error") else None


# ── the queue in front of the bot ────────────────────────────────────────────

class FirstLock:
    """asyncio.Lock with two lines: persons first. What is already being asked is never interrupted."""

    def __init__(self):
        self._held = False
        self._persons: deque = deque()
        self._others: deque = deque()

    def locked(self) -> bool:
        return self._held

    def person_waiting(self) -> bool:
        return any(not f.done() for f in self._persons)

    async def acquire(self) -> bool:
        if not self._held:
            self._held = True
            return True
        line = self._persons if is_person() else self._others
        turn = asyncio.get_running_loop().create_future()
        line.append(turn)
        try:
            await turn
        except asyncio.CancelledError:
            if turn.done() and not turn.cancelled():
                self.release()                   # it was our turn already: pass it on
            else:
                line.remove(turn)
            raise
        return True

    def release(self) -> None:
        for line in (self._persons, self._others):
            while line:
                turn = line.popleft()
                if not turn.done():
                    turn.set_result(None)        # stays held, by the next in line
                    return
        self._held = False

    async def __aenter__(self):
        await self.acquire()

    async def __aexit__(self, *exc):
        self.release()


# ── how a search ends ────────────────────────────────────────────────────────

_FLOOD = re.compile(r"rate limit: wait (\d+)\s*s", re.I)


def flood_s(e) -> int | None:
    m = _FLOOD.search(str(e))
    return int(m.group(1)) if m else None


def not_reached(e) -> bool:
    """The request got no answer: the bot is silent, resting or waiting for a human check, or Telegram held it back."""
    from tgfetch.worker import is_bot_silent
    return is_bot_silent(str(e)) or flood_s(e) is not None or bool(re.search(r"rate limit|flood", str(e), re.I))


def reason(e, source=None, answered: bool = False) -> str:
    """What the person reads when a search ended on error `e`."""
    wait = flood_s(e)
    if wait is not None:
        n = max(1, math.ceil(wait / 60))
        return f"Telegram asked the server to slow down. Try again in about {n} minute{'s' if n != 1 else ''}."
    if not not_reached(e):
        return str(e)
    human = getattr(source, "human", None)
    if human is not None and human.flagged:
        return HUMAN
    return STOPPED if answered else NO_ANSWER


def try_s(row: dict) -> float:
    """How long this try of a search may take. The first one gets it all, however long it stood in the queue."""
    if row.get("attempts", 1) <= 1:
        return GIVE_UP_S
    return max(LAST_TRY_S, GIVE_UP_S - (time.time() - (row.get("created_at") or time.time())))


def retry_in(row: dict, delay: float, e=None) -> float | None:
    """The delay before the next try, or None when there is no time left for one."""
    left = GIVE_UP_S - (time.time() - (row.get("created_at") or time.time())) - LAST_TRY_S
    if left < 5 or (flood_s(e) or 0) > left:
        return None
    return min(delay, left)


# ── the charts job ───────────────────────────────────────────────────────────

class Spellings:
    """Per chart song: which spellings the bot answered, and which it was silent on. In memory: a restart asks again."""

    def __init__(self):
        self._answered: dict[str, set] = {}
        self._silent: dict[str, dict] = {}

    def left(self, key: str, queries: list[str]) -> list[str]:
        """The spellings still to ask, the ones that met silence last."""
        done, silent = self._answered.get(key, set()), self._silent.get(key, {})
        return sorted((q for q in queries if q not in done and not (done and silent.get(q, 0) >= SPELLING_TRIES)),
                      key=lambda q: silent.get(q, 0))

    def answered(self, key: str, q: str) -> None:
        self._answered.setdefault(key, set()).add(q)

    def silent(self, key: str, q: str) -> None:
        counts = self._silent.setdefault(key, {})
        counts[q] = counts.get(q, 0) + 1

    def silences(self, key: str) -> int:
        """Songs that met silence go behind the others: one the bot chokes on must not hold up a whole chart."""
        return sum(self._silent.get(key, {}).values())

    def forget(self, key: str) -> None:
        self._answered.pop(key, None)
        self._silent.pop(key, None)
