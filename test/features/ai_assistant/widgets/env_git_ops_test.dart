// What the .env panels ask git, on a real repository (spec
// 2026-11-20-cloud-engine-keys, §6.3; security review of 2026-11-23, F7):
// the temporary files of a .env write hold every key until the rename, so
// git ignores them as it ignores the .env (R1 gave them random names).
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_git_ops.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory repo;
  const git = ProcessEnvGitOps();

  setUp(() {
    repo = Directory.systemTemp.createTempSync('env_git_ops');
    Process.runSync('git', ['init', '-q', repo.path]);
    // The machine's own global excludes must not decide for the test: the
    // repository's exclude file outranks them.
    final info = Directory('${repo.path}/.git/info')
      ..createSync(recursive: true);
    File('${info.path}/exclude').writeAsStringSync('!.env*\n');
  });
  tearDown(() => repo.deleteSync(recursive: true));

  File gitignore() => File('${repo.path}/.gitignore');

  test('ignore() esclude il .env e il suo file temporaneo', () async {
    expect(await git.isIgnored(repo.path), isFalse);
    await git.ignore(repo.path);
    expect(gitignore().readAsStringSync(), '.env\n.env.brainiac-tmp-*\n');
    expect(await git.isIgnored(repo.path), isTrue);
  });

  test(
    'con il .env già escluso si aggiunge solo la regola dei temporanei',
    () async {
      gitignore().writeAsStringSync('build/\n.env');
      expect(
        await git.isIgnored(repo.path),
        isFalse,
        reason: 'i temporanei no',
      );
      await git.ignore(repo.path);
      expect(
        gitignore().readAsStringSync(),
        'build/\n.env\n.env.brainiac-tmp-*\n',
      );
      expect(await git.isIgnored(repo.path), isTrue);
    },
  );

  // Review of 90b28ea0 (vault2-gitignore-read-leak, R7): the same race on
  // the .env's own rules. A link swapped in after the check is neither read
  // nor written through.
  for (final step in ['read', 'write']) {
    test(
      'un collegamento messo prima di $step non dà né riceve niente',
      () async {
        gitignore().writeAsStringSync('build/\n');
        final key = File('${repo.path}/../env_race_key_$step')
          ..writeAsStringSync('AGE-SECRET-KEY-1MADEUP\n');
        addTearDown(() {
          if (key.existsSync()) key.deleteSync();
        });
        final racing = ProcessEnvGitOps(
          racing: (at) {
            if (at != step) return;
            gitignore().deleteSync();
            Link(gitignore().path).createSync(key.absolute.path);
          },
        );
        await expectLater(
          racing.ignore(repo.path),
          // The read refuses the link itself: nothing of the key is read.
          throwsA(
            isA<FileSystemException>().having(
              (e) => e.message,
              'message',
              contains(step == 'read' ? 'non si legge' : 'non si scrive'),
            ),
          ),
        );
        expect(key.readAsStringSync(), 'AGE-SECRET-KEY-1MADEUP\n');
        for (final f in repo.listSync(followLinks: false).whereType<File>()) {
          expect(
            f.readAsStringSync(),
            isNot(contains('AGE-SECRET-KEY')),
            reason: f.path,
          );
        }
      },
    );
  }

  test('una regola .env* basta: niente da aggiungere', () async {
    gitignore().writeAsStringSync('.env*\n');
    expect(await git.isIgnored(repo.path), isTrue);
    await git.ignore(repo.path);
    expect(gitignore().readAsStringSync(), '.env*\n');
  });

  /// Commits [names] (written with [content]) into the test repository.
  void commit(List<String> names, {String content = 'X=1\n'}) {
    for (final name in names) {
      File('${repo.path}/$name').writeAsStringSync(content);
    }
    Process.runSync('git', ['-C', repo.path, 'add', '-f', '--', ...names]);
    final r = Process.runSync('git', [
      '-C',
      repo.path,
      '-c',
      'user.name=test',
      '-c',
      'user.email=test@example.com',
      '-c',
      'commit.gpgsign=false',
      'commit',
      '-qm',
      'test',
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  }

  // Security review of 2026-11-23, R2: git does not read a .gitignore that
  // is a link, and writing through it would change a file outside.
  group('un .gitignore collegamento', () {
    late Directory outside;
    setUp(() => outside = Directory.systemTemp.createTempSync('gitignore_out'));
    tearDown(() => outside.deleteSync(recursive: true));

    test('non si scrive: ignore() dice dove punta', () async {
      final shared = File('${outside.path}/shared')
        ..writeAsStringSync('node_modules/\n');
      Link(gitignore().path).createSync(shared.path);
      await expectLater(
        git.ignore(repo.path),
        throwsA(
          isA<GitignoreIsLink>().having((e) => e.target, 'target', shared.path),
        ),
      );
      expect(shared.readAsStringSync(), 'node_modules/\n');
      expect(FileSystemEntity.isLinkSync(gitignore().path), isTrue);
    });

    test('anche quando non porta a niente: fuori non nasce niente', () async {
      final missing = '${outside.path}/manca';
      Link(gitignore().path).createSync(missing);
      await expectLater(git.ignore(repo.path), throwsA(isA<GitignoreIsLink>()));
      expect(File(missing).existsSync(), isFalse);
    });
  });

  // R3: a .env.tmp in the repository (a crash, then `git add -A`) no
  // longer stops every save, and the .gitignore does not grow.
  test('un .env.tmp nel repository non blocca il .gitignore', () async {
    gitignore().writeAsStringSync('.env\n');
    commit(['.env.tmp']);
    await git.ignore(repo.path);
    expect(await git.isIgnored(repo.path), isTrue);
    await git.ignore(repo.path);
    expect(gitignore().readAsStringSync(), '.env\n.env.brainiac-tmp-*\n');
  });

  test(
    'una regola che git non applica non si riscrive a ogni salvataggio',
    () async {
      const rules = '.env\n.env.brainiac-tmp-*\n!.env.brainiac-tmp-*\n';
      gitignore().writeAsStringSync(rules);
      expect(await git.isIgnored(repo.path), isFalse);
      await git.ignore(repo.path);
      await git.ignore(repo.path);
      expect(gitignore().readAsStringSync(), rules);
    },
  );

  // R8: the rule names the app's temporary files only: a folder of the
  // person's called .env.tmp stays visible to git.
  test('una cartella .env.tmp della persona resta in vista a git', () async {
    Directory('${repo.path}/.env.tmp').createSync();
    File('${repo.path}/.env.tmp/notes.md').writeAsStringSync('mie\n');
    await git.ignore(repo.path);
    final status = Process.runSync('git', [
      '-C',
      repo.path,
      'status',
      '--porcelain',
      '--untracked-files=all',
    ]);
    expect('${status.stdout}', contains('.env.tmp/notes.md'));
  });

  // R3, «say so»: a .env.tmp in the repository may hold keys of an
  // interrupted save of an older version; it can stop being tracked on its
  // own, and the .env keeps its state.
  test(
    'un .env.tmp nel repository si vede, e si smette di tracciarlo',
    () async {
      expect(await git.isLeftoverTracked(repo.path), isFalse);
      commit(['.env', '.env.tmp']);
      expect(await git.isLeftoverTracked(repo.path), isTrue);
      await git.untrackLeftover(repo.path);
      expect(await git.isLeftoverTracked(repo.path), isFalse);
      expect(await git.isTracked(repo.path), isTrue);
      expect(File('${repo.path}/.env.tmp').existsSync(), isTrue);
      await git.untrack(repo.path);
      expect(await git.isTracked(repo.path), isFalse);
      expect(File('${repo.path}/.env').existsSync(), isTrue);
    },
  );
}
