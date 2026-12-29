import 'dart:io';
import 'dart:typed_data';

/// The bytes of the one entry of the zip [bytes] whose name ends with
/// [suffix], or null. For a wheel, whose SHA-256 was already checked:
/// stored and deflated entries, no zip64, no encryption.
Uint8List? readZipEntry(Uint8List bytes, String suffix) {
  final data = ByteData.sublistView(bytes);
  // The end record sits in the last 64 KB, after an optional comment.
  final stop = bytes.length - 22 - 0xFFFF;
  for (var i = bytes.length - 22; i >= 0 && i >= stop; i--) {
    if (data.getUint32(i, Endian.little) != 0x06054b50) continue;
    final count = data.getUint16(i + 10, Endian.little);
    var at = data.getUint32(i + 16, Endian.little);
    for (var n = 0; n < count; n++) {
      if (data.getUint32(at, Endian.little) != 0x02014b50) return null;
      final method = data.getUint16(at + 10, Endian.little);
      final packed = data.getUint32(at + 20, Endian.little);
      final nameLength = data.getUint16(at + 28, Endian.little);
      final extra = data.getUint16(at + 30, Endian.little);
      final comment = data.getUint16(at + 32, Endian.little);
      final local = data.getUint32(at + 42, Endian.little);
      final name = String.fromCharCodes(bytes, at + 46, at + 46 + nameLength);
      if (name.endsWith(suffix)) {
        final start =
            local +
            30 +
            data.getUint16(local + 26, Endian.little) +
            data.getUint16(local + 28, Endian.little);
        final body = Uint8List.sublistView(bytes, start, start + packed);
        return switch (method) {
          0 => body,
          8 => Uint8List.fromList(ZLibDecoder(raw: true).convert(body)),
          _ => null,
        };
      }
      at += 46 + nameLength + extra + comment;
    }
    return null;
  }
  return null;
}
