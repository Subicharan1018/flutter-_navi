import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navivibe/core/phone_image_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // A repeat scroll reads the same keys in reverse order. Use real decoded
  // images and Flutter's LRU, without depending on network or disk timings.
  Future<int> retained(ImageCache cache, int px, int count) async {
    for (var i = 0; i < count; i++) {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(const ui.Color(0xff778899), ui.BlendMode.src);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(px, px);
      picture.dispose();
      cache.putIfAbsent(i, () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image))));
      await Future<void>.delayed(Duration.zero);
    }
    final hits = List.generate(count, (i) => count - 1 - i).where(cache.containsKey).length;
    expect(cache.currentSizeBytes, hits * px * px * 4);
    cache.clear();
    return hits;
  }

  test('old item cap evicts rows and byte cap evicts album covers', () async {
    final cache = ImageCache()
      ..maximumSize = 60
      ..maximumSizeBytes = 25 * 1024 * 1024;
    expect(await retained(cache, 138, 200), 60);
    expect(await retained(cache, 360, 90), 50);
  });

  test('ordinary phones retain the reverse scroll within 48 MiB', () async {
    final cache = ImageCache();
    configurePhoneImageCache(cache, constrained: false, enabled: true);
    expect(await retained(cache, 138, 200), 200);
    expect(await retained(cache, 360, 90), 90);
    expect(cache.maximumSizeBytes, 48 * 1024 * 1024);
  });

  test('cache toggle restores the low-memory budget', () {
    final cache = ImageCache();
    configurePhoneImageCache(cache, constrained: true, enabled: false);
    expect(cache.maximumSizeBytes, 0);
    expect(cache.maximumSize, 0);
    configurePhoneImageCache(cache, constrained: true, enabled: true);
    expect(cache.maximumSizeBytes, 12 * 1024 * 1024);
    expect(cache.maximumSize, 30);
  });
}
