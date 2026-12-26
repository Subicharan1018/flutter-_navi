"""Build a private, replace-on-success index. Run offline as the service account."""
import argparse
from contextlib import closing
import csv
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import tempfile

import numpy as np

from navivibe.local_identify import RATE, index_path, landmarks


def source_path(root, relative):
    path = (root / relative).resolve()
    if not path.is_relative_to(root) or not path.is_file():
        return None
    return path


def library(root, uri):
    root = root.resolve()
    if not uri.startswith("file:") or "mode=ro" not in uri:
        raise ValueError("Use a read-only library URI.")
    with closing(sqlite3.connect(uri, uri=True)) as db:
        rows = db.execute("SELECT id,path,title,artist,album FROM media_file WHERE missing=0")
        for song_id, relative, title, artist, album in rows.fetchall():
            yield source_path(root, relative), song_id, title, artist, album or "", ""


def references(csv_file):
    root = csv_file.resolve().parent
    with csv_file.open(encoding="utf-8-sig", newline="") as f:
        for row in csv.DictReader(f):
            isrc = re.sub("[- ]", "", row.get("isrc", "")).upper()
            if not re.fullmatch("[A-Z]{2}[A-Z0-9]{3}[0-9]{7}", isrc):
                isrc = ""
            yield source_path(root, row["path"]), "", row["title"], row["artist"], row["album"], isrc


def decode(path):
    # Trusted local references only. Keep at most 10 minutes per file.
    out = subprocess.run(
        ["ffmpeg", "-nostdin", "-v", "error", "-protocol_whitelist", "file",
         "-i", str(path), "-vn", "-t", "600", "-ac", "1", "-ar", str(RATE),
         "-f", "s16le", "pipe:1"],
        capture_output=True, timeout=90, check=True)
    return np.frombuffer(out.stdout, "<i2").astype(np.float32)


def build(target, sources):
    target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=target.parent, delete=False) as tmp:
        scratch = Path(tmp.name)
    try:
        with closing(sqlite3.connect(scratch)) as db:
            db.executescript("""
                CREATE TABLE tracks(id INTEGER PRIMARY KEY, song_id TEXT, title TEXT,
                                    artist TEXT, album TEXT, isrc TEXT);
                CREATE TABLE pairs(sig INTEGER, track INTEGER, frame INTEGER,
                                   PRIMARY KEY(sig,track,frame)) WITHOUT ROWID;
            """)
            seen = set()
            count = skipped = 0
            for source in sources:
                added = 0
                for path, song_id, title, artist, album, isrc in source:
                    if not path or not title or not artist:
                        skipped += 1
                        continue
                    if path in seen:
                        continue
                    try:
                        # Quantized neighbours can coincide. Insert each peak
                        # once, in index order, before checking the minimum.
                        pairs = sorted(set(landmarks(decode(path))))
                    except (subprocess.SubprocessError, OSError):
                        skipped += 1
                        continue
                    if len(pairs) < 20:
                        skipped += 1
                        continue
                    count += 1
                    added += 1
                    seen.add(path)
                    db.execute("INSERT INTO tracks VALUES(?,?,?,?,?,?)",
                               (count, song_id, title.strip(), artist.strip(), album.strip(), isrc))
                    db.executemany("INSERT INTO pairs VALUES(?,?,?)",
                                   ((key, count, frame) for key, frame in pairs))
                    if count % 100 == 0:
                        db.commit()
                        print(f"Indexed {count} tracks", flush=True)
                if not added:
                    raise ValueError("No new usable audio in a requested source. Check roots and ffmpeg.")
            db.commit()
        os.replace(scratch, target)
        return count, skipped
    finally:
        scratch.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--library-root", type=Path)
    parser.add_argument("--references", type=Path)
    args = parser.parse_args()
    sources = []
    if args.library_root:
        from navivibe.recognize import NAVIDROME_DB_URI
        sources.append(library(args.library_root, NAVIDROME_DB_URI))
    if args.references:
        sources.append(references(args.references))
    if not sources:
        parser.error("Provide --library-root, --references, or both")
    count, skipped = build(index_path(), sources)
    print(f"Indexed {count} tracks. Skipped {skipped} unreadable or incomplete tracks.")


if __name__ == "__main__":
    main()
