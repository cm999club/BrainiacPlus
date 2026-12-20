import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/env_vault/age_cli.dart';
import 'package:brainiac_plus/core/services/env_vault/env_vault.dart';
import 'package:brainiac_plus/core/services/env_vault/env_vault_key_store.dart';
import 'package:brainiac_plus/core/services/env_vault/vault_git_ops.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_git_ops.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_vault_ops.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shape-valid fakes: not real keys.
final _secret = 'AGE-SECRET-KEY-1${'Q' * 58}';
final _public = 'age1${'q' * 58}';

/// An `age` whose keygen gives [_secret] and whose -y knows only it.
Future<AgeResult> _age(
  String exe,
  List<String> args, {
  List<int>? input,
}) async {
  AgeResult ok(String out) =>
      AgeResult(exitCode: 0, stdout: utf8.encode(out), stderr: '');
  if (exe == 'age-keygen' && args.isEmpty) {
    return ok('# created: x\n# public key: $_public\n$_secret\n');
  }
  if (exe == 'age-keygen' && args.join(' ') == '-y') {
    return utf8.decode(input!).contains(_secret)
        ? ok('$_public\n')
        : const AgeResult(exitCode: 1, stdout: [], stderr: 'bad key');
  }
  if (exe == 'age' && args.first == '--version') return ok('v1');
  return const AgeResult(exitCode: 1, stdout: [], stderr: 'unexpected');
}

class _EnvGit implements EnvGitOps {
  bool repo = true;
  bool tracked = false;
  bool ignored = false;
  bool ignoreFails = false;
  int ignores = 0;
  bool? envExistedAtIgnore;
  String? project;

  /// Runs while git is asked: an agent writing the .env meanwhile.
  void Function()? meanwhile;

  @override
  Future<bool> isRepo(String dir) async {
    meanwhile?.call();
    return repo;
  }

  @override
  Future<bool> isIgnored(String dir) async => ignored;
  @override
  Future<bool> isTracked(String dir) async => tracked;
  @override
  Future<bool> isLeftoverTracked(String dir) async => false;
  @override
  Future<void> ignore(String dir) async {
    ignores++;
    envExistedAtIgnore = File('$dir/.env').existsSync();
    if (ignoreFails) throw const FileSystemException('ro');
    ignored = true;
  }

  @override
  Future<void> untrack(String dir) async {}
  @override
  Future<void> untrackLeftover(String dir) async {}
}

class _NoGit implements VaultGitOps {
  @override
  Future<bool> isRepo(String dir) async => false;
  @override
  Future<bool> isIgnored(String dir, String name) async => false;
  @override
  Future<bool> hasChanges(String dir, String name) async => false;
  @override
  Future<void> appendGitignore(String dir, List<String> lines) async {}
}

void main() {
  late Directory project;
  late Directory home;
  late _EnvGit envGit;
  late EnvVaultKeyStore keys;
  late ProcessEnvVaultOps ops;

  setUp(() {
    project = Directory.systemTemp.createTempSync('vault_ops');
    home = Directory.systemTemp.createTempSync('vault_ops_home');
    envGit = _EnvGit();
    keys = EnvVaultKeyStore(home: home.path);
    ops = ProcessEnvVaultOps(
      age: _age,
      keys: keys,
      git: _NoGit(),
      envGit: envGit,
    );
  });
  tearDown(() {
    project.deleteSync(recursive: true);
    home.deleteSync(recursive: true);
  });

  File env() => File('${project.path}/.env');

  /// What [EnvVault.open] would give for [text] over the `.env` on disk.
  VaultOpened opened(String text) => VaultOpened(
    plaintext: utf8.encode(text),
    diff: const EnvNameDiff(),
    envExists: env().existsSync(),
    envBytes: readEnvBytes(project.path),
  );

  // Review of 90b28ea0, vault2-owner-check-coverage: the panel's ops hand
  // the age note to the status.
  test('the status says where the age it does not use is', () async {
    final told = ProcessEnvVaultOps(
      age: (program, args, {input}) async =>
          const AgeResult(exitCode: 127, stdout: [], stderr: 'missing'),
      keys: keys,
      git: _NoGit(),
      envGit: envGit,
      ageElsewhere: () => "C'è /home/x/go/bin/age",
    );
    final s = await told.status(project.path);
    expect(s.state, VaultState.ageMissing);
    expect(s.error, "C'è /home/x/go/bin/age");
  });

  group('restore', () {
    test(
      'a .env changed while the dialog was open is not overwritten',
      () async {
        envGit.repo = false;
        env().writeAsStringSync('A=old\n');
        final seen = opened('A=copy\n');
        env().writeAsStringSync('A=old\nADDED=by-an-agent\n');
        expect(
          await ops.restore(project.path, seen),
          'Il .env è cambiato mentre decidevi: riapri «Ripristina il .env…».',
        );
        expect(env().readAsStringSync(), 'A=old\nADDED=by-an-agent\n');
      },
    );

    // Review of 7a8aa9c6, vault-restore-toctou: the .env was compared before
    // git was asked anything, and written after.
    test('a .env changed while git answers is not overwritten', () async {
      env().writeAsStringSync('A=old\n');
      final seen = opened('A=copy\n');
      envGit.meanwhile = () =>
          env().writeAsStringSync('A=old\nNEW_FROM_AGENT=made-up\n');
      expect(
        await ops.restore(project.path, seen),
        'Il .env è cambiato mentre decidevi: riapri «Ripristina il .env…».',
      );
      expect(env().readAsStringSync(), 'A=old\nNEW_FROM_AGENT=made-up\n');
    });

    // Review of 90b28ea0, vault2-restore-unreadable-env: a .env the app
    // cannot read is not a missing one, and is never written over.
    test('a .env that cannot be read is not overwritten', () async {
      env().writeAsStringSync('A=1\nONLY_HERE=made-up\n');
      Process.runSync('/usr/bin/chmod', ['000', env().path]);
      addTearDown(() => Process.runSync('/usr/bin/chmod', ['600', env().path]));
      expect(
        await ops.restore(project.path, opened('A=1\n')),
        "Il .env c'è ma non si legge (permessi?): non lo sovrascrivo.",
      );
      // Refused before git is asked anything.
      expect(envGit.ignores, 0);
      Process.runSync('/usr/bin/chmod', ['600', env().path]);
      expect(env().readAsStringSync(), 'A=1\nONLY_HERE=made-up\n');
    });

    test(
      'a .env that stops being readable while git answers is kept',
      () async {
        env().writeAsStringSync('A=old\n');
        final seen = opened('A=copy\n');
        envGit.meanwhile = () =>
            Process.runSync('/usr/bin/chmod', ['000', env().path]);
        addTearDown(
          () => Process.runSync('/usr/bin/chmod', ['600', env().path]),
        );
        expect(
          await ops.restore(project.path, seen),
          "Il .env c'è ma non si legge (permessi?): non lo sovrascrivo.",
        );
        Process.runSync('/usr/bin/chmod', ['600', env().path]);
        expect(env().readAsStringSync(), 'A=old\n');
      },
    );

    test('restore refuses a tracked .env', () async {
      envGit.tracked = true;
      env().writeAsStringSync('A=old\n');
      expect(
        await ops.restore(project.path, opened('A=new\n')),
        'Il .env è nel repository: smetti di tracciarlo prima di '
        'ripristinare.',
      );
      expect(env().readAsStringSync(), 'A=old\n');
    });

    test('restore creates a missing .env 0600 and ignores it first', () async {
      expect(await ops.restore(project.path, opened('A=1\n')), isNull);
      expect(env().readAsStringSync(), 'A=1\n');
      expect(env().statSync().mode & 0x1ff, 0x180);
      expect(envGit.ignores, 1);
      expect(envGit.envExistedAtIgnore, isFalse);
    });

    test('a .gitignore that does not take it stops the restore', () async {
      envGit.ignoreFails = true;
      expect(
        await ops.restore(project.path, opened('A=1\n')),
        'Il .gitignore non si aggiorna: il .env non è ripristinato.',
      );
      expect(env().existsSync(), isFalse);
    });

    test('restore over a link is refused with the target', () async {
      final real = File('${home.path}/shared.env')..writeAsStringSync('X=1\n');
      Link(env().path).createSync(real.path);
      envGit.ignored = true;
      final why = await ops.restore(project.path, opened('A=1\n'));
      expect(why, contains(real.path));
      expect(real.readAsStringSync(), 'X=1\n');
    });

    // writeProjectEnv refuses a hard-linked .env (security review R7, on
    // main with fix/cloud-key-review-2): the restore says so, not a throw.
    test(
      'restore over a hard-linked .env is refused, both names unchanged',
      () async {
        envGit.repo = false;
        final other = File('${home.path}/other.env')
          ..writeAsStringSync('X=1\n');
        final ln = Process.runSync('ln', ['--', other.path, env().path]);
        expect(ln.exitCode, 0, reason: '${ln.stderr}');
        expect(
          await ops.restore(project.path, opened('A=1\n')),
          'Il .env è un collegamento fisico a un altro file: ripristinando '
          'qui, quel file non cambierebbe. Il .env non è ripristinato.',
        );
        expect(env().readAsStringSync(), 'X=1\n');
        expect(other.readAsStringSync(), 'X=1\n');
      },
    );

    test('a copy that is not text is refused', () async {
      envGit.repo = false;
      expect(
        await ops.restore(
          project.path,
          VaultOpened(
            plaintext: const [0xff, 0xfe, 0x41],
            diff: const EnvNameDiff(),
            envExists: false,
            envBytes: null,
          ),
        ),
        'La copia non è testo: non la ripristino.',
      );
      expect(env().existsSync(), isFalse);
    });

    test('outside a repository git is not asked', () async {
      envGit.repo = false;
      expect(await ops.restore(project.path, opened('A=1\n')), isNull);
      expect(envGit.ignores, 0);
    });
  });

  group('the key', () {
    test('createKey writes once', () async {
      final id = await ops.createKey();
      expect(id.secretKey, _secret);
      expect(id.recipient, _public);
      expect(keys.readText(), contains(_secret));
      expect(ops.keyLine(), _secret);
      await expectLater(ops.createKey(), throwsA(isA<KeyAlreadyThere>()));
    });

    test('importKey takes the pasted forms and refuses a second', () async {
      expect(ops.keyLine(), isNull);
      expect(await ops.importKey('  $_secret\n'), isNull);
      expect(ops.keyLine(), _secret);
      expect(await ops.importKey(_secret), "Su questo PC c'è già una chiave.");
    });

    // Post-merge review F1: what the one-line field hands over.
    test('importKey takes a key file glued on one line', () async {
      final glued =
          '# created: 2026-11-24T10:00:00+01:00'
          '# public key: $_public$_secret';
      expect(await ops.importKey(glued), isNull);
      expect(ops.keyLine(), _secret);
    });

    test('importKey takes the app\'s own key file glued on one line', () async {
      final glued = identityFileFor(_secret).replaceAll('\n', '');
      expect(await ops.importKey(glued), isNull);
      expect(ops.keyLine(), _secret);
    });

    test('importKey refuses what age does not know, and public keys', () async {
      expect(
        await ops.importKey(_public),
        startsWith('Questa è la parte pubblica'),
      );
      final unknown = 'AGE-SECRET-KEY-1${'P' * 58}';
      expect(await ops.importKey(unknown), 'age non la riconosce come chiave.');
      expect(keys.exists, isFalse);
    });
  });

  test('the default ops spawn nothing under flutter test', () async {
    final o = ProcessEnvVaultOps(keys: EnvVaultKeyStore(home: home.path));
    expect((await o.status(project.path)).state, VaultState.ageMissing);
    expect(await o.installAge(), isFalse);
  });

  test('the defaults never touch the real key or git under flutter test', () {
    final o = ProcessEnvVaultOps();
    final realHome = Platform.environment['HOME'] ?? '/home';
    expect(o.keys.file.path, isNot(startsWith(realHome)));
    expect(o.keyLine(), isNull);
    expect(o.envGit, isNot(isA<ProcessEnvGitOps>()));
  });

  group('controller', () {
    test('notice for stillIgnored and failed, cleared after', () async {
      final fake = _Results([
        const VaultRefreshResult(VaultRefresh.stillIgnored),
        const VaultRefreshResult(VaultRefresh.failed, 'age: error: x'),
        const VaultRefreshResult(VaultRefresh.written),
      ]);
      final c = EnvVaultController(fake, project.path);
      await c.refresh();
      expect(
        c.notice,
        '.env.age resta ignorato da git: controlla il .gitignore.',
      );
      await c.refresh();
      expect(c.notice, 'La copia cifrata non si è aggiornata: age: error: x');
      await c.refresh(replaceForeign: true);
      expect(c.notice, isNull);
      expect(fake.replaced, [false, false, true]);
      expect(c.status!.state, VaultState.same);
      c.dispose();
    });

    // Post-merge review F6: a notice from a refresh does not outlive the
    // state it spoke of; a reload (after a restore, a key) clears it.
    test('a reload clears what the last refresh said', () async {
      final fake = _Results([const VaultRefreshResult(VaultRefresh.wouldDrop)]);
      final c = EnvVaultController(fake, project.path);
      await c.refresh(onlyExisting: true);
      expect(c.notice, isNotNull);
      await c.reload();
      expect(c.notice, isNull);
      c.dispose();
    });

    // Post-merge review F7: a refresh the person asked for always says why
    // nothing happened.
    test('a manual refresh says why nothing was written', () async {
      final cases = {
        VaultRefresh.noEnv: "Il .env non c'è: la copia si fa dal .env.",
        VaultRefresh.noKey:
            'Manca la chiave: creala o incollala prima della copia.',
        VaultRefresh.ageMissing: 'age non è installato.',
        VaultRefresh.foreignKey:
            ".env.age è cifrato con un'altra chiave: non lo aggiorno.",
        VaultRefresh.invalidCopy:
            ".env.age non è una copia cifrata: non lo sovrascrivo.",
      };
      for (final MapEntry(key: kind, value: words) in cases.entries) {
        final c = EnvVaultController(
          _Results([VaultRefreshResult(kind)]),
          project.path,
        );
        await c.refresh();
        expect(c.notice, words, reason: '$kind');
        c.dispose();
      }
      // After a save a missing copy stays missing, in silence.
      final c = EnvVaultController(
        _Results([const VaultRefreshResult(VaultRefresh.noCopy)]),
        project.path,
      );
      await c.refresh(onlyExisting: true);
      expect(c.notice, isNull);
      c.dispose();
    });

    // Post-merge review vault-8: a .env that is a link is not «missing».
    test('a .env that is a link is said as such', () async {
      final shared = File('${home.path}/shared.env')..writeAsStringSync('A=1');
      Link('${project.path}/.env').createSync(shared.path);
      final c = EnvVaultController(
        _Results([const VaultRefreshResult(VaultRefresh.noEnv)]),
        project.path,
      );
      await c.refresh();
      expect(
        c.notice,
        'Il .env è un collegamento: la copia non si fa da un collegamento.',
      );
      c.dispose();
    });

    test('say() shows a notice until the next reload', () async {
      final c = EnvVaultController(_Results([]), project.path);
      c.say('age non si è installato.');
      expect(c.notice, 'age non si è installato.');
      await c.reload();
      expect(c.notice, isNull);
      c.dispose();
    });
  });
}

/// Ops answering refresh results in order; status always «same».
class _Results implements EnvVaultOps {
  _Results(this.results);

  final List<VaultRefreshResult> results;
  final replaced = <bool>[];

  @override
  Future<VaultRefreshResult> refresh(
    String projectPath, {
    bool replaceForeign = false,
    bool onlyExisting = false,
    Set<String>? allowDrop,
  }) async {
    replaced.add(replaceForeign);
    return results.removeAt(0);
  }

  @override
  Future<VaultStatus> status(String projectPath) async =>
      const VaultStatus(VaultState.same, copyExists: true, envExists: true);

  @override
  Future<VaultOpened> open(String projectPath) => throw UnimplementedError();
  @override
  Future<String?> restore(String projectPath, VaultOpened opened) async => null;
  @override
  Future<AgeIdentity> createKey() => throw UnimplementedError();
  @override
  Future<String?> importKey(String pasted) async => null;
  @override
  String? keyLine() => null;
  @override
  Future<bool> installAge() async => false;
}
