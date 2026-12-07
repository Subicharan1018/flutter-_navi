# audio_service_mpris (vendored)

Upstream package: [`audio_service_mpris`](https://pub.dev/packages/audio_service_mpris) **0.2.1**
(https://github.com/bdrazhzhov/audio-service-mpris). Its `LICENSE` is kept unchanged.

Copied here, and wired with `dependency_overrides`, to fix what 0.2.1 leaves out. Bus name and object path are
unchanged.

| Property / method | Upstream 0.2.1 | Here |
|---|---|---|
| `LoopStatus` | always `None`, writes ignored | reports the app's value; writes reach the app |
| `Shuffle` | not exposed | added, readable and writable |
| `Volume` | always `1.0` | reports the app's value; writes reach the app |
| `Seek` (relative) | does nothing | reaches the app |
| `Position` | frozen between state changes | advances while playing |
| `mpris:trackid` | missing (so `SetPosition` has nothing to name) | a fixed id |

The app reports values with `AudioServiceMpris.report(...)` and receives writes as `customAction` calls
`dbusVolume` (upstream's own name), `mprisLoop`, `mprisShuffle` and `mprisSeek`.
