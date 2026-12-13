# Power-outage plan for the NaviVibe server

Status (13 Dec 2026): **the laptop side is installed** (`tool/server/power-guard-v1`): phone and shell alerts, sleep,
wake and recovery, tested with a real unplug. **Not built:** the in-app notice, the Download now picker and the
power-saver mode. A measured drain of about 1 % a minute on battery replaces the estimates below for awake time.

## Goal

When the mains power goes off, the laptop that runs the music server (Navidrome, the NaviVibe server, tg-fetcher):

1. tells the app's users straight away, so they can download what they want to keep listening to;
2. keeps serving for 20 minutes, in case the power comes back;
3. then goes to sleep to save the battery;
4. wakes up and starts serving again when the power returns, with nobody doing anything.

## The machine (read from the server on 11 Dec 2026)

| | |
|---|---|
| Laptop | Dell G15 5525, Ryzen 5 6600H, 14 GB RAM |
| Lid | already set to ignore on battery and on power |
| Battery | worn: **25.4 Wh full, against 56 Wh new** (45 %, 638 charge cycles) |
| Battery now | 54 % = about **14 Wh**, "pending charge": something holds it near 55 % |
| Sleep modes | only light sleep (s2idle) and hibernate. Hibernate is not usable: swap is 4 GB, memory in use is 5 GB |
| Already installed | `upower` (sees the charger go), `rtcwake` (wake alarm), `wall` (message logged-in users) |
| Phone alerts | the server already pushes alerts to the owner's phone topic |

## How long it survives (estimates, not measurements)

| Phase | Draw | Battery used |
|---|---|---|
| First 20 minutes, still serving, screen off | about 6 to 10 W | 2 to 3.3 Wh (15 to 25 % of what is there) |
| Asleep, waking every 15 minutes for about 45 s to check the charger | about 2 to 4 Wh per hour in total | |

With about 14 Wh at the start, roughly **11 Wh is left when it goes to sleep, so about 3 to 6 hours of sleep**.
Waking every 30 minutes instead of 15 adds roughly an hour. The laptop switches itself off completely at about 5 %.

What would change this:

- **The battery limit.** The battery is held near 55 %, which looks like a BIOS charge limit. Letting it charge to
  100 % would roughly double the time (about 25 Wh), at the price of wearing the battery faster. Owner's choice.
- **A real measurement.** The first test (see below) reads the true drain per hour in sleep. Replace these estimates with
  that number.
- **A flat battery.** Then the laptop is off and no sleep setting helps. It only comes back by itself if the BIOS has a
  "power on when AC returns" option. That has to be checked in the BIOS once, at the keyboard.

## Timeline

| Time | What happens |
|---|---|
| 0:00 | Charger lost. The server notices within seconds and sends the first notice (below). |
| 0:05 and 0:10 | Reminders, with the time left. |
| 0:18 | "Last call": the server sleeps in 2 minutes. |
| 0:20 | If the power is still off: sleep. The notice says so. |
| asleep | Wakes every 15 minutes, checks the charger, sleeps again if there is no power. |
| power back | Wakes if plugging in wakes it, else at the next 15-minute check (so up to 15 minutes late). Services start by themselves. |
| after wake | A "server is back" notice. |

If the power returns during the 20 minutes, the countdown is cancelled and one "power is back" notice goes out.

## Telling the app's users

The aim: **a notice on every user's phone and in the app, early enough to download songs for the outage.**

What the app already has (so nothing here needs a new kind of feature):

- songs can be downloaded for offline listening, and the app already plays them offline;
- downloads can run in the background;
- the app can show its own local notifications.

What is missing is a way for the server to say "power is out". The plan:

1. **A status line on the NaviVibe server.** One small public answer such as "normal", "on battery, sleeping at
   HH:MM", or "back after an outage". The laptop's power script updates it.
2. **The app checks it** while it is open and now and then in the background, and shows:
   - a banner on Home: "Power cut at the server. It sleeps at 4:35 pm. Download what you want to keep playing.";
   - one phone notification, with the same words and a **Download now** button;
   - a countdown in the banner, so the time left is always clear.
3. **Download now** opens a short picker with sensible defaults: the current queue, Favorites, the playlist
   played most this week, and whatever is already half downloaded. One tap queues them. It shows the size and the
   time left, and lowers the quality to the "download" quality if the user chose that.
4. **Phone alert for the owner**, as today, so the owner knows without opening the app.
5. **Logged-in shell users** (SSH) get a message too.
6. After the server sleeps, the app is already in offline mode: it plays what it downloaded and says "Server is
   asleep, back when the power returns".
7. When the server wakes, the banner clears and a short "Server is back" notice shows.

How much can people download in the 20 minutes? About 30 MB per lossless song, so a good home connection of 20 Mbit/s
fits roughly **100 songs** per person. That is a reason to consider a 30-minute window; it costs about 1 Wh more battery.

Things to settle before building:

- Should the notice go to everyone, or only to people who turned on notifications?
- Should the app ask permission to download automatically ("download my Favorites when a power cut is announced")?
- Do guests, who have no account, get the notice? (They can only be told if they have the app open.)

## What gets set up on the laptop (after approval)

Nothing here is app code. It is five small pieces of system configuration:

1. A **power-change trigger** that runs when the charger is unplugged or plugged in.
2. A **countdown job** that sends the notices at 0, 5, 10 and 18 minutes, and cancels itself if the power returns.
3. A **sleep step** that sets the wake alarm and then sleeps. After each wake it checks the charger and either stays
   up or sleeps again.
4. The **status line** for the app.
5. A **log** of each cut: when it started, when it slept, how long, battery on wake. This gives real numbers.

All of it is plain files under `/etc/systemd`, `/etc/udev` and `/usr/local/bin`, each removable on its own.
Rollback is deleting those files; no existing setting is changed (the lid setting stays as it is).

## Test before trusting it

1. **Dry run.** With the charger still in, run the whole sequence with the sleep step turned off, and watch the
   notices go out on a test phone.
2. **Unplug test**, with the owner present: unplug, watch the notices, let it sleep, and note the battery. Plug in and
   time how long it takes to wake. This shows whether plugging in wakes it by itself.
3. **Sleep soak**, one hour on battery, to measure the real drain per hour.
4. **Resume check.** After waking, confirm Navidrome, the NaviVibe server, Telegram (tg-fetcher) and Tailscale are all up and that SSH works.

## Risks

- **Sleep can fail to resume.** Some AMD laptops hang in light sleep now and then. The first test checks this; if it
  hangs, the fallback is a normal shutdown plus the BIOS "power on when AC returns" option.
- **Tailscale and SSH are off while asleep.** Nothing can reach the server, including the owner, until it wakes.
- **Short power flickers.** A cut shorter than a few seconds should not start the countdown. Wait 10 seconds before
  announcing anything.
- **Telegram login and the fetcher** reconnect after a resume, but a download in progress is lost and retried.
- **The BIOS limit** may need to be changed at the keyboard.

## Decisions for the owner

1. Wake every 15 minutes (back sooner) or every 30 (longer battery life)?
2. 20 minutes before sleep, or 30 so people can download more?
3. Charge the battery fully for outages (about 2× the time), or keep the current limit (kinder to the battery)?
4. Who is told: everyone, or only people with notifications on?
5. Build the in-app banner and Download now picker (a few days of app work) or start with only the phone alert and
   shell message (about an hour of setup)?

## Suggested order

1. Laptop side first: trigger, countdown, sleep, wake, log, tested with a real unplug. Phone alert and shell message
   only. This already saves the server from a flat battery.
2. Then the status line and the app banner.
3. Then the Download now picker.
