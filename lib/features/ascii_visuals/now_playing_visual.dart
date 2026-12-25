import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce/hive.dart';

/// What the art on Now Playing shows. One value, so two can never show at once.
enum NowPlayingVisual {
  cover('Cover'),
  sonar('Sonar'),
  ascii('ASCII');

  const NowPlayingVisual(this.label);
  final String label;
}

/// The scenes of the full-screen ASCII view.
enum AsciiSceneKind {
  relief('Cover'),
  tunnel('Tunnel'),
  words('Lyrics');

  const AsciiSceneKind(this.label);
  final String label;
}

/// Where the choices are kept between launches.
abstract class VisualStore {
  Object? get(String key);
  void put(String key, Object value);

  static const visualKey = 'now_playing_visual';
  static const sceneKey = 'ascii_scene';

  /// The on/off switch from before there was a choice (true: sonar on).
  static const legacySonarKey = 'now_playing_sonar';
}

/// The app's prefs box; quietly empty where it isn't open (tests, first frame).
class HiveVisualStore implements VisualStore {
  static const _box = 'prefs_v2';

  @override
  Object? get(String key) => Hive.isBoxOpen(_box) ? Hive.box(_box).get(key) : null;

  @override
  void put(String key, Object value) {
    if (Hive.isBoxOpen(_box)) Hive.box(_box).put(key, value);
  }
}

class MapVisualStore implements VisualStore {
  final Map<String, Object?> map;
  MapVisualStore(this.map);
  @override
  Object? get(String key) => map[key];
  @override
  void put(String key, Object value) => map[key] = value;
}

final visualStoreProvider = Provider<VisualStore>((ref) => HiveVisualStore());

/// The visual on the art, remembered on this device. The plain cover until
/// the listener picks another; whoever had the sonar on keeps it.
class NowPlayingVisualNotifier extends Notifier<NowPlayingVisual> {
  @override
  NowPlayingVisual build() {
    final store = ref.read(visualStoreProvider);
    final saved = store.get(VisualStore.visualKey);
    for (final v in NowPlayingVisual.values) {
      if (v.name == saved) return v;
    }
    return store.get(VisualStore.legacySonarKey) == true ? NowPlayingVisual.sonar : NowPlayingVisual.cover;
  }

  void choose(NowPlayingVisual visual) {
    state = visual;
    ref.read(visualStoreProvider).put(VisualStore.visualKey, visual.name);
  }
}

final nowPlayingVisualProvider =
    NotifierProvider<NowPlayingVisualNotifier, NowPlayingVisual>(NowPlayingVisualNotifier.new);

/// The full-screen scene last looked at.
class AsciiSceneNotifier extends Notifier<AsciiSceneKind> {
  @override
  AsciiSceneKind build() {
    final saved = ref.read(visualStoreProvider).get(VisualStore.sceneKey);
    return AsciiSceneKind.values.firstWhere((s) => s.name == saved, orElse: () => AsciiSceneKind.relief);
  }

  void choose(AsciiSceneKind scene) {
    state = scene;
    ref.read(visualStoreProvider).put(VisualStore.sceneKey, scene.name);
  }

  /// The scene [by] places along, wrapping round.
  void move(int by) {
    const all = AsciiSceneKind.values;
    choose(all[(state.index + by) % all.length]);
  }
}

final asciiSceneProvider = NotifierProvider<AsciiSceneNotifier, AsciiSceneKind>(AsciiSceneNotifier.new);

/// Whether the full-screen ASCII view is open.
class AsciiScreenOpen extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool open) {
    if (ref.mounted) state = open;
  }
}

final asciiScreenOpenProvider = NotifierProvider<AsciiScreenOpen, bool>(AsciiScreenOpen.new);

/// Whether anything on screen wants the song's sound: the one switch the
/// sound feed looks at.
final visualNeedsSoundProvider = Provider<bool>(
  (ref) => ref.watch(nowPlayingVisualProvider) != NowPlayingVisual.cover || ref.watch(asciiScreenOpenProvider),
);
