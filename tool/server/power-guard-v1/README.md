# power-guard-v1

Power-cut handling for the server laptop (phase 1 of `docs/power-outage-plan.md`): alert at once and at 5, 10 and 18 minutes, keep serving 20 minutes, sleep, wake every 15 minutes to look for the charger, stay up when it returns. Below 10 % battery it shuts down cleanly (then it needs the BIOS "power on when AC returns" option to start again). Alerts go to the fetcher's ntfy topic and to logged-in shells. The app is not told yet (phase 2).

Install: `sudo bash install.sh` (runs the tests first). Undo: `sudo bash uninstall.sh`. Settings: `/etc/default/power-guard`.
