import 'dart:io' show ZLibEncoder;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Fixtures for the logo tests, drawn with `dart:ui` itself so no binary
/// file is needed for PNG. JPEG cannot be encoded by `dart:ui`, so the JPG
/// and WebP are real files next to this one:
///
///  - `blue_16x8.jpg`  — `Image.new('RGB', (16, 8), (0, 0, 255))
///    .save(path, quality=90)` with Pillow;
///  - `blue_16x8.webp` — the same image, `.save(path, lossless=True)`.
///
/// The tests that use these need `TestWidgetsFlutterBinding
/// .ensureInitialized()` (the engine) and a plain `test`, not `testWidgets`:
/// image decoding completes on the engine's threads, which the fake-async
/// zone of a widget test never waits for.

/// A [width]×[height] PNG, transparent except for [fill] drawn over [rect]
/// (the whole image when [rect] is null).
Future<Uint8List> drawnPng(
  int width,
  int height, {
  ui.Color fill = const ui.Color(0xFF336699),
  ui.Rect? rect,
}) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    rect ?? ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = fill,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

/// A [side]×[side] PNG of white with black vertical stripes [stripe] pixels
/// wide, one every `2 * stripe`: the worst case for a resize that samples
/// instead of averaging, since its mean is mid grey everywhere.
Future<Uint8List> stripedPng(int side, {int stripe = 3}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final edge = side.toDouble();
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, edge, edge),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  final black = ui.Paint()
    ..color = const ui.Color(0xFF000000)
    ..isAntiAlias = false;
  for (var x = 0; x < side; x += 2 * stripe) {
    canvas.drawRect(
      ui.Rect.fromLTWH(x.toDouble(), 0, stripe.toDouble(), edge),
      black,
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(side, side);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

/// Largest minus smallest red value over all pixels of [image].
int redSpread(({int width, int height, Uint8List rgba}) image) {
  var lo = 255;
  var hi = 0;
  for (var i = 0; i < image.width * image.height; i++) {
    final r = image.rgba[i * 4];
    if (r < lo) lo = r;
    if (r > hi) hi = r;
  }
  return hi - lo;
}

/// [png] decoded: its size and the straight (not premultiplied) RGBA bytes.
Future<({int width, int height, Uint8List rgba})> decodedPng(
  Uint8List png,
) async {
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  try {
    final data = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    return (
      width: image.width,
      height: image.height,
      rgba: data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } finally {
    image.dispose();
    codec.dispose();
  }
}

/// The ARGB value (`0xAARRGGBB`) of pixel ([x], [y]) in [image].
int pixelAt(({int width, int height, Uint8List rgba}) image, int x, int y) {
  final at = (y * image.width + x) * 4;
  final p = image.rgba;
  return (p[at + 3] << 24) | (p[at] << 16) | (p[at + 1] << 8) | p[at + 2];
}

/// A PNG that is only a header: the signature, a correct IHDR declaring
/// [width]×[height] (8-bit RGBA), and the start of an IDAT chunk whose data
/// stops after a few bytes. The engine can report its size; it cannot decode
/// it, and trying to would first allocate `width * height * 4` bytes.
Uint8List craftedPngHeader(int width, int height) {
  void u32(BytesBuilder out, int v) =>
      out.add([(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF]);

  void chunk(BytesBuilder out, String type, List<int> data, {bool crc = true}) {
    u32(out, data.length);
    final body = [...type.codeUnits, ...data];
    out.add(body);
    if (crc) u32(out, _crc32(body));
  }

  final out = BytesBuilder();
  out.add(pngSignature);
  final ihdr = BytesBuilder();
  u32(ihdr, width);
  u32(ihdr, height);
  ihdr.add([
    8,
    6,
    0,
    0,
    0,
  ]); // 8 bit, RGBA, deflate, adaptive filter, no interlace
  chunk(out, 'IHDR', ihdr.toBytes());
  chunk(out, 'IDAT', [0x78, 0x9C, 0x01, 0x02], crc: false);
  return out.toBytes();
}

/// A [side]×[side] picture of noise as a small file: a 4-bit palette PNG
/// (16 random colours, a random index per pixel, from [seed]), about
/// `side² / 2` bytes. Re-encoded as the engine's RGBA PNG it grows several
/// times — the case of a photo-like JPEG under 4 MB that would be stored as a
/// PNG over 4 MB.
Uint8List noisyPalettePng(int side, {int seed = 7}) {
  final random = math.Random(seed);
  void u32(BytesBuilder out, int v) =>
      out.add([(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF]);
  void chunk(BytesBuilder out, String type, List<int> data) {
    u32(out, data.length);
    final body = [...type.codeUnits, ...data];
    out.add(body);
    u32(out, _crc32(body));
  }

  final out = BytesBuilder()..add(pngSignature);
  final ihdr = BytesBuilder();
  u32(ihdr, side);
  u32(ihdr, side);
  ihdr.add([4, 3, 0, 0, 0]); // 4 bit, palette, deflate, adaptive, no interlace
  chunk(out, 'IHDR', ihdr.toBytes());
  chunk(out, 'PLTE', [for (var i = 0; i < 16 * 3; i++) random.nextInt(256)]);
  final rowBytes = (side + 1) ~/ 2;
  final raw = Uint8List((rowBytes + 1) * side);
  for (var y = 0; y < side; y++) {
    final at = y * (rowBytes + 1);
    raw[at] = 0; // filter: none
    for (var x = 0; x < rowBytes; x++) {
      raw[at + 1 + x] = random.nextInt(256);
    }
  }
  chunk(out, 'IDAT', ZLibEncoder(level: 9).convert(raw));
  chunk(out, 'IEND', const []);
  return out.toBytes();
}

/// CRC-32 (the PNG one: polynomial 0xEDB88320, init and final xor 0xFFFFFFFF).
int _crc32(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final b in bytes) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
    }
  }
  return crc ^ 0xFFFFFFFF;
}

/// The first eight bytes of every PNG.
const List<int> pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];
