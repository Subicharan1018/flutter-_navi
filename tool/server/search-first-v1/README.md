# search-first-v1

A person's song search is always really asked, and before anything the server does by itself. The daily charts run starts at 06:00 IST.

**What went wrong (25 to 27 December 2026).** At 04:00 IST the charts run asked the silent music bot for song after song. Three unanswered requests rested the bot for an hour (`bot-breaker-v1`), and that rest refused *every* request, the user's searches too. A search retried for about five minutes, so it could never outlast the rest. The charts songs used up their attempts on requests the bot never got.

| | Before | Now |
|---|---|---|
| Rest after 3 silent requests | refuses everybody | background work only; a person's request is sent |
| Order in front of the bot | first come, first served | a person's request goes next; the 4 s pace stays |
| The bot answers a person's search | the rest goes on | the rest is over for everybody |
| Search on a silent bot | up to 5 tries, "resting until HH:MM UTC" | ends in about 90 s: "The music bot isn't answering right now. Try again later." |
| Bot answers first, then falls silent | the same error | "The music bot stopped answering before the search was finished. Try again later." |
| Bot answers with nothing | no results | no results (unchanged) |
| FloodWait over 30 s during a search | waited out on the screen | said, with the minutes; nothing is sent before it is over |
| Charts run | 04:00 IST | 06:00 IST |
| Charts song with no answer | three spellings, an attempt each time | stops at the first one; waits 30 min, then 1 h, then 2 h; no attempt used; goes on the same day |

"A person" is a search from the app and the first try of a song somebody tapped. Album, playlist, Exportify, charts and doctor requests are background work and keep the breaker, as do unattended retries of a tapped song.

Songs that failed on earlier days only because the bot never answered are looked for again when they are still in a chart. A song whose *download* failed keeps its count. A day that ends with songs still waiting is summed up with "N waiting for the music bot".

Setting (optional, `.env`): `SEARCH_GIVE_UP_S` (90).

## Install

Needs `bot-breaker-v1` and `server-fixes-v1`. Install it before `youtube-song-v1`. Only `tg-fetcher` restarts.

```bash
bash install.sh --check
bash install.sh
sudo systemctl restart tg-fetcher
```

The restart is safe at any time of day: a charts run already done today is not repeated, and one not done yet starts at 06:00 (or at once, when it is later than that). The installer tests a scratch copy, backs up, patches, tests the live tree and puts everything back if a test fails. Running it again changes nothing.

Rollback: `bash /opt/tg-fetcher/backups/search-first-v1-<stamp>/rollback.sh`, then restart `tg-fetcher`.

## Not covered

Background channel searches still go through the same door as the bot, so they are refused during a rest and their failures count towards one.
