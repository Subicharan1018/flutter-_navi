# session-resume-v1: Now Playing outlives every device

For `navivibe/session.py` (`navivibe-session.service`). Built on the live file read on 23 Dec 2026
(sha256 `a7c982f6…edd`, protocol 4: session-queue-v1 and cross-device-v1 must already be installed).

Before this, the server kept what was playing in memory only and dropped it shortly after the last
device left. Now it remembers each user's last song, position and queue, and gives them back, paused,
to whichever device opens next, days later or after a restart.

## Install

On the server as the service's user, from this folder:

    bash install.sh --check     # scratch copy only, installs nothing
    bash install.sh
    sudo systemctl restart navivibe-session

`install.sh` tests a scratch copy first, backs up, patches (exact-match, safe to run again), runs the
session tests on the live tree and puts the old files back if one fails. It prints the rollback lines.
The restart drops every socket for a moment; the apps reconnect by themselves. This first restart still
starts empty (the old code saved nothing); every later one keeps the sessions.

## What changes for every client

| | before | now |
|---|---|---|
| every device closed | song and queue gone | kept, paused, nobody active |
| service restart | gone | loaded from disk, paused, `epoch` + 1 |
| host killed or loses power | position ran on, past the end of the song | stops at the host's last sign of life, never past the song's length |
| dead connection (no close) | noticed after about 85 s | a playing host silent for 27 s is let go (checked every 5 s) |
| idle device sends only `position_ms` / `queue_index` | overwrote the shared position | refused, answered with the state |
| `is_playing: true` with no host | accepted | stays paused: only a claim starts playback |

A socket that closes still gets the 20 s reconnect grace.

**A report from a device that isn't the host** is accepted only while nobody is active, and only as a whole:
it needs `track_id` (with queue, index and position). It may carry `as_of_ms`, the server-clock time at which
that session last played; it counts only if it is newer than what the server holds. This is how music played
offline replaces an older session.

## Protocol 5

Connect with `proto=5` (an older server clamps it to 4 and keeps sending whole states). Only `state` differs:

    {"type": "state", "payload": {…, "queue_rev": 12, "queue": [...]}, "caused_by": {…}?}

* No second flat copy of the state next to `payload`.
* `queue` is there only when this socket has not been sent `queue_rev` yet: on connect, when the queue changes,
  and in the answer to `{"type": "get_state"}`.
* A client that sees a `queue_rev` it does not hold sends `get_state`.

With 500 songs, each 7 s position tick is under 450 bytes instead of 25,720. Protocols 1 to 4 get the
same frames as before.

## On disk

`<parent of the navivibe package>/session_state/` (or `NAVIVIBE_SESSION_STATE_DIR`), folder `0700`, one file per
user `0600`, named by a hash of the user name. Song ids, titles, artist, album, cover id, position and queue
only: no tokens, no passwords. Written to a temporary file, synced and renamed. A change of song, queue or
host is saved within 5 s, position alone at most every 15 s, and everything on a normal stop. A damaged file
is ignored. Deleting a file forgets that user's session.

## Tests

`navivibe/tests/test_session_resume_v1.py`, 26 tests. On a scratch copy of the live tree: 86 existing + 26 new
= 112 passed. On the unpatched code the 26 fail.

Two existing expectations change on purpose, and the patch edits those two lines:

* `test_session_proto3.py`: after a host vanished, the position was expected to have run on (`>= 20_000`);
  it is now the last reported one (`== 3_000`).
* `test_session_queue_v1.py`: `MAX_PROTO == 4` is now `== 5`.
