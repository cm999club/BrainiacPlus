import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/logo_raster.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_model.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_store.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_brand.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/brand_sample.dart';
import '../../support/delete_temp_folder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const store = ProjectIdentityStore();
  late Directory root;
  late PhoneSessionApi api;
  late List<String> saved;

  LinkedDevice phone({bool legacy = false}) => LinkedDevice(
    id: 'tel',
    name: 'telefono',
    platform: DevicePlatform.android,
    token: 'ABCD2345',
    pairedAt: DateTime(2026, 10, 1),
    legacy: legacy,
  );

  setUp(() {
    root = Directory.systemTemp.createTempSync('phone_brand_');
    saved = [];
    api = PhoneSessionApi(
      projects: () async => [
        WorkspaceProject(
          name: 'rete7',
          path: root.path,
          hasLib: true,
          kind: ProjectKind.flutter,
        ),
      ],
      chatsDir: () async => root,
      brand: PhoneBrand(onSaved: saved.add),
    );
  });
  tearDown(() => deleteTempFolder(root));

  Future<Map<String, Object?>> read() =>
      api.handle('project.brand', {'project': root.path});

  Future<Map<String, Object?>> set(
    Map<String, Object?> changes, {
    String? rev,
    LinkedDevice? by,
  }) async => api.setBrand({
    'project': root.path,
    'rev': rev ?? (await read())['rev'],
    'set': changes,
  }, by: by ?? phone());

  Matcher refused(String code) =>
      throwsA(isA<PhoneApiError>().having((e) => e.code, 'code', code));

  test('i file, il logo principale, il contrasto e a che punto è', () async {
    await seedBrand(root);
    final r = await read();
    expect((r['identity'] as Map)['name'], 'Palestra Pro');
    expect(r['contrast'], 'aaa');
    expect(r['applied'], 'never');
    final logos = r['logos'] as Map;
    expect(logos['count'], 4);
    expect(
      [
        for (final f in logos['files'] as List)
          if ((f as Map)['main'] == true) f['path'],
      ],
      ['identity/logo.png'],
    );
    expect((r['graphics'] as Map)['count'], 4);
    // Va nel messaggio così com'è, senza percorsi del computer.
    expect(jsonEncode(r), isNot(contains(root.path)));
  });

  test('un\'immagine arriva in PNG, piccola o grande, SVG compreso', () async {
    await seedBrand(root);
    for (final (path, large, side) in [
      ('identity/graphics/storia-corso.png', false, 256),
      ('identity/graphics/storia-corso.png', true, 900),
      ('identity/logos/segno.svg', false, 256),
    ]) {
      final r = await api.handle('project.brand.image', {
        'project': root.path,
        'path': path,
        if (large) 'large': true,
      });
      final image = r['image'] as Map;
      expect(image['height'], side, reason: path);
      expect(
        await LogoRaster.declaredSize(base64Decode(image['base64'] as String)),
        (width: image['width'], height: image['height']),
      );
    }
  });

  test('solo i file del brand: niente percorsi inventati né link', () async {
    await seedBrand(root);
    File('${root.path}/segreto.png').writeAsBytesSync([1]);
    Link(
      '${root.path}/.brainiac/identity/graphics/fuori.png',
    ).createSync('${root.path}/segreto.png');
    for (final path in [
      'identity/../../segreto.png',
      '${root.path}/segreto.png',
      'identity.json',
      'identity/graphics/non-c-e.png',
      null,
      7,
    ]) {
      await expectLater(
        api.handle('project.brand.image', {'project': root.path, 'path': path}),
        refused('gone'),
      );
    }
    Object? image;
    try {
      image = (await api.handle('project.brand.image', {
        'project': root.path,
        'path': 'identity/graphics/fuori.png',
      }))['image'];
    } on PhoneApiError catch (_) {}
    expect(image, isNull);
  });

  test('cambia solo i campi mandati, e lo dice a chi la mostra', () async {
    await seedBrand(root);
    final before = store.load(root.path)!;
    final r = await set({
      'name': ' Palestra Max ',
      'accent': null,
      'schemes': 'dark',
      'colors': {
        'text': {'dark': '#ffffff'},
      },
      'fonts': {'mono': 'Fira Code', 'body': null},
    });
    final now = store.load(root.path)!;
    expect(now.name, 'Palestra Max');
    expect(now.tagline, before.tagline);
    expect(now.accent, isNull);
    expect(now.secondary, before.secondary);
    expect(now.schemes, ColorSchemes.dark);
    expect(now.text.dark.hex, '#FFFFFF');
    expect(now.text.light, before.text.light);
    expect(now.fonts.display, 'Inter');
    expect(now.fonts.body, isNull);
    expect(now.fonts.mono, 'Fira Code');
    expect(now.logo?.png, before.logo?.png);
    expect((r['identity'] as Map)['name'], 'Palestra Max');
    expect(r['rev'], isNot(''));
    expect(saved, [root.path]);
  });

  test(
    'crea il brand da nome e colore, e dal primario trova gli altri',
    () async {
      expect((await read())['identity'], isNull);
      await expectLater(set({'name': 'Zeta'}), refused('badValue'));
      await set({'name': 'Zeta', 'primary': '#F97316'});
      final first = store.load(root.path)!;
      expect(first.secondary, isNotNull);
      await set({'primary': '#2563EB', 'suggest': true});
      final next = store.load(root.path)!;
      expect(next.primary.hex, '#2563EB');
      expect(next.secondary, isNot(first.secondary));
    },
  );

  test('se il file è cambiato sul computer non lo copre', () async {
    await seedBrand(root);
    final rev = (await read())['rev'] as String;
    store.save(
      root.path,
      store.load(root.path)!.copyWith(tagline: 'Scritta dal PC'),
    );
    await expectLater(set({'name': 'X'}, rev: rev), refused('changed'));
    expect(store.load(root.path)!.tagline, 'Scritta dal PC');
    expect(store.load(root.path)!.name, 'Palestra Pro');
    expect(saved, isEmpty);
  });

  test('un valore che non va bene rifiuta tutto', () async {
    await seedBrand(root);
    final file = File('${root.path}/.brainiac/identity.json');
    final text = file.readAsStringSync();
    for (final bad in <Map<String, Object?>>[
      {},
      {'logo': 'x'},
      {'name': ''},
      {'name': 'x' * 61},
      {'name': 7},
      {'primary': 'rosso'},
      {'primary': null},
      {'secondary': '#12'},
      {'schemes': 'viola'},
      {
        'colors': {'bordo': <String, Object?>{}},
      },
      {
        'fonts': {'body': '<script>'},
      },
    ]) {
      await expectLater(set({...bad}), refused('badValue'), reason: '$bad');
    }
    expect(file.readAsStringSync(), text);
  });

  test('un identity.json rotto non si tocca', () async {
    final file = File('${root.path}/.brainiac/identity.json')
      ..parent.createSync()
      ..writeAsStringSync('{');
    expect((await read())['unreadable'], isTrue);
    await expectLater(
      set({'name': 'X', 'primary': '#000000'}),
      refused('unreadable'),
    );
    expect(file.readAsStringSync(), '{');
  });

  test('un telefono scollegato o di prima dei token non scrive', () async {
    await seedBrand(root);
    await expectLater(
      api.setBrand({
        'project': root.path,
        'set': {'name': 'X'},
      }, by: null),
      refused('refused'),
    );
    await expectLater(
      set({'name': 'X'}, by: phone(legacy: true)),
      refused('refused'),
    );
    expect(store.load(root.path)!.name, 'Palestra Pro');
  });
}
