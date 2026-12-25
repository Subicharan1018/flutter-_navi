"""Patch only the profiled recommender revision. No imports from the service."""
import argparse
import hashlib
import os
from pathlib import Path
import stat
import tempfile

BASE = "d5bb55659d429f838a5b1d9edaf4bc18055953db78212bbdb750d64e62ceb77c"
BEFORE = """            X_static = self.fb.build_static(us, self.gs, t, hour, wd)
            for slot in range(n):"""
AFTER = """            X_static = self.fb.build_static(us, self.gs, t, hour, wd)
            opener = None  # smart-local-v1: cache only within this request
            for slot in range(n):"""
PREDICT = """                X = self.fb.build_session(X_static, us, view)
                empty = not view.kept
                scores = self.ranker.predict(X, empty, num_threads=PREDICT_THREADS)"""
SUBSET = """                empty = not view.kept
                if empty and opener is not None:
                    X, scores = opener
                else:
                    X = self.fb.build_session(X_static, us, view)
                    if empty or candidate_titles is None:
                        # The opening blend z-scores both inputs across the catalog.
                        # A reshuffle repeats the same empty view with no skipped song.
                        scores = self.ranker.predict(X, empty, num_threads=PREDICT_THREADS)
                        if empty and reshuffle and RESHUFFLE_OPENER:
                            opener = X, scores
                    else:
                        # Next-model predictions are row independent. Keep catalog
                        # indices for chart spread, sampling, SHAP and percentiles.
                        values = self.ranker.predict(X[allowed], False, num_threads=PREDICT_THREADS)
                        scores = np.zeros(len(allowed), dtype=values.dtype)
                        scores[allowed] = values"""


def transform(source):
    if source.count(BEFORE) != 1 or source.count(PREDICT) != 1:
        raise ValueError("Unexpected recommendation loop")
    updated = source.replace(BEFORE, AFTER).replace(PREDICT, SUBSET)
    compile(updated, "recommender.py", "exec")
    return updated


def validated(data):
    if hashlib.sha256(data).hexdigest() != BASE:
        raise ValueError("Unexpected recommender revision. No changes made.")
    return transform(data.decode("utf-8")).encode("utf-8")


def replace_file(target, data):
    meta = target.stat()
    with tempfile.NamedTemporaryFile(dir=target.parent, delete=False) as handle:
        tmp = Path(handle.name)
        try:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
            handle.close()
            if hasattr(os, "chown"):
                os.chown(tmp, meta.st_uid, meta.st_gid)
            tmp.chmod(stat.S_IMODE(meta.st_mode))
            os.replace(tmp, target)
        finally:
            handle.close()
            tmp.unlink(missing_ok=True)


def apply(root, action):
    target = root / "navivibe/recsys/recommender.py"
    backup = target.with_suffix(".py.pre-smart-local-v1")
    if target.is_symlink() or backup.is_symlink():
        raise ValueError("Refusing symlinked source or backup")
    current = target.read_bytes()
    original = backup.read_bytes() if backup.exists() else current
    updated = validated(original)
    if current not in (original, updated):
        raise ValueError("Source has changed. Refusing to overwrite it.")
    if action == "rollback":
        if current == original:
            return "Already at baseline"
        replace_file(target, original)
        return "Restored original. Restart navivibe.service to activate."
    if current == updated:
        return "Already installed"
    if action == "check":
        return "Compatible. No files changed."
    if not backup.exists():
        with backup.open("xb") as f:
            f.write(original)
            f.flush()
            os.fsync(f.fileno())
    if backup.read_bytes() != original:
        raise ValueError("Backup verification failed")
    if action == "backup":
        return f"Backup verified: {backup}"
    if action != "install" or target.read_bytes() != original:
        raise ValueError("Install aborted")
    replace_file(target, updated)
    return f"Installed. Backup: {backup}. Restart navivibe.service to activate."


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("check", "backup", "install", "rollback"))
    parser.add_argument("--root", type=Path, default=Path("/opt/shuffle-server"))
    args = parser.parse_args()
    try:
        print(apply(args.root, args.action))
    except (OSError, ValueError, SyntaxError) as error:
        parser.error(str(error))
