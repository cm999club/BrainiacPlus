/// A downloaded file turned into a picture for a page: really decoded, turned
/// the right way up, shrunk, and written again without its hidden data
/// (camera, GPS position). Pure Dart: the same on every system.
library;

import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'image_sources.dart' show kWebImageMaxSide;

/// The biggest picture opened, in pixels: a small file can declare a huge one
/// and fill the memory.
const kMaxImagePixels = 80 * 1000 * 1000;

/// Under this on its longest side it is an icon, not a picture.
const kMinImageSide = 200;

class PreparedImage {
  const PreparedImage({
    required this.bytes,
    required this.extension,
    required this.width,
    required this.height,
  });

  final Uint8List bytes;

  /// With the dot: `.jpg`, or `.png` when it has transparent parts.
  final String extension;
  final int width;
  final int height;
}

/// Not a picture a page can use; [message] says why, for the model.
class NotAnImage implements Exception {
  const NotAnImage(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What the first bytes say a file is: `jpg`, `png`, `gif`, `webp`, `avif`,
/// `svg`, or null for anything else (a web page, an error).
String? imageKind(List<int> b) {
  bool at(int i, String s) {
    if (b.length < i + s.length) return false;
    for (var k = 0; k < s.length; k++) {
      if (b[i + k] != s.codeUnitAt(k)) return false;
    }
    return true;
  }

  if (b.length > 2 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
    return 'jpg';
  }
  if (b.isNotEmpty && b[0] == 0x89 && at(1, 'PNG')) return 'png';
  if (at(0, 'GIF8')) return 'gif';
  if (at(0, 'RIFF') && at(8, 'WEBP')) return 'webp';
  if (at(4, 'ftypavif') || at(4, 'ftypavis')) return 'avif';
  final head = String.fromCharCodes(b.take(400)).trimLeft().toLowerCase();
  if (head.startsWith('<svg') ||
      (head.startsWith('<?xml') && head.contains('<svg'))) {
    return 'svg';
  }
  return null;
}

/// [prepareImageSync] off the UI's isolate: a large photo takes a second.
Future<PreparedImage> prepareImage(Uint8List bytes) =>
    Isolate.run(() => prepareImageSync(bytes));

/// Throws [NotAnImage] for what cannot be used.
PreparedImage prepareImageSync(
  Uint8List bytes, {
  int maxSide = kWebImageMaxSide,
}) {
  final kind = imageKind(bytes);
  final img.Decoder decoder = switch (kind) {
    'jpg' => img.JpegDecoder(),
    'png' => img.PngDecoder(),
    'gif' => img.GifDecoder(),
    'webp' => img.WebPDecoder(),
    null => throw const NotAnImage('it is not an image'),
    _ => throw NotAnImage('the $kind format is not supported here'),
  };
  img.Image? picture;
  try {
    final info = decoder.startDecode(bytes);
    if (info == null || info.width < 1 || info.height < 1) {
      throw const NotAnImage('the image is damaged');
    }
    if (info.width * info.height > kMaxImagePixels) {
      throw NotAnImage('it is too large (${info.width}×${info.height})');
    }
    picture = decoder.decodeFrame(0);
  } on NotAnImage {
    rethrow;
  } catch (_) {
    // A decoder meets damaged bytes in its own ways, errors included.
    throw const NotAnImage('the image is damaged');
  }
  if (picture == null) throw const NotAnImage('the image is damaged');

  picture = img.bakeOrientation(picture);
  final longest = picture.width > picture.height
      ? picture.width
      : picture.height;
  if (longest < kMinImageSide) {
    throw NotAnImage('it is only ${picture.width}×${picture.height}, an icon');
  }
  if (longest > maxSide) {
    if (picture.hasPalette) picture = picture.convert(numChannels: 4);
    picture = img.copyResize(
      picture,
      width: picture.width >= picture.height ? maxSide : null,
      height: picture.height > picture.width ? maxSide : null,
      interpolation: img.Interpolation.average,
    );
  }
  picture
    ..exif = img.ExifData()
    ..textData = null;
  final transparent = _hasTransparency(picture);
  return PreparedImage(
    bytes: transparent
        ? img.encodePng(picture, singleFrame: true)
        : img.encodeJpg(picture, quality: 84),
    extension: transparent ? '.png' : '.jpg',
    width: picture.width,
    height: picture.height,
  );
}

bool _hasTransparency(img.Image picture) {
  if (!picture.hasAlpha) return false;
  final opaque = picture.maxChannelValue;
  for (final p in picture) {
    if (p.a < opaque) return true;
  }
  return false;
}
