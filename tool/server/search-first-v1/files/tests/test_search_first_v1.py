"""search-first-v1: background work never puts a person's search on hold. All songs here are invented."""
import asyncio
import time
from dataclasses import replace
from datetime import datetime
from types import SimpleNamespace

import pytest
from telethon.errors import BotResponseTimeoutError, FloodWaitError

from tgfetch import bot_pace, db, search_first as sf, trending as tr, worker as worker_mod
from tgfetch.rank import Candidate
from tgfetch.sources import deezload
from tgfetch.sources.base import SourceError
from tgfetch.worker import Worker

from test_trending import Clock, alerts, conn, ist, make  # noqa: F401  (fixtures: alerts, conn)
from test_worker import _no_llm, cfg  # noqa: F401

SILENT = SourceError("The music bot didn't answer in time — try again")
real_sleep = asyncio.sleep


@pytest.fixture(autouse=True)
def _fresh(monkeypatch):
    monkeypatch.setenv("BOT_FAILS_BEFORE_REST", "3")
    monkeypatch.setenv("BOT_REST_S", "3600")
    monkeypatch.setattr(bot_pace, "_fails", 0)
    monkeypatch.setattr(bot_pace, "_rest_until", 0.0)
    monkeypatch.setattr(bot_pace, "_lock", None)
    monkeypatch.setattr(bot_pace, "_next_at", 0.0)


@pytest.fixture
def quick(monkeypatch):
    """Retry pauses take no time (asyncio.sleep is one shared function, so only short ones are cut)."""
    async def fast(s, *a, **k):
        await real_sleep(0)
    monkeypatch.setattr(asyncio, "sleep", fast)


class Result:
    def __init__(self, rid, title, artist):
        self.title, self.description = title, f"Artist: {artist}\nAlbum: Paper Boats"
        self.result = SimpleNamespace(id=rid, thumb=None,
                                      send_message=SimpleNamespace(message=f"https://www.deezer.com/track/{rid}"))


class Telegram:
    """The bot as Telegram shows it: silent, or answering every inline query."""
    def __init__(self, silent=True, answer=()):
        self.silent, self.answer, self.asked = silent, list(answer), []

    async def inline_query(self, bot, query, **kw):
        self.asked.append(query)
        if self.silent:
            raise BotResponseTimeoutError(None)
        return self.answer


def bot(tg):
    return deezload.DeezloadSource(tg, SimpleNamespace(source="bot", search_prefix=".trk", pick_timeout_s=3))


def charts(conn, alerts, source, clock, n=6):
    t = make(conn, alerts, source=source, clock=clock)
    for i in range(n):
        conn.execute("INSERT INTO trending_songs (key, title, artist, status, run_date, created_at, updated_at) "
                     "VALUES (?, ?, 'Mira Lane', 'match', '2026-10-18', ?, 1)", (f"s{i}", f"Glass River {i}", i))
    return t


def attempts(conn):
    return [r[0] for r in conn.execute("SELECT attempts FROM trending_songs ORDER BY key")]


def user_search(conn, cfg, source, text="paper lantern road", kind="song", runs=5):
    """A search from the app, run to its end (its retries are due at once)."""
    w = Worker(source, conn, cfg, library_loader=lambda: [], verify=_no_llm)
    sid = db.create_search(conn, "admin", text, kind=kind)
    for _ in range(runs):
        conn.execute("UPDATE searches SET next_attempt_at=0")
        row = db.claim_search(conn)
        if row is None:
            break
        asyncio.run(w.run_search(row))
    return db.get_search(conn, sid)


# ── the failure of 25, 26 and 27 December ────────────────────────────────────

def test_the_charts_job_meets_a_silent_bot_and_the_next_user_search_still_asks(conn, cfg, alerts, quick):
    tg = Telegram(silent=True)
    src, clock = bot(tg), Clock(ist(2026, 10, 18, 6, 5))
    t = charts(conn, alerts, src, clock)
    for _ in range(40):                                  # ten minutes of ticks
        asyncio.run(t.step())
        clock.t += tr.TICK_S
    tg.silent, tg.answer = False, [Result("71", "Paper Lantern Road", "Ode Wren")]
    tg.asked.clear()
    s = user_search(conn, cfg, src)
    assert tg.asked, "the bot was never asked"
    assert s["status"] == "done" and s["candidates"][0]["title"] == "Paper Lantern Road"


def test_a_search_is_asked_while_background_work_rests(conn, cfg, quick):
    for _ in range(3):
        bot_pace.record(False)
    assert bot_pace.resting() > 0
    tg = Telegram(silent=False, answer=[Result("71", "Paper Lantern Road", "Ode Wren")])
    src = bot(tg)
    with pytest.raises(SourceError, match="didn't answer"):          # background: refused, nothing sent
        asyncio.run(src.search("glass river"))
    assert tg.asked == []
    assert user_search(conn, cfg, src)["status"] == "done"
    assert bot_pace.resting() == 0                                    # it answered: background may ask again


def test_a_channel_read_does_not_end_the_rest(quick):
    for _ in range(3):
        bot_pace.record(False)

    async def read():
        return ["a post"]

    async def go():
        with sf.person("job"):
            return await bot(Telegram())._call(read)
    assert asyncio.run(go()) == ["a post"]
    assert bot_pace.resting() > 0


def test_a_silent_search_tells_background_work_to_rest(conn, cfg, quick):
    user_search(conn, cfg, bot(Telegram(silent=True)))
    assert bot_pace.resting() > 0


# ── the charts job waits, and picks up again the same day ────────────────────

def test_the_charts_job_stops_at_the_first_silence_and_uses_no_attempt(conn, alerts, quick):
    tg, clock = Telegram(silent=True), Clock(ist(2026, 10, 18, 6, 5))
    t = charts(conn, alerts, bot(tg), clock)
    assert asyncio.run(t.step()) == "bot_waiting"
    assert len(tg.asked) == deezload.BOT_ATTEMPTS                    # one request, its tries, and no more
    for _ in range(100):
        clock.t += tr.TICK_S
        if clock.t < t._next_action_at:
            assert asyncio.run(t.step()) is None
    assert len(tg.asked) == deezload.BOT_ATTEMPTS
    assert attempts(conn) == [0] * 6
    assert bot_pace.resting() == 0                                   # one unanswered request rests nobody


def test_it_resumes_the_same_day_and_finishes(conn, alerts, quick, monkeypatch):
    tg, clock = Telegram(silent=True), Clock(ist(2026, 10, 18, 6, 5))
    monkeypatch.setattr(bot_pace, "time", SimpleNamespace(                        # its rest runs on the same clock
        monotonic=lambda: clock.t, time=lambda: clock.t, strftime=time.strftime, gmtime=time.gmtime))
    t = charts(conn, alerts, bot(tg), clock, n=2)
    day = tr.today_ist(clock.t)
    for _ in range(5 * 240):                                         # five hours of silence
        asyncio.run(t.step())
        clock.t += tr.TICK_S
    assert len(tg.asked) <= 5 * deezload.BOT_ATTEMPTS                # half an hour, an hour, two hours apart
    assert attempts(conn) == [0, 0]
    tg.silent, tg.answer = False, [Result("5", "Something Else", "Nobody")]
    for _ in range(3 * 240):
        asyncio.run(t.step())
        clock.t += tr.TICK_S
    assert tr.today_ist(clock.t) == day
    assert [r[0] for r in conn.execute("SELECT status FROM trending_songs")] == ["not_found"] * 2


def test_a_resting_bot_costs_no_attempt_either(conn, alerts, quick):
    for _ in range(3):
        bot_pace.record(False)
    tg, clock = Telegram(silent=False), Clock(ist(2026, 10, 18, 6, 5))
    t = charts(conn, alerts, bot(tg), clock)
    assert asyncio.run(t.step()) == "bot_waiting"
    assert tg.asked == [] and attempts(conn) == [0] * 6
    assert t._next_action_at - clock.t >= 3500                       # not before the rest is over


class Chokes:
    """Answers everything except some spellings."""
    def __init__(self, *bad):
        self.bad, self.asked = bad, []

    async def search(self, q, kind="song"):
        self.asked.append(q)
        if any(b in q for b in self.bad):
            raise SILENT
        return []


def test_one_song_the_bot_chokes_on_does_not_hold_up_the_others(conn, alerts):
    src, clock = Chokes("river 0"), Clock(ist(2026, 10, 18, 6, 5))
    t = charts(conn, alerts, src, clock, n=4)
    for _ in range(8 * 240):
        asyncio.run(t.step())
        clock.t += tr.TICK_S
    st = {r["key"]: r["status"] for r in conn.execute("SELECT key, status FROM trending_songs")}
    assert st == {"s0": "match", "s1": "not_found", "s2": "not_found", "s3": "not_found"}


def test_the_day_is_summed_up_the_next_day_even_with_songs_still_waiting(conn, alerts):
    clock = Clock(ist(2026, 10, 18, 9, 0))
    t = charts(conn, alerts, None, clock, n=2)
    assert t.summary("2026-10-18") is None
    clock.t = ist(2026, 10, 19, 6, 0)
    assert t.summary("2026-10-18") == "Trending: 0 new songs added, 2 waiting for the music bot"


def test_songs_given_up_during_the_rests_are_looked_for_again(conn, alerts):
    t = make(conn, alerts, source=None)
    asyncio.run(t.snapshot([tr.BY_KEY["tamil"]], date="2026-10-18"))
    conn.execute("UPDATE trending_songs SET status='failed', attempts=6, job_id=NULL WHERE key='saavn:s2'")
    conn.execute("UPDATE trending_songs SET status='failed', attempts=6, job_id=9 WHERE key='saavn:s3'")
    asyncio.run(t.snapshot([tr.BY_KEY["tamil"]], date="2026-10-19"))
    st = {r["key"]: (r["status"], r["attempts"]) for r in conn.execute("SELECT * FROM trending_songs")}
    assert st["saavn:s2"] == ("match", 0)
    assert st["saavn:s3"] == ("failed", 6)                           # its download failed six times: left alone


# ── 06:00, and the day it is installed ───────────────────────────────────────

def due(t):
    return [c.key for c in t.due_charts()]


ALL = [c.key for c in tr.CHARTS]


def test_the_daily_run_starts_at_six(conn, alerts):
    clock = Clock(ist(2026, 10, 18, 5, 59))
    t = make(conn, alerts, clock=clock)
    tr.set_state(conn, "enabled", "1")
    assert due(t) == []
    clock.t = ist(2026, 10, 18, 6, 0)
    assert due(t) == ALL


@pytest.mark.parametrize("installed", [(4, 30), (6, 0), (15, 0)])
def test_installed_after_todays_four_oclock_run_it_does_not_run_again(conn, alerts, installed):
    clock = Clock(ist(2026, 10, 18, 4, 0))
    old = make(conn, alerts, clock=clock)
    asyncio.run(old.snapshot(date="2026-10-18"))                     # what the old version did at 04:00
    tr.set_state(conn, "enabled", "1")
    clock.t = ist(2026, 10, 18, *installed)
    new = make(conn, alerts, clock=clock)
    for _ in range(18):
        assert due(new) == [] or tr.today_ist(clock.t) != "2026-10-18"
        clock.t += 3600
    clock.t = ist(2026, 10, 19, 6, 0)
    assert due(new) == ALL


def test_installed_before_todays_run_it_runs_once_at_six(conn, alerts):
    clock = Clock(ist(2026, 10, 18, 3, 0))
    t = make(conn, alerts, clock=clock)
    tr.set_state(conn, "enabled", "1")
    ran = []
    while tr.today_ist(clock.t) == "2026-10-18":
        if due(t):
            ran.append(datetime.fromtimestamp(clock.t, tr.IST).strftime("%H:%M"))
            asyncio.run(t.tick())
        clock.t += 900
    assert ran == ["06:00"]


# ── how a person's search ends ───────────────────────────────────────────────

def test_a_silent_bot_ends_the_search_in_one_plain_sentence(conn, cfg, quick):
    tg = Telegram(silent=True)
    s = user_search(conn, cfg, bot(tg))
    assert s["status"] == "failed" and s["error"] == sf.NO_ANSWER
    assert "isn't answering" in s["error"] and "later" in s["error"] and "UTC" not in s["error"]


def test_the_first_try_asks_twice_and_not_six_times(conn, cfg, quick):
    tg = Telegram(silent=True)
    user_search(conn, cfg, bot(tg), runs=1)
    assert len(tg.asked) == sf.MAX_SILENT * deezload.BOT_ATTEMPTS


def test_a_silent_bot_ends_a_search_within_two_minutes(conn, cfg, monkeypatch):
    """The real waits, on a clock that jumps: 20 s per unanswered try, the pauses, the retries, the pace."""
    monkeypatch.setenv("BOT_SEARCH_GAP_S", "4")

    async def go():
        loop = asyncio.get_running_loop()
        mono, wall, jumped = time.monotonic, time.time, [0.0]
        monkeypatch.setattr(time, "monotonic", lambda: mono() + jumped[0])      # loop.time() reads it too
        monkeypatch.setattr(time, "time", lambda: wall() + jumped[0])

        class Hangs(Telegram):
            async def inline_query(self, b, q, **kw):
                self.asked.append(q)
                await asyncio.Event().wait()
        select = loop._selector.select

        def jump(timeout=None):
            if timeout and timeout > 0.02:
                jumped[0] += timeout
                timeout = 0
            return select(timeout)
        loop._selector.select = jump
        w = Worker(bot(Hangs()), conn, cfg, library_loader=lambda: [], verify=_no_llm)
        sid = db.create_search(conn, "admin", "paper lantern road")
        began = time.time()
        while db.get_search(conn, sid)["status"] in ("queued", "searching"):
            row = db.claim_search(conn)
            if row:
                await w.run_search(row)
            else:
                await asyncio.sleep(0.5)
        return time.time() - began, db.get_search(conn, sid)
    took, s = asyncio.run(go())
    assert s["status"] == "failed" and s["error"] == sf.NO_ANSWER
    assert 30 < took <= 120


def test_an_empty_answer_is_not_a_silent_bot(conn, cfg, quick):
    s = user_search(conn, cfg, bot(Telegram(silent=False, answer=[])))
    assert s["status"] == "no_results" and s["error"] is None


def test_a_bot_that_stops_halfway_is_neither(conn, cfg, quick):
    class Half:
        async def search(self, q, kind="song"):
            if q == "paper lantern road":
                return []
            raise SILENT
    s = user_search(conn, cfg, Half())
    assert s["status"] == "failed" and s["error"] == sf.STOPPED


def test_an_album_search_ends_the_same_way(conn, cfg, quick):
    s = user_search(conn, cfg, bot(Telegram(silent=True)), kind="album")
    assert s["status"] == "failed" and s["error"] == sf.NO_ANSWER


def test_a_long_flood_wait_is_told_not_slept_and_not_repeated(conn, cfg, quick):
    tg = Telegram()

    async def flood(b, q, **kw):
        tg.asked.append(q)
        raise FloodWaitError(None, capture=240)
    tg.inline_query = flood
    s = user_search(conn, cfg, bot(tg))
    assert s["status"] == "failed" and len(tg.asked) == 1
    assert s["error"] == "Telegram asked the server to slow down. Try again in about 4 minutes."


def test_a_human_check_is_named(conn, cfg, quick):
    src = bot(Telegram(silent=True))
    src.human.set()
    assert user_search(conn, cfg, src)["error"] == sf.HUMAN


# ── the queue in front of the bot ────────────────────────────────────────────

def test_a_person_goes_ahead_of_queued_background_requests():
    async def go():
        lock, order = sf.FirstLock(), []

        async def ask(name, who):
            with (sf.person() if who else sf.background()):
                async with lock:
                    order.append(name)
                    await real_sleep(0)
        async with lock:
            tasks = [asyncio.create_task(ask(n, w)) for n, w in
                     (("chart 1", False), ("chart 2", False), ("search", True), ("chart 3", False))]
            await real_sleep(0.01)
        await asyncio.gather(*tasks)
        return order, lock.locked()
    assert asyncio.run(go()) == (["search", "chart 1", "chart 2", "chart 3"], False)


def test_a_cancelled_waiter_never_keeps_the_lock():
    async def go():
        lock = sf.FirstLock()
        await lock.acquire()
        a, b = asyncio.create_task(lock.acquire()), asyncio.create_task(lock.acquire())
        await real_sleep(0)
        lock.release()                 # handed to a …
        a.cancel()                     # … which is cancelled before it runs
        await asyncio.gather(a, return_exceptions=True)
        await asyncio.wait_for(b, 1)
        lock.release()
        return lock.locked()
    assert asyncio.run(go()) is False


def test_the_pace_is_kept_and_the_person_gets_the_next_turn(monkeypatch):
    monkeypatch.setenv("BOT_SEARCH_GAP_S", "0.1")

    async def go():
        order = []

        async def ask(name, who):
            with (sf.person() if who else sf.background()):
                await bot_pace.wait()
                order.append((name, time.monotonic()))
        await ask("first", False)
        charts_ = [asyncio.create_task(ask(f"chart {i}", False)) for i in range(3)]
        await real_sleep(0.02)
        await asyncio.gather(asyncio.create_task(ask("search", True)), *charts_)
        return order
    order = asyncio.run(go())
    assert [n for n, _ in order] == ["first", "search", "chart 0", "chart 1", "chart 2"] or \
        [n for n, _ in order][:2] == ["first", "search"]
    gaps = [b[1] - a[1] for a, b in zip(order, order[1:])]
    assert min(gaps) >= 0.08


# ── who counts as a person ───────────────────────────────────────────────────

def test_only_the_first_try_of_a_tapped_song_is_a_person():
    tap = {"user": "admin", "batch_id": None, "error": None}
    assert sf.job_kind(tap) == "job"
    assert sf.job_kind(tap | {"error": worker_mod.MAINT_TEXT}) is None       # an unattended retry
    assert sf.job_kind(tap | {"batch_id": 4}) is None                       # album, playlist, Exportify, charts


def test_a_tapped_song_is_asked_for_while_background_work_rests(conn, cfg, monkeypatch):
    seen = []

    class Src:
        async def pick(self, *a):
            seen.append(sf.is_person())
            raise SourceError("gone", retryable=False)
    w = Worker(Src(), conn, cfg, library_loader=lambda: [], verify=_no_llm)
    sid = db.create_search(conn, "admin", "x", status="done")
    db.save_candidates(conn, sid, [Candidate(0, "1", "Paper Lantern Road", "Ode Wren", "")])
    db.create_job(conn, "admin", db.get_search(conn, sid)["candidates"][0]["id"])
    asyncio.run(w.run_job(db.claim_job(conn)))
    assert seen == [True] and sf.is_person() is False
