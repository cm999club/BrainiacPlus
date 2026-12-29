import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/setup/io/setup_process.dart';
import 'package:brainiac_plus/core/setup/io/zip_entry.dart';
import 'package:brainiac_plus/core/setup/setup_files.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

/// A zip with one entry, stored or deflated, as a wheel is.
Uint8List _zip(String name, List<int> content, {bool deflate = false}) {
  final body = deflate ? ZLibEncoder(raw: true).convert(content) : content;
  List<int> n(int v, int size) => [
    for (var i = 0; i < size; i++) (v >> (8 * i)) & 0xff,
  ];
  final common = [
    ...n(deflate ? 8 : 0, 2),
    ...n(0, 4),
    ...n(0, 4),
    ...n(body.length, 4),
    ...n(content.length, 4),
    ...n(name.length, 2),
  ];
  final local = [
    ...n(0x04034b50, 4),
    ...n(20, 2),
    ...n(0, 2),
    ...common,
    ...n(0, 2),
    ...utf8.encode(name),
    ...body,
  ];
  final central = [
    ...n(0x02014b50, 4),
    ...n(20, 2),
    ...n(20, 2),
    ...n(0, 2),
    ...common,
    ...n(0, 2),
    ...n(0, 2),
    ...n(0, 2),
    ...n(0, 2),
    ...n(0, 4),
    ...n(0, 4),
    ...utf8.encode(name),
  ];
  return Uint8List.fromList([
    ...local,
    ...central,
    ...n(0x06054b50, 4),
    ...n(0, 4),
    ...n(1, 2),
    ...n(1, 2),
    ...n(central.length, 4),
    ...n(local.length, 4),
    ...n(0, 2),
  ]);
}

void main() {
  test('the program inside a wheel comes out as it was', () {
    final content = utf8.encode('programma ' * 200);
    for (final deflate in [false, true]) {
      final zip = _zip('uv.data/scripts/uv', content, deflate: deflate);
      expect(readZipEntry(zip, '/scripts/uv'), content);
      expect(readZipEntry(zip, '/scripts/altro'), isNull);
    }
    expect(readZipEntry(Uint8List(10), 'x'), isNull);
  });

  test('the percentage of a progress bar', () {
    expect(percentIn('######      42.5%'), closeTo(0.425, 1e-9));
    expect(percentIn('100%'), 1);
    expect(percentIn('nessuna'), isNull);
    expect(percentIn('250%'), isNull);
  });

  group('running a program', () {
    test('feeds it, reads its lines and its exit', () async {
      final lines = <String>[];
      final r = await runSetupProcess(
        '/bin/sh',
        const ['-s'],
        stdin: 'printf "10%%\\r20%%\\n"; echo male >&2; exit 3',
        onLine: lines.add,
      );
      expect(r.exitCode, 3);
      expect(lines, containsAll(['10%', '20%', 'male']));
      expect(r.tail, contains('male'));
    });

    test('«Annulla» stops it', () async {
      final cancel = SetupCancel();
      final run = runSetupProcess('/bin/sleep', const ['30'], cancel: cancel);
      Future<void>.delayed(const Duration(milliseconds: 100), cancel.ask);
      await expectLater(run, throwsA(isA<SetupCancelled>()));
    });
  }, skip: Platform.isWindows ? 'no /bin/sh' : false);

  group('downloading a file', () {
    late HttpServer server;
    late Directory dir;
    final content = List.generate(200000, (i) => i % 251);
    final hash = sha256.convert(content).toString();
    final ranges = <String?>[];

    setUp(() async {
      ranges.clear();
      dir = Directory.systemTemp.createTempSync('setup_fetch');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final range = request.headers.value('range');
        ranges.add(range);
        var from = 0;
        if (range != null) {
          from = int.parse(RegExp(r'\d+').stringMatch(range)!);
          request.response.statusCode = HttpStatus.partialContent;
        }
        if (request.uri.path == '/manca') {
          request.response.statusCode = HttpStatus.notFound;
        } else {
          request.response.add(content.sublist(from));
        }
        await request.response.close();
      });
    });
    tearDown(() async {
      await server.close(force: true);
      dir.deleteSync(recursive: true);
    });

    SetupFile file({String path = '/f', String? sha}) => SetupFile(
      'http://127.0.0.1:${server.port}$path',
      bytes: content.length,
      sha256: sha ?? hash,
    );

    test('puts it in place, saying how far', () async {
      var last = 0;
      final path = '${dir.path}/a/f';
      await fetchSetupFile(file(), path, onProgress: (d, _) => last = d);
      expect(File(path).readAsBytesSync(), content);
      expect(last, content.length);
      // Already there and right: not asked again.
      await fetchSetupFile(file(), path);
      expect(ranges, [null]);
    });

    test('resumes from where it stopped', () async {
      final path = '${dir.path}/f';
      File('$path.part').writeAsBytesSync(content.sublist(0, 50000));
      await fetchSetupFile(file(), path);
      expect(ranges, ['bytes=50000-']);
      expect(File(path).readAsBytesSync(), content);
    });

    test('throws away what is not the expected file', () async {
      final path = '${dir.path}/f';
      await expectLater(
        fetchSetupFile(file(sha: '0' * 64), path),
        throwsA(isA<SetupFailure>()),
      );
      expect(dir.listSync(), isEmpty);
    });

    test('says why when the site refuses', () async {
      await expectLater(
        fetchSetupFile(file(path: '/manca'), '${dir.path}/f'),
        throwsA(
          isA<SetupFailure>().having(
            (e) => e.message,
            'message',
            contains('404'),
          ),
        ),
      );
    });

    test('never writes through a link', () async {
      final victim = File('${dir.path}/altro')..writeAsStringSync('mio');
      Link('${dir.path}/f').createSync(victim.path);
      await expectLater(
        fetchSetupFile(file(), '${dir.path}/f'),
        throwsA(isA<SetupFailure>()),
      );
      expect(victim.readAsStringSync(), 'mio');
    }, skip: Platform.isWindows ? 'links need a privilege' : false);
  });
}
