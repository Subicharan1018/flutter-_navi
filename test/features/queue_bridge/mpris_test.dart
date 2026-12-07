import 'package:audio_service_mpris/metadata.dart';
import 'package:audio_service_mpris/mpris.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navivibe/features/queue_bridge/mpris_sync.dart';

const player = 'org.mpris.MediaPlayer2.Player';

Future<DBusValue> read(OrgMprisMediaPlayer2 o, String name) async {
  final r = await o.getProperty(player, name) as DBusMethodSuccessResponse;
  return (r.values.single as DBusVariant).value;
}

void main() {
  OrgMprisMediaPlayer2 object() => OrgMprisMediaPlayer2(identity: 'x');

  test('loop, shuffle and volume read back what the app reports', () async {
    final o = object();
    o.report(loopStatus: 'Playlist', shuffle: true, volume: 0.4);
    expect(await read(o, 'LoopStatus'), const DBusString('Playlist'));
    expect(await read(o, 'Shuffle'), const DBusBoolean(true));
    expect(await read(o, 'Volume'), const DBusDouble(0.4));
    final all = await o.getAllProperties(player) as DBusMethodSuccessResponse;
    expect(all.values.single.toNative(), containsPair('Shuffle', true));
  });

  test('writes and relative seek reach the app; nonsense is refused', () async {
    final o = object();
    final got = <(String, Object)>[];
    o.commandStream.listen(got.add);
    await o.setProperty(player, 'LoopStatus', const DBusString('Track'));
    await o.setProperty(player, 'Shuffle', const DBusBoolean(false));
    await o.doSeek(-5000000);
    expect(await o.setProperty(player, 'LoopStatus', const DBusString('Sometimes')), isA<DBusMethodErrorResponse>());
    expect(await o.setProperty(player, 'Shuffle', const DBusString('yes')), isA<DBusMethodErrorResponse>());
    await Future<void>.delayed(Duration.zero);
    expect(got, [('mprisLoop', 'Track'), ('mprisShuffle', false), ('mprisSeek', -5000000)]);
  });

  test('track metadata names a track id', () {
    final value = Metadata(title: 't').toValue().toNative() as Map;
    expect(value['mpris:trackid'], isNotNull);
  });

  test('loop names and seek targets', () {
    for (final m in LoopMode.values) {
      expect(loopModeFromMpris(mprisLoopName(m)), m);
    }
    expect(loopModeFromMpris('?'), isNull);
    expect(seekTarget(const Duration(seconds: 10), -4000000), const Duration(seconds: 6));
    expect(seekTarget(const Duration(seconds: 1), -4000000), Duration.zero);
  });
}
