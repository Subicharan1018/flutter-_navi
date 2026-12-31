// Windows x64. After a release build, compile and place the DLL beside this executable:
// dart compile exe tool/bench/cover_decoder.dart -o build/check_cover.exe
// Run the executable with --missing beside no DLL to exercise the Dart fallback.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:navivibe/core/cover_decoder_native.dart';

Uint8List _nativePixels(Uint8List bytes, int size) =>
    decodeCoverJpeg(bytes, size) ?? (throw StateError('Expected a native JPEG decode'));

void main(List<String> args) {
  final testImage = img.Image(width: 8, height: 8);
  final valid = img.encodeJpg(testImage);
  if (args.contains('--missing')) {
    if (decodeCoverJpeg(valid, 64) != null) throw StateError('Unexpected DLL');
    stdout.writeln('Missing DLL falls back to Dart');
    return;
  }
  testImage.exif.imageIfd.orientation = 6;
  for (final (input, size) in [
    (img.encodePng(testImage), 64),
    (img.encodeJpg(testImage), 64),
    (Uint8List.fromList([0xff, 0xd8, 0xff, 0]), 64),
    (valid, 0),
    (valid, 513),
  ]) {
    if (decodeCoverJpeg(input, size) != null) throw StateError('Expected fallback');
  }
  int count = 0;
  int peak = 0;
  double worst = 0;
  for (final chroma in [img.JpegChroma.yuv444, img.JpegChroma.yuv420]) {
    for (final size in [(25, 37), (160, 160), (301, 199), (513, 1024)]) {
      for (final out in [64, 160]) {
        final im = img.Image(width: size.$1, height: size.$2);
        final random = math.Random(1453);
        for (final p in im) {
          p
            ..r = random.nextInt(256)
            ..g = (p.y % 2) * 255
            ..b = (p.x % 3) * 127;
        }
        final jpeg = img.encodeJpg(im, chroma: chroma);
        final d = _decodeSquare(jpeg, out), r = _nativePixels(jpeg, out);
        int err = 0;
        for (int i = 0; i < d.length; i++) {
          if (i % 4 == 3 && d[i] != r[i]) throw StateError('alpha');
          final delta = (d[i] - r[i]).abs();
          err += delta;
          peak = math.max(peak, delta);
        }
        worst = math.max(worst, err / (3 * out * out));
        count++;
      }
    }
  }
  stdout.writeln('JPEG cases=$count peak=$peak worst_mae=$worst');
  if (peak > 5 || worst > 1) throw StateError('RGB drift');
  benchmark();
}

int sink = 0;
void benchmark() {
  for (final chroma in [img.JpegChroma.yuv444, img.JpegChroma.yuv420]) {
    for (final size in [64, 160, 1024]) {
      final out = size == 64 ? 64 : 160;
      final data = img.Image(width: size, height: size);
      for (final p in data) {
        p
          ..r = p.x % 256
          ..g = p.y % 256
          ..b = (p.x + p.y) % 256;
      }
      final compressed = img.encodeJpg(data, chroma: chroma);
      final d = _decodeSquare(compressed, out);
      final r = _nativePixels(compressed, out);
      int sum = 0, max = 0, diff = 0;
      for (int i = 0; i < d.length; i++) {
        if (i % 4 == 3) {
          if (d[i] != r[i]) throw StateError('alpha mismatch');
          continue;
        }
        final delta = (d[i] - r[i]).abs();
        sum += delta;
        max = math.max(max, delta);
        if (delta > 5) diff++;
      }
      if (max > 5) throw StateError('JPEG channel drift: $max');
      final mae = sum / (out * out * 3);
      final n = size == 1024 ? 11 : 41;
      final dt = <int>[], rt = <int>[];
      for (int j = -3; j < n; j++) {
        for (final native in [j.isEven, j.isOdd]) {
          final sw = Stopwatch()..start();
          final pixels = native ? _nativePixels(compressed, out) : _decodeSquare(compressed, out);
          sw.stop();
          sink += pixels[(j + 4) % pixels.length];
          if (j >= 0) (native ? rt : dt).add(sw.elapsedMicroseconds);
        }
      }
      dt.sort();
      rt.sort();
      stdout.writeln(
        '$chroma ${size}x$size to $out n=$n Dart_us=${dt[n ~/ 2]} Rust_FFI_us=${rt[n ~/ 2]} speedup=${(dt[n ~/ 2] / rt[n ~/ 2]).toStringAsFixed(2)} mean_abs_err=${mae.toStringAsFixed(3)} peak_err=$max channels_over_5_pct=${(100 * diff / (3 * out * out)).toStringAsFixed(2)}',
      );
    }
  }
  stdout.writeln('checksum $sink');
}

Uint8List _decodeSquare(Uint8List encoded, int size) {
  final decoded = img.decodeImage(encoded);
  if (decoded == null) throw const FormatException('cover is not a decodable image');
  final square = img.copyResize(decoded, width: size, height: size, interpolation: img.Interpolation.average);
  return Uint8List.fromList(square.convert(numChannels: 4).getBytes(order: img.ChannelOrder.rgba));
}
