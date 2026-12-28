"""youtube-song-v1: a link to one YouTube video finds that song.

Anchored patches to tgfetch/links.py, api.py, worker.py, search_owned.py and request_race.py, and to the one test that spells
out the old refusal; each anchor must be found exactly once, or nothing is written. Needs search-first-v1.
usage: python patch_tgfetch.py <tg-fetcher root>   exit 0 patched/already patched; exit 2 not the expected file.
"""
import sys
from pathlib import Path

LK = "tgfetch/links.py"
AP = "tgfetch/api.py"
WK = "tgfetch/worker.py"
SO = "tgfetch/search_owned.py"
RR = "tgfetch/request_race.py"
T_YT = "tests/test_sfv1_youtube.py"

P = [
    # ── links.py: one video is its own kind of link ──────────────────────────
    (LK, "    if youtube_list.is_youtube_host(host):\n        return \"youtube\", youtube_list.list_id(u)\n",
     "    if youtube_list.is_youtube_host(host):\n"
     "        from tgfetch import youtube_song        # youtube-song-v1: one video, not a list\n"
     "        vid = youtube_song.video_id(u)\n"
     "        if vid:\n            return youtube_song.SITE, vid\n"
     "        return \"youtube\", youtube_list.list_id(u)\n"),
    (LK, "    if site == \"youtube\":                       # server-fixes-v1 (stored only; never sent to the bot)\n",
     "    if site == \"youtube_video\":                 # youtube-song-v1 (stored only; never sent to the bot)\n"
     "        from tgfetch import youtube_song\n        return youtube_song.canonical(pid)\n"
     "    if site == \"youtube\":                       # server-fixes-v1 (stored only; never sent to the bot)\n"),

    # ── api.py: POST /searches {link} ────────────────────────────────────────
    (AP, "from tgfetch import human_check, request_race       # request-race-v1\n",
     "from tgfetch import human_check, request_race       # request-race-v1\n"
     "from tgfetch import youtube_song                    # youtube-song-v1\n"),
    (AP, "                url = links.canonical(*links.parse_link(body.link))\n",
     "                site, link_id = links.parse_link(body.link)\n"
     "                url = links.canonical(site, link_id)\n"),
    (AP, "            return {\"search_id\": db.create_search(conn, who, url, kind=\"link\")}\n",
     "            if site == youtube_song.SITE:       # youtube-song-v1: looked for on the bot, so it is a song search\n"
     "                sid = db.create_search(conn, who, url, kind=youtube_song.KIND)\n"
     "                search_owned.supersede_older(conn, who, sid)\n"
     "                return {\"search_id\": sid}\n"
     "            return {\"search_id\": db.create_search(conn, who, url, kind=\"link\")}\n"),

    # ── worker.py ────────────────────────────────────────────────────────────
    (WK, "            elif kind == \"link\":\n",
     "            elif kind == \"video\":               # youtube-song-v1\n"
     "                from tgfetch import youtube_song\n"
     "                await youtube_song.run(self, row)\n                return\n"
     "            elif kind == \"link\":\n"),

    # ── search_owned.py: a newer search replaces it, like any song search ────
    (SO, "USER_KINDS = (\"song\", \"album\", \"artist\", \"playlist\", \"label\")\n",
     "USER_KINDS = (\"song\", \"album\", \"artist\", \"playlist\", \"label\", \"video\")     # youtube-song-v1: video\n"),

    # ── request_race.py: a channel wins only with the confirmed song's length ─
    (RR, "from tgfetch import db\n", "from tgfetch import db, youtube_song      # youtube-song-v1\n"),
    (RR, "async def channel_pick(w, channel: str, title: str, artist: str):\n",
     "async def channel_pick(w, channel: str, title: str, artist: str, length: float | None = None):\n"),
    (RR, "        seen += await fb._search(channel, q)\n",
     "        seen += [m for m in await fb._search(channel, q) if youtube_song.same_length(m, length)]     # youtube-song-v1\n"),
    (RR, "channel_pick(w, c, cand[\"title\"], cand[\"artist\"]))\n",
     "channel_pick(w, c, cand[\"title\"], cand[\"artist\"],\n"
     "                                                                  *filter(None, [youtube_song.channel_length(cand)])))\n"),

    # ── the test that spells out the old refusal ─────────────────────────────
    (T_YT, "    (\"https://www.youtube.com/watch?v=dQw4w9WgXcQ\", \"isn't a playlist\"),\n",
     "    (\"https://www.youtube.com/watch\", \"isn't a playlist\"),          # youtube-song-v1: with v= it is a song now\n"),
]


def main(root: str) -> int:
    base = Path(root)
    if not (base / "tgfetch/search_first.py").exists():
        print("!! install search-first-v1 first")
        return 2
    texts: dict[str, str] = {}
    for rel, old, new in P:
        text = texts.get(rel)
        if text is None:
            text = (base / rel).read_text(encoding="utf-8")
        if new in text:
            texts[rel] = text
            continue
        if text.count(old) != 1:
            print(f"!! {rel}: expected anchor not found exactly once:\n{old[:160]!r}")
            return 2
        texts[rel] = text.replace(old, new)
    for rel, text in texts.items():
        with open(base / rel, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
    print("youtube-song-v1: " + ", ".join(sorted(Path(r).name for r in texts)) + " patched")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
