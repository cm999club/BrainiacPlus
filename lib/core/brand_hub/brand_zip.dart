import 'dart:convert';
import 'dart:typed_data';

import '../services/brand_apply/project_probe.dart' show readProjectBytes;
import 'brand_assets.dart';

/// The brand of a project as one file to hand to someone: the logos, the
/// graphics, the fonts, and the identity as `brand.json` and `colors.css`.
///
/// The archive is written here, without compression: what weighs in a brand
/// (PNG, JPEG, WOFF2) is compressed already, and this way the app takes no
/// dependency for it.
abstract final class BrandZip {
  /// [identity] is the project's identity as JSON; what is only the Kit's
  /// (the ledger of what it applied, the date) stays out.
  static BrandZipResult build({
    required String projectPath,
    required BrandAssets assets,
    required Map<String, dynamic> identity,
  }) {
    final entries = <(String, List<int>)>[];
    final skipped = <String>[];
    for (final (folder, files) in [
      ('logo', assets.logos),
      ('graphics', assets.graphics),
      ('fonts', assets.fonts),
    ]) {
      for (final rel in files) {
        // The project's own files only: never through a link.
        final bytes = readProjectBytes(
          projectPath,
          '${BrandAssets.kitRoot}/$rel',
        );
        if (bytes == null) {
          skipped.add(rel);
          continue;
        }
        // The primary logo at the top, its variants under it.
        final name = rel.split('/').last;
        entries.add((
          rel.startsWith('identity/logos/')
              ? 'logo/variants/$name'
              : '$folder/$name',
          bytes,
        ));
      }
    }
    final brand = {...identity}
      ..remove('applied')
      ..remove('updatedAt')
      ..remove('logo');
    entries
      ..add((
        'brand.json',
        utf8.encode('${const JsonEncoder.withIndent('  ').convert(brand)}\n'),
      ))
      ..add(('colors.css', utf8.encode(cssOf(identity))));
    return BrandZipResult(
      bytes: zipStored(entries),
      files: entries.length,
      skipped: skipped,
    );
  }

  /// The colours as CSS custom properties, the dark ones under
  /// `prefers-color-scheme`, as far as the identity ships both.
  static String cssOf(Map<String, dynamic> identity) {
    final colors = identity['colors'];
    if (colors is! Map) return '';
    final schemes = '${identity['schemes']}';
    final base = schemes == 'dark' ? 'dark' : 'light';
    String? hex(Object? v, String scheme) => switch (v) {
      final String s => s,
      final Map<dynamic, dynamic> m when m[scheme] is String =>
        m[scheme] as String,
      _ => null,
    };
    List<String> lines(String scheme, {bool pairsOnly = false}) => [
      for (final MapEntry(:key, :value) in colors.entries)
        if (!pairsOnly || value is Map)
          if (hex(value, scheme) case final color?)
            '--brand-$key: ${color.toLowerCase()};',
    ];
    final out = StringBuffer(':root {\n');
    for (final l in lines(base)) {
      out.writeln('  $l');
    }
    out.writeln('}');
    if (schemes == 'both') {
      out.writeln('\n@media (prefers-color-scheme: dark) {\n  :root {');
      for (final l in lines('dark', pairsOnly: true)) {
        out.writeln('    $l');
      }
      out.writeln('  }\n}');
    }
    return out.toString();
  }

  /// The name offered for the archive: `Palestra Pro` → `palestra-pro-brand`.
  static String fileNameOf(String name) {
    final slug = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return '${slug.isEmpty ? 'progetto' : slug}-brand.zip';
  }
}

class BrandZipResult {
  const BrandZipResult({
    required this.bytes,
    required this.files,
    required this.skipped,
  });

  final Uint8List bytes;
  final int files;

  /// The brand's files that could not be read, or were too big.
  final List<String> skipped;
}

/// A ZIP of [entries] (path, bytes), stored as they are. The names are
/// UTF-8; the date is the format's first one, so the same brand makes the
/// same archive.
Uint8List zipStored(List<(String, List<int>)> entries) {
  final out = BytesBuilder(copy: false);
  final directory = BytesBuilder(copy: false);
  for (final (name, bytes) in entries) {
    final path = utf8.encode(name);
    final crc = _crc32(bytes);
    final offset = out.length;
    Uint8List fields({required bool central}) {
      final d = ByteData(central ? 46 : 30);
      var at = 0;
      void u16(int v) {
        d.setUint16(at, v, Endian.little);
        at += 2;
      }

      void u32(int v) {
        d.setUint32(at, v, Endian.little);
        at += 4;
      }

      u32(central ? 0x02014b50 : 0x04034b50);
      if (central) u16(20);
      u16(20); // version needed
      u16(0x0800); // names in UTF-8
      u16(0); // stored
      u16(0); // time
      u16(0x21); // 1 January 1980
      u32(crc);
      u32(bytes.length);
      u32(bytes.length);
      u16(path.length);
      u16(0); // extra
      if (central) {
        u16(0); // comment
        u16(0); // disk
        u16(0); // internal attributes
        u32(0); // external attributes
        u32(offset);
      }
      return d.buffer.asUint8List();
    }

    out
      ..add(fields(central: false))
      ..add(path)
      ..add(bytes);
    directory
      ..add(fields(central: true))
      ..add(path);
  }
  final start = out.length;
  final index = directory.takeBytes();
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, entries.length, Endian.little)
    ..setUint16(10, entries.length, Endian.little)
    ..setUint32(12, index.length, Endian.little)
    ..setUint32(16, start, Endian.little);
  out
    ..add(index)
    ..add(end.buffer.asUint8List());
  return out.takeBytes();
}

final List<int> _crcTable = [
  for (var n = 0; n < 256; n++)
    [
      for (var k = 0; k < 8; k++) k,
    ].fold(n, (c, _) => c.isOdd ? 0xEDB88320 ^ (c >> 1) : c >> 1),
];

int _crc32(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}
