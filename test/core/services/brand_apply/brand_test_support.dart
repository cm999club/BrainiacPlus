import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/brand_apply/project_probe.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// The identity of the Kit spec §1, verbatim: «Palestra Pro», indigo, both
/// schemes, Inter, a PNG and an SVG logo.
Map<String, dynamic> palestraJson() =>
    jsonDecode('''
{
  "schema": 1,
  "name": "Palestra Pro",
  "tagline": "Iscritti, abbonamenti, tornello",
  "logo": { "png": "identity/logo.png", "svg": "identity/logo.svg", "width": 1024, "height": 1024 },
  "colors": {
    "primary": "#6366F1",
    "secondary": "#7C3AED",
    "accent": "#FB923C",
    "background": { "light": "#FFFFFF", "dark": "#1E1B4B" },
    "surface":    { "light": "#F4F4F5", "dark": "#2A2550" },
    "text":       { "light": "#111827", "dark": "#F4F4F5" }
  },
  "schemes": "both",
  "fonts": { "display": "Inter", "body": "Inter", "mono": null },
  "applied": {},
  "updatedAt": "2026-10-18T10:22:00Z"
}
''')
        as Map<String, dynamic>;

ProjectIdentity palestra() => ProjectIdentity.tryFromJson(palestraJson())!;

BrandColor hex(String s) => BrandColor.tryParse(s)!;

/// A fresh temp folder, removed when the test ends.
Directory tempDir([String tag = 'test']) {
  final dir = Directory.systemTemp.createTempSync('kit_${tag}_');
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  return dir;
}

/// The bytes of [text] behind a UTF-8 byte order mark.
List<int> withBom(String text) => [0xEF, 0xBB, 0xBF, ...utf8.encode(text)];

/// An in-memory probe where some paths (and everything under them) are
/// symbolic links.
class LinkProbe extends InMemoryProbe {
  final Set<String> links;

  LinkProbe(super.files, this.links);

  @override
  bool isLink(String rel) =>
      links.any((l) => rel == l || rel.startsWith('$l/'));
}

/// The first 33 bytes of a [width]×[height] PNG: the signature and the IHDR
/// chunk. Enough for `pngSize`; not a picture an engine can decode.
Uint8List pngHeaderBytes(int width, int height) {
  final b = ByteData(33);
  const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  for (var i = 0; i < 8; i++) {
    b.setUint8(i, signature[i]);
  }
  b.setUint32(8, 13);
  for (var i = 0; i < 4; i++) {
    b.setUint8(12 + i, 'IHDR'.codeUnitAt(i));
  }
  b.setUint32(16, width);
  b.setUint32(20, height);
  return b.buffer.asUint8List();
}
