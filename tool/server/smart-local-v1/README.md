# Smart Local v1

This package changes only `navivibe/recsys/recommender.py`. It keeps the
`/next` request and response unchanged, including compatibility with old
clients. No retraining, package installation or data migration is needed.
The patch requires the profiled source revision (SHA-256
`d5bb55659d429f838a5b1d9edaf4bc18055953db78212bbdb750d64e62ceb77c`).

## Deploy

From the repository root, make a bundle to transfer to the service owner.

```sh
tar -czf smart-local-v1.tar.gz -C tool/server smart-local-v1
```

On the target, extract in a scratch directory. Run the following commands as
the owner of the service source. The default root is `/opt/shuffle-server`.
Override `SHUF` for another source tree and `PYTHON` for another interpreter.

```sh
tar -xzf smart-local-v1.tar.gz
cd smart-local-v1
bash install.sh --check
bash install.sh --backup
bash install.sh --install
```

Check and install each validate the source, compile the transformation and
run the package tests against a temporary copy of selected Python files.
The tests use generated data and two in-memory versions of the scoring loop.
Install creates or verifies `recommender.py.pre-smart-local-v1` beside the
original, then atomically replaces the file. Repeating install preserves the
backup. The script does not restart the service. With service management
permissions, activate the update and verify the unit.

```sh
systemctl restart navivibe.service
systemctl is-active navivibe.service
```

To roll back, use the original package directory. Rollback refuses to overwrite
a later source edit and leaves the verified backup in place.

```sh
bash install.sh --rollback
systemctl restart navivibe.service
systemctl is-active navivibe.service
```

## What changes

Profiling the unmodified loop first showed 420 ms in 16 ranker calls out
of 498 ms overall on a synthetic 150-candidate request. Session features
took 25 ms. The patch leaves feature construction intact and narrows
LightGBM prediction to the rows still eligible at each pick. The eligible
set already includes any learned followers added in the route and excludes
blocked, played and previously selected songs. For a seeded batch of 16
from 150 eligible songs this scores 2,280 rows instead of 78,400.

The chart spread reads the allowed rows. The sampler and the percentile
calculation read a subset of those rows. Restoring the original indices
preserves tie order, feature attribution, sampling and the score percentiles.
In a cold session, the opening ranker blends two catalog-wide standardized
signals. Scoring only candidates there would change the picks. The patch
preserves that opening pass and reuses it within a reshuffle where all
slots have identical opening features. Each slot still applies its own
chart boost, eligibility and random draw.

## Reproduce offline

Use an unmodified Python source copy with `navivibe/` beneath its root, in
an environment with the service dependencies. The benchmark uses artificial
tracks, embeddings, listening events and a generated LightGBM LambdaRank
model. It never constructs the live engine or calls an endpoint.

```sh
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=2
export SMART_LOCAL_SOURCE=/path/to/source-copy
python -B benchmark.py "$SMART_LOCAL_SOURCE" --baseline --profile --repeat 3
python -B benchmark.py "$SMART_LOCAL_SOURCE" --profile --repeat 7
python -B -m pytest -p no:cacheprovider -q test_smart_local.py
```

Windows, Python 3.10, NumPy 2.2.6, LightGBM 4.7.0. Medians for
`V3Engine.recommend` with 4,900 tracks, 160 trees, 16 picks, one warm-up
per method and seven paired seeds in alternating order.

| Candidate titles | Before | After |
| ---: | ---: | ---: |
| 16 | 844.03 ms | 101.71 ms |
| 150 | 830.93 ms | 136.96 ms |

Every paired response compared equal, including IDs, order, explanations
and scores. Timings vary with local CPU contention. These figures exclude
HTTP, real data, real model artifacts and other server work. Production
latency is not verified.
