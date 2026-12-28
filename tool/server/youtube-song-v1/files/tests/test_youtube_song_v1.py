"""youtube-song-v1: one YouTube video's link finds that song. All songs, singers and video ids here are invented; YouTube,
Deezer and the bot are fakes."""
import asyncio
from dataclasses import replace
from types import SimpleNamespace as NS

import pytest
from fastapi.testclient import TestClient

from tgfetch import db, links, request_race as rr, search_first as sf, trending, youtube_list, youtube_song as ys
from tgfetch.api import create_app
from tgfetch.rank import Candidate
from tgfetch.sources.base import SourceError
from tgfetch.worker import Worker

from test_api import TOKEN, h
from test_worker import FakeSource, _no_llm, cfg, fakes  # noqa: F401  (fixtures)

VID = "aB3_dE-6hIj"
LIST = "PLabcdefghijklmnop"
SILENT = SourceError("The music bot didn't answer in time — try again")


class FakeYT:
    """get_watch_playlist: the video first, then YouTube's own suggestions."""
    video: dict = {}
    calls: list = []

    def get_watch_playlist(self, videoId=None, limit=25):
        FakeYT.calls.append(videoId)
        if not FakeYT.video:
            raise KeyError("contents")
        if isinstance(FakeYT.video, Exception):
            raise FakeYT.video
        return {"tracks": [FakeYT.video, {"videoId": "zzzzzzzzzzz", "title": "Another Song", "length": "3:00"}]}


def video(title, channel, length="3:41", kind="MUSIC_VIDEO_TYPE_UGC", album=None):
    FakeYT.video = {"videoId": VID, "title": title, "length": length, "videoType": kind,
                    "artists": [{"name": channel, "id": "UC1"}], **({"album": {"name": album}} if album else {})}


LENGTHS: dict = {}


@pytest.fixture(autouse=True)
def nothing_outside(monkeypatch):
    FakeYT.video, FakeYT.calls = {}, []
    LENGTHS.clear()
    monkeypatch.setattr(youtube_list, "_client", lambda: FakeYT())

    async def deezer(url, *a, **k):
        assert url.startswith("https://api.deezer.com/track/")
        n = LENGTHS.get(url.rsplit("/", 1)[1])
        if n is None:
            raise RuntimeError("no answer")
        return {"duration": n, "isrc": "xx1230000001"}
    monkeypatch.setattr(trending, "http_get_json", deezer)


def result(rid, title, artist, album="", length=None):
    if length:
        LENGTHS[rid] = length
    return Candidate(0, rid, title, artist, album, link=f"track/{rid}")


class Bot(FakeSource):
    """Answers per query; everything else is an empty answer."""
    def __init__(self, answers=None, fail=None):
        super().__init__()
        self.answers, self.failure, self.asked = answers or {}, fail, []

    async def search(self, q, kind="song"):
        self.asked.append(q)
        if self.failure:
            raise self.failure
        got = self.answers.get(q, self.answers.get("*", []))
        if isinstance(got, Exception):
            raise got
        return [replace(c) for c in got]


def ask(conn, cfg, bot, library=(), link=f"https://youtu.be/{VID}", runs=5):
    w = Worker(bot, conn, cfg, library_loader=lambda: list(library), verify=_no_llm)
    sid = db.create_search(conn, "admin", links.canonical(*links.parse_link(link)), kind="video")
    for _ in range(runs):
        conn.execute("UPDATE searches SET next_attempt_at=0")
        row = db.claim_search(conn)
        if row is None:
            break
        asyncio.run(w.run_search(row))
    return db.get_search(conn, sid)


# ── links ────────────────────────────────────────────────────────────────────

@pytest.mark.parametrize("url", [
    f"https://www.youtube.com/watch?v={VID}", f"https://youtube.com/watch?v={VID}&t=42s&pp=xyz",
    f"https://m.youtube.com/watch?app=desktop&v={VID}", f"https://music.youtube.com/watch?v={VID}&si=abc",
    f"https://youtu.be/{VID}", f"https://youtu.be/{VID}?si=abc&t=3", f"https://youtu.be/{VID}?list=",
    f"  https://www.youtube.com/watch/?v={VID}#x "])
def test_single_video_links(url):
    assert links.parse_link(url) == ("youtube_video", VID)
    assert links.canonical("youtube_video", VID) == f"https://www.youtube.com/watch?v={VID}"


def test_a_short_stays_a_short():
    site, vid = links.parse_link(f"https://www.youtube.com/shorts/{VID}?feature=share")
    assert links.canonical(site, vid) == f"https://www.youtube.com/shorts/{VID}"


@pytest.mark.parametrize("url", [
    f"https://www.youtube.com/watch?v={VID}&list={LIST}", f"https://youtu.be/{VID}?list={LIST}&si=x",
    f"https://music.youtube.com/playlist?list={LIST}"])
def test_a_link_with_a_playlist_stays_a_playlist(url):
    assert links.parse_link(url) == ("youtube", LIST)


@pytest.mark.parametrize("url,why", [
    (f"https://www.youtube.com/watch?v={VID}&list=RD{VID}", "mixes"),
    ("https://www.youtube.com/watch?v=short", "doesn't look right"),
    ("https://youtu.be/", "isn't a playlist"),
    ("https://www.youtube.com/@someone", "isn't a playlist"),
    (f"https://www.youtube.com/watch?v={VID}&v={VID}", "doesn't look right"),
    (f"http://youtu.be/{VID}", "https://"),
    (f"https://notyoutube.com/watch?v={VID}", "Only Deezer")])
def test_refused(url, why):
    with pytest.raises(links.LinkError, match=why):
        links.parse_link(url)


# ── the match ────────────────────────────────────────────────────────────────

def test_the_songs_match_is_shown_with_the_videos_own_title(conn, cfg):
    raw = "Ode Wren - Paper Lantern Road (Official Video) [4K]"
    video(raw, "Ode Wren")
    bot = Bot({"*": [result("70", "Paper Lantern Road", "Someone Else", length=219),
                     result("71", "Paper Lantern Road", "Ode Wren", "Paper Boats", 220)]})
    s = ask(conn, cfg, bot)
    assert s["status"] == "done" and s["title"] == raw and s["kind"] == "video"
    top = s["candidates"][0]
    assert (top["title"], top["artist"], top["duration_s"], top["library"]) == \
        ("Paper Lantern Road", "Ode Wren", 220, "not_found")
    assert top["reasons"][0]["youtube"]["raw"] == raw
    assert len(bot.asked) == 1 and "official" not in bot.asked[0].lower()        # a sure match ends the search
    assert bot.picks == bot.downloads == 0                                     # shown, not fetched


def test_length_rules_out_the_wrong_versions(conn, cfg):
    video("Paper Lantern Road", "Ode Wren", "3:41", "MUSIC_VIDEO_TYPE_ATV")
    s = ask(conn, cfg, Bot({"*": [
        result("70", "Paper Lantern Road", "Ode Wren", length=402),
        result("71", "Paper Lantern Road (Live)", "Ode Wren", length=221),
        result("72", "Paper Lantern Road (Slowed)", "Ode Wren", length=221),
        result("73", "Paper Lantern Road", "Ode Wren", "Paper Boats", 222)]}))
    assert [c["duration_s"] for c in s["candidates"]] == [222]


def test_only_a_doubtful_song_is_no_match(conn, cfg):
    """Same title, another singer the video never mentions, 12 s apart."""
    video("Paper Lantern Road (Lyrics)", "some uploader")
    s = ask(conn, cfg, Bot({"*": [result("70", "Paper Lantern Road", "Mira Lane", length=233)]}))
    assert s["status"] == "no_results" and s["candidates"] == [] and s["title"] == "Paper Lantern Road (Lyrics)"
    assert s["error"] is None


def test_a_length_deezer_does_not_give_needs_the_videos_own_singer(conn, cfg):
    video("Paper Lantern Road - Ode Wren", "some uploader")
    s = ask(conn, cfg, Bot({"*": [result("70", "Paper Lantern Road", "Mira Lane")]}))
    assert s["status"] == "no_results"


def test_a_short_is_matched_by_its_singer_not_its_length(conn, cfg):
    video("Paper Lantern Road #shorts #newmusic", "Ode Wren", "0:38", "MUSIC_VIDEO_TYPE_OMV")
    bot = Bot({"*": [result("70", "Paper Lantern Road", "Mira Lane", length=220),
                     result("71", "Paper Lantern Road", "Ode Wren", length=220)]})
    s = ask(conn, cfg, bot, link=f"https://www.youtube.com/shorts/{VID}")
    assert [c["artist"] for c in s["candidates"]] == ["Ode Wren"]
    assert s["title"].endswith("#newmusic") and not any("#" in q for q in bot.asked)


def test_a_song_the_library_has_is_said_and_the_bot_not_asked(conn, cfg):
    video("Ode Wren - Paper Lantern Road (Official Audio)", "Ode Wren")
    lib = [{"id": "nd1", "title": "Paper Lantern Road", "artist": "Ode Wren", "album": "Paper Boats", "suffix": "flac",
            "duration": 220, "isrcs": []}]
    bot = Bot()
    s = ask(conn, cfg, bot, lib)
    assert s["status"] == "in_library" and s["library"]["matches"][0]["id"] == "nd1" and bot.asked == []
    assert s["title"].startswith("Ode Wren - Paper")


def test_an_owned_song_of_that_name_by_someone_else_does_not_hide_it(conn, cfg):
    video("Paper Lantern Road (Lyrics)", "some uploader")
    lib = [{"id": "nd2", "title": "Paper Lantern Road", "artist": "Mira Lane", "album": "X", "suffix": "flac",
            "duration": 221, "isrcs": []}]
    bot = Bot()
    assert ask(conn, cfg, bot, lib)["status"] == "no_results" and bot.asked


# ── when it can't be done ────────────────────────────────────────────────────

def test_a_video_that_cannot_be_read(conn, cfg):
    bot = Bot()
    s = ask(conn, cfg, bot)
    assert s["status"] == "failed" and s["error"] == ys.GONE and bot.asked == []
    FakeYT.video = ConnectionError("no route")
    assert "couldn't reach YouTube" in ask(conn, cfg, bot)["error"]


def test_a_title_that_names_no_song(conn, cfg):
    video("Official Video 4K", "some uploader")
    s = ask(conn, cfg, Bot())
    assert s["status"] == "failed" and s["error"].startswith("Couldn't read a song name in “Official Video 4K”")


def test_a_silent_bot_is_not_no_match(conn, cfg):
    video("Paper Lantern Road", "Ode Wren", kind="MUSIC_VIDEO_TYPE_ATV")
    s = ask(conn, cfg, Bot(fail=SILENT))
    assert s["status"] == "failed" and s["error"] == sf.NO_ANSWER and s["title"] == "Paper Lantern Road"


def test_it_is_asked_as_a_persons_search(conn, cfg):
    video("Paper Lantern Road", "Ode Wren", kind="MUSIC_VIDEO_TYPE_ATV")
    seen = []

    class Who(Bot):
        async def search(self, q, kind="song"):
            seen.append(sf.is_search())
            return []
    ask(conn, cfg, Who())
    assert seen and all(seen)


# ── the API and the download ─────────────────────────────────────────────────

def test_the_api_takes_the_link_and_a_newer_search_replaces_it(conn, cfg):
    c = TestClient(create_app(replace(cfg, internal_token=TOKEN), conn, {}))
    r = c.post("/searches", json={"link": f"https://youtu.be/{VID}?si=abc"}, headers=h())
    assert r.status_code == 202
    s = db.get_search(conn, r.json()["search_id"])
    assert (s["kind"], s["query"]) == ("video", f"https://www.youtube.com/watch?v={VID}")
    assert c.post("/searches", json={"query": "glass river"}, headers=h()).status_code == 202
    assert db.get_search(conn, s["id"])["status"] == "superseded"
    # Its result is one song, never a playlist batch.
    assert c.post("/batches", json={"search_id": s["id"]}, headers=h()).status_code == 404


def test_a_channel_wins_the_race_only_with_the_songs_length(conn, cfg, monkeypatch):
    def post(mid, length):
        return NS(id=mid, document=NS(attributes=[NS(file_name="x.flac"), NS(duration=length)]))
    posts = [post(1, 402), post(2, 223)]

    class Fallback:
        async def _search(self, channel, q):
            return posts
    monkeypatch.setattr(rr, "_fallback", lambda w: Fallback())
    monkeypatch.setattr(rr, "_picked_from", lambda m: NS(id=m.id))
    monkeypatch.setattr(rr.cf, "best_match", lambda t, a, seen: (90, seen[0]) if seen else (0, None))
    pick = lambda n=None: asyncio.run(rr.channel_pick(None, "one", "Paper Lantern Road", "Ode Wren", n))  # noqa: E731
    assert pick(220).id == 2
    assert pick(100) is None
    assert pick().id == 1                                       # any other request: as before
    assert ys.channel_length({"search_kind": "song", "duration_s": 220}) is None
    assert ys.channel_length({"search_kind": "video", "duration_s": 220}) == 220


def test_the_picked_match_downloads_like_any_song(conn, cfg):
    video("Ode Wren - Paper Lantern Road", "Ode Wren")
    bot = Bot({"*": [result("71", "Paper Lantern Road", "Ode Wren", "Paper Boats", 220)]})
    s = ask(conn, cfg, bot)
    w = Worker(bot, conn, cfg, library_loader=lambda: [], verify=_no_llm)
    jid = db.create_job(conn, "admin", s["candidates"][0]["id"])
    asyncio.run(w.run_job(db.claim_job(conn)))
    assert db.get_job(conn, jid)["status"] == "ready" and bot.picks == bot.downloads == 1
