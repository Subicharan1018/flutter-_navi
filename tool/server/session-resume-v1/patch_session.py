"""
session-resume-v1: the session outlives its devices (and a restart), and position
updates stop carrying the whole queue (protocol 5).

Patches navivibe/session.py in place with exact-match, idempotent edits:
each edit is applied only if its old text is there exactly once, and skipped
if its new text is already there. Anything else stops the run unchanged.
Needs session-queue-v1 and cross-device-v1.

    python -I patch_session.py /opt/shuffle-server/navivibe/session.py
    python -I patch_session.py /opt/shuffle-server/navivibe/tests/test_session_proto3.py   (and _queue_v1)
"""

import os
import sys

PATCHES = [
    # 1 the protocol notes at the top of the file
    (
        "queue follows a Jam) refuses edits with `queue_locked`. set_queue stays.\n"
        '"""\n',
        "queue follows a Jam) refuses edits with `queue_locked`. set_queue stays.\n"
        "\n"
        "Protocol 5 (session-resume-v1): `state` carries its fields under \"payload\" only,\n"
        "with a `queue_rev`; the `queue` itself is there only when this socket has not been\n"
        "sent that revision yet. `get_state` always answers with the queue.\n"
        "A `state_update` may carry `as_of_ms` (server clock): when what it says was true.\n"
        "While nobody is the host, an update must name its song, and one with `as_of_ms`\n"
        "counts only if it is newer than what the room holds.\n"
        "Each user's last song, position and queue are kept on disk (NAVIVIBE_SESSION_STATE_DIR)\n"
        "and come back paused, with no host, after a restart.\n"
        '"""\n',
    ),
    (
        "import hashlib\nimport logging\nimport os\nimport time\n",
        "import hashlib\nimport json\nimport logging\nimport os\nimport time\n",
    ),
    # 2 constants
    (
        "MAX_PROTO = 4\n",
        "MAX_PROTO = 5\n"
        "SLIM_PROTO = 5                       # session-resume-v1: gets the queue only when it changed\n"
        "HOST_SILENT_SECONDS = 27.0           # a playing host (it reports every 7 s) silent this long is gone\n"
        "REPORT_SECONDS = 8.0                 # a playing host reports at least this often (7 s, and some slack)\n"
        "POSITION_SAVE_SECONDS = 15.0         # how often a change of position alone is written to disk\n"
        "STATE_DIR = os.getenv(\"NAVIVIBE_SESSION_STATE_DIR\") or os.path.join(\n"
        "    os.path.dirname(os.path.dirname(os.path.abspath(__file__))), \"session_state\")\n",
    ),
    # 3 what a device and a room remember
    (
        "        self.last_seen = now\n        self.sockets: List[Any] = []\n",
        "        self.last_seen = now\n        self.sockets: List[Any] = []\n"
        "        self.queue_sent: Optional[tuple] = None       # session-resume-v1: (socket, queue revision it has)\n",
    ),
    (
        "        self.last_transfer_at: float = 0.0\n\n\ndef _clean_name(",
        "        self.last_transfer_at: float = 0.0\n"
        "        self.queue_rev: int = 0                       # session-resume-v1: bumped when the queue changes\n"
        "        self.queue_seen: List[Any] = self.state[\"queue\"]\n"
        "        self.saved_version: int = 0\n"
        "        self.saved_key: Optional[tuple] = None\n"
        "        self.saved_at: float = 0.0\n"
        "\n"
        "\n"
        "class SessionStore:                                   # session-resume-v1\n"
        "    \"\"\"Each user's last state as one small JSON file: song ids and titles, never a\n"
        "    credential. The file is named by a hash of the user name, 0600 in a 0700 folder.\n"
        "    A failure here is logged and never touches playback.\"\"\"\n"
        "\n"
        "    TEXT = (\"track_id\", \"track_title\", \"artist\", \"album\", \"cover_art_id\")\n"
        "\n"
        "    def __init__(self, folder: str):\n"
        "        self.folder = folder\n"
        "\n"
        "    def path(self, key: str) -> str:\n"
        "        return os.path.join(self.folder, hashlib.sha256(key.encode()).hexdigest()[:32] + \".json\")\n"
        "\n"
        "    def save(self, key: str, data: Dict[str, Any]) -> bool:\n"
        "        path = self.path(key)\n"
        "        tmp = f\"{path}.{os.getpid()}.tmp\"\n"
        "        try:\n"
        "            os.makedirs(self.folder, mode=0o700, exist_ok=True)\n"
        "            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)\n"
        "            with os.fdopen(fd, \"w\", encoding=\"utf-8\") as f:\n"
        "                json.dump(data, f, separators=(\",\", \":\"))\n"
        "                f.flush()\n"
        "                os.fsync(f.fileno())\n"
        "            os.replace(tmp, path)                     # whole or not at all\n"
        "            return True\n"
        "        except (OSError, TypeError, ValueError) as e:\n"
        "            logger.warning(\"session state not saved: %s\", type(e).__name__)\n"
        "            try:\n"
        "                os.unlink(tmp)\n"
        "            except OSError:\n"
        "                pass\n"
        "            return False\n"
        "\n"
        "    def load(self, key: str) -> Optional[Dict[str, Any]]:\n"
        "        \"\"\"The saved state as {epoch, version, state}, checked field by field, or None.\"\"\"\n"
        "        try:\n"
        "            with open(self.path(key), encoding=\"utf-8\") as f:\n"
        "                raw = json.load(f)\n"
        "            s = raw[\"state\"]\n"
        "\n"
        "            def number(v, kind):\n"
        "                return kind(v) if isinstance(v, (int, float)) and not isinstance(v, bool) and v >= 0 else kind(0)\n"
        "\n"
        "            state = _empty_state()\n"
        "            for k in self.TEXT:\n"
        "                state[k] = s.get(k) if isinstance(s.get(k), str) else None\n"
        "            if not isinstance(s[\"queue\"], list):\n"
        "                raise ValueError(\"queue\")\n"
        "            state[\"queue\"] = [t for t in s[\"queue\"] if isinstance(t, str)][:MAX_QUEUE]\n"
        "            state[\"queue_index\"] = number(s.get(\"queue_index\"), int)\n"
        "            state[\"position_ms\"] = number(s.get(\"position_ms\"), int)\n"
        "            state[\"duration_s\"] = number(s.get(\"duration_s\"), float)\n"
        "            state[\"updated_at\"] = number(s.get(\"updated_at\"), float) or None\n"
        "            return {\"epoch\": number(raw.get(\"epoch\"), int), \"version\": number(raw.get(\"version\"), int), \"state\": state}\n"
        "        except FileNotFoundError:\n"
        "            return None\n"
        "        except Exception as e:\n"
        "            logger.warning(\"saved session state ignored: %s\", type(e).__name__)\n"
        "            return None\n"
        "\n"
        "\n"
        "def _clean_name(",
    ),
    # 4 the hub reads and writes the store
    (
        "    def __init__(self, clock=time.time):\n"
        "        self._clock = clock\n"
        "        self.rooms: Dict[str, Room] = {}\n",
        "    def __init__(self, clock=time.time, store: Optional[SessionStore] = None):\n"
        "        self._clock = clock\n"
        "        self._store = store                           # session-resume-v1 (None: memory only)\n"
        "        self.rooms: Dict[str, Room] = {}\n",
    ),
    (
        "        return self.rooms.setdefault(self._key(username), Room(username))\n",
        "        key = self._key(username)\n"
        "        room = self.rooms.get(key)\n"
        "        if room is None:\n"
        "            room = self.rooms[key] = Room(username)\n"
        "            saved = self._store.load(key) if self._store else None     # session-resume-v1\n"
        "            if saved:\n"
        "                # Paused, no host. A new epoch: whoever was host before the restart is not any more.\n"
        "                room.state = saved[\"state\"]\n"
        "                room.epoch = saved[\"epoch\"] + 1\n"
        "                room.version = saved[\"version\"] + 1\n"
        "        return room\n"
        "\n"
        "    # ── session-resume-v1: the state on disk ─────────────────────────────\n"
        "\n"
        "    def _to_save(self, room: Room) -> Dict[str, Any]:\n"
        "        \"\"\"The room as it would be found after a restart: paused where the host was last heard.\"\"\"\n"
        "        s = room.state\n"
        "        keep = {k: s[k] for k in (*SessionStore.TEXT, \"duration_s\", \"queue\", \"queue_index\")}\n"
        "        until = self._heard_at(room)\n"
        "        keep[\"position_ms\"] = self._projected_position(room, until)\n"
        "        keep[\"updated_at\"] = until if s[\"is_playing\"] and s[\"updated_at\"] else s[\"updated_at\"]\n"
        "        return {\"v\": 1, \"epoch\": room.epoch, \"version\": room.version, \"state\": keep}\n"
        "\n"
        "    def _due(self, force: bool = False) -> List[tuple]:\n"
        "        \"\"\"Rooms to write now: at once (the next tick) when the song, queue, host or play\n"
        "        state changed, every POSITION_SAVE_SECONDS when only the position did.\"\"\"\n"
        "        if self._store is None:\n"
        "            return []\n"
        "        now, out = self._clock(), []\n"
        "        for key, room in self.rooms.items():\n"
        "            s = room.state\n"
        "            if room.version == room.saved_version or not (s[\"track_id\"] or s[\"queue\"]):\n"
        "                continue\n"
        "            what = (room.epoch, s[\"track_id\"], s[\"is_playing\"], s[\"queue_index\"], self._queue_rev(room))\n"
        "            if force or what != room.saved_key or now - room.saved_at >= POSITION_SAVE_SECONDS:\n"
        "                out.append((key, room, room.version, what, self._to_save(room)))\n"
        "        return out\n"
        "\n"
        "    def _saved(self, room: Room, version: int, what: tuple) -> None:\n"
        "        room.saved_version, room.saved_key, room.saved_at = version, what, self._clock()\n"
        "\n"
        "    async def persist(self) -> None:\n"
        "        for key, room, version, what, data in self._due():\n"
        "            if await asyncio.to_thread(self._store.save, key, data):\n"
        "                self._saved(room, version, what)\n"
        "\n"
        "    def persist_now(self) -> None:\n"
        "        \"\"\"Everything, before the service stops.\"\"\"\n"
        "        for key, room, version, what, data in self._due(force=True):\n"
        "            if self._store.save(key, data):\n"
        "                self._saved(room, version, what)\n"
        "\n"
        "    @staticmethod\n"
        "    def _queue_rev(room: Room) -> int:\n"
        "        q = room.state[\"queue\"]\n"
        "        if q is not room.queue_seen:\n"
        "            if q != room.queue_seen:\n"
        "                room.queue_rev += 1\n"
        "            room.queue_seen = q\n"
        "        return room.queue_rev\n",
    ),
    # 5 states: protocol 5 gets the queue once per revision
    (
        "    @staticmethod\n"
        "    async def _send(ws, message: Dict[str, Any]) -> bool:\n",
        "    async def _send_state(self, room: Room, dev: Device, ws, message: Optional[Dict[str, Any]] = None,\n"
        "                          rev: Optional[int] = None, full: bool = False) -> bool:   # session-resume-v1\n"
        "        if message is None:\n"
        "            message, rev = self._state_message(room), self._queue_rev(room)\n"
        "        if dev.proto >= SLIM_PROTO:\n"
        "            body = {**message[\"payload\"], \"queue_rev\": rev}\n"
        "            has = dev.queue_sent\n"
        "            if not full and has is not None and has[0] is ws and has[1] == rev:\n"
        "                del body[\"queue\"]\n"
        "            dev.queue_sent = (ws, rev)\n"
        "            slim = {\"type\": \"state\", \"payload\": body}\n"
        "            if \"caused_by\" in message:\n"
        "                slim[\"caused_by\"] = message[\"caused_by\"]\n"
        "            message = slim\n"
        "        return await self._send(ws, message)\n"
        "\n"
        "    @staticmethod\n"
        "    async def _send(ws, message: Dict[str, Any]) -> bool:\n",
    ),
    (
        "        await self._broadcast(room, self._state_message(room, caused_by), exclude=exclude, exclude_device=exclude_device)\n",
        "        message, rev = self._state_message(room, caused_by), self._queue_rev(room)     # session-resume-v1\n"
        "        for dev in list(room.devices.values()):\n"
        "            if dev.id == exclude_device:\n"
        "                continue\n"
        "            for ws in list(dev.sockets):\n"
        "                if ws is not exclude and not await self._send_state(room, dev, ws, message, rev):\n"
        "                    self._drop_socket(room, dev, ws)\n",
    ),
    # 6 where the music was: never past the last sign of life, never past the end of the song
    (
        "    def _projected_position(self, room: Room) -> int:\n"
        "        s = room.state\n"
        "        pos = int(s[\"position_ms\"] or 0)\n"
        "        if s[\"is_playing\"] and s[\"updated_at\"]:\n"
        "            pos += max(0, int((self._clock() - s[\"updated_at\"]) * 1000))\n"
        "        return pos\n",
        "    def _heard_at(self, room: Room) -> float:\n"
        "        \"\"\"Until when the host is known to have played: now while it is connected and\n"
        "        talking, else the last time it was heard from (session-resume-v1).\"\"\"\n"
        "        now = self._clock()\n"
        "        host = room.devices.get(room.state[\"active_device\"])\n"
        "        if host is None:\n"
        "            return room.state[\"updated_at\"] or now\n"
        "        return now if host.sockets and now - host.last_seen < HOST_SILENT_SECONDS else host.last_seen\n"
        "\n"
        "    def _projected_position(self, room: Room, until: Optional[float] = None) -> int:\n"
        "        s = room.state\n"
        "        pos = int(s[\"position_ms\"] or 0)\n"
        "        if s[\"is_playing\"] and s[\"updated_at\"]:\n"
        "            pos += max(0, int(((self._heard_at(room) if until is None else until) - s[\"updated_at\"]) * 1000))\n"
        "        length = s[\"duration_s\"]\n"
        "        if isinstance(length, (int, float)) and length > 0:\n"
        "            pos = min(pos, int(length * 1000))\n"
        "        return pos\n",
    ),
    (
        "        s = room.state\n"
        "        s[\"active_device\"] = None\n"
        "        s[\"active_device_name\"] = None\n"
        "        s[\"position_ms\"] = self._projected_position(room)\n"
        "        s[\"is_playing\"] = False\n"
        "        s[\"updated_at\"] = self._clock()\n",
        "        s = room.state\n"
        "        # session-resume-v1: read before the host is cleared. The stamp stays the moment it was\n"
        "        # last playing, so a device that played later on its own is recognised as newer.\n"
        "        until = self._heard_at(room)\n"
        "        s[\"position_ms\"] = self._projected_position(room, until)\n"
        "        if s[\"is_playing\"] or not s[\"updated_at\"]:\n"
        "            s[\"updated_at\"] = until\n"
        "        s[\"active_device\"] = None\n"
        "        s[\"active_device_name\"] = None\n"
        "        s[\"is_playing\"] = False\n"
        "        s[\"queue_locked\"] = None                      # nobody's Jam any more\n",
    ),
    # a socket that closes while its device was reporting on time: it was alive until now (a killed
    # app's socket closes at once; a dead network's only after a timeout, long after the last report)
    (
        "        if room.state[\"active_device\"] == device_id:\n"
        "            room.active_lost_at = self._clock()   # released by sweep() after the grace period\n",
        "        if self._clock() - dev.last_seen <= REPORT_SECONDS:\n"
        "            dev.last_seen = self._clock()         # session-resume-v1\n"
        "        if room.state[\"active_device\"] == device_id:\n"
        "            room.active_lost_at = self._clock()   # released by sweep() after the grace period\n",
    ),
    # 7 a new socket always gets the queue
    (
        "        await self._send(ws, self._state_message(room))\n"
        "        await self.broadcast_devices(room)\n"
        "        return dev\n",
        "        await self._send_state(room, dev, ws, full=True)\n"
        "        await self.broadcast_devices(room)\n"
        "        return dev\n",
    ),
    (
        "        elif kind == \"get_state\":\n"
        "            await self._send(ws, self._state_message(room))\n",
        "        elif kind == \"get_state\":\n"
        "            await self._send_state(room, dev, ws, full=True)\n",
    ),
    # 8 the watchdog: a silent playing host is gone; a room with a song is kept
    (
        "                gone = dev is None or not dev.sockets\n",
        "                gone = dev is None or not dev.sockets\n"
        "                if dev is not None and room.state[\"is_playing\"] and now - dev.last_seen >= HOST_SILENT_SECONDS:\n"
        "                    # session-resume-v1: it reports every 7 s while it plays. Its socket is closed\n"
        "                    # too, so a host that only lost its network notices and claims again.\n"
        "                    logger.info(\"Playing host of %s silent for %.0f s; releasing\", key, now - dev.last_seen)\n"
        "                    silent, dev.sockets = dev.sockets, []\n"
        "                    await self._release(room)\n"
        "                    for ws in silent:\n"
        "                        try:\n"
        "                            await asyncio.wait_for(ws.close(code=1001), 2)   # a dead peer never answers\n"
        "                        except Exception:\n"
        "                            pass\n"
        "                    continue\n",
    ),
    (
        "            if not room.devices and room.state[\"active_device\"] is None:\n"
        "                self.rooms.pop(key, None)\n",
        "            if not room.devices and room.state[\"active_device\"] is None and not room.state[\"track_id\"]:\n"
        "                self.rooms.pop(key, None)             # session-resume-v1: only one that holds no song\n",
    ),
    # 9 who may write the state, and when
    (
        "                await self._send(ws, self._state_message(room))\n"
        "                return\n"
        "            payload = data.get(\"payload\") if isinstance(data.get(\"payload\"), dict) else data\n"
        "            sent_epoch = payload.get(\"epoch\", data.get(\"epoch\"))\n"
        "            if isinstance(sent_epoch, int) and sent_epoch != room.epoch:\n"
        "                # A report from before the last handover: the sender no longer knows who the host is.\n"
        "                await self._send(ws, self._state_message(room))\n"
        "                return\n",
        "                await self._send_state(room, dev, ws)\n"
        "                return\n"
        "            payload = data.get(\"payload\") if isinstance(data.get(\"payload\"), dict) else data\n"
        "            sent_epoch = payload.get(\"epoch\", data.get(\"epoch\"))\n"
        "            if isinstance(sent_epoch, int) and sent_epoch != room.epoch:\n"
        "                # A report from before the last handover: the sender no longer knows who the host is.\n"
        "                await self._send_state(room, dev, ws)\n"
        "                return\n"
        "            # session-resume-v1\n"
        "            as_of = payload.get(\"as_of_ms\")\n"
        "            as_of = min(as_of / 1000, self._clock()) if isinstance(as_of, (int, float)) and not isinstance(as_of, bool) else None\n"
        "            if active is None and room.state[\"track_id\"] and (\n"
        "                    not payload.get(\"track_id\") or (as_of is not None and as_of <= (room.state[\"updated_at\"] or 0))):\n"
        "                # An idle device moving its own old song, or telling an older story than the room's.\n"
        "                await self._send_state(room, dev, ws)\n"
        "                return\n",
    ),
    (
        "                    room.state[k] = v\n"
        "            room.state[\"updated_at\"] = self._clock()\n",
        "                    room.state[k] = v\n"
        "            if active is None:\n"
        "                room.state[\"is_playing\"] = False      # nobody plays while nobody is the host\n"
        "            paused = not room.state[\"is_playing\"]\n"
        "            room.state[\"updated_at\"] = as_of if as_of is not None and paused else self._clock()\n",
    ),
    (
        "                                          \"reason\": reason})\n"
        "                await self._send(ws, self._state_message(room))\n",
        "                                          \"reason\": reason})\n"
        "                await self._send_state(room, dev, ws)\n",
    ),
    # 10 wiring
    (
        "\nhub = Hub()\n",
        "\nhub = Hub(store=SessionStore(STATE_DIR))\n",
    ),
    (
        "            await hub.sweep()\n        except asyncio.CancelledError:\n",
        "            await hub.sweep()\n            await hub.persist()                      # session-resume-v1\n        except asyncio.CancelledError:\n",
    ),
    (
        "        await task\n    except asyncio.CancelledError:\n        pass\n",
        "        await task\n    except asyncio.CancelledError:\n        pass\n    hub.persist_now()                                 # session-resume-v1\n",
    ),
    (
        "    room = hub.rooms.get(hub._key(username))\n"
        "    return JSONResponse(content=room.state if room else _empty_state())\n",
        "    return JSONResponse(content=hub.room(username).state)   # session-resume-v1: also what is only on disk\n",
    ),
]

# Two existing tests say in so many words what this package changes on purpose.
TEST_PATCHES = {
    "test_session_proto3.py": [(
        # was: the 20 s of reconnect grace counted as listened to, after the app was gone
        '        assert st["position_ms"] >= 20_000                                         # paused where the music actually was\n',
        '        assert st["position_ms"] == 3_000                                          # paused where the music actually was\n',
    )],
    "test_session_queue_v1.py": [(
        '.proto == session.MAX_PROTO == 4\n',
        '.proto == session.MAX_PROTO == 5\n',
    )],
}


def patch(path: str) -> int:
    patches = TEST_PATCHES.get(os.path.basename(path), PATCHES)
    with open(path, encoding="utf-8", newline="") as f:
        src = f.read()
    changed = 0
    for i, (old, new) in enumerate(patches, 1):
        if new in src:
            continue
        n = src.count(old)
        if n != 1:
            print(f"!! session-resume-v1 edit {i}: expected its anchor once in {path}, found {n}; nothing written")
            return 1
        src = src.replace(old, new)
        changed += 1
    if changed:
        compile(src, path, "exec")
        with open(path, "w", encoding="utf-8", newline="") as f:
            f.write(src)
    print(f"   {path}: {changed} edit(s) applied, {len(patches) - changed} already there")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__)
        sys.exit(2)
    sys.exit(patch(sys.argv[1]))
