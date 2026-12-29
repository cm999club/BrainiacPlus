import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/features/ai_assistant/services/project_identity_model.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_store.dart';
import 'package:material_ui/material_ui.dart';

/// A mark, big enough for icons, on a transparent ground.
Future<List<int>> _mark(int w, int h, Color a, Color b) async {
  final recorder = ui.PictureRecorder();
  final size = Size(w.toDouble(), h.toDouble());
  final canvas = Canvas(recorder);
  final r = size.shortestSide * 0.42;
  final paint = Paint()
    ..shader = ui.Gradient.linear(Offset.zero, size.bottomRight(Offset.zero), [
      a,
      b,
    ]);
  canvas
    ..drawCircle(size.center(Offset(-r * 0.3, 0)), r * 0.7, paint)
    ..drawCircle(
      size.center(Offset(r * 0.35, 0)),
      r * 0.65,
      Paint()..color = b.withValues(alpha: 0.8),
    );
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// A graphic: a full ground with two shapes.
Future<List<int>> _poster(int w, int h, Color a, Color b) async {
  final recorder = ui.PictureRecorder();
  final size = Size(w.toDouble(), h.toDouble());
  Canvas(recorder)
    ..drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          size.bottomRight(Offset.zero),
          [a, b],
        ),
    )
    ..drawCircle(
      Offset(size.width * 0.72, size.height * 0.3),
      size.shortestSide * 0.24,
      Paint()..color = const Color(0xCCFFFFFF),
    )
    ..drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          size.width * 0.1,
          size.height * 0.62,
          size.width * 0.5,
          size.height * 0.12,
        ),
        const Radius.circular(20),
      ),
      Paint()..color = const Color(0xFFFFFFFF),
    );
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// A made-up project's brand, for the review pictures: an identity, four
/// logos and four graphics.
Future<void> seedBrand(Directory project) async {
  const coral = Color(0xFFF97316), violet = Color(0xFF7C3AED);
  const teal = Color(0xFF14B8A6), night = Color(0xFF1E1B4B);
  void put(String rel, List<int> bytes) =>
      File('${project.path}/.brainiac/$rel')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes);
  final logo = await _mark(1024, 1024, coral, violet);
  put('identity/logo.png', logo);
  put(
    'identity/logos/chiaro.png',
    await _mark(1024, 1024, Colors.white, const Color(0xFFD9D4FF)),
  );
  put('identity/logos/scuro.png', await _mark(800, 800, night, violet));
  put(
    'identity/logos/segno.svg',
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><circle cx="40" cy="50" r="30" fill="#F97316"/><rect x="50" y="30" width="38" height="38" rx="10" fill="#7C3AED"/></svg>'
        .codeUnits,
  );
  put(
    'identity/graphics/post-apertura.png',
    await _poster(800, 800, coral, violet),
  );
  put(
    'identity/graphics/storia-corso.png',
    await _poster(720, 1280, violet, night),
  );
  put(
    'identity/graphics/copertina.png',
    await _poster(1280, 640, teal, violet),
  );
  put(
    'identity/graphics/post-orari.png',
    await _poster(800, 800, night, coral),
  );
  final identity =
      ProjectIdentity.defaults(
        name: 'Palestra Pro',
        primary: BrandColor('#F97316'),
      ).copyWith(
        tagline: 'Allenati meglio, ogni giorno',
        secondary: BrandColor('#7C3AED'),
        accent: BrandColor('#14B8A6'),
        fonts: const IdentityFonts(display: 'Inter', body: 'Inter'),
        logo: const IdentityLogo(
          png: 'identity/logo.png',
          width: 1024,
          height: 1024,
        ),
      );
  const ProjectIdentityStore().save(project.path, identity);
  File('${project.path}/.brainiac/identity/fonts.json').writeAsStringSync(
    '{"display": {"family": "Inter", "source": "google"}, '
    '"body": {"family": "Inter", "source": "system"}}',
  );
}
