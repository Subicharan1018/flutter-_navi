"""Local, offset-invariant music recognition. No network and no stored microphone audio."""
from __future__ import annotations

import io
import os
import sqlite3
import wave
from collections import Counter
from contextlib import closing
from pathlib import Path

import numpy as np
from scipy.ndimage import maximum_filter
from scipy.signal import resample_poly

RATE = 8000
HOP = 128
WINDOW = np.hanning(512).astype(np.float32)
DEFAULT_INDEX = Path(__file__).resolve().parents[1] / "identify" / "landmarks.sqlite"


def index_path():
    return Path(os.getenv("NAVIVIBE_IDENTIFY_INDEX") or DEFAULT_INDEX)


def microphone(data):
    """NaviVibe records mono PCM16. Reject playlists and remote media references."""
    try:
        with wave.open(io.BytesIO(data)) as audio:
            channels, rate = audio.getnchannels(), audio.getframerate()
            if channels not in (1, 2) or not 8000 <= rate <= 48000 or audio.getsampwidth() != 2:
                raise ValueError("Expected PCM16 audio.")
            raw = audio.readframes(15 * rate)
        samples = np.frombuffer(raw, "<i2").reshape(-1, channels).mean(axis=1)
        if len(samples) < 4 * rate:
            raise ValueError("Record at least four seconds of music.")
        return resample_poly(samples.astype(np.float32), RATE, rate)
    except (wave.Error, EOFError, ValueError) as exc:
        raise ValueError("Record at least four seconds of WAV audio.") from exc


def landmarks(samples):
    """Describe peak pairs by frequency bins and distance in time, independent of volume."""
    if len(samples) < len(WINDOW):
        return
    frames = np.lib.stride_tricks.sliding_window_view(samples, len(WINDOW))[::HOP]
    # Compute bounded blocks so a long reference track doesn't fill RAM.
    peaks = []
    for start in range(0, len(frames), 1024):
        base = max(0, start - 10)
        block = frames[base:start + 1034] * WINDOW
        power = np.abs(np.fft.rfft(block, axis=1))[:, 12:224]
        highest = maximum_filter(power, size=(19, 11))
        mask = (highest == power) & (power > power.mean(axis=1, keepdims=True) * 4)
        lo = start - base
        for offset in range(lo, min(lo + 1024, len(mask)), 6):
            end = min(offset + 6, lo + 1024)
            t, f = np.nonzero(mask[offset:end])
            if len(t):
                i = np.argmax(power[offset + t, f])
                peaks.append((int(base + offset + t[i]), int(f[i])))
    for i, (t, freq) in enumerate(peaks):
        for later, other in peaks[i + 1:i + 6]:
            delta = later - t
            if 3 <= delta <= 96:
                yield (freq << 16) | (other << 8) | (delta // 2), t


def lookup(samples, db):
    """Each distinct query time gets one vote per track and aligned offset."""
    query = {}
    # Two window alignments recover peaks that straddle a hop boundary.
    for start in (0, HOP // 2):
        for signature, frame in landmarks(samples[start:]):
            query.setdefault(signature, set()).add(frame)
    if not query:
        return None
    votes = {}
    for signature, times in query.items():
        # Skip common landmarks and repeated tones to bound lookup work.
        if len(times) > 5:
            continue
        rows = db.execute("SELECT track, frame FROM pairs WHERE sig=? LIMIT 101", (signature,)).fetchall()
        if len(rows) > 100:
            continue
        for track, frame in rows:
            for t in times:
                offset = frame - t
                # Overlapping bins allow +/- one frame without double-counting a time.
                for bucket in (offset - 1, offset, offset + 1):
                    slot = (track, bucket)
                    votes[slot] = votes.get(slot, 0) | (1 << t)
    best = Counter()
    for (track, _), bits in votes.items():
        count = bits.bit_count()
        if count >= 7 and bits.bit_length() - (bits & -bits).bit_length() >= RATE * 2 // HOP:
            best[track] = max(best[track], count)
    if not best:
        return None
    winner, count = best.most_common(1)[0]
    runner = best.most_common(2)[1][1] if len(best) > 1 else 0
    if count < 1.5 * runner:
        return None
    # Strength indicator, not a calibrated probability.
    return winner, round(min(1.0, count / 18, (count - runner) / 12), 3)


def recognize(data, index, library_rows):
    with closing(sqlite3.connect(index.resolve().as_uri() + "?mode=ro", uri=True)) as db:
        result = lookup(microphone(data), db)
        if result is None:
            return {"recognized": False, "reason": "no_match"}
        track, score = result
        song_id, title, artist, album, isrc = db.execute(
            "SELECT song_id,title,artist,album,isrc FROM tracks WHERE id=?", (track,)
        ).fetchone()
    # Reference-only tracks can enter the library after the last index build.
    def key(s):
        return (s or "").strip().casefold()

    rows = library_rows()
    hits = [row for row in rows if song_id and row[0] == song_id]
    if not hits:
        hits = [row for row in rows if key(row[1]) == key(title) and
                key(row[2]) == key(artist) and key(row[3]) == key(album)]
    return {
        "recognized": True, "title": title, "artist": artist, "album": album,
        "isrc": isrc, "score": score, "provider": "local_landmarks",
        "auto_download_safe": bool(not hits and score >= 0.9 and artist and title and album),
        "library": [{"song_id": row[0], "title": row[1], "artist": row[2], "album": row[3]}
                    for row in hits[:3]],
    }
