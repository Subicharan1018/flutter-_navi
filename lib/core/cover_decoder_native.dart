import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _NativeDecode = UintPtr Function(Pointer<Uint8>, UintPtr, Pointer<Uint8>, UintPtr, UintPtr);
typedef _Decode = int Function(Pointer<Uint8>, int, Pointer<Uint8>, int, int);

_Decode? _load() {
  if (!Platform.isWindows) return null;
  // Only use the DLL packaged next to the executable. Never search the
  // working directory, which can be a user-selected music folder.
  final path = File(Platform.resolvedExecutable).parent.uri.resolve('navivibe_cover.dll').toFilePath();
  try {
    return DynamicLibrary.open(path).lookupFunction<_NativeDecode, _Decode>('navivibe_cover_rgba_v1');
  } on ArgumentError {
    return null;
  }
}

final _Decode? _decode = _load();

/// Called by the existing artwork worker. Null keeps the Dart image path.
Uint8List? decodeCoverJpeg(Uint8List encoded, int size) {
  if (size < 1 ||
      size > 512 ||
      encoded.length < 3 ||
      encoded.length > 16 * 1024 * 1024 ||
      encoded[0] != 0xff ||
      encoded[1] != 0xd8 ||
      encoded[2] != 0xff) {
    return null;
  }
  final decode = _decode;
  if (decode == null) return null;
  final length = size * size * 4;
  return using((arena) {
    final src = arena<Uint8>(encoded.length);
    final dst = arena<Uint8>(length);
    src.asTypedList(encoded.length).setAll(0, encoded);
    if (decode(src, encoded.length, dst, length, size) != length) return null;
    return Uint8List.fromList(dst.asTypedList(length));
  });
}
