"""
reshuffle-v2: a reshuffle must not treat rejected songs as listened to, and it
ranks with the session-opening model, which keeps the listener's favourites.
"""

import threading
from datetime import datetime
from pathlib import Path

import numpy as np

from navivibe.recsys import recommender as r
from navivibe.recsys.data import IST, TitleResolver
from navivibe.recsys.state import GlobalState
from navivibe.tests.test_v3 import _builder, _catalog

NOW = datetime(2026, 10, 8, 9, 0, tzinfo=IST)


class Ranker:
    """Records which model each slot asked for."""

    def __init__(self):
        self.empty = []

    def predict(self, X, empty, num_threads=1):
        self.empty.append(bool(empty))
        return np.linspace(0.0, 1.0, len(X))


def _engine(monkeypatch):
    cat = _catalog()
    e = r.V3Engine.__new__(r.V3Engine)
    e.cat = cat
    e.A, e.fb = _builder(cat)
    e.resolver = TitleResolver(cat)
    e.ranker = Ranker()
    e.users, e.live, e._user_locks = {}, {}, {}
    e._meta, e._global = threading.Lock(), threading.Lock()
    e.gs = GlobalState(e.A)
    monkeypatch.setattr(e, "_render", lambda picks, *a: [e.cat.ids[p[0]] for p in picks])
    monkeypatch.setattr(r.taste_exclusions, "blocked_ids", lambda *a: [])
    return e


def _titles(e, indexes):
    return [e.cat.meta[e.cat.ids[i]]["title"] for i in indexes]


def _run(e, reshuffle, **session):
    return e.recommend("u", {"session_id": "s", **session}, n=4, now=NOW, reshuffle=reshuffle,
                       rng=np.random.default_rng(0), trend_weight=0)["queue"]


def test_rejected_songs_are_not_listened_to(monkeypatch):
    e = _engine(monkeypatch)
    ctx = e._session_ctx("u", {"session_id": "s", "played_titles": ["Song 2", "Song 3", "Song 1"],
                               "excluded_titles": ["Song 2", "Song 3"]})
    assert _titles(e, ctx.kept) == ["Song 1"]
    assert {"Song 1", "Song 2", "Song 3"} <= set(_titles(e, ctx.played))


def test_rejected_songs_still_never_come_back(monkeypatch):
    e = _engine(monkeypatch)
    queue = _run(e, True, played_titles=["Song 1"], excluded_titles=["Song 2", "Song 3"])
    assert not {"id01", "id02", "id03"} & set(queue)


def test_reshuffle_ranks_every_slot_with_the_opening_model(monkeypatch):
    e = _engine(monkeypatch)
    _run(e, True, played_titles=["Song 1", "Song 4"])
    assert e.ranker.empty == [True] * 4


def test_normal_playback_still_follows_the_session(monkeypatch):
    e = _engine(monkeypatch)
    _run(e, False, played_titles=["Song 1", "Song 4"])
    assert e.ranker.empty == [False] * 4


def test_switch_off_restores_the_old_ranking(monkeypatch):
    monkeypatch.setattr(r, "RESHUFFLE_OPENER", False)
    e = _engine(monkeypatch)
    _run(e, True, played_titles=["Song 1", "Song 4"])
    assert e.ranker.empty == [False] * 4


def test_server_keeps_the_last_listened_song_last():
    src = (Path(r.__file__).parents[1] / "server.py").read_text(encoding="utf-8")
    assert "list(set(played_titles) | set(excluded_titles))" not in src
    assert "t not in played_titles] + played_titles" in src
