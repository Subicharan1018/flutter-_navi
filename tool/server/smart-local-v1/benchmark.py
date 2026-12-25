"""Offline only. Invoke against a *copy* of the unmodified Python sources."""
import argparse
import cProfile
from datetime import datetime
from pathlib import Path
import pstats
import statistics
import sys
import threading
import time
from types import SimpleNamespace
from unittest.mock import patch


def fixture(r, size, rounds):
    import lightgbm as lgb
    import numpy as np
    from navivibe.recsys.train import LGB_PARAMS

    rng = np.random.default_rng(89)
    # Bypass V3Engine.__init__: no catalog, logs, models or chart DB on disk.
    e = r.V3Engine.__new__(r.V3Engine)
    e._user_locks, e.users, e.live, e._meta = {}, {}, {}, threading.Lock()
    e.cat = r.Catalog.from_rows({
        str(i): dict(id=str(i), title=f"Track {i}", artist=f"Artist {i % 84}",
                     composer=f"Composer {i % 40}", film=f"Film {i // 8}",
                     language=("ta", "hi", "en")[i % 3], energy=rng.random(),
                     valence=rng.random(), bpm=int(rng.integers(60, 180)))
        for i in range(size)
    })
    e.A = r.CatalogArrays(e.cat)
    e.gs = r.GlobalState(e.A)
    e.resolver = r.TitleResolver(e.cat)

    def embedding(cols):
        x = rng.normal(size=(size, cols)).astype(np.float32)
        return x / np.linalg.norm(x, axis=1, keepdims=True)

    e.fb = r.FeatureBuilder(e.A, embedding(32), embedding(64), embedding(32))
    trend = rng.random(size)
    e.trending = SimpleNamespace(mix_pool=trend > 0.3, reason=lambda i: None,
                                 info=lambda i: {}, for_user=lambda *_: trend)
    us = e._user("fixture")
    now = datetime(2025, 7, 12, 16, tzinfo=r.IST)
    for j in range(3500):
        i = (j * 7) % size
        t = now.timestamp() - (3500 - j) * 200
        us.update(i, t, j % 24, j % 7, 1.0, False, (i - 7) % size,
                  (i - 14) % size, j % 12 == 0)
        e.gs.update(i, t, "fixture", False)
    # Train real LambdaRank trees on artificial feature vectors and labels.
    data = lgb.Dataset(rng.normal(size=(4096, len(r.FEATURES))),
                       label=rng.integers(0, 4, size=4096),
                       group=[32] * 128, feature_name=r.FEATURES)
    params = dict(LGB_PARAMS, num_threads=2, deterministic=True, force_col_wise=True)
    model = lgb.train(params, data, num_boost_round=rounds)
    e.ranker = r.Ranker(model, model)
    return e, now


def load_source(source):
    sys.path.insert(0, str(source.resolve()))
    from navivibe.recsys import recommender as r
    if not Path(r.__file__).resolve().is_relative_to(source.resolve()):
        raise RuntimeError("expected a source copy under the supplied directory")
    # Windows uses %#I instead of %-I. Keep the explanations in the timings.
    if sys.platform == "win32":
        class Clock(datetime):
            def strftime(self, fmt):
                return super().strftime(fmt.replace("%-I", "%#I"))
        r.datetime = Clock

    return r


def patched_method(r):
    from patch_smart_local import validated
    env = vars(r).copy()
    exec(compile(validated(Path(r.__file__).read_bytes()),
                 "patched_recommender.py", "exec"), env)
    return env["V3Engine"].recommend


def run(args):
    import numpy as np
    r = load_source(args.source)
    e, now = fixture(r, 4900, args.rounds)
    titles = [f"Track {i}" for i in np.random.default_rng(51).choice(4899, 150, replace=False)]
    original = r.V3Engine.recommend
    methods = [original]
    if not args.baseline:
        methods.append(patched_method(r))

    def call(fn, count, seed, session=None, **kwargs):
        if session is None:
            session = {"seed_title": "Track 4899"}
        return fn(e, "fixture", session, n=16, candidate_titles=set(titles[:count]),
                  now=now, rng=np.random.default_rng(seed), **kwargs)

    with patch.object(r.taste_exclusions, "blocked_ids", return_value=set()):
        for count in (16, 150):
            timings = [[] for _ in methods]
            for fn in methods:
                call(fn, count, 3)
            for seed in range(args.repeat):
                results = []
                for i in range(len(methods))[::1 if seed % 2 == 0 else -1]:
                    begin = time.perf_counter()
                    result = call(methods[i], count, seed)
                    timings[i].append((time.perf_counter() - begin) * 1000)
                    assert len(result["queue"]) == 16
                    results.append(result)
                assert results[0] == results[-1], (seed, count)
            print(count, "candidates, medians (ms)", [round(statistics.median(t), 2) for t in timings])
        if args.profile:
            for fn in methods:
                p = cProfile.Profile()
                p.runcall(call, fn, 150, 0)
                pstats.Stats(p).strip_dirs().sort_stats("cumulative").print_stats(13)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="directory containing navivibe/")
    parser.add_argument("--baseline", action="store_true")
    parser.add_argument("--repeat", type=int, default=7)
    parser.add_argument("--rounds", type=int, default=160)
    parser.add_argument("--profile", action="store_true")
    run(parser.parse_args())
