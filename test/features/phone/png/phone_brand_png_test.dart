// PNG di revisione della pagina «Brand» del telefono, ogni parte. Solo a
// richiesta:
//   PHONE_PNG=<cartella> flutter test test/features/phone/png/phone_brand_png_test.dart
import 'dart:io';

import 'package:brainiac_plus/features/devices/phone_api/phone_brand.dart';
import 'package:brainiac_plus/features/phone/projects/phone_brand_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/brand_sample.dart';
import '../projects/phone_session_fakes.dart';
import 'phone_png_data.dart';
import 'phone_png_harness.dart';

void main() {
  final skip = phonePngSetup();

  /// Le risposte del computer vero, lette prima: sono lettura e disegno di
  /// file, fuori dall'orologio finto dei test.
  Future<FakeSessionClient> computer(
    WidgetTester tester, {
    bool empty = false,
  }) async {
    final client = pngClient();
    await tester.runAsync(() async {
      final dir = Directory.systemTemp.createTempSync('phone_brand_png');
      if (!empty) await seedBrand(dir);
      const api = PhoneBrand();
      final data = {...api.read(dir.path), 'canEdit': true};
      final images = <String, Map<String, Object?>>{};
      for (final part in ['logos', 'graphics']) {
        for (final f in (data[part] as Map)['files'] as List) {
          final path = (f as Map)['path'] as String;
          for (final large in [false, true]) {
            images['$large $path'] = await api.image(dir.path, {
              'path': path,
              'large': large,
            });
          }
        }
      }
      client.handlers['project.brand'] = (_) async => data;
      client.handlers['project.brand.image'] = (p) async =>
          images['${p['large'] == true} ${p['path']}']!;
      client.handlers['project.brand.set'] = (_) async => {
        ...data,
        'identity': {
          ...data['identity'] as Map,
          'tagline': 'Allenati meglio, ogni giorno insieme',
        },
        'rev': 'x',
      };
      dir.deleteSync(recursive: true);
    });
    return client;
  }

  Future<void> draw(
    WidgetTester tester,
    String name, {
    double height = 844,
    bool empty = false,
    Future<void> Function(WidgetTester)? prepare,
  }) async => drawPhone(
    tester,
    name: name,
    client: await computer(tester, empty: empty),
    height: height,
    pushed: true,
    child: const PhoneBrandScreen(
      project: '/work/palestra-pro',
      projectName: 'Palestra Pro',
    ),
    prepare: prepare,
  );

  Future<void> tap(WidgetTester t, String key) async {
    await t.tap(find.byKey(ValueKey(key)));
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('brand', skip: skip, (tester) async {
    await draw(
      tester,
      'brand',
      height: 1720,
      prepare: (t) async {
        await t.enterText(
          find.byKey(const ValueKey('phone-brand-tagline')),
          'Allenati meglio, ogni giorno insieme',
        );
        await t.pump(PhoneBrandScreen.saveDelay);
        FocusManager.instance.primaryFocus?.unfocus();
      },
    );
  });

  for (final (part, height) in [
    ('colors', 1900.0),
    ('fonts', 1500.0),
    ('logo', 1250.0),
    ('graphics', 900.0),
  ]) {
    testWidgets('brand-$part', skip: skip, (tester) async {
      await draw(
        tester,
        'brand-$part',
        height: height,
        prepare: (t) => tap(t, 'phone.brand.$part'),
      );
    });
  }

  testWidgets('brand-immagine', skip: skip, (tester) async {
    await draw(
      tester,
      'brand-immagine',
      prepare: (t) async {
        await tap(t, 'phone.brand.graphics');
        await tap(t, 'phone.brand.file.identity/graphics/post-apertura.png');
        await t.pump(const Duration(milliseconds: 400));
      },
    );
  });

  testWidgets('brand-vuoto', skip: skip, (tester) async {
    await draw(tester, 'brand-vuoto', empty: true);
  });
}
