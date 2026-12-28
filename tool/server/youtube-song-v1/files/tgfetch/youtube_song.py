"""
tgfetch/youtube_song.py  (youtube-song-v1)
──────────────────────────────────────────
A link to ONE YouTube video → the same recording on the music bot, for the user to confirm.

YouTube is only asked what the video is called: ytmusicapi's get_watch_playlist (no sign-in, no cookies, no key) gives the
title, the channel or artist and the length. No audio, video or stream address is ever requested. The song itself is searched
by name and comes through the normal download, in lossless quality.

Accepted (every other parameter is ignored):
  https://www.youtube.com/watch?v=<id>      (also youtube.com, m.youtube.com, music.youtube.com)
  https://youtu.be/<id>
  https://www.youtube.com/shorts/<id>
A link that also names a playlist (`list=`) stays a playlist link (youtube_list.py).

What the search says (kind `video`, `title` = the video's own title):
  in_library   the library has this recording
  done         up to MAX_SHOWN matches, best first; each has `source_title`. Nothing is downloaded until one is picked
  no_results   the bot answered and nothing it has is this recording
  failed       a sentence: the video can't be read, it names no song, or the bot is silent
"""

import asyncio
import logging
import re
import time
from dataclasses import asdict
from urllib.parse import parse_qs

from navivibe.catalog.enrich import norm_title
from tgfetch import db, search_first as sf, search_owned, titles, youtube_batch, youtube_list
from tgfetch.library import check
from tgfetch.library_sweep import split_names
from tgfetch.rank import MAX_SCORE, detect_kind
from tgfetch.sources.base import SourceError

log = logging.getLogger(__name__)

SITE = "youtube_video"           # links.parse_link's site for one video
KIND = "video"                   # its search kind
MAX_QUERIES = 3                  # someone is waiting at the screen
MAX_SHOWN = 3
MAX_LOOKUPS = 6                  # lengths asked of Deezer per bot answer
LOOKUP_S = 8.0
UNNAMED_SLACK_S = 5              # a singer the video doesn't name: only the same title at (nearly) the same length
CLIP_S = 60                      # a video shorter than this is a clip of the song
CHANNEL_SLACK_S = youtube_batch.LENGTH_SLACK_S
DEEZER_TRACK = "https://api.deezer.com/track/"

GONE = "That YouTube video is private or no longer exists."
BAD_LINK = "That YouTube link doesn't look right. Copy it again from Share."

_ID = re.compile(r"^[A-Za-z0-9_-]{11}$")
_HASHTAG = re.compile(r"(?:^|\s)#\w+")
_SHORT = re.compile(r"^/([^/]+)/?$")
_SHORTS = re.compile(r"^/shorts/([^/]+)/?$")


# ── the link ─────────────────────────────────────────────────────────────────

def video_id(u) -> str | None:
    """The id in a parsed link to one video; None when it isn't one (youtube_list then says what it is). LinkError for a
    video link that can't be right."""
    from tgfetch.links import LinkError
    q = parse_qs(u.query or "")
    if q.get("list"):
        return None
    host, path = (u.hostname or "").lower(), u.path or "/"
    if host == "youtu.be":
        m = _SHORT.match(path)
        vid = m.group(1) if m else None
    elif re.match(r"^/watch/?$", path):
        vid = (q.get("v") or [None])[0] if len(q.get("v") or []) < 2 else ""
    else:
        m = _SHORTS.match(path)
        vid = m.group(1) if m else None
    if vid is None:
        return None
    if (u.scheme or "").lower() != "https":
        raise LinkError("Paste the video's https:// link.")
    if not _ID.match(vid):
        raise LinkError(BAD_LINK)
    return f"shorts/{vid}" if _SHORTS.match(path) else vid


def canonical(vid: str) -> str:
    """The stored link. A short stays one: it is a clip, so its length says nothing about the song."""
    return f"https://www.youtube.com/{vid}" if vid.startswith("shorts/") else f"https://www.youtube.com/watch?v={vid}"


# ── the video's name ─────────────────────────────────────────────────────────

def _seconds(clock) -> int | None:
    parts = str(clock or "").split(":")
    if not all(p.isdigit() for p in parts):
        return None
    total = 0
    for p in parts:
        total = total * 60 + int(p)
    return total or None


async def read(vid: str, client_factory=None, timeout: float = youtube_list.TIMEOUT_S):
    """The video as a Candidate (title, artist, length; the raw title in its youtube data), or LinkError."""
    from tgfetch.links import LinkError

    def ask():
        return (client_factory or youtube_list._client)().get_watch_playlist(videoId=vid, limit=1)
    try:
        data = await asyncio.wait_for(asyncio.to_thread(ask), timeout)
    except asyncio.TimeoutError:
        raise LinkError("YouTube took too long to answer. Try again.") from None
    except ImportError:
        raise LinkError("YouTube links aren't set up on the server yet.") from None
    except OSError:                              # requests' errors too: no connection, no verdict on the video
        raise LinkError("The server couldn't reach YouTube. Try again.") from None
    except Exception as e:
        log.info("youtube video: not readable: %s", type(e).__name__)
        raise LinkError(GONE) from None
    item = next((t for t in (data or {}).get("tracks") or [] if t.get("videoId") == vid), None)
    if item is None:
        raise LinkError(GONE)
    _, found = youtube_list.to_candidates({"tracks": [{**item, "duration_seconds": _seconds(item.get("length"))}]})
    if not found:
        raise LinkError(GONE)
    return found[0]


def clean(c, known: titles.Known | None = None) -> None:
    """youtube_batch.apply_clean without the '#shorts #tamil' tail; the raw title stays as it is on YouTube."""
    raw = youtube_batch.meta(c)["raw"]
    youtube_batch.meta(c)["raw"] = re.sub(r"\s+", " ", _HASHTAG.sub(" ", raw)).strip()
    youtube_batch.apply_clean(c, known)
    youtube_batch.meta(c)["raw"] = raw
    channel_is_artist(c)


def _squash(s: str) -> str:
    return norm_title(re.sub(r"\.\s*", "", s or "")).replace(" ", "")


def channel_is_artist(c) -> None:
    """'Ode Wren - Paper Lantern Road' on the channel 'Ode Wren': the part named like the channel is the artist, not a title."""
    m = youtube_batch.meta(c)
    if c.artist or m.get("unreadable"):
        return
    alts = list(m.get("alts") or [])
    for name in m.get("yt_artists") or []:
        name = titles.channel_artist(name)
        key = _squash(name)
        if not key or titles.is_label(name):
            continue
        if _squash(c.title) == key and alts:
            c.title = alts.pop(0)
        elif any(_squash(a) == key for a in alts):
            alts = [a for a in alts if _squash(a) != key]
        else:
            continue
        c.artist, m["alts"] = name, alts
        c.reasons = [{"youtube": m}]
        return


# ── the match ────────────────────────────────────────────────────────────────

def queries(song: dict) -> list[str]:
    """What to ask the bot. With no known artist the title's other part ('A - B') goes along: it is often the singer."""
    out = youtube_batch.queries(song)
    if not song["artist"] and song["alts"]:
        out.insert(1, f'{out[0]} {song["alts"][0]}' if out else song["title"])
    return list(dict.fromkeys(out))[:MAX_QUERIES]


def named(names: str, artist: str, album: str = "") -> bool:
    """The video's title or channel (`names`) mentions one of these singers, or the album."""
    text = f" {norm_title(names)} "
    squashed = _squash(names)
    return any(len(n) > 2 and (f" {n} " in text or (len(n) > 5 and n.replace(" ", "") in squashed))
               for n in split_names(artist)) or (len(norm_title(album)) > 3 and f" {norm_title(album)} " in text)


async def add_lengths(song: dict, results: list) -> None:
    """The bot's list has no lengths; Deezer's public record of each track with this title does. Without an answer the length
    stays unknown, and only a result by the video's own artist is accepted (youtube_batch.score)."""
    from tgfetch import trending
    wanted = [song["title"], *song["alts"]]

    async def one(c):
        try:
            d = await asyncio.wait_for(trending.http_get_json(DEEZER_TRACK + c.link.split("/", 1)[1]), LOOKUP_S)
            c.duration_s = float(d["duration"]) if d.get("duration") else None
            c.isrc = c.isrc or (d.get("isrc") or "").upper() or None
        except Exception as e:
            log.info("youtube video: no length for a result: %s", type(e).__name__)
    await asyncio.gather(*[one(c) for c in [
        c for c in results if c.duration_s is None and re.match(r"^track/\d+$", c.link or "")
        and any(youtube_batch._title_score(t, c.title) is not None for t in wanted)][:MAX_LOOKUPS]])


def points(song: dict, names: str, c) -> float | None:
    """youtube_batch.score, stricter about a singer the video doesn't name; None when it is not this recording."""
    s = youtube_batch.score(song, c)
    if s is None or named(names, c.artist or "", c.album or ""):
        return s
    d, cd = song["duration_s"], c.duration_s
    if not d or not cd or abs(d - cd) > UNNAMED_SLACK_S:
        return None
    return s - 20


async def run(worker, row: dict) -> None:
    from tgfetch.links import LinkError
    from tgfetch.worker import SEARCH_MAX_ATTEMPTS
    conn, sid = worker.conn, row["id"]
    until = time.monotonic() + sf.try_s(row)
    try:
        c = await read(row["query"][-11:])
    except LinkError as e:
        db.finish_search(conn, sid, "failed", error=str(e))
        return
    library = await asyncio.to_thread(worker.load_library)
    clean(c, titles.Known.from_library(library))
    if "/shorts/" in row["query"] or (c.duration_s or CLIP_S) < CLIP_S:
        c.duration_s = None                      # a clip: only a result by a singer or film the video names is accepted
    m = youtube_batch.meta(c)
    raw = m["raw"]
    if m.get("unreadable"):
        db.finish_search(conn, sid, "failed", title=raw,
                         error=f"Couldn't read a song name in “{raw[:100]}”. Search for the song by its name instead.")
        return
    song = youtube_batch.song_of(asdict(c))
    names = " ".join([raw, *(m.get("yt_artists") or []), m.get("yt_album") or ""])

    hit = await asyncio.to_thread(youtube_batch.owned, song["title"], song["artist"], song["duration_s"], song["alts"],
                                  library, worker._owned_track)
    if hit and (song["artist"] or named(names, hit.get("artist") or "", hit.get("album") or "")):
        db.finish_search(conn, sid, "in_library", title=raw, library=search_owned.verdict_for(hit, raw))
        return

    found: dict = {}                 # Deezer link (or name) → (points, result)
    errors: list = []
    answered = silent = 0
    for q in queries(song):
        if search_owned.is_superseded(conn, sid):
            return
        left = until - time.monotonic()
        if silent >= sf.MAX_SILENT or left <= 0 or (errors and sf.flood_s(errors[-1]) is not None):
            break
        db.set_search_note(conn, sid, f"Looking for “{song['title']}”…")
        try:
            results = await asyncio.wait_for(worker.source.search(q), left)
        except asyncio.TimeoutError:
            errors.append(SourceError("The music bot didn't answer in time — try again"))
            break
        except SourceError as e:
            errors.append(e)
            silent += 1
            continue
        answered, silent = answered + 1, 0
        await add_lengths(song, results)
        for r in results:
            p = points(song, names, r)
            key = r.link or (r.title, r.artist)
            if p is not None and (key not in found or p > found[key][0]):
                r.source_query = q
                found[key] = (p, r)
        if found and max(p for p, _ in found.values()) >= youtube_batch.STRONG:
            break

    if not found:
        if not errors:
            db.finish_search(conn, sid, "no_results", title=raw)
            return
        e = errors[-1]
        if e.retryable and row.get("attempts", 1) < SEARCH_MAX_ATTEMPTS and worker._requeue_search(row, e):
            return
        db.finish_search(conn, sid, "failed", title=raw, error=sf.reason(e, worker.source, answered=bool(answered)))
        return

    shown = sorted(found.values(), key=lambda x: x[0], reverse=True)[:MAX_SHOWN]
    for i, (p, r) in enumerate(shown):
        r.index, r.score = i, round(max(0.0, min(MAX_SCORE, p)), 1)
        r.kind = detect_kind(r.title, r.album or "", raw)
        r.library = check(r.title, r.artist, library=library, duration=r.duration_s)["verdict"]
        r.reasons = [{"youtube": m}]
    db.save_candidates(conn, sid, [r for _, r in shown])
    db.finish_search(conn, sid, "done", title=raw)


# ── the download ─────────────────────────────────────────────────────────────

def channel_length(cand: dict) -> float | None:
    """The length a channel's file must have for this job: the confirmed song's. None: not from a video, as before."""
    return cand.get("duration_s") if cand.get("search_kind") == KIND else None


def same_length(msg, want: float | None) -> bool:
    """A channel post may win the race for a video's song only at that song's length; the bot sends the exact track anyway."""
    if not want:
        return True
    attrs = getattr(getattr(msg, "document", None), "attributes", None) or []
    got = next((a.duration for a in attrs if getattr(a, "duration", None)), None)
    return got is not None and abs(float(got) - float(want)) <= CHANNEL_SLACK_S
