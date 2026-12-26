"""Only synthetic signals and throwaway library rows. Never imports the server."""
import io
import sqlite3
import wave
from contextlib import closing
from functools import wraps

import numpy as np
import pytest
from flask import Flask, request

from navivibe import build_identify_index as builder
from navivibe import local_identify as local
from navivibe import recognize as rc


def tune(seed):
    rng = np.random.default_rng(seed)
    t = np.arange(1600) / local.RATE
    return np.concatenate([
        np.sqrt(np.sin(np.pi * t / .2)) * sum(
            np.sin(2 * np.pi * t * f) for f in rng.uniform(200, 2000, 3)
        )
        for _ in range(100)
    ])


def wav(samples):
    buf = io.BytesIO()
    with wave.open(buf, "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(16000)
        f.writeframes(np.clip(np.repeat(samples, 2) * 4400, -32768, 32767).astype("<i2").tobytes())
    return buf.getvalue()


def clip(seed):
    rng = np.random.default_rng(120)
    part = tune(seed)[26537:26537 + 11 * local.RATE]
    return wav(.75 * part + .18 * np.roll(part, 373) + rng.normal(0, .32, len(part)))


LIB = [("one", "First", "Group", "Studio", "Group")]


@pytest.fixture(scope="module")
def index(tmp_path_factory):
    folder = tmp_path_factory.mktemp("library")
    for i in range(2):
        (folder / f"{i}.wav").write_bytes(wav(tune(i)))
    catalog = folder / "catalog.sqlite"
    with closing(sqlite3.connect(catalog)) as db:
        db.execute("CREATE TABLE media_file(id, path, title, artist, album, missing)")
        db.execute("INSERT INTO media_file VALUES ('one','0.wav','First','Group','Studio',0)")
        db.execute("INSERT INTO media_file VALUES ('gone','1.wav','Old','Group','Studio',1)")
        db.commit()
    csv = folder / "references.csv"
    csv.write_text("path,title,artist,album,isrc\n1.wav,Second,Group,Film,AA-ABC-24-00001\n")
    path = folder / "private" / "index.sqlite"
    assert builder.build(path, [builder.library(folder, catalog.as_uri() + "?mode=ro"),
                                builder.references(csv)]) == (2, 0)
    return path


@pytest.fixture
def client(index, monkeypatch):
    app = Flask(__name__)
    app.config["TESTING"] = True

    def login(fn):
        @wraps(fn)
        def guarded():
            if request.headers.get("X-Fixture") != "local":
                return "", 401
            return fn()
        return guarded

    monkeypatch.setattr(rc, "_library_rows", lambda: LIB)
    monkeypatch.setattr(rc, "acoustid_lookup", lambda *a: pytest.fail("external lookup"))
    monkeypatch.setattr(rc, "fingerprint", lambda *a: pytest.fail("old fingerprint"))
    monkeypatch.delenv("ACOUSTID_API_KEY", raising=False)
    monkeypatch.setenv("NAVIVIBE_IDENTIFY_INDEX", str(index))
    rc.register_recognize_routes(app, login)
    return app.test_client()


def post(client, data):
    return client.post("/recognize", data={"audio": (io.BytesIO(data), "capture.wav")},
                       headers={"X-Fixture": "local"})


def test_requires_auth(client):
    assert client.post("/recognize").status_code == 401


def test_no_key_noisy_fragment_at_arbitrary_offset(client):
    result = post(client, clip(0)).get_json()
    assert result["recognized"]
    assert result["library"][0]["song_id"] == "one"
    assert not result["auto_download_safe"]


def test_external_reference_matches_without_library_hit(client):
    result = post(client, clip(1)).get_json()
    assert result["recognized"] and result["library"] == []
    assert result["title"] == "Second" and result["isrc"] == "AAABC2400001"
    assert result["auto_download_safe"] and .9 <= result["score"] <= 1


def test_later_library_addition_prevents_download(client, monkeypatch):
    monkeypatch.setattr(rc, "_library_rows", lambda: [("new", "Second", "Group", "Film", "")])
    result = post(client, clip(1)).get_json()
    assert result["library"][0]["song_id"] == "new"
    assert not result["auto_download_safe"]


def test_unindexed_recording_is_no_match(client):
    assert post(client, clip(3)).get_json() == {"recognized": False, "reason": "no_match"}


def test_silence(client):
    assert not post(client, wav(np.zeros(40000))).get_json()["recognized"]


def test_ambiguous_recording_is_not_auto_selected(index):
    with closing(sqlite3.connect(":memory:")) as db:
        with closing(sqlite3.connect(index)) as source:
            source.backup(db)
        db.execute("INSERT INTO pairs SELECT sig,99,frame FROM pairs WHERE track=1")
        assert local.lookup(local.microphone(clip(0)), db) is None


@pytest.mark.parametrize("data", [b"junk", wav(np.zeros(8000)), b"#EXTM3U"],
                         ids=["junk", "too-short", "playlist"])
def test_reject_invalid_audio(client, data):
    assert post(client, data).status_code == 422


def test_missing_index_has_helpful_error(client, monkeypatch, tmp_path):
    monkeypatch.setenv("NAVIVIBE_IDENTIFY_INDEX", str(tmp_path / "absent"))
    response = post(client, clip(1))
    assert response.status_code == 503 and "index" in response.get_json()["error"]


def test_failed_build_preserves_working_index(tmp_path):
    previous = tmp_path / "index.sqlite"
    previous.write_bytes(b"previous")
    with pytest.raises(ValueError):
        builder.build(previous, [[]])
    assert previous.read_bytes() == b"previous"


def test_reference_path_cannot_escape_folder(tmp_path):
    outside = tmp_path / "outside"
    outside.touch()
    assert builder.source_path(tmp_path / "allowed", "../outside") is None


def test_repeated_landmark_is_stored_once_per_frame(tmp_path, monkeypatch):
    # Quantizing peak distances can map distinct neighbours to one tuple.
    pairs = [(100, frame) for frame in range(24)]
    monkeypatch.setattr(builder, "decode", lambda _: None)
    monkeypatch.setattr(builder, "landmarks", lambda _: iter(pairs + [pairs[3]]))
    target = tmp_path / "index.sqlite"
    sources = [[(tmp_path / "fake.wav", "a", "Tune", "Artist", "Album", "")]]
    assert builder.build(target, sources) == (1, 0)
    with closing(sqlite3.connect(target)) as db:
        assert db.execute("SELECT sig, frame FROM pairs ORDER BY frame").fetchall() == pairs
