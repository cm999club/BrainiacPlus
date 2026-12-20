import 'dart:io';

import 'package:brainiac_plus/core/gateway/gateway_token_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  gatewayTokenRootTests();
  late Directory tmp;
  late Directory root;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gw_token_file');
    root = Directory('${tmp.path}/gateway');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  int mode(String path) => File(path).statSync().mode & 0x1ff;

  group('writeGatewayTokenFile', () {
    test('creates the folder 0700 and the file 0600', () async {
      await writeGatewayTokenFile('desktop.token', 'bpgw_abc', root: root);
      final f = File('${root.path}/desktop.token');
      expect(f.readAsStringSync(), 'bpgw_abc');
      expect(mode(f.path), 384); // 0600
      expect(mode(root.path), 448); // 0700
    });

    test(
      'two writes in a row leave one 0600 file and no temporaries',
      () async {
        await writeGatewayTokenFile('desktop.token', 'one', root: root);
        await writeGatewayTokenFile('desktop.token', 'two', root: root);
        final names = [for (final e in root.listSync()) e.path.split('/').last];
        expect(names, ['desktop.token']);
        expect(File('${root.path}/desktop.token').readAsStringSync(), 'two');
        expect(mode('${root.path}/desktop.token'), 384);
      },
    );

    test(
      'a link planted at the old temporary name is never followed',
      () async {
        root.createSync(recursive: true);
        final victim = File('${tmp.path}/thesis.txt')
          ..writeAsStringSync('years of work');
        Link('${root.path}/desktop.token.tmp').createSync(victim.path);
        await writeGatewayTokenFile('desktop.token', 'bpgw_abc', root: root);
        expect(victim.readAsStringSync(), 'years of work');
        expect(mode(victim.path), isNot(384));
        final f = File('${root.path}/desktop.token');
        expect(FileSystemEntity.isLinkSync(f.path), isFalse);
        expect(f.readAsStringSync(), 'bpgw_abc');
      },
    );

    test('a link planted at the target is replaced, not followed', () async {
      root.createSync(recursive: true);
      final victim = File('${tmp.path}/thesis.txt')
        ..writeAsStringSync('years of work');
      Link('${root.path}/desktop.token').createSync(victim.path);
      await writeGatewayTokenFile('desktop.token', 'bpgw_abc', root: root);
      expect(victim.readAsStringSync(), 'years of work');
      expect(
        FileSystemEntity.isLinkSync('${root.path}/desktop.token'),
        isFalse,
      );
      expect(File('${root.path}/desktop.token').readAsStringSync(), 'bpgw_abc');
    });

    test('a folder that is a link is refused', () async {
      final real = Directory('${tmp.path}/elsewhere')..createSync();
      Link(root.path).createSync(real.path);
      await expectLater(
        writeGatewayTokenFile('desktop.token', 'bpgw_abc', root: root),
        throwsA(isA<GatewayTokenFileException>()),
      );
      expect(real.listSync(), isEmpty);
    });

    test('a name with a path separator is refused', () async {
      await expectLater(
        writeGatewayTokenFile('../x', 'bpgw_abc', root: root),
        throwsA(isA<GatewayTokenFileException>()),
      );
    });

    test('a failed chmod leaves no token file behind', () async {
      await expectLater(
        writeGatewayTokenFile(
          'desktop.token',
          'bpgw_abc',
          root: root,
          chmod: (path, mode) async => mode != '600',
        ),
        throwsA(isA<GatewayTokenFileException>()),
      );
      expect(root.listSync(), isEmpty);
    });
  });

  group('readGatewayTokenFile', () {
    setUp(() => root.createSync(recursive: true));

    test('reads a regular file', () {
      File('${root.path}/t').writeAsStringSync('bpgw_abc\n');
      expect(readGatewayTokenFile('${root.path}/t'), 'bpgw_abc');
    });

    test('takes the first line, trimmed: a line appended below does not '
        'spoil it, and the shape is not checked', () {
      File('${root.path}/t').writeAsStringSync('  bpgw_abc \r\n- un fatto\n');
      expect(readGatewayTokenFile('${root.path}/t'), 'bpgw_abc');
      File('${root.path}/m').writeAsStringSync('EAAmeta-token\nx\n');
      expect(readGatewayTokenFile('${root.path}/m'), 'EAAmeta-token');
    });

    test('a tail past 4 KiB, or one that is not UTF-8, does not matter: only '
        'the first line is read and decoded', () {
      File('${root.path}/big').writeAsBytesSync([
        ...'bpgw_abc\n'.codeUnits,
        ...List.filled(10000, 0x61),
        0xFF,
        0xFE,
      ]);
      expect(readGatewayTokenFile('${root.path}/big'), 'bpgw_abc');
      File(
        '${root.path}/bad',
      ).writeAsBytesSync([...'bpgw_abc\n- '.codeUnits, 0xC3, 0x28, 0xFF]);
      expect(readGatewayTokenFile('${root.path}/bad'), 'bpgw_abc');
    });

    test('a first line that is not UTF-8 is no token', () {
      File('${root.path}/t').writeAsBytesSync([0x62, 0xFF, 0x0A]);
      expect(readGatewayTokenFile('${root.path}/t'), isNull);
    });

    test('null for an empty first line, inner whitespace or a NUL', () {
      for (final (i, body) in [
        '',
        '\n',
        '   \nbpgw_abc\n',
        'bpgw abc\n',
        'bpgw\tabc\n',
        'bpgw_a\u0000bc\n',
      ].indexed) {
        File('${root.path}/b$i').writeAsStringSync(body);
        expect(readGatewayTokenFile('${root.path}/b$i'), isNull, reason: '$i');
      }
    });

    test('null for a missing file', () {
      expect(readGatewayTokenFile('${root.path}/nope'), isNull);
    });

    test('null for a link', () {
      File('${tmp.path}/real').writeAsStringSync('x');
      Link('${root.path}/t').createSync('${tmp.path}/real');
      expect(readGatewayTokenFile('${root.path}/t'), isNull);
    });

    test('null for a file of 1 MiB', () {
      File('${root.path}/t').writeAsBytesSync(List.filled(1 << 20, 0x61));
      expect(readGatewayTokenFile('${root.path}/t'), isNull);
    });

    test('4 KiB is still read, one byte more is not', () {
      File('${root.path}/a').writeAsBytesSync(List.filled(4096, 0x61));
      File('${root.path}/b').writeAsBytesSync(List.filled(4097, 0x61));
      expect(readGatewayTokenFile('${root.path}/a'), hasLength(4096));
      expect(readGatewayTokenFile('${root.path}/b'), isNull);
    });

    test('null for a FIFO, without blocking', () {
      final r = Process.runSync('mkfifo', ['${root.path}/t']);
      expect(r.exitCode, 0);
      expect(readGatewayTokenFile('${root.path}/t'), isNull);
    });

    test('null for a folder', () {
      Directory('${root.path}/t').createSync();
      expect(readGatewayTokenFile('${root.path}/t'), isNull);
    });
  });
}

void gatewayTokenRootTests() {
  group('gatewayTokenRoot', () {
    test('uses HOME', () {
      expect(
        gatewayTokenRoot({'HOME': '/home/x'}).path,
        '/home/x/.brainiac/gateway',
      );
    });
    test('refuses a missing or empty HOME instead of falling back to /tmp', () {
      for (final env in [
        <String, String>{},
        {'HOME': ''},
      ]) {
        expect(
          () => gatewayTokenRoot(env),
          throwsA(
            isA<GatewayTokenFileException>().having(
              (e) => e.message,
              'message',
              contains('HOME'),
            ),
          ),
        );
      }
    });
  });
}
