# youtube-song-v1

A link to one YouTube video finds that song in the usual lossless sources and shows the match. Nothing downloads until the user picks it.

**Nothing is downloaded from YouTube.** `ytmusicapi` (already installed for playlist links) is asked for the video's title, channel or artist, and length. The song is then searched by name, and a picked match goes through the normal download with its usual quality checks.

## Links

| Link | Result |
|---|---|
| `youtube.com/watch?v=…` (also `www.`, `m.`, `music.`), `youtu.be/…`, `youtube.com/shorts/…` | one song |
| Any of these with a playlist (`list=…`) | the playlist, as before. A mix (`list=RD…`) is still refused as a mix |
| Tracking and time parameters | ignored |

## The match

- The title is cleaned with the rules playlist links use, and hashtags are dropped. The video's own title is always sent along, so the app can show both.
- At most three questions go to the music bot. They count as a person's search, so they go ahead of background work (`search-first-v1`).
- The bot's list has no lengths. They come from Deezer's public track pages, at most six per answer.
- A result by a singer or film the video names must be the same title at a fitting length. A singer the video does not name is accepted only within 5 seconds of the video's length.
- A short, or a video under a minute, is a clip: its length is ignored, and the singer or film must be named.

| Search status | Meaning |
|---|---|
| `in_library` | the library has this recording |
| `done` | up to three matches, best first |
| `no_results` | the bot answered, and nothing it has is this recording |
| `failed` | a plain sentence: the video can't be read, it names no song, or the bot isn't answering |

When a public channel also has the song, its file is used only if its length fits the confirmed song.

The shuffle server needs no change: it already passes a pasted link and the search's answer through as they are. An app talking to a server without this package says that the server can't look up single videos yet.

## Install

Needs `search-first-v1` first; the installer stops without it. Only `tg-fetcher` restarts, so one restart after both packages is enough.

```bash
bash install.sh --check
bash install.sh
sudo systemctl restart tg-fetcher
```

The installer tests a scratch copy, backs up, patches, tests the live tree and puts everything back if a test fails. Running it again changes nothing. No new setting and no new Python package.

Rollback: `bash /opt/tg-fetcher/backups/youtube-song-v1-<stamp>/rollback.sh`, then restart `tg-fetcher`. To remove both packages, roll this one back first: both change `worker.py`.
