"""reshuffle-v2: a reshuffle no longer learns from the songs you rejected.

Two faults, measured on one listener's reshuffles of 14 Dec:

1. /next merged the rejected queue (excluded_titles) into played_titles, and the
   engine counts every played title as listened to. So the next batch was built
   to go with the very songs that had just been thrown out. The merge also went
   through a set(), so the "last played" song was a random one.
2. Mid-session, the "next song" model ranked the listener's most-finished songs
   near the bottom (median 124 of 194). The session-opening model did not
   (median 17). A reshuffle now ranks every slot with the opening model.
   V3_RESHUFFLE_OPENER=0 turns that half off.

Normal playback is unchanged.

usage: python patch_reshuffle_v2.py <navivibe dir>
exit 0: patched or already patched; exit 2: not the expected files (nothing written).
"""
import os
import sys

MARK = "# reshuffle-v2"

RECOMMENDER = [
    (
        'PREDICT_THREADS   = int(os.getenv("V3_PREDICT_THREADS", "2"))',
        '# reshuffle-v2: a reshuffle ranks with the session-opening model; 0 turns it off.\n'
        'RESHUFFLE_OPENER = os.getenv("V3_RESHUFFLE_OPENER", "1") != "0"\n'
        'PREDICT_THREADS   = int(os.getenv("V3_PREDICT_THREADS", "2"))',
    ),
    (
        '        played = self._resolve_titles(session.get("played_titles"))\n'
        '        for i in played:\n',
        '        # reshuffle-v2: songs just reshuffled away were not listened to.\n'
        '        rejected = set(self._resolve_titles(session.get("excluded_titles")))\n'
        '        played = [i for i in self._resolve_titles(session.get("played_titles"))\n'
        '                  if i not in rejected]\n'
        '        for i in played:\n',
    ),
    (
        '                X = self.fb.build_session(X_static, us, sim)\n'
        '                empty = not sim.kept\n',
        '                view = sim      # reshuffle-v2: a reshuffle ranks as a session opening\n'
        '                if reshuffle and RESHUFFLE_OPENER:\n'
        '                    view = SessionCtx(kept=[], last_skipped=None, played=sim.played)\n'
        '                X = self.fb.build_session(X_static, us, view)\n'
        '                empty = not view.kept\n',
    ),
]

SERVER = [
    (
        '        played_titles = list(set(played_titles) | set(excluded_titles))\n',
        '        # reshuffle-v2: rejected first, so the last title is still the last one listened to.\n'
        '        played_titles = [t for t in excluded_titles if t not in played_titles] + played_titles\n',
    ),
]


def main(root: str) -> int:
    todo = []
    for name, edits in (("recsys/recommender.py", RECOMMENDER), ("server.py", SERVER)):
        path = os.path.join(root, name)
        with open(path, encoding="utf-8", newline="") as f:
            text = f.read()
        if MARK in text:
            print(f"   {path}: already")
            continue
        for old, new in edits:
            if text.count(old) != 1:
                print(f"!! {path}: not the file this patch expects; nothing changed.")
                return 2
            text = text.replace(old, new)
        todo.append((path, text))
    for path, text in todo:       # write only when every file matched
        with open(path, "w", encoding="utf-8", newline="") as f:
            f.write(text)
        print(f"   {path}: patched")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
