"""Run in isolation. Only explicit Python dependencies are staged for imports."""
import os
from pathlib import Path
import shutil
from unittest.mock import patch

import pytest

import benchmark
from patch_smart_local import apply, validated


@pytest.fixture(scope="module")
def source(tmp_path_factory):
    root = os.environ.get("SMART_LOCAL_SOURCE")
    if not root:
        pytest.skip("set SMART_LOCAL_SOURCE to the unmodified code copy")
    src = Path(root) / "navivibe"
    dest = tmp_path_factory.mktemp("engine") / "navivibe"
    for name in ("feedback", "taste_exclusions", "catalog/store", "catalog/enrich",
                 "recsys/data", "recsys/embeddings", "recsys/features", "recsys/recommender",
                 "recsys/state", "recsys/train", "recsys/trending"):
        relative = Path(name + ".py")
        target = dest / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        original = src / relative
        if name == "recsys/recommender":
            backup = original.with_suffix(".py.pre-smart-local-v1")
            if backup.exists():
                original = backup
            validated(original.read_bytes())
        shutil.copyfile(original, target)
    return dest.parent


@pytest.fixture(scope="module")
def engine(source):
    r = benchmark.load_source(source)
    # The synthetic listens walk every seventh ID. Keep unplayed songs for exploration.
    e, now = benchmark.fixture(r, size=511, rounds=24)
    return r, e, now, benchmark.patched_method(r)


@pytest.mark.parametrize("count", [0, 1, 16, 150, None])
@pytest.mark.parametrize("mode", ["seeded", "reshuffle", "empty", "trending", "frustration"])
def test_parity(engine, mode, count):
    r, e, now, new = engine
    session = {} if mode == "empty" else {
        "played_titles": ["Track 1"], "seed_title": "Track 2",
        "excluded_titles": ["Track 3"],
    }
    candidates = None if count is None else {f"Track {i}" for i in range(count)}

    def call(method, seed):
        return method(e, "fixture", session, n=16, candidate_titles=candidates, now=now,
                      rng=r.np.random.default_rng(seed), reshuffle=mode == "reshuffle",
                      frustration=mode == "frustration", trending_mix=mode == "trending")

    with patch.object(r.taste_exclusions, "blocked_ids", return_value={"5"}):
        for seed in [0, 71, 210]:
            before = call(r.V3Engine.recommend, seed)
            with patch.object(e.ranker, "predict", wraps=e.ranker.predict) as predict:
                after = call(new, seed)
            assert before == after
            ids = [row["navidrome_id"] for row in after["queue"]]
            assert len(ids) == len(set(ids))
            assert "5" not in ids
            if mode == "seeded" and count is not None:
                # The excluded, played, blocked and previously picked rows cost nothing.
                remaining = count - sum(i < count for i in (1, 2, 3, 5))
                rows = [len(c.args[0]) for c in predict.call_args_list]
                assert rows == [remaining - i for i in range(min(remaining, 16))]
            if mode == "reshuffle" and r.RESHUFFLE_OPENER:
                assert predict.call_count == int(bool(ids))


@pytest.mark.parametrize("seeded", [False, True])
@pytest.mark.parametrize("slots", [1, 200])
def test_injected_followers_and_exhaustion(engine, seeded, slots):
    r, e, now, new = engine
    # A caller can add five learned followers before passing the titles on.
    candidates = {f"Track {i}" for i in range(150)}
    candidates.update(f"Track {i}" for i in range(490, 495))
    session = {"seed_title": "Track 0"} if seeded else {}
    with patch.object(r.taste_exclusions, "blocked_ids", return_value={"491"}):
        def call(fn):
            return fn(e, "fixture", session, n=slots, candidate_titles=candidates,
                      now=now, rng=r.np.random.default_rng(91), trend_weight=0)

        result = call(new)
        assert result == call(r.V3Engine.recommend)
        if slots == 200:
            allowed = candidates - {"Track 491"}
            if seeded:
                allowed.remove("Track 0")
            assert {entry["title"] for entry in result["queue"]} == allowed


def test_install_cycle(source, tmp_path):
    name = "navivibe/recsys/recommender.py"
    target = tmp_path / name
    target.parent.mkdir(parents=True)
    shutil.copyfile(source / name, target)
    backup = target.with_suffix(".py.pre-smart-local-v1")
    original = target.read_bytes()
    apply(tmp_path, "check")
    assert target.read_bytes() == original and not backup.exists()
    apply(tmp_path, "install")
    apply(tmp_path, "install")
    assert target.read_bytes() == validated(original)
    assert backup.read_bytes() == original
    apply(tmp_path, "rollback")
    assert target.read_bytes() == original
    apply(tmp_path, "backup")
    apply(tmp_path, "install")
    target.write_bytes(b"# edited since install")
    with pytest.raises(ValueError):
        apply(tmp_path, "rollback")
    assert target.read_bytes() == b"# edited since install"


def test_refuse_unknown_revision(tmp_path):
    target = tmp_path / "navivibe/recsys/recommender.py"
    target.parent.mkdir(parents=True)
    target.write_bytes(b"# different revision")
    with pytest.raises(ValueError):
        apply(tmp_path, "install")
    assert list(target.parent.iterdir()) == [target]
    assert target.read_bytes() == b"# different revision"
