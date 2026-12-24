"""
session-resume-v1: what was playing survives every device closing (and a restart),
positions stop at the last sign of life, idle devices can't overwrite the session,
and protocol 5 sends the queue only when it changed. Virtual time, fake sockets, no network.

    cd /opt/shuffle-server
    venv/bin/python -m pytest navivibe/tests/test_session_resume_v1.py -q
"""

import asyncio
import json
import os
import stat
import sys

import pytest

from navivibe import session
from navivibe.tests.test_session_sync import Conn, run, settle, world  # noqa: F401  (fixtures)

Q = [f"{i:022d}" for i in range(500)]


@pytest.fixture
def disk(world, tmp_path, monkeypatch):
    """The world with a state folder. restart() is the service stopping and starting again."""
    _, clock = world
    folder = str(tmp_path / "session_state")

    def restart(clean=True):
        if clean:
            session.hub.persist_now()
        monkeypatch.setattr(session, "hub", session.Hub(clock=clock, store=session.SessionStore(folder)))
        return session.hub

    session.hub._store = session.SessionStore(folder)

    class NoLimit:                                                  # it runs on real time; these tests do not
        def check(self, *a, **k):
            return 0.0

    monkeypatch.setattr(session, "_limiter", NoLimit())
    return folder, clock, restart


async def open_(device, proto=5, user="tok-alice"):
    return await Conn(user, device, device, proto=proto).open()


async def playing(clock, device="pc", proto=5, pos=60_000, dur=240.0, queue=Q, **extra):
    c = await open_(device, proto)
    await c.send(type="transfer_playback", force=True)
    await c.send(type="state_update", track_id=queue[3], track_title="T", queue=list(queue), queue_index=3,
                 position_ms=pos, is_playing=True, duration_s=dur, **extra)
    return c


async def pass_time(clock, seconds, *alive):
    """Time as the service lives it: a sweep every 5 s, the `alive` devices pinging every second."""
    for _ in range(int(seconds)):
        clock.t += 1
        for c in alive:
            await c.send(type="ping")
        if int(clock.t) % 5 == 0:
            await session.hub.sweep()
            await session.hub.persist()


def last(c):
    """The last state a device was sent, whatever its protocol."""
    m = c.ws.last("state")
    return m.get("payload", m)


def held(s):
    return (s["active_device"], s["track_id"], s["position_ms"], s["is_playing"],
            len(s["queue"]) if "queue" in s else None, s["queue_index"])


# ── 1 the session is remembered ──────────────────────────────────────────────

@pytest.mark.parametrize("away", [120, 36 * 60, 3 * 24 * 3600])
def test_a_phone_opened_long_after_the_pc_closed_gets_the_song_and_queue(disk, away):
    _, clock, _ = disk

    async def go():
        pc = await playing(clock)
        await pc.send(type="release_playback")
        await pc.close()
        await pass_time(clock, 120)
        clock.t += away
        await session.hub.sweep()
        phone = await open_("phone")
        assert held(last(phone)) == (None, Q[3], 60_000, False, 500, 3)
        await phone.close()
    run(go())


def test_a_restart_brings_the_state_back_paused_with_a_higher_epoch(disk):
    _, clock, restart = disk

    async def go():
        pc = await playing(clock)
        epoch, version = session.hub.room("alice").epoch, session.hub.room("alice").version
        clock.t += 5
        await pc.send(type="ping")
        restart()
        phone = await open_("phone")
        s = last(phone)
        assert held(s) == (None, Q[3], 65_000, False, 500, 3)
        assert s["epoch"] > epoch and s["version"] > version
        mine = await session.get_playback_state(_req(), authorization="Bearer tok-alice", token=None)
        assert json.loads(mine.body)["track_id"] == Q[3]
        for c in (pc, phone):
            await c.close()
    run(go())


def test_a_crash_of_the_service_loses_seconds_not_the_song(disk):
    _, clock, restart = disk

    async def go():
        pc = await playing(clock)
        for i in range(1, 10):                                      # a report every 7 s, as the app does
            await pass_time(clock, 7)
            await pc.send(type="state_update", position_ms=60_000 + i * 7000)
        restart(clean=False)
        phone = await open_("phone")
        _, track, pos, _, n, _ = held(last(phone))
        assert track == Q[3] and n == 500 and 123_000 - 20_000 <= pos <= 123_000
        await pc.close(); await phone.close()
    run(go())


def test_the_file_is_private_and_holds_no_names_or_credentials(disk):
    folder, clock, _ = disk

    async def go():
        pc = await playing(clock)
        await pass_time(clock, 5, pc)
        (name,) = os.listdir(folder)
        text = open(os.path.join(folder, name), encoding="utf-8").read()
        assert "alice" not in name + text and "tok" not in text and "pc" not in text
        assert set(json.loads(text)["state"]) == {"track_id", "track_title", "artist", "album", "cover_art_id",
                                                  "duration_s", "queue", "queue_index", "position_ms", "updated_at"}
        if sys.platform != "win32":
            assert stat.S_IMODE(os.stat(os.path.join(folder, name)).st_mode) == 0o600
            assert stat.S_IMODE(os.stat(folder).st_mode) == 0o700
        await pc.close()
    run(go())


def test_position_ticks_are_written_every_15_s_and_a_new_song_at_the_next_tick(disk, monkeypatch):
    _, clock, _ = disk
    writes = []
    real = session.SessionStore.save
    monkeypatch.setattr(session.SessionStore, "save", lambda self, k, d: (writes.append(clock.t), real(self, k, d))[1])

    async def go():
        pc = await playing(clock)
        await pass_time(clock, 5, pc)
        n = len(writes)
        for i in range(60):
            await pass_time(clock, 1)
            await pc.send(type="state_update", position_ms=65_000 + i * 1000)
        assert n == 1 and 3 <= len(writes) - n <= 5                 # not one per report
        n = len(writes)
        await pc.send(type="state_update", track_id=Q[4], queue_index=4, position_ms=0)
        await pass_time(clock, 5, pc)
        assert len(writes) == n + 1
        await pc.close()
    run(go())


@pytest.mark.parametrize("bad", ["", "{", "[]", '{"state": 5}', '{"state": {"queue": "x"}, "epoch": "a"}'])
def test_a_damaged_file_is_ignored(disk, bad):
    folder, clock, restart = disk

    async def go():
        os.makedirs(folder, exist_ok=True)
        with open(session.SessionStore(folder).path("alice"), "w") as f:
            f.write(bad)
        restart(clean=False)
        phone = await open_("phone")
        assert last(phone)["track_id"] is None and last(phone)["queue"] == []
        await phone.close()
    run(go())


def test_a_folder_that_cannot_be_written_never_breaks_playback(disk, tmp_path):
    _, clock, _ = disk
    (tmp_path / "file").write_text("x")
    session.hub._store = session.SessionStore(str(tmp_path / "file" / "sub"))

    async def go():
        pc = await playing(clock)
        phone = await open_("phone")
        await pass_time(clock, 20, pc, phone)
        await pc.send(type="release_playback")
        assert last(phone)["track_id"] == Q[3]
        await pc.close(); await phone.close()
    run(go())


def test_each_user_gets_only_their_own_saved_state(disk):
    folder, clock, restart = disk

    async def go():
        pc = await playing(clock)
        restart()
        bob = await open_("b", user="tok-bob")
        assert last(bob)["track_id"] is None
        await pc.close(); await bob.close()
    run(go())


# ── 4 and 5 the position after a crash, and how soon the others hear ─────────

def test_a_killed_app_pauses_at_the_second_it_died(disk):
    _, clock, _ = disk

    async def go():
        pc = await playing(clock, dur=70.0)
        phone = await open_("phone")
        clock.t += 4
        await pc.close()                                            # its socket closes with the process
        t0 = clock.t
        while last(phone)["active_device"] and clock.t < t0 + 100:
            await pass_time(clock, 1, phone)
        assert clock.t - t0 <= session.RECONNECT_GRACE_SECONDS + 5
        assert held(last(phone))[:4] == (None, Q[3], 64_000, False)  # was 80 000 of a 70 s song
        await phone.close()
    run(go())


def test_a_dead_connection_is_noticed_in_half_a_minute(disk):
    _, clock, _ = disk

    async def go():
        pc = await playing(clock, dur=70.0)
        phone = await open_("phone")
        t0 = clock.t
        while last(phone)["active_device"] and clock.t < t0 + 200:
            await pass_time(clock, 1, phone)
        assert 25 <= clock.t - t0 <= 32                             # was 85 s
        assert held(last(phone))[:4] == (None, Q[3], 60_000, False)  # was 145 000 of a 70 s song
        assert pc.ws.closed == 1001                                 # a host that only lost its network notices
        await phone.close()
    run(go())


def test_the_position_never_passes_the_end_of_the_song(disk):
    _, clock, _ = disk

    async def go():
        pc = await playing(clock, dur=70.0)
        clock.t += 20
        await pc.send(type="release_playback")
        assert session.hub.room("alice").state["position_ms"] == 70_000
        await pc.close()
    run(go())


def test_a_quiet_paused_host_and_a_reporting_one_are_left_alone(disk):
    _, clock, _ = disk

    async def go():
        pc = await playing(clock)
        phone = await open_("phone")
        for i in range(20):
            await pass_time(clock, 7, phone)
            await pc.send(type="state_update", position_ms=60_000 + i * 7000)
        assert last(phone)["active_device"] == "pc"
        await pc.send(type="state_update", is_playing=False, position_ms=9000)
        await pass_time(clock, 50, phone)
        assert last(phone)["active_device"] == "pc"
        await pc.close(); await phone.close()
    run(go())


def test_a_short_drop_keeps_the_seat(disk):
    _, clock, _ = disk

    async def go():
        pc = await playing(clock)
        phone = await open_("phone")
        epoch = last(phone)["epoch"]
        await pc.close()
        await pass_time(clock, 14, phone)
        pc = await open_("pc")
        assert (last(pc)["active_device"], last(pc)["is_playing"], last(pc)["epoch"]) == ("pc", True, epoch)
        await pc.close(); await phone.close()
    run(go())


# ── 6 an idle device can't move the shared song ──────────────────────────────

def test_an_idle_devices_seek_of_its_own_song_is_refused(disk):
    _, clock, _ = disk

    async def go():
        pc = await playing(clock)
        await pc.send(type="release_playback")
        phone = await open_("phone", proto=4)                       # the app as it is today
        await phone.send(type="state_update", position_ms=5000, queue_index=0, track_title="old song")
        s = session.hub.room("alice").state
        assert (s["position_ms"], s["queue_index"], s["track_title"]) == (60_000, 3, "T")   # was 5000, 0
        assert last(phone)["position_ms"] == 60_000                 # and it is told the truth
        await pc.close(); await phone.close()
    run(go())


def test_an_offline_session_counts_only_when_it_is_newer(disk):
    _, clock, _ = disk

    async def go():
        pc = await playing(clock)
        await pc.send(type="release_playback")
        tab = await open_("tab")
        phone = await open_("phone")
        ended = clock.t
        clock.t += 3600

        def story(track, at):
            return dict(type="state_update", track_id=track, queue=[track, "z"], queue_index=0, position_ms=7000,
                        is_playing=False, as_of_ms=int(at * 1000))
        await phone.send(**story("older", ended - 60))
        assert last(phone)["track_id"] == Q[3]
        await phone.send(**story("newer", ended + 60))
        assert held(last(tab)) == (None, "newer", 7000, False, 2, 0)
        assert session.hub.room("alice").state["updated_at"] == ended + 60
        await tab.send(**story("between", ended + 30))              # both opened at once: the newest stays
        assert session.hub.room("alice").state["track_id"] == "newer"
        for c in (pc, tab, phone):
            await c.close()
    run(go())


def test_nobody_is_shown_playing_while_nobody_is_the_host(disk):
    async def go():
        phone = await open_("phone")
        await phone.send(type="state_update", track_id="x", queue=["x"], is_playing=True, position_ms=0)
        assert session.hub.room("alice").state["is_playing"] is False
        await phone.close()
    run(go())


def test_a_jam_queue_is_kept_and_unlocked_when_its_host_leaves(disk):
    _, clock, _ = disk

    async def go():
        pc = await playing(clock, queue_locked="jam")
        phone = await open_("phone")
        assert last(phone)["queue_locked"] == "jam"
        await pc.send(type="release_playback")
        assert last(phone)["queue_locked"] is None
        assert len(session.hub.room("alice").state["queue"]) == 500
        await pc.close(); await phone.close()
    run(go())


# ── 8 protocol 5 ─────────────────────────────────────────────────────────────

def size(m):
    return len(json.dumps(m, separators=(",", ":")))


def test_a_tick_without_the_queue_for_protocol_5_and_unchanged_for_the_others(disk):
    _, clock, _ = disk

    async def go():
        pc = await playing(clock)
        old, new = await open_("old", proto=4), await open_("new")
        first = last(new)
        assert len(first["queue"]) == 500
        clock.t += 7
        await pc.send(type="state_update", position_ms=67_000)
        tick, legacy = new.ws.last("state"), old.ws.last("state")
        assert "queue" not in tick["payload"] and tick["payload"]["queue_rev"] == first["queue_rev"]
        assert tick["payload"]["position_ms"] == 67_000
        assert size(tick) < 450 < 25_000 < size(legacy)
        assert set(legacy["payload"]) | {"payload", "type"} == set(legacy) and "queue_rev" not in legacy
        # A change of queue carries it, once.
        await pc.send(type="state_update", queue=Q[:10], queue_index=3)
        assert last(new)["queue"] == Q[:10] and last(new)["queue_rev"] == first["queue_rev"] + 1
        await pc.send(type="state_update", queue=Q[:10], position_ms=1)     # sent again, not changed
        assert "queue" not in last(new)
        # Asked for, it always comes.
        await new.send(type="get_state")
        assert last(new)["queue"] == Q[:10]
        for c in (pc, old, new):
            await c.close()
    run(go())


def test_a_reconnected_protocol_5_device_gets_the_queue_again(disk):
    _, clock, _ = disk

    async def go():
        pc = await playing(clock)
        a = await open_("new")
        await a.close()
        a = await open_("new")
        assert len(last(a)["queue"]) == 500
        await pc.close(); await a.close()
    run(go())


def test_a_queue_edit_reaches_every_protocol_with_its_cause(disk):
    _, clock, _ = disk

    async def go():
        pc = await playing(clock, queue=["a", "b", "c", "d", "e"])
        new = await open_("new")
        await new.send(type="cmd", cmdId="i1", cmdType="queue_insert", args={"track_ids": ["x"], "position": "next"})
        m = new.ws.last("state")
        assert m["caused_by"]["cmdId"] == "i1" and m["payload"]["queue"] == ["a", "b", "c", "d", "x", "e"]
        await pc.close(); await new.close()
    run(go())


def _req():
    class R:
        client = None
        headers = {}
    return R()
