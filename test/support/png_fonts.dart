import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// I font veri per le PNG di revisione: Inter (il font dell'app) al posto
/// di Roboto e del font di prova, più ogni font di icone del manifest. Il
/// container cloud non ha Ubuntu, che usano le PNG della plancia.
Future<void> loadPngFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(
        Future.value(ByteData.sublistView(File(f).readAsBytesSync())),
      );
    }
    await loader.load();
  }

  final inter = [
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold'])
      'assets/fonts/inter/Inter-$w.ttf',
  ];
  for (final family in ['Inter', 'Roboto', 'FlutterTest']) {
    await load(family, inter);
  }
  // Il monospazio (terminale, argomenti, testo scritto) nel container.
  const mono = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';
  if (File(mono).existsSync()) {
    await load('monospace', [
      mono,
      '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf',
    ]);
  }
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, Object?>>()) {
    final loader = FontLoader(entry['family']! as String);
    for (final font in (entry['fonts']! as List).cast<Map>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}
