import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/run_overlay_providers.dart';
import 'package:brainiac_plus/features/dashboard/services/file_births.dart';
import 'package:brainiac_plus/features/dashboard/services/project_git_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// F4 spec §6.1, commit 30: when each file of a project was added to git,
// for the code graph's time-lapse. One `git log --diff-filter=A` killed
// after 10 s, its exit code read from a sentinel line: a history, an empty
// one (a folder ignored inside a bigger repository) and a failure are three
// different answers.

DateTime _at(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);

const _head = '0123456789abcdef0123456789abcdef01234567';

void main() {
  group('parseFileBirths', () {
    test('@@EXIT 0 gives a map where the first occurrence wins: the '
        'newest addition, the file as it is now', () {
      // git log va dal più recente: un file cancellato e riaggiunto compare
      // due volte, e la sua nascita è quella più recente.
      const out =
          '@1760000000\n'
          '\n'
          'lib/a.dart\n'
          'lib/b.dart\n'
          '@1750000000\n'
          '\n'
          'lib/a.dart\n'
          'lib/città.dart\n'
          '@@EXIT 0\n';
      final births = parseFileBirths(out, headSha: _head)!;
      expect(births.headSha, _head);
      expect(births.bornAt, {
        'lib/a.dart': _at(1760000000),
        'lib/b.dart': _at(1760000000),
        'lib/città.dart': _at(1750000000),
      });
      expect(births.bornAt['lib/a.dart']!.isUtc, isTrue);
      expect(births.skippedQuoted, 0);
    });

    for (final (name, out) in [
      ('@@EXIT 128 (no commits, not a repository)', '@@EXIT 128\n'),
      (
        '@@EXIT 124 (the timeout stopped git)',
        '@1760000000\n\na.dart\n@@EXIT 124\n',
      ),
      ('@@EXIT 127 (no git)', '@@EXIT 127'),
      ('a missing sentinel', '@1760000000\n\nlib/a.dart\n'),
      ('no output at all', ''),
      (
        'a sentinel that is not the last line',
        '@@EXIT 0\n@1760000000\na.dart\n',
      ),
    ]) {
      test('$name gives null', () {
        expect(parseFileBirths(out, headSha: _head), isNull);
      });
    }

    test('exit 0 with no lines gives an empty map: a folder its repository '
        'ignores', () {
      final births = parseFileBirths('@@EXIT 0\n', headSha: _head)!;
      expect(births.bornAt, isEmpty);
      expect(births.skippedQuoted, 0);
    });

    test('a quoted line is skipped and counted', () {
      const out =
          '@1760000000\n'
          '\n'
          '"lib/tab\\there.dart"\n'
          'lib/a.dart\n'
          '"lib/quote\\"d.dart"\n'
          '@@EXIT 0\n';
      final births = parseFileBirths(out, headSha: _head)!;
      expect(births.bornAt.keys, ['lib/a.dart']);
      expect(births.skippedQuoted, 2);
    });

    test('a name that only starts with @ is a file, not a moment', () {
      const out =
          '@1760000000\n'
          '\n'
          '@types/index.d.ts\n'
          '@@EXIT 0\n';
      expect(parseFileBirths(out, headSha: _head)!.bornAt.keys, [
        '@types/index.d.ts',
      ]);
    });

    test('over 20,000 paths gives null; 20,000 is fine', () {
      String log(int files) => [
        '@1760000000',
        '',
        for (var i = 0; i < files; i++) 'lib/f$i.dart',
        '@@EXIT 0',
      ].join('\n');
      expect(fileBirthsMaxPaths, 20000);
      expect(
        parseFileBirths(log(20000), headSha: _head)!.bornAt,
        hasLength(20000),
      );
      expect(parseFileBirths(log(20001), headSha: _head), isNull);
    });
  });

  group('the command', () {
    test('is an argument list with --no-renames, --relative, '
        'core.quotepath=off and the path as one word', () {
      expect(fileBirthsArgs("/home/u/it's"), [
        '-c',
        'core.quotepath=off',
        '-C',
        "/home/u/it's",
        'log',
        '--no-renames',
        '--diff-filter=A',
        '--name-only',
        '--format=@%ct',
        '--relative',
        '--',
        '.',
      ]);
    });

    test('the output carries the exit code as its last line', () {
      expect(fileBirthsOutput('@1\n\na\n', 0), '@1\n\na\n@@EXIT 0\n');
      expect(fileBirthsOutput('@1\n\na', 0), '@1\n\na\n@@EXIT 0\n');
      expect(fileBirthsOutput('', 128), '@@EXIT 128\n');
    });

    test('ProjectGitService.fileBirths runs it on the path and '
        'parses what comes back', () async {
      final ran = <List<String>>[];
      final git = ProjectGitService(
        "/home/u/it's",
        git: (args) async {
          ran.add(args);
          if (args.contains('rev-parse')) {
            return const ProcessRunResult.ok('$_head\n');
          }
          return const ProcessRunResult.ok('@1760000000\n\nlib/a.dart\n');
        },
      );
      final births = await git.fileBirths();
      expect(births!.headSha, _head);
      expect(births.bornAt.keys, ['lib/a.dart']);
      expect(ran.last, fileBirthsArgs("/home/u/it's"));

      // Con uno sha già noto, solo il log.
      ran.clear();
      await git.fileBirths(headSha: _head);
      expect(ran, hasLength(1));
    });

    test('no HEAD (no commits yet) gives null without running the log; a '
        'git that fails or throws gives null', () async {
      final ran = <List<String>>[];
      final empty = ProjectGitService(
        '/p',
        git: (args) async {
          ran.add(args);
          return const ProcessRunResult.failed('fatal');
        },
      );
      expect(await empty.fileBirths(), isNull);
      expect(ran.where((c) => c.contains('--diff-filter=A')), isEmpty);

      final failing = ProjectGitService(
        '/p',
        git: (args) async => args.contains('rev-parse')
            ? const ProcessRunResult.ok(_head)
            : const ProcessRunResult.failed('timeout', exitCode: 124),
      );
      expect(await failing.fileBirths(), isNull);

      final broken = ProjectGitService(
        '/p',
        git: (args) async {
          if (args.contains('rev-parse')) {
            return const ProcessRunResult.ok(_head);
          }
          throw StateError('no git');
        },
      );
      expect(await broken.fileBirths(), isNull);
    });
  });

  group('fileBirthsProvider', () {
    test(
      'the same HEAD runs no second command; a new HEAD reads again',
      () async {
        var head = _head;
        final ran = <String>[];
        final container = ProviderContainer(
          overrides: [
            projectGitRunnerProvider.overrideWithValue((args) async {
              final cmd = args.join(' ');
              ran.add(cmd);
              if (cmd.contains('rev-parse HEAD')) {
                return ProcessRunResult.ok('$head\n');
              }
              return const ProcessRunResult.ok('@1760000000\n\nlib/a.dart\n');
            }),
          ],
        );
        addTearDown(container.dispose);

        Future<FileBirths?> read() async {
          final sub = container.listen(fileBirthsProvider('/p'), (_, _) {});
          final births = await container.read(fileBirthsProvider('/p').future);
          sub.close();
          // autoDispose: la prossima lettura è una lettura nuova.
          await Future<void>.delayed(Duration.zero);
          return births;
        }

        final first = await read();
        expect(first!.bornAt.keys, ['lib/a.dart']);
        expect(ran.where((c) => c.contains('--diff-filter')), hasLength(1));

        final again = await read();
        expect(identical(again, first), isTrue);
        expect(ran.where((c) => c.contains('--diff-filter')), hasLength(1));
        expect(ran.where((c) => c.contains('rev-parse HEAD')), hasLength(2));

        head = 'fedcba9876543210fedcba9876543210fedcba98';
        final moved = await read();
        expect(moved!.headSha, head);
        expect(ran.where((c) => c.contains('--diff-filter')), hasLength(2));
      },
    );

    test('a project without commits is null, and runs no log', () async {
      final ran = <String>[];
      final container = ProviderContainer(
        overrides: [
          projectGitRunnerProvider.overrideWithValue((args) async {
            ran.add(args.join(' '));
            return const ProcessRunResult.failed('fatal');
          }),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(fileBirthsProvider('/w7'), (_, _) {});
      addTearDown(sub.close);
      expect(await container.read(fileBirthsProvider('/w7').future), isNull);
      expect(ran.where((c) => c.contains('--diff-filter')), isEmpty);
    });
  });
}
