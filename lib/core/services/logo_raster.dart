import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../features/ai_assistant/services/project_identity_model.dart'
    show BrandColor;
import '../theme/palette_suggest.dart';

// Where the logo's two formats are named: the identity model (pure Dart), so
// that the MCP server's closure has no `dart:ui`; re-exported for the code that
// reads a logo and its kind together.
export '../../features/ai_assistant/services/project_identity_model.dart'
    show LogoKind;

/// Why a file is not a logo the Kit imports.
enum LogoRefusal {
  /// Over [LogoRaster.maxInputBytes] (4 MB).
  tooLarge,

  /// An image that declares more than [LogoRaster.defaultMaxPixels] pixels:
  /// readable, but too big to decode.
  tooManyPixels,

  /// Not an image the engine reads (or an SVG name on something that is not
  /// one, or empty).
  unrecognised,

  /// An image whose PNG stays over [LogoRaster.maxInputBytes] even scaled
  /// down to 512 px: it could not be read back.
  tooDetailed,
}

/// A raster logo ready to be stored: canonical PNG bytes and their size.
class RasterLogo {
  final Uint8List png;
  final int width;
  final int height;

  const RasterLogo({
    required this.png,
    required this.width,
    required this.height,
  });
}

/// Logo import, resize, padding and dominant colours on `dart:ui` alone (Kit
/// spec §2). What it cannot do: render an SVG, or write an `.ico` — the SVG
/// is kept as it came and never decoded here.
///
/// Everything is asynchronous and needs the Flutter engine (in a test:
/// `TestWidgetsFlutterBinding.ensureInitialized()`, and a plain `test`).
class LogoRaster {
  const LogoRaster._();

  /// The largest file the Kit imports, raster or SVG: 4 MB.
  static const int maxInputBytes = 4 * 1024 * 1024;

  /// The longest side a stored logo keeps; longer images are scaled down.
  static const int defaultMaxSide = 2048;

  /// Largest source image, in pixels, that is decoded at all. The file size
  /// is capped, but a few kilobytes of PNG can declare a picture whose pixels
  /// would take gigabytes; the size is read from the header first.
  static const int defaultMaxPixels = 40 * 1000 * 1000;

  /// The edge of the image the palette is read from.
  static const int _paletteSide = 48;

  /// The logo in the encoded [bytes] (PNG, JPG, WebP, …) as a PNG, its
  /// longest side scaled down to [maxSide] when longer (aspect kept, never
  /// scaled up). Only the first frame of an animation is read.
  ///
  /// Null — never an exception — when [bytes] are empty, not an image,
  /// truncated, or declare more than [maxPixels] pixels.
  static Future<RasterLogo?> decode(
    Uint8List bytes, {
    int maxSide = defaultMaxSide,
    int maxPixels = defaultMaxPixels,
  }) async {
    if (bytes.isEmpty || maxSide < 1) return null;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final w = descriptor.width;
      final h = descriptor.height;
      if (w < 1 || h < 1 || w * h > maxPixels) return null;

      final longest = math.max(w, h);
      final scale = longest > maxSide ? maxSide / longest : 1.0;
      codec = await descriptor.instantiateCodec(
        targetWidth: scale < 1 ? math.max(1, (w * scale).round()) : null,
        targetHeight: scale < 1 ? math.max(1, (h * scale).round()) : null,
      );
      image = (await codec.getNextFrame()).image;
      final png = await _encodePng(image);
      return png == null
          ? null
          : RasterLogo(png: png, width: image.width, height: image.height);
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  /// The size the header of [bytes] declares, read without decoding a
  /// pixel; null when they are not an image the engine knows. Tells a
  /// picture [decode] refuses for its [defaultMaxPixels] from one it cannot
  /// read at all.
  static Future<({int width, int height})?> declaredSize(
    Uint8List bytes,
  ) async {
    if (bytes.isEmpty) return null;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      return (width: descriptor.width, height: descriptor.height);
    } catch (_) {
      return null;
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  /// [logo] as a PNG of exactly [side]×[side] pixels: scaled to fit, centred,
  /// the margins transparent (a wide logo gets bands above and below).
  /// Throws [ArgumentError] for a [side] under 1; a [logo] whose PNG cannot
  /// be read again surfaces the engine's exception.
  static Future<Uint8List> resized(RasterLogo logo, int side) =>
      _compose(logo, side, fit: 1.0);

  /// [logo] on a [side]×[side] square filled with [background], scaled to fit
  /// in 80 % of the side and centred: the safe zone of an adaptive or
  /// maskable icon. Same errors as [resized].
  static Future<Uint8List> padded(
    RasterLogo logo,
    int side,
    ui.Color background,
  ) => _compose(logo, side, fit: 0.8, background: background);

  /// The most frequent colours of [logo] (at most three, most frequent
  /// first), read from a copy of at most 48×48 pixels. The copy is sampled
  /// without smoothing, so only colours the logo really has can come out —
  /// no blend where two of them meet. Pixels that are mostly transparent do
  /// not count. A [logo] whose PNG cannot be read again surfaces the engine's
  /// exception, as in [resized].
  static Future<List<BrandColor>> dominant(RasterLogo logo) async {
    final source = await _decodeImage(logo.png);
    try {
      final w = math.min(source.width, _paletteSide);
      final h = math.min(source.height, _paletteSide);
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawImageRect(
        source,
        ui.Rect.fromLTWH(
          0,
          0,
          source.width.toDouble(),
          source.height.toDouble(),
        ),
        ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.none,
      );
      final picture = recorder.endRecording();
      ui.Image? small;
      try {
        small = await picture.toImage(w, h);
        // Straight alpha: dominantColors reads the colour of a faint pixel
        // as it was drawn, not darkened by its own transparency.
        final data = await small.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        if (data == null) return const [];
        return dominantColors(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          w,
          h,
        );
      } finally {
        small?.dispose();
        picture.dispose();
      }
    } finally {
      source.dispose();
    }
  }

  /// The square [side]×[side] canvas with [logo] scaled to fit in [fit] of
  /// it, centred, over [background] when there is one.
  static Future<Uint8List> _compose(
    RasterLogo logo,
    int side, {
    required double fit,
    ui.Color? background,
  }) async {
    if (side < 1) throw ArgumentError.value(side, 'side', 'must be at least 1');
    final source = await _decodeImage(logo.png);
    try {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final edge = side.toDouble();
      if (background != null) {
        canvas.drawRect(
          ui.Rect.fromLTWH(0, 0, edge, edge),
          ui.Paint()..color = background,
        );
      }
      final scale =
          edge * fit / math.max(source.width, source.height).toDouble();
      final w = source.width * scale;
      final h = source.height * scale;
      canvas.drawImageRect(
        source,
        ui.Rect.fromLTWH(
          0,
          0,
          source.width.toDouble(),
          source.height.toDouble(),
        ),
        ui.Rect.fromLTWH((edge - w) / 2, (edge - h) / 2, w, h),
        ui.Paint()
          // Shrinking needs the mipmaps `medium` samples from: `high` reads
          // a handful of source pixels per output pixel, so a big logo at
          // icon size comes out as a moiré of whatever it happened to hit.
          // Enlarging has nothing to average and takes the sharper filter.
          ..filterQuality = scale < 1
              ? ui.FilterQuality.medium
              : ui.FilterQuality.high
          ..isAntiAlias = true,
      );
      final picture = recorder.endRecording();
      ui.Image? out;
      try {
        out = await picture.toImage(side, side);
        final png = await _encodePng(out);
        if (png == null) throw StateError('The engine could not encode a PNG');
        return png;
      } finally {
        out?.dispose();
        picture.dispose();
      }
    } finally {
      source.dispose();
    }
  }

  static Future<ui.Image> _decodeImage(Uint8List png) async {
    final codec = await ui.instantiateImageCodec(png);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  static Future<Uint8List?> _encodePng(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }
}
