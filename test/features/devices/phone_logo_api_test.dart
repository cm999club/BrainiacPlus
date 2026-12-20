import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/logo_raster.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un PNG 1 × 1 vero (firma, IHDR, dati): il raster lo decodifica.
final _png1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

/// Una firma PNG con IHDR che dichiara [w] × [h] e niente pixel: l'intestazione
/// dice la dimensione, il decodificatore no.
Uint8List _header(int w, int h) {
  final b = Uint8List(33);
  b.setRange(0, 8, [137, 80, 78, 71, 13, 10, 26, 10]);
  b.setRange(8, 12, [0, 0, 0, 13]);
  b.setRange(12, 16, [73, 72, 68, 82]);
  final d = ByteData.sublistView(b);
  d.setUint32(16, w);
  d.setUint32(20, h);
  b[24] = 8;
  b[25] = 6;
  return b;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PhoneSessionApi api;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('phone_logo_');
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
    );
  });
  tearDown(() => root.delete(recursive: true));

  Directory identityDir() =>
      Directory('${root.path}/.brainiac/identity')..createSync(recursive: true);

  test('project.logo: miniatura PNG ricodificata, con proporzione, senza '
      'percorsi', () async {
    File('${identityDir().path}/logo.png').writeAsBytesSync(_png1x1);
    final r = await api.handle('project.logo', {'project': root.path});
    final logo = r['logo'] as Map<String, Object?>;
    expect(logo['contentType'], 'image/png');
    expect(logo['width'], 1);
    expect(logo['height'], 1);
    final bytes = base64Decode(logo['base64'] as String);
    expect(bytes.take(8).toList(), [137, 80, 78, 71, 13, 10, 26, 10]);
    expect(logo.keys, isNot(contains('path')));
  });

  test('un\'intestazione che dichiara troppi pixel: tooLarge, nessuna '
      'decodifica', () async {
    File(
      '${identityDir().path}/logo.png',
    ).writeAsBytesSync(_header(30000, 30000));
    final r = await api.handle('project.logo', {'project': root.path});
    expect(r, {'logo': null, 'tooLarge': true});
  });

  test('larghezza o altezza zero: nessun logo', () async {
    File('${identityDir().path}/logo.png').writeAsBytesSync(_header(0, 80));
    expect(await api.handle('project.logo', {'project': root.path}), {
      'logo': null,
    });
  });

  test(
    'un file con firma PNG ma dati rotti: nessun logo, nessuna eccezione',
    () async {
      File('${identityDir().path}/logo.png').writeAsBytesSync(_header(4, 4));
      expect(await api.handle('project.logo', {'project': root.path}), {
        'logo': null,
      });
    },
  );

  test('un file oltre il tetto di lettura: tooLarge senza leggerlo', () async {
    final big = Uint8List(LogoRaster.maxInputBytes + 1)
      ..setRange(0, 8, _png1x1);
    File('${identityDir().path}/logo.png').writeAsBytesSync(big);
    final r = await api.handle('project.logo', {'project': root.path});
    expect(r, {'logo': null, 'tooLarge': true});
  });

  test(
    'senza logo PNG, con un file che non è PNG, o un link: nessun logo',
    () async {
      expect(await api.handle('project.logo', {'project': root.path}), {
        'logo': null,
      });
      File('${identityDir().path}/logo.png').writeAsStringSync('non è un png');
      expect(await api.handle('project.logo', {'project': root.path}), {
        'logo': null,
      });
      File('${identityDir().path}/logo.png').deleteSync();
      final outside = File('${root.path}/fuori.png')..writeAsBytesSync(_png1x1);
      Link('${identityDir().path}/logo.png').createSync(outside.path);
      expect(await api.handle('project.logo', {'project': root.path}), {
        'logo': null,
      });
    },
  );

  test('chat libera: nessun logo', () async {
    expect(await api.handle('project.logo', {'project': null}), {'logo': null});
  });
}
