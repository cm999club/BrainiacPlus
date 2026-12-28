import 'dart:convert';
import 'dart:typed_data';

/// The shape of a brand graphic, for the gallery's filters.
enum BrandImageShape {
  square,
  portrait,
  landscape;

  /// Within 5% of a square is a square.
  static BrandImageShape of(int width, int height) {
    final ratio = width / height;
    if (ratio > 1.05) return landscape;
    if (ratio < 1 / 1.05) return portrait;
    return square;
  }
}

/// The pixels an image says it has, read from the start of the file and
/// never decoded: PNG, JPEG, WebP and SVG (its size, else its viewBox).
/// Null when [head] is none of them, or does not say.
({int width, int height})? brandImageSize(Uint8List head) {
  final size = _png(head) ?? _webp(head) ?? _jpeg(head) ?? _svg(head);
  return size == null || size.width <= 0 || size.height <= 0 ? null : size;
}

/// How much of a file [brandImageSize] is given: a JPEG may hold a preview
/// and a colour profile before the size.
const int brandImageHeadBytes = 256 * 1024;

typedef _Size = ({int width, int height});

bool _tag(Uint8List b, int at, String tag) {
  if (b.length < at + tag.length) return false;
  for (var i = 0; i < tag.length; i++) {
    if (b[at + i] != tag.codeUnitAt(i)) return false;
  }
  return true;
}

_Size? _png(Uint8List b) {
  if (b.length < 24 || b[0] != 0x89 || !_tag(b, 1, 'PNG')) return null;
  final d = ByteData.sublistView(b);
  return (width: d.getUint32(16), height: d.getUint32(20));
}

_Size? _webp(Uint8List b) {
  if (b.length < 30 || !_tag(b, 0, 'RIFF') || !_tag(b, 8, 'WEBP')) return null;
  int u24(int at) => b[at] | b[at + 1] << 8 | b[at + 2] << 16;
  if (_tag(b, 12, 'VP8X')) return (width: u24(24) + 1, height: u24(27) + 1);
  if (_tag(b, 12, 'VP8L')) {
    final bits = ByteData.sublistView(b).getUint32(21, Endian.little);
    return (width: (bits & 0x3FFF) + 1, height: (bits >> 14 & 0x3FFF) + 1);
  }
  if (_tag(b, 12, 'VP8 ')) {
    final d = ByteData.sublistView(b);
    return (
      width: d.getUint16(26, Endian.little) & 0x3FFF,
      height: d.getUint16(28, Endian.little) & 0x3FFF,
    );
  }
  return null;
}

_Size? _jpeg(Uint8List b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  final d = ByteData.sublistView(b);
  var at = 2;
  while (at + 9 < b.length) {
    if (b[at] != 0xFF) return null;
    final marker = b[at + 1];
    if (marker == 0xFF) {
      at++;
      continue;
    }
    // Every start of frame, but not DHT, JPG and DAC which sit among them.
    if (marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC) {
      return (width: d.getUint16(at + 7), height: d.getUint16(at + 5));
    }
    final length = d.getUint16(at + 2);
    if (length < 2) return null;
    at += 2 + length;
  }
  return null;
}

_Size? _svg(Uint8List b) {
  final text = utf8.decode(
    b.length > 4096 ? Uint8List.sublistView(b, 0, 4096) : b,
    allowMalformed: true,
  );
  final start = text.indexOf('<svg');
  if (start < 0) return null;
  final end = text.indexOf('>', start);
  final tag = text.substring(start, end < 0 ? text.length : end);
  double? side(String name) {
    final m = RegExp(
      '\\s$name\\s*=\\s*["\']\\s*([0-9.]+)(?:px)?\\s*["\']',
    ).firstMatch(tag);
    return m == null ? null : double.tryParse(m[1]!);
  }

  final w = side('width'), h = side('height');
  if (w != null && h != null) return (width: w.round(), height: h.round());
  final box = RegExp(
    r'''viewBox\s*=\s*["']\s*[-0-9.]+[\s,]+[-0-9.]+[\s,]+([0-9.]+)[\s,]+([0-9.]+)''',
  ).firstMatch(tag);
  final bw = double.tryParse(box?[1] ?? '');
  final bh = double.tryParse(box?[2] ?? '');
  // A viewBox gives the shape: kept fine enough for one of 1 by 0.5.
  return bw == null || bh == null
      ? null
      : (width: (bw * 100).round(), height: (bh * 100).round());
}
