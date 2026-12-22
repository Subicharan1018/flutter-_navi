"""
events-cache-v1: an expired events copy is served while one thread renews it, and the
first load after a restart happens once however many requests arrive together.
"""

import threading
import time
from types import SimpleNamespace

import pytest

from navivibe import discover
from navivibe.recsys import data

ENGINE = SimpleNamespace(cat=object())
NOW = 1_800_000_000.0


@pytest.fixture(autouse=True)
def fresh_cache():
    discover._events.update(at=0.0, events=[])
    yield
    for t in threading.enumerate():              # let any refresh thread finish
        if t.name == "events-refresh":
            t.join(timeout=5)
    discover._events.update(at=0.0, events=[])


class Loader:
    """A stand-in for load_all that counts calls and can be held open."""

    def __init__(self, result=("new",), delay=0.0, fail=False):
        self.calls = 0
        self.result = list(result)
        self.delay = delay
        self.fail = fail
        self.gate = threading.Event()
        self.gate.set()
        self._n = threading.Lock()

    def __call__(self, catalog, users=None):
        with self._n:
            self.calls += 1
        self.gate.wait(timeout=10)
        if self.delay:
            time.sleep(self.delay)
        if self.fail:
            raise RuntimeError("database is locked")
        return list(self.result), {}


def _wait(cond, seconds=5.0):
    end = time.time() + seconds
    while time.time() < end:
        if cond():
            return True
        time.sleep(0.01)
    return cond()


def test_a_fresh_copy_is_returned_without_loading(monkeypatch):
    loader = Loader()
    monkeypatch.setattr(data, "load_all", loader)
    discover._events.update(at=NOW, events=["old"])
    assert discover._all_events(ENGINE, NOW + 599) == ["old"]
    assert loader.calls == 0


def test_an_expired_copy_is_served_at_once_and_renewed_behind_the_request(monkeypatch):
    loader = Loader(result=["new"])
    loader.gate.clear()                          # the reload is slow
    monkeypatch.setattr(data, "load_all", loader)
    discover._events.update(at=NOW, events=["old"])

    started = time.perf_counter()
    got = discover._all_events(ENGINE, NOW + 601)
    assert got == ["old"]
    assert time.perf_counter() - started < 0.5   # did not wait for the reload

    loader.gate.set()
    assert _wait(lambda: discover._events["events"] == ["new"])
    assert discover._events["at"] == NOW + 601
    assert discover._all_events(ENGINE, NOW + 602) == ["new"]
    assert loader.calls == 1


def test_many_requests_on_an_expired_copy_start_one_reload(monkeypatch):
    loader = Loader(result=["new"])
    loader.gate.clear()
    monkeypatch.setattr(data, "load_all", loader)
    discover._events.update(at=NOW, events=["old"])

    out = []
    threads = [threading.Thread(target=lambda: out.append(discover._all_events(ENGINE, NOW + 601)))
               for _ in range(12)]
    for t in threads:
        t.start()
    for t in threads:
        t.join(timeout=5)
    assert out == [["old"]] * 12                 # nobody waited for the slow reload

    loader.gate.set()
    assert _wait(lambda: discover._events["events"] == ["new"])
    assert loader.calls == 1


def test_the_first_load_after_a_restart_happens_once(monkeypatch):
    loader = Loader(result=["first"], delay=0.2)
    monkeypatch.setattr(data, "load_all", loader)

    out = []
    threads = [threading.Thread(target=lambda: out.append(discover._all_events(ENGINE, NOW)))
               for _ in range(12)]
    for t in threads:
        t.start()
    for t in threads:
        t.join(timeout=10)
    assert out == [["first"]] * 12               # all of them got the loaded data
    assert loader.calls == 1


def test_a_failed_refresh_keeps_the_old_copy_and_retries_in_a_minute(monkeypatch):
    loader = Loader(fail=True)
    monkeypatch.setattr(data, "load_all", loader)
    discover._events.update(at=NOW, events=["old"])

    assert discover._all_events(ENGINE, NOW + 601) == ["old"]      # no exception reaches the request
    assert _wait(lambda: loader.calls == 1 and not discover._events_lock.locked())
    assert discover._events["events"] == ["old"]
    # expired by the retry gap only: not retried for the next minute, then tried again
    assert discover._events["at"] == NOW + 601 - discover.EVENTS_TTL_S + 60
    assert discover._all_events(ENGINE, NOW + 601 + 30) == ["old"]
    assert loader.calls == 1
    discover._all_events(ENGINE, NOW + 601 + 65)
    assert _wait(lambda: loader.calls == 2)


def test_a_failed_first_load_raises_and_leaves_the_cache_empty(monkeypatch):
    loader = Loader(fail=True)
    monkeypatch.setattr(data, "load_all", loader)
    with pytest.raises(RuntimeError):
        discover._all_events(ENGINE, NOW)
    assert discover._events["at"] == 0.0
    assert not discover._events_lock.locked()    # the next request can try again
