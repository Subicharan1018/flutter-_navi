"""Stage and test exact source edits, then back up and atomically replace each file."""
import argparse
from datetime import datetime, timezone
from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
FILES = ("local_identify.py", "build_identify_index.py", "recognize.py")
TAG = "identify-local-v1"
OLD = '''        key = os.getenv("ACOUSTID_API_KEY", "")
        if not key:
            return jsonify(NOT_CONFIGURED), 503'''
NEW = '''        # identify-local-v1: no external lookup, including on a local miss.
        from navivibe import local_identify
        index = local_identify.index_path()
        if not index.is_file():
            return jsonify({"error": "Song recognition needs a local reference index."}), 503'''
OLD_BODY = '''        with tempfile.NamedTemporaryFile(suffix=".audio", delete=False) as tmp:
            tmp.write(data)
        try:
            return jsonify(recognize_file(tmp.name, key)), 200
        except RecognizeError as e:
            return jsonify({"error": e.message}), e.status
        except sqlite3.Error:
            log.exception("library lookup failed")
            return jsonify({"error": "The library lookup failed."}), 502
        finally:
            try:
                os.unlink(tmp.name)
            except OSError:
                pass'''
NEW_BODY = '''        try:
            return jsonify(local_identify.recognize(data, index, _library_rows)), 200
        except ValueError:
            return jsonify({"error": "Record at least four seconds of WAV audio."}), 422
        except (sqlite3.Error, OSError):
            return jsonify({"error": "The recognition index or library is unavailable."}), 503'''


def patch(text):
    if NEW in text and NEW_BODY in text:
        return text
    if text.count(OLD) != 1 or text.count(OLD_BODY) != 1:
        raise ValueError("Unexpected recognition handler; review changes before applying.")
    return text.replace(OLD, NEW).replace(OLD_BODY, NEW_BODY)


def replace(src, dest):
    fd, tmp = tempfile.mkstemp(dir=dest.parent)
    os.close(fd)
    try:
        shutil.copy2(src, tmp)
        os.replace(tmp, dest)
    finally:
        Path(tmp).unlink(missing_ok=True)


def backup(live, folder):
    folder.mkdir(mode=0o700, parents=True)
    for name in FILES:
        if (live / name).exists():
            shutil.copy2(live / name, folder / name)
        else:
            (folder / (name + ".new")).touch()


def restore(live, folder):
    if not (folder / "recognize.py").is_file() or not all(
        (folder / name).is_file() or (folder / (name + ".new")).is_file() for name in FILES
    ):
        raise ValueError("Incomplete backup.")
    for name in reversed(FILES):
        if (folder / name).is_file():
            replace(folder / name, live / name)
        else:
            (live / name).unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, required=True)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--rollback", type=Path)
    args = parser.parse_args()
    root = args.root.resolve()
    live = root / "navivibe"
    if not (live / "recognize.py").is_file():
        parser.error("No recognize.py in that installation.")
    if args.rollback:
        folder = args.rollback.resolve()
        if folder.parent != root / "backups" or not folder.name.startswith(TAG + "-"):
            parser.error("Expected the backup path printed by this installer.")
        restore(live, folder)
        print("Source restored. Restart the service when ready.")
        return
    if not shutil.which("ffmpeg"):
        parser.error("ffmpeg is required for indexing.")
    with tempfile.TemporaryDirectory() as temp:
        scratch = Path(temp)
        stage = scratch / "navivibe"
        stage.mkdir()
        (stage / "__init__.py").touch()
        shutil.copy2(HERE / "local_identify.py", stage / "local_identify.py")
        shutil.copy2(HERE / "build_index.py", stage / "build_identify_index.py")
        text = (live / "recognize.py").read_text(encoding="utf-8")
        if NEW not in text and any((live / name).exists() for name in FILES[:2]):
            parser.error("Existing unrelated modules would be overwritten.")
        (stage / "recognize.py").write_text(patch(text), encoding="utf-8")
        shutil.copy2(HERE / "test_identify.py", scratch / "test_identify.py")
        subprocess.run([sys.executable, "-B", "-m", "pytest", "-q", "-p", "no:cacheprovider",
                        "test_identify.py"], cwd=scratch, check=True,
                       env={**os.environ, "PYTHONPATH": str(scratch), "PYTEST_DISABLE_PLUGIN_AUTOLOAD": "1"})
        if args.check:
            print("Offline check passed. No files installed.")
            return
        if all((live / name).is_file() and (live / name).read_bytes() == (stage / name).read_bytes()
               for name in FILES):
            print("Already installed.")
            return
        folder = root / "backups" / (TAG + "-" + datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ"))
        backup(live, folder)
        try:
            for name in FILES:
                replace(stage / name, live / name)
        except BaseException:
            restore(live, folder)
            raise
        print("Installed. Build the private index before restarting.")
        print(f"Rollback: bash install.sh --rollback {folder}")


if __name__ == "__main__":
    main()
