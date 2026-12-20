import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:brainiac_plus/core/services/env_vault/age_cli.dart';
import 'package:brainiac_plus/core/services/env_vault/env_vault.dart';
import 'package:brainiac_plus/core/services/env_vault/env_vault_key_store.dart';
import 'package:brainiac_plus/core/services/env_vault/vault_git_ops.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shape-valid fakes, two people: not real keys.
String _key(String fill) => 'AGE-SECRET-KEY-1${fill * 58}';
String _pub(String fill) => 'age1${fill * 58}';
final _mine = _key('Q');
final _minePub = _pub('q');
final _theirs = _key('P');
final _theirsPub = _pub('p');

/// A fake `age`: «encrypts» by writing the recipient and the base64 of the
/// plaintext under the armor header; «decrypts» only when the identity
/// file's key belongs to that recipient.
class _Age {
  bool installed = true;
  int encryptions = 0;

  /// When set, the first encryption waits for it.
  Completer<void>? holdFirst;

  static String? _recipientOf(String identity) {
    if (identity.contains(_mine)) return _minePub;
    if (identity.contains(_theirs)) return _theirsPub;
    return null;
  }

  static String sealFor(String recipient, List<int> plain) =>
      '-----BEGIN AGE ENCRYPTED FILE-----\n$recipient\n'
      '${base64Encode(plain)}\n-----END AGE ENCRYPTED FILE-----\n';

  Future<AgeResult> call(
    String exe,
    List<String> args, {
    List<int>? input,
  }) async {
    AgeResult ok(List<int> out) =>
        AgeResult(exitCode: 0, stdout: out, stderr: '');
    AgeResult fail(String err) =>
        AgeResult(exitCode: 1, stdout: const [], stderr: err);
    if (!installed) {
      return const AgeResult(exitCode: 127, stdout: [], stderr: '');
    }
    if (exe == 'age' && args.first == '--version') return ok(utf8.encode('v1'));
    if (exe == 'age-keygen' && args.join(' ') == '-y') {
      final r = _recipientOf(utf8.decode(input!));
      return r == null ? fail('age-keygen: error') : ok(utf8.encode('$r\n'));
    }
    if (exe == 'age' && args.first == '-e') {
      encryptions++;
      if (encryptions == 1) await holdFirst?.future;
      return ok(utf8.encode(sealFor(args.last, input!)));
    }
    if (exe == 'age' && args.first == '-d') {
      final identity = File(args[2]).readAsStringSync();
      final lines = const LineSplitter().convert(utf8.decode(input!));
      if (lines.length < 3) return fail('age: error: bad header');
      if (lines[1] != _recipientOf(identity)) {
        return fail('age: error: no identity matched any of the recipients');
      }
      return ok(base64Decode(lines[2]));
    }
    return fail('age: error: unexpected');
  }
}

class _Git implements VaultGitOps {
  bool repo = true;
  bool ignored = false;
  bool ignoredAfterAppend = false;
  bool changes = true;
  int appends = 0;

  @override
  Future<bool> isRepo(String dir) async => repo;

  @override
  Future<bool> isIgnored(String dir, String name) async =>
      appends > 0 ? ignoredAfterAppend : ignored;

  @override
  Future<bool> hasChanges(String dir, String name) async => changes;

  @override
  Future<void> appendGitignore(String dir, List<String> lines) async {
    appends++;
    expect(lines, kEnvCopyUnignoreLines);
  }
}

void main() {
  late Directory project;
  late Directory home;
  late _Age age;
  late _Git git;
  late EnvVaultKeyStore keys;
  late EnvVault vault;

  File envFile() => File('${project.path}/.env');
  File copyFile() => File('${project.path}/.env.age');

  setUp(() {
    project = Directory.systemTemp.createTempSync('vault_project');
    home = Directory.systemTemp.createTempSync('vault_home');
    age = _Age();
    git = _Git();
    keys = EnvVaultKeyStore(home: home.path);
    vault = EnvVault(age: AgeCli(age.call), keys: keys, git: git);
  });
  tearDown(() {
    project.deleteSync(recursive: true);
    home.deleteSync(recursive: true);
  });

  Future<void> withMyKey() => keys.write('$_mine\n');
  void copyFor(String recipient, String plain) =>
      copyFile().writeAsStringSync(_Age.sealFor(recipient, utf8.encode(plain)));

  group('inspect', () {
    test('age missing', () async {
      age.installed = false;
      expect((await vault.inspect(project.path)).state, VaultState.ageMissing);
    });

    // Review of 7a8aa9c6, vault-6-missing-and-link-trust: an age only
    // outside the system folders reads as missing, and the status says why.
    test('age missing says where the one it does not use is', () async {
      age.installed = false;
      final told = EnvVault(
        age: AgeCli(age.call, elsewhere: () => "C'è /home/x/.local/bin/age"),
        keys: keys,
        git: git,
      );
      final s = await told.inspect(project.path);
      expect(s.state, VaultState.ageMissing);
      expect(s.error, "C'è /home/x/.local/bin/age");
    });

    test('no key: says whether a copy is there', () async {
      expect((await vault.inspect(project.path)).state, VaultState.noKey);
      copyFor(_minePub, 'A=1\n');
      final s = await vault.inspect(project.path);
      expect(s.state, VaultState.noKey);
      expect(s.copyExists, isTrue);
    });

    test('no copy', () async {
      await withMyKey();
      envFile().writeAsStringSync('A=1\n');
      final s = await vault.inspect(project.path);
      expect(s.state, VaultState.noCopy);
      expect(s.envExists, isTrue);
    });

    test('same, with needsCommit from git', () async {
      await withMyKey();
      envFile().writeAsStringSync('A=1\n');
      copyFor(_minePub, 'A=1\n');
      final s = await vault.inspect(project.path);
      expect(s.state, VaultState.same);
      expect(s.needsCommit, isTrue);
      git.changes = false;
      expect((await vault.inspect(project.path)).needsCommit, isFalse);
    });

    test('differs, with the names', () async {
      await withMyKey();
      envFile().writeAsStringSync('A=1\nB=2\n');
      copyFor(_minePub, 'A=0\nC=3\n');
      final s = await vault.inspect(project.path);
      expect(s.state, VaultState.differs);
      expect(s.diff!.back, ['C']);
      expect(s.diff!.changed, ['A']);
      expect(s.diff!.gone, ['B']);
      expect(s.diff!.count, 3);
    });

    test('no .env, a copy', () async {
      await withMyKey();
      copyFor(_minePub, 'A=1\nB=2\n');
      final s = await vault.inspect(project.path);
      expect(s.state, VaultState.noEnv);
      expect(s.diff!.back, ['A', 'B']);
      expect(s.envExists, isFalse);
    });

    test('someone else\'s copy', () async {
      await withMyKey();
      envFile().writeAsStringSync('A=1\n');
      copyFor(_theirsPub, 'A=1\n');
      expect((await vault.inspect(project.path)).state, VaultState.foreignKey);
    });

    test('not a copy: plain text, a link, too big', () async {
      await withMyKey();
      copyFile().writeAsStringSync('KEY=value\n');
      expect((await vault.inspect(project.path)).state, VaultState.invalidCopy);
      copyFile().deleteSync();
      final real = File('${project.path}/real.age')
        ..writeAsStringSync(_Age.sealFor(_minePub, utf8.encode('A=1\n')));
      Link(copyFile().path).createSync(real.path);
      expect((await vault.inspect(project.path)).state, VaultState.invalidCopy);
      Link(copyFile().path).deleteSync();
      copyFile().writeAsStringSync(
        '-----BEGIN AGE ENCRYPTED FILE-----\n${'x' * kEnvCopyMaxBytes}',
      );
      expect((await vault.inspect(project.path)).state, VaultState.invalidCopy);
    });

    test('an age header that does not open is failed, with the line', () async {
      await withMyKey();
      copyFile().writeAsStringSync('-----BEGIN AGE ENCRYPTED FILE-----\n');
      final s = await vault.inspect(project.path);
      expect(s.state, VaultState.failed);
      expect(s.error, 'age: error: bad header');
    });
  });

  // Post-merge review vault-8: the state says the .env is a link.
  test('inspect: a .env that is a link is a link, not missing', () async {
    await withMyKey();
    final shared = File('${home.path}/shared.env')..writeAsStringSync('A=1\n');
    Link(envFile().path).createSync(shared.path);
    copyFor(_minePub, 'A=1\n');
    final s = await vault.inspect(project.path);
    expect(s.state, VaultState.noEnv);
    expect(s.envIsLink, isTrue);
  });

  group('refresh', () {
    test('writes an armored 0644 copy, then nothing while equal', () async {
      await withMyKey();
      envFile().writeAsStringSync('A=sk-test-0001\n');
      final first = await vault.refresh(project.path);
      expect(first.kind, VaultRefresh.written);
      expect(copyFile().readAsStringSync(), startsWith('-----BEGIN AGE'));
      expect(copyFile().statSync().mode & 0x1ff, 0x1a4);
      expect(copyFile().readAsStringSync(), isNot(contains('sk-test-0001')));
      expect(File('${copyFile().path}.tmp').existsSync(), isFalse);

      final bytes = copyFile().readAsBytesSync();
      final modified = copyFile().lastModifiedSync();
      final second = await vault.refresh(project.path);
      expect(second.kind, VaultRefresh.unchanged);
      expect(copyFile().readAsBytesSync(), bytes);
      expect(copyFile().lastModifiedSync(), modified);
      expect(age.encryptions, 1);

      envFile().writeAsStringSync('A=sk-test-0002\n');
      expect((await vault.refresh(project.path)).kind, VaultRefresh.written);
      expect((await vault.inspect(project.path)).state, VaultState.same);
    });

    test('onlyExisting never creates a copy', () async {
      await withMyKey();
      envFile().writeAsStringSync('A=1\n');
      final r = await vault.refresh(project.path, onlyExisting: true);
      expect(r.kind, VaultRefresh.noCopy);
      expect(copyFile().existsSync(), isFalse);
      copyFor(_minePub, 'A=0\n');
      expect(
        (await vault.refresh(project.path, onlyExisting: true)).kind,
        VaultRefresh.written,
      );
    });

    test('after a save, a copy with names the .env lacks stays', () async {
      await withMyKey();
      // A new PC: the key pasted, the .env started again with one line.
      copyFor(_minePub, 'A=1\nB=2\nC=3\n');
      envFile().writeAsStringSync('A=9\n');
      final before = copyFile().readAsStringSync();
      final auto = await vault.refresh(project.path, onlyExisting: true);
      expect(auto.kind, VaultRefresh.wouldDrop);
      expect(copyFile().readAsStringSync(), before);
      // A changed value alone still follows the save.
      envFile().writeAsStringSync('A=9\nB=2\nC=3\n');
      expect(
        (await vault.refresh(project.path, onlyExisting: true)).kind,
        VaultRefresh.written,
      );
      // «Aggiorna» by hand may drop names: the person chose it.
      envFile().writeAsStringSync('A=9\n');
      expect((await vault.refresh(project.path)).kind, VaultRefresh.written);
    });

    // Review of 7a8aa9c6, vault-f2-stale-status: «Aggiorna» drops only the
    // names the person was told of.
    test('allowDrop: names beyond those stop the refresh', () async {
      await withMyKey();
      copyFor(_minePub, 'A=1\nB=2\nC=3\n');
      envFile().writeAsStringSync('A=9\n');
      final before = copyFile().readAsStringSync();
      expect(
        (await vault.refresh(project.path, allowDrop: {'B'})).kind,
        VaultRefresh.wouldDrop,
      );
      expect(copyFile().readAsStringSync(), before);
      expect(
        (await vault.refresh(project.path, allowDrop: {'B', 'C'})).kind,
        VaultRefresh.written,
      );
    });

    test('a foreign copy is never rewritten, unless asked', () async {
      await withMyKey();
      envFile().writeAsStringSync('A=1\n');
      copyFor(_theirsPub, 'A=1\n');
      final before = copyFile().readAsStringSync();
      expect((await vault.refresh(project.path)).kind, VaultRefresh.foreignKey);
      expect(copyFile().readAsStringSync(), before);

      final replaced = await vault.refresh(project.path, replaceForeign: true);
      expect(replaced.kind, VaultRefresh.written);
      expect((await vault.inspect(project.path)).state, VaultState.same);
    });

    test(
      'replaceForeign never writes over a file that is not a copy',
      () async {
        await withMyKey();
        envFile().writeAsStringSync('A=1\n');
        copyFile().writeAsStringSync('KEY=value\n');
        final r = await vault.refresh(project.path, replaceForeign: true);
        expect(r.kind, VaultRefresh.invalidCopy);
        expect(copyFile().readAsStringSync(), 'KEY=value\n');
      },
    );

    test('no key, no .env, age missing', () async {
      envFile().writeAsStringSync('A=1\n');
      expect((await vault.refresh(project.path)).kind, VaultRefresh.noKey);
      await withMyKey();
      envFile().deleteSync();
      expect((await vault.refresh(project.path)).kind, VaultRefresh.noEnv);
      age.installed = false;
      expect((await vault.refresh(project.path)).kind, VaultRefresh.ageMissing);
    });

    test('a linked .env is not read', () async {
      await withMyKey();
      final real = File('${home.path}/real.env')..writeAsStringSync('A=1\n');
      Link(envFile().path).createSync(real.path);
      expect((await vault.refresh(project.path)).kind, VaultRefresh.noEnv);
      expect(copyFile().existsSync(), isFalse);
    });

    test(
      'a temporary link planted beside it is never written through',
      () async {
        await withMyKey();
        envFile().writeAsStringSync('A=1\n');
        final outside = File('${home.path}/outside.txt')
          ..writeAsStringSync('keep');
        Link('${copyFile().path}.tmp').createSync(outside.path);
        expect((await vault.refresh(project.path)).kind, VaultRefresh.written);
        expect(outside.readAsStringSync(), 'keep');
      },
    );

    test('a .env.age that is a link is refused', () async {
      await withMyKey();
      envFile().writeAsStringSync('A=1\n');
      final outside = File('${home.path}/outside.age')
        ..writeAsStringSync('keep');
      Link(copyFile().path).createSync(outside.path);
      final r = await vault.refresh(project.path);
      expect(r.kind, VaultRefresh.invalidCopy);
      expect(outside.readAsStringSync(), 'keep');
    });

    test('ignored by git: a negation, or stillIgnored', () async {
      await withMyKey();
      envFile().writeAsStringSync('A=1\n');
      git.ignored = true;
      expect((await vault.refresh(project.path)).kind, VaultRefresh.written);
      expect(git.appends, 1);

      envFile().writeAsStringSync('A=2\n');
      git
        ..appends = 0
        ..ignoredAfterAppend = true;
      expect(
        (await vault.refresh(project.path)).kind,
        VaultRefresh.stillIgnored,
      );
    });

    test('outside a repository git is not asked to change anything', () async {
      await withMyKey();
      envFile().writeAsStringSync('A=1\n');
      git
        ..repo = false
        ..ignored = true;
      expect((await vault.refresh(project.path)).kind, VaultRefresh.written);
      expect(git.appends, 0);
    });
  });

  // Post-merge review vault-1: the copy goes through a temporary file that
  // its own descriptor writes; nothing opens that path a second time.
  // Post-merge review vault-7: refreshes of one project run one at a time,
  // so the later .env is the one the copy ends with.
  test('two refreshes close together: the later .env wins', () async {
    await withMyKey();
    envFile().writeAsStringSync('A=v1\n');
    age.holdFirst = Completer<void>();
    final first = vault.refresh(project.path);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    envFile().writeAsStringSync('A=v2\n');
    final second = EnvVault(
      age: AgeCli(age.call),
      keys: keys,
      git: git,
    ).refresh(project.path);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    age.holdFirst!.complete();
    await Future.wait([first, second]);
    final o = await vault.open(project.path);
    expect(utf8.decode(o.plaintext), 'A=v2\n');
  });

  group('the copy is written by handle', () {
    test(
      'a link swapped in for the temporary copy never receives it',
      () async {
        await withMyKey();
        envFile().writeAsStringSync('A=1\n');
        final mode = keys.file.statSync().mode & 0x1ff;
        final racing = EnvVault(
          age: AgeCli(age.call),
          keys: keys,
          git: git,
          onCopyTemp: (tmp) {
            tmp.deleteSync();
            Link(tmp.path).createSync(keys.file.path);
          },
        );
        final r = await racing.refresh(project.path);
        expect(r.kind, VaultRefresh.failed);
        expect(keys.readText(), '$_mine\n');
        expect(keys.file.statSync().mode & 0x1ff, mode);
      },
    );

    test('the copy is 0644 from the start, no temporary file left', () async {
      await withMyKey();
      envFile().writeAsStringSync('A=1\n');
      expect((await vault.refresh(project.path)).kind, VaultRefresh.written);
      expect(copyFile().statSync().mode & 0x1ff, 0x1a4);
      expect(project.listSync().map((e) => e.path.split('/').last).toSet(), {
        '.env',
        '.env.age',
      });
    });
  });

  group('open', () {
    test('the plaintext and the names', () async {
      await withMyKey();
      envFile().writeAsStringSync('A=1\n');
      copyFor(_minePub, 'A=2\nB=3\n');
      final o = await vault.open(project.path);
      expect(utf8.decode(o.plaintext), 'A=2\nB=3\n');
      expect(o.diff.changed, ['A']);
      expect(o.diff.back, ['B']);
      expect(o.envExists, isTrue);
    });

    test('errors', () async {
      await expectLater(vault.open(project.path), throwsStateError);
      copyFor(_minePub, 'A=1\n');
      await expectLater(vault.open(project.path), throwsStateError);
      await withMyKey();
      copyFor(_theirsPub, 'A=1\n');
      await expectLater(vault.open(project.path), throwsA(isA<AgeNoMatch>()));
    });
  });

  test('diffNames keeps file order and distinct names', () {
    final d = diffNames(
      ProjectEnvFile.parse('Z=1\nA=1\nA=2\nG=1\n'),
      ProjectEnvFile.parse('N=1\nA=2\nM=1\nZ=9\n'),
    );
    expect(d.back, ['N', 'M']);
    expect(d.changed, ['Z']);
    expect(d.gone, ['G']);
  });
  // Reviews of 7a8aa9c6 (vault-f10) and 90b28ea0: a quoted value over
  // several lines is one variable, compared as it is written.
  const multiline =
      'FIREBASE_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----\nMIIEmadeup\n'
      '-----END PRIVATE KEY-----"\n';

  test('a value over several lines is a name, its lines never shown', () {
    final d = diffNames(
      ProjectEnvFile.parse('A=1\n$multiline'),
      ProjectEnvFile.parse('A=1\n'),
    );
    expect(d.gone, ['FIREBASE_PRIVATE_KEY']);
    expect(d.back, isEmpty);
    final r = diffNames(
      ProjectEnvFile.parse('A=1\nB=2\n'),
      ProjectEnvFile.parse('A=1\n$multiline'),
    );
    expect(r.back, ['FIREBASE_PRIVATE_KEY']);
    expect(r.gone, ['B']);
    expect(
      diffNames(
        ProjectEnvFile.parse('${multiline}A=1\n'),
        ProjectEnvFile.parse('A=1\n$multiline'),
      ).isEmpty,
      isTrue,
    );
  });

  // vault2-multiline-silent-change: a change inside the value, in a '#'
  // line, a blank line or the indentation, or two bodies swapped, is a
  // change of that name; and what loaders read past a quote counts too.
  test('a change inside a value over several lines is a change', () {
    EnvNameDiff d(String a, String b) =>
        diffNames(ProjectEnvFile.parse(a), ProjectEnvFile.parse(b));
    expect(
      d(
        'P="Sei utile.\n# Regole: rispondi in italiano\nfine"\n',
        'P="Sei utile.\n# Regole: rispondi in inglese\nfine"\n',
      ).changed,
      ['P'],
    );
    expect(d('P="a\n\nb"\n', 'P="a\nb"\n').changed, ['P']);
    expect(d('Y="a:\n  b: 1"\n', 'Y="a:\nb: 1"\n').changed, ['Y']);
    expect(d('F="x\ny"\nG="z\nw"\n', 'F="z\nw"\nG="x\ny"\n').changed, [
      'F',
      'G',
    ]);
    expect(d("A='it\\'s1'\n", "A='it\\'s2'\n").changed, ['A']);
    expect(d('A="x"y1\n', 'A="x"y2\n').changed, ['A']);
    // Comments, spaces and order alone still change nothing.
    expect(d('A=1 # nota\nB=2\n', 'B=2\nA=1\n').isEmpty, isTrue);
  });

  // pem-fragments-shown: a body line of a key was read as NAME=value.
  test('no line of a value over several lines becomes a name', () {
    const pem =
        'K="-----BEGIN PRIVATE KEY-----\nO86RnXStxUVPyitkBGDwDvM=\n'
        '-----END PRIVATE KEY-----"\n';
    const other =
        'K="-----BEGIN PRIVATE KEY-----\nc2gRw6VP8JR4UTy13JyOcEI=\n'
        '-----END PRIVATE KEY-----"\n';
    final d = diffNames(ProjectEnvFile.parse(pem), ProjectEnvFile.parse(other));
    expect(d.changed, ['K']);
    expect(d.back, isEmpty);
    expect(d.gone, isEmpty);
  });

  test('a quote left open to the end still counts, never shown', () {
    final d = diffNames(
      ProjectEnvFile.parse('A=1\nK="aperta\nMIIEmadeup\n'),
      ProjectEnvFile.parse('A=1\n'),
    );
    // node reads K="aperta as K, stray quote and all (review of cbfefde6);
    // the line below is text it does not read.
    expect(d.gone, ['K', '1 riga non letta']);
    expect(d.gone.join(), isNot(contains('MIIE')));
  });

  test('a value over several lines: inspect lists it, the refresh after a '
      'save keeps a copy that holds it, and follows an edit of it', () async {
    await withMyKey();
    envFile().writeAsStringSync('A=1\n$multiline');
    copyFor(_minePub, 'A=1\n');
    final s = await vault.inspect(project.path);
    expect(s.state, VaultState.differs);
    expect(s.diff!.gone, ['FIREBASE_PRIVATE_KEY']);
    copyFor(_minePub, 'A=1\n$multiline');
    envFile().writeAsStringSync('A=1\n');
    final before = copyFile().readAsStringSync();
    expect(
      (await vault.refresh(project.path, onlyExisting: true)).kind,
      VaultRefresh.wouldDrop,
    );
    expect(copyFile().readAsStringSync(), before);
    // multiline-edit-blocks-refresh: a rotated key is a changed value.
    envFile().writeAsStringSync(
      'A=1\n${multiline.replaceFirst('MIIEmadeup', 'MIIEother')}',
    );
    expect(
      (await vault.refresh(project.path, onlyExisting: true)).kind,
      VaultRefresh.written,
    );
  });
}
