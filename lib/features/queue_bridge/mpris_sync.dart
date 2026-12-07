/// Keeps MPRIS's LoopStatus, Shuffle and Volume true, and carries out what is
/// written to them (and relative Seek). Linux only. Untested on Linux.
library;

import 'package:audio_service_mpris/audio_service_mpris.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../providers/player_provider.dart';
import '../../services/navi_audio_handler.dart';
import '../../services/player_volume.dart';

/// The app's repeat mode as MPRIS names it.
String mprisLoopName(LoopMode mode) => switch (mode) {
      LoopMode.off => 'None',
      LoopMode.one => 'Track',
      LoopMode.all => 'Playlist',
    };

LoopMode? loopModeFromMpris(Object? name) => switch (name) {
      'None' => LoopMode.off,
      'Track' => LoopMode.one,
      'Playlist' => LoopMode.all,
      _ => null,
    };

/// Where a relative MPRIS Seek of [offsetMicros] from [position] lands.
Duration seekTarget(Duration position, int offsetMicros) {
  final to = position + Duration(microseconds: offsetMicros);
  return to < Duration.zero ? Duration.zero : to;
}

void startMprisSync(ProviderContainer container, NaviAudioHandler handler) {
  PlayerNotifier player() => container.read(playerProvider.notifier);

  handler.onDesktopMedia = (name, value) async {
    switch (name) {
      case 'dbusVolume' when value is num:
        await handler.player.setUserVolume(value.toDouble());
      case 'mprisShuffle' when value is bool:
        if (container.read(playerProvider).shuffleMode != value) await player().setShuffleMode(value);
      case 'mprisLoop':
        final wanted = loopModeFromMpris(value);
        // The app has one control, a cycle of three: step until it matches.
        for (var i = 0; i < 2 && wanted != null && container.read(playerProvider).repeatMode != wanted; i++) {
          await player().cycleRepeat();
        }
      case 'mprisSeek' when value is int:
        await handler.seek(seekTarget(handler.player.position, value));
      default:
        return false;
    }
    return true;
  };

  container.listen(
    playerProvider.select((s) => (s.repeatMode, s.shuffleMode)),
    (_, now) => AudioServiceMpris.report(loopStatus: mprisLoopName(now.$1), shuffle: now.$2),
    fireImmediately: true,
  );
  // Lives as long as the app.
  handler.player.userVolumeStream.listen((v) => AudioServiceMpris.report(volume: v));
}
