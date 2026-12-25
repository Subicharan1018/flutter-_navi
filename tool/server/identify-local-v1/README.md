# Local song identification

This optional package replaces the AcoustID handler for `POST /recognize` with a local
spectral landmark search. It matches excerpts of indexed recordings, including
sections starting between beats. It needs no API account, sends no audio outside
the server and keeps no microphone recording. It does not identify humming, covers
or songs absent from both reference sources.

The server still enforces the existing authentication and upload size limits.
Use only audio that every authorized Identify user may discover. All users of
this service share this index. Indexing does not grant download rights.

## Check and install

Use the service account, from this folder. Python 3.10+, NumPy, SciPy, Flask,
requests, pytest and FFmpeg must already be available. The check stages just
the recognition module and this package in a temporary directory, then uses
synthetic audio, a disposable catalog and Flask's local test client. It never
contacts any provider. The installer backs up and replaces the recognition
handler and adds two Python modules. It does not restart any service.

```bash
bash install.sh --check
bash install.sh
```

## Build the private index before restarting

Set `MUSIC_ROOT` to the local directory relative to which the music catalog's
paths resolve. The builder imports the same read-only `NAVIDROME_DB_URI`
default as the service. If the service overrides it, set the same read-only
URI in this shell. For the default setup use the following command.

```bash
cd /opt/shuffle-server
venv/bin/python -m navivibe.build_identify_index --library-root "$MUSIC_ROOT"
```

To recognize tracks **outside the library**, set `REFERENCE_CSV` to a trusted
private UTF-8 CSV with the header `path,title,artist,album,isrc`. Put authorized
reference recordings below the CSV's directory, and use relative paths.
An ISRC may be empty. A missing album prevents automatic download. A valid
reference excerpt only identifies the section it covers. Do not place the
CSV, music, or index in this repository.

```bash
venv/bin/python -m navivibe.build_identify_index --library-root "$MUSIC_ROOT" --references "$REFERENCE_CSV"
```

Each run rebuilds from **all** sources in the command, decodes at most the
first ten minutes of each file and replaces the index only on success.
Check the indexed and skipped counts before switching over. Schedule the
first build off-peak and allow disk space for both the old and new index.
The index is private to the service account and defaults to
`identify/landmarks.sqlite` under the server root. The builder and service
both respect `NAVIVIBE_IDENTIFY_INDEX`. Repeat the build when recordings
change. Later index refreshes require no restart.

After a successful first build the server operator can activate the package.

```bash
sudo systemctl restart navivibe.service
```

## Responses and rollback

The existing result fields remain. A match adds `provider`, `isrc` and
`auto_download_safe`. The score measures distinct aligned landmarks and
the margin over the runner-up. It is not a probability. Only strong matches
with complete title, artist and album and no known library entry can qualify
for automatic search and download. The app checks fetch authorization and
candidate identity independently. Ambiguous or absent matches return
`recognized: false`. An absent index yields 503. Malformed or too short
recordings yield 422. The app sends mono 16 kHz PCM16 WAV. The handler
accepts mono or stereo PCM16 WAV between 8 and 48 kHz and examines up to
15 seconds.

To restore the previous code, run the rollback command from the package
directory with the exact backup path printed by the installer. The private
index remains on disk.

```bash
bash install.sh --rollback "$BACKUP"
sudo systemctl restart navivibe.service
```
