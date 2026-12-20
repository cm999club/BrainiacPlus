import 'dart:io';

import 'package:brainiac_plus/core/services/env_vault/env_vault_key_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shape-valid fakes: not real keys.
final _secret = 'AGE-SECRET-KEY-1${'QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L' * 2}'
    .substring(0, 74);
final _public = 'age1${'qpzry9x8gf2tvdw0s3jn54khce6mua7l' * 2}'.substring(
  0,
  62,
);

void main() {
  late Directory home;
  late EnvVaultKeyStore store;

  setUp(() {
    home = Directory.systemTemp.createTempSync('vault_key');
    store = EnvVaultKeyStore(home: home.path);
  });
  tearDown(() => home.deleteSync(recursive: true));

  test('il percorso', () {
    expect(
      store.file.path,
      '${home.path}/.brainiac/env_vault/brainiac-env-key.txt',
    );
    expect(kEnvVaultKeyFileName, 'brainiac-env-key.txt');
  });

  test('write then read, private, no temporary file left', () async {
    expect(store.exists, isFalse);
    expect(store.readText(), isNull);
    await store.write('$_secret\n');
    expect(store.exists, isTrue);
    expect(store.readText(), '$_secret\n');
    expect(store.dir.statSync().mode & 0x1ff, 0x1c0);
    expect(store.file.statSync().mode & 0x1ff, 0x180);
    expect(store.dir.listSync().map((e) => e.path), [store.file.path]);
  });

  test('never overwrites', () async {
    await store.write('first\n');
    await expectLater(store.write('second\n'), throwsA(isA<KeyAlreadyThere>()));
    expect(store.readText(), 'first\n');
  });

  test('a link at the key path is refused and not read', () async {
    final elsewhere = File('${home.path}/elsewhere.txt')
      ..writeAsStringSync('not the key');
    store.dir.createSync(recursive: true);
    Link(store.file.path).createSync(elsewhere.path);
    expect(store.readText(), isNull);
    await expectLater(
      store.write('$_secret\n'),
      throwsA(isA<KeyAlreadyThere>()),
    );
    expect(elsewhere.readAsStringSync(), 'not the key');
  });

  test('a key folder that is a link is neither written nor read', () async {
    final elsewhere = Directory('${home.path}/project-folder')..createSync();
    Directory('${home.path}/.brainiac').createSync(recursive: true);
    Link(store.dir.path).createSync(elsewhere.path);
    await expectLater(
      store.write('$_secret\n'),
      throwsA(isA<FileSystemException>()),
    );
    expect(elsewhere.listSync(), isEmpty);
    File('${elsewhere.path}/brainiac-env-key.txt').writeAsStringSync('planted');
    expect(store.readText(), isNull);
  });

  test('an old temporary link left behind is not followed', () async {
    final target = File('${home.path}/target.txt')..writeAsStringSync('t');
    store.dir.createSync(recursive: true);
    Link('${store.file.path}.tmp').createSync(target.path);
    await store.write('$_secret\n');
    expect(target.readAsStringSync(), 't');
    expect(store.readText(), '$_secret\n');
  });

  // Post-merge review vault-1: the key is written through the descriptor
  // that created its temporary file, never by path a second time.
  // Review of 90b28ea0, vault2-key-temp-leftover: once a key exists, a
  // write stops before replaceFileSafely, so its sweep never came. A crash
  // leftover goes at the next read or refused write, once a minute old.
  test('a temporary key a crash left goes once a minute old', () async {
    await store.write('$_secret\n');
    final old = File('${store.dir.path}/$kEnvVaultKeyFileName.brainiac-tmp-old')
      ..writeAsStringSync('$_secret\n');
    old.setLastModifiedSync(
      DateTime.now().subtract(const Duration(minutes: 5)),
    );
    final fresh = File(
      '${store.dir.path}/$kEnvVaultKeyFileName.brainiac-tmp-fresh',
    )..writeAsStringSync('$_secret\n');
    await expectLater(
      store.write('$_secret\n'),
      throwsA(isA<KeyAlreadyThere>()),
    );
    expect(old.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
    fresh.setLastModifiedSync(
      DateTime.now().subtract(const Duration(minutes: 5)),
    );
    expect(store.readText(), '$_secret\n');
    expect(fresh.existsSync(), isFalse);
  });

  group('written by handle', () {
    test('a link swapped in for the temporary key never receives it', () async {
      final victim = File('${home.path}/victim.txt')..writeAsStringSync('v\n');
      Process.runSync('chmod', ['600', victim.path]);
      final racing = EnvVaultKeyStore(
        home: home.path,
        onTemp: (tmp) {
          tmp.deleteSync();
          Link(tmp.path).createSync(victim.path);
        },
      );
      await expectLater(
        racing.write('$_secret\n'),
        throwsA(isA<FileSystemException>()),
      );
      expect(victim.readAsStringSync(), 'v\n');
      expect(victim.statSync().mode & 0x1ff, 0x180);
      expect(racing.readText(), isNull);
    });

    test('a key put there meanwhile is never replaced', () async {
      final racing = EnvVaultKeyStore(
        home: home.path,
        onTemp: (_) => File(store.file.path).writeAsStringSync('first\n'),
      );
      await expectLater(
        racing.write('$_secret\n'),
        throwsA(isA<KeyAlreadyThere>()),
      );
      expect(store.readText(), 'first\n');
      expect(store.dir.listSync().map((e) => e.path), [store.file.path]);
    });
  });

  group('pasted forms', () {
    test('a key, with spaces, a newline, or the whole file', () {
      expect(pastedKeyProblem('  $_secret\n'), isNull);
      expect(
        pastedKeyProblem(
          '# created: 2026-11-23T22:00:00+01:00\n'
          '# public key: $_public\n'
          '$_secret\n',
        ),
        isNull,
      );
      expect(pastedKeyProblem(_secret.toLowerCase()), isNull);
    });

    // Post-merge review F1: an obscured field is one line; the file's
    // lines arrive glued, and the key in them still counts.
    test('the whole file glued on one line', () {
      final glued =
          '# created: 2026-11-23T22:00:00+01:00'
          '# public key: $_public'
          '$_secret';
      expect(pastedKeyProblem(glued), isNull);
      expect(pastedSecretKey(glued), _secret);
      expect(
        pastedSecretKey(identityFileFor(_secret).replaceAll('\n', '')),
        _secret,
      );
      expect(pastedSecretKey('  ${_secret.toLowerCase()}\n'), _secret);
      // One character more is not that key.
      expect(pastedSecretKey('${_secret}q'), isNull);
      expect(pastedSecretKey(_public), isNull);
    });

    test('a public key, or anything else, is refused with a reason', () {
      expect(
        pastedKeyProblem(_public),
        'Questa è la parte pubblica (age1…): serve la chiave segreta, '
        'AGE-SECRET-KEY-1…',
      );
      expect(
        pastedKeyProblem('ciao'),
        'Non è una chiave di age: deve cominciare con AGE-SECRET-KEY-1',
      );
      expect(pastedKeyProblem(''), isNotNull);
    });

    test('identityFileFor', () {
      expect(
        identityFileFor(_secret),
        '# chiave della copia cifrata del .env (BrainiacPlus)\n$_secret\n',
      );
    });
  });
}
