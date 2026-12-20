import 'dart:io';

import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:brainiac_plus/features/phone/phone_tool_host.dart';
import 'package:flutter_test/flutter_test.dart';

/// Quello che l'agente del PC può fare sul telefono: solo dentro la
/// cartella privata dell'app. Ogni percorso viene da fuori e non è fidato.
void main() {
  late Directory root;
  late PhoneToolHost host;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('phone_host_');
    host = PhoneToolHost(
      root: () async => root,
      deviceName: () async => 'Pixel',
    );
  });
  tearDown(() => root.delete(recursive: true));

  Future<PhoneApiException> failure(
    String method,
    Map<String, Object?> p,
  ) async {
    try {
      await host.handle(method, p);
    } on PhoneApiException catch (e) {
      return e;
    }
    fail('$method $p non doveva riuscire');
  }

  test('phone.info: chi è il telefono e dove lavora', () async {
    final r = await host.handle('phone.info', {});
    expect(r['name'], 'Pixel');
    expect(r['platform'], Platform.operatingSystem);
    expect(r['workspace'], 'cartella privata dell\'app');
    expect(r['files'], 0);
    expect(r.containsKey('path'), isFalse, reason: 'il percorso vero non esce');
  });

  test('write poi list poi read: il giro dei file', () async {
    final w = await host.handle('phone.write', {
      'path': 'note/oggi.txt',
      'content': 'ciao dal PC',
    });
    expect(w, {'path': 'note/oggi.txt', 'bytes': 11});

    final top = await host.handle('phone.list', {});
    expect(top['entries'], [
      {'name': 'note', 'type': 'dir'},
    ]);
    final sub = await host.handle('phone.list', {'path': 'note'});
    expect(sub['entries'], [
      {'name': 'oggi.txt', 'type': 'file', 'size': 11},
    ]);

    final r = await host.handle('phone.read', {'path': 'note/oggi.txt'});
    expect(r, {
      'path': 'note/oggi.txt',
      'content': 'ciao dal PC',
      'truncated': false,
    });
    expect((await host.handle('phone.info', {}))['files'], 1);
  });

  test(
    'un percorso fuori dalla cartella: badPath, niente scritto né letto',
    () async {
      File('${root.parent.path}/fuori.txt').writeAsStringSync('segreto');
      addTearDown(() => File('${root.parent.path}/fuori.txt').deleteSync());
      for (final path in [
        '../fuori.txt',
        '../../etc/passwd',
        '/etc/passwd',
        'a/../../fuori.txt',
        '..',
        'a/./../../x',
        '\\..\\x',
        '',
      ]) {
        expect(
          (await failure('phone.read', {'path': path})).code,
          'badPath',
          reason: path,
        );
        expect(
          (await failure('phone.write', {'path': path, 'content': 'x'})).code,
          'badPath',
          reason: path,
        );
      }
      expect(
        File('${root.parent.path}/fuori.txt').readAsStringSync(),
        'segreto',
      );
    },
  );

  test('un collegamento simbolico che esce non porta fuori', () async {
    final outside = await Directory.systemTemp.createTemp('phone_outside_');
    addTearDown(() => outside.delete(recursive: true));
    File('${outside.path}/s.txt').writeAsStringSync('segreto');
    Link('${root.path}/via').createSync(outside.path);
    expect(
      (await failure('phone.read', {'path': 'via/s.txt'})).code,
      'badPath',
    );
    expect(
      (await failure('phone.write', {
        'path': 'via/n.txt',
        'content': 'x',
      })).code,
      'badPath',
    );
    expect(File('${outside.path}/n.txt').existsSync(), isFalse);
  });

  test('un file che non c\'è: notFound; una cartella al posto di un file: '
      'notAFile', () async {
    expect((await failure('phone.read', {'path': 'no.txt'})).code, 'notFound');
    await host.handle('phone.write', {'path': 'd/x.txt', 'content': 'x'});
    expect((await failure('phone.read', {'path': 'd'})).code, 'notAFile');
    expect((await failure('phone.list', {'path': 'no'})).code, 'notFound');
  });

  test(
    'le dimensioni hanno un tetto: leggere tronca, scrivere rifiuta',
    () async {
      final big = 'a' * (PhoneToolHost.maxReadChars + 500);
      File('${root.path}/big.txt').writeAsStringSync(big);
      final r = await host.handle('phone.read', {'path': 'big.txt'});
      expect((r['content'] as String).length, PhoneToolHost.maxReadChars);
      expect(r['truncated'], isTrue);

      final e = await failure('phone.write', {
        'path': 'x.txt',
        'content': 'b' * (PhoneToolHost.maxWriteChars + 1),
      });
      expect(e.code, 'tooLarge');
      expect(File('${root.path}/x.txt').existsSync(), isFalse);
    },
  );

  test('un elenco lungo si ferma al tetto e lo dice', () async {
    for (var i = 0; i < PhoneToolHost.maxListEntries + 5; i++) {
      File('${root.path}/f$i.txt').writeAsStringSync('');
    }
    final r = await host.handle('phone.list', {});
    expect((r['entries'] as List).length, PhoneToolHost.maxListEntries);
    expect(r['truncated'], isTrue);
  });

  test('parametri che non sono stringhe: badPath / badText', () async {
    expect((await failure('phone.read', {'path': 7})).code, 'badPath');
    expect(
      (await failure('phone.write', {'path': 'a.txt', 'content': 7})).code,
      'badText',
    );
  });

  test('un metodo che non esiste: unknownMethod', () async {
    expect((await failure('phone.shell', {'cmd': 'ls'})).code, 'unknownMethod');
  });

  group('phone.screen', () {
    test('senza fotografo: noScreen, e niente segno', () async {
      expect((await failure('phone.screen', {})).code, 'noScreen');
    });

    test(
      'la fotografia in base64, larghezza nei limiti, segno acceso',
      () async {
        final asked = <int>[];
        var watched = 0;
        final h = PhoneToolHost(
          root: () async => root,
          captureScreen: (w) async {
            asked.add(w);
            return (png: [1, 2, 3], width: w, height: w * 2);
          },
          onScreenWatched: () => watched++,
        );
        final r = await h.handle('phone.screen', {'width': 4000});
        expect(asked, [PhoneToolHost.maxScreenWidth]);
        expect(r['png'], 'AQID');
        expect(r['width'], PhoneToolHost.maxScreenWidth);
        expect(r['height'], PhoneToolHost.maxScreenWidth * 2);
        expect(watched, 1);
        await h.handle('phone.screen', {'width': 'x'});
        expect(asked.last, 360);
        await h.handle('phone.screen', {'width': 3});
        expect(asked.last, PhoneToolHost.minScreenWidth);
      },
    );

    test('schermo non pronto: noScreen, e il segno resta spento', () async {
      var watched = 0;
      host = PhoneToolHost(
        root: () async => root,
        captureScreen: (_) async => null,
        onScreenWatched: () => watched++,
      );
      expect((await failure('phone.screen', {})).code, 'noScreen');
      expect(watched, 0);
    });
  });

  test('phone.info porta i dettagli, e un guasto non la ferma', () async {
    final h = PhoneToolHost(
      root: () async => root,
      details: () async => {'model': 'Pixel 8', 'android': '15'},
    );
    expect((await h.handle('phone.info', {}))['details'], {
      'model': 'Pixel 8',
      'android': '15',
    });
    final broken = PhoneToolHost(
      root: () async => root,
      details: () async => throw StateError('no'),
    );
    expect((await broken.handle('phone.info', {}))['details'], isEmpty);
    expect(
      (await host.handle('phone.info', {})).containsKey('details'),
      isFalse,
    );
  });
}
