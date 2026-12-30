import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/services/scaffold_runner.dart';
import 'package:flutter_test/flutter_test.dart';

Recipe _recipe(
  List<RecipeStep> steps, {
  Map<String, String> files = const {},
  List<String> removeAfter = const [],
  bool filesFirst = false,
  String? pinsTool,
}) => Recipe(
  id: 'test',
  type: AppType.other,
  kind: ProjectKind.generic,
  label: 't',
  blurb: 't',
  steps: steps,
  files: (_) => files,
  removeAfter: removeAfter,
  filesFirst: filesFirst,
  pinsTool: pinsTool,
);

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('runner'));
  tearDown(() => root.deleteSync(recursive: true));

  RecipePlan plan(
    List<RecipeStep> steps, {
    Map<String, String> files = const {},
    List<String> removeAfter = const [],
    bool filesFirst = false,
  }) => planRecipe(
    _recipe(
      steps,
      files: files,
      removeAfter: removeAfter,
      filesFirst: filesFirst,
    ),
    slug: 'demo',
    root: root.path,
  );

  test('runs argv steps in order under setsid, in the right folder, with the '
      'quiet environment, then writes the files', () async {
    final runner = ScaffoldRunner();
    final lines = <String>[];
    final outcome = await runner.run(
      plan(
        [
          const RecipeStep(['git', 'init', '-q', '{dir}']),
          const RecipeStep([
            'git',
            'config',
            '--get',
            'core.bare',
          ], cwd: StepCwd.dir),
        ],
        files: {'src/a.txt': 'ciao'},
      ),
      onOutput: (_, l) => lines.add(l),
    );
    expect(outcome.ok, isTrue, reason: outcome.message);
    expect(Directory('${root.path}/demo/.git').existsSync(), isTrue);
    expect(lines, contains('false'));
    expect(File('${root.path}/demo/src/a.txt').readAsStringSync(), 'ciao');
  });

  test('the version of the tool on this computer goes in the files; one '
      'that does not say it stops the creation', () async {
    RecipePlan pinned(String tool) => planRecipe(
      _recipe(const [], files: {'a.txt': 'v$kToolVersionMark'}, pinsTool: tool),
      slug: 'demo',
      root: root.path,
    );
    final silent = await ScaffoldRunner().run(pinned('true'));
    expect(silent.ok, isFalse);
    expect(silent.message, contains('versione di true'));
    expect(Directory('${root.path}/demo').existsSync(), isFalse);

    final git = '${Process.runSync('git', ['--version']).stdout}';
    final version = RegExp(r'\d+\.\d+\.\d+').firstMatch(git)!.group(0);
    final ok = await ScaffoldRunner().run(pinned('git'));
    expect(ok.ok, isTrue, reason: ok.message);
    expect(File('${root.path}/demo/a.txt').readAsStringSync(), 'v$version');
  });

  test('what a generator downloaded to unpack is removed afterwards: the '
      'Spring starter.zip stayed in the project', () async {
    final outcome = await ScaffoldRunner().run(
      plan(
        [
          const RecipeStep(['touch', 'starter.zip'], cwd: StepCwd.dir),
        ],
        files: {'a.txt': 'ciao'},
        removeAfter: ['starter.zip'],
      ),
    );
    expect(outcome.ok, isTrue, reason: outcome.message);
    expect(File('${root.path}/demo/starter.zip').existsSync(), isFalse);
    expect(File('${root.path}/demo/a.txt').existsSync(), isTrue);
  });

  test('a step that reads what the recipe writes needs filesFirst: `cargo '
      'fetch` wants the Cargo.toml', () async {
    const readsTheFile = RecipeStep(['cat', 'a.txt'], cwd: StepCwd.dir);
    final byDefault = await ScaffoldRunner().run(
      plan(const [readsTheFile], files: {'a.txt': 'ciao'}),
    );
    expect(byDefault.ok, isFalse, reason: 'by default the files come last');

    Directory('${root.path}/demo').deleteSync(recursive: true);
    final lines = <String>[];
    final first = await ScaffoldRunner().run(
      plan(const [readsTheFile], files: {'a.txt': 'ciao'}, filesFirst: true),
      onOutput: (_, l) => lines.add(l),
    );
    expect(first.ok, isTrue, reason: first.message);
    expect(lines, ['ciao']);
    expect(File('${root.path}/demo/a.txt').readAsStringSync(), 'ciao');
  });

  test(
    'filesFirst still removes what a step leaves behind, afterwards',
    () async {
      final outcome = await ScaffoldRunner().run(
        plan(
          const [
            RecipeStep(['touch', 'junk.zip'], cwd: StepCwd.dir),
          ],
          files: {'a.txt': 'ciao'},
          removeAfter: ['junk.zip'],
          filesFirst: true,
        ),
      );
      expect(outcome.ok, isTrue, reason: outcome.message);
      expect(File('${root.path}/demo/junk.zip').existsSync(), isFalse);
      expect(File('${root.path}/demo/a.txt').existsSync(), isTrue);
    },
  );

  test('environment: DO_NOT_TRACK and friends reach the step', () async {
    final seen = <String, String>{};
    final runner = ScaffoldRunner(
      start: (exe, args, {required workingDirectory, required environment}) {
        seen.addAll(environment);
        return Process.start('true', const []);
      },
    );
    await runner.run(
      plan(const [
        RecipeStep(['git', 'status']),
      ]),
    );
    expect(seen['DO_NOT_TRACK'], '1');
    expect(seen['GOTOOLCHAIN'], 'local');
  });

  test('a failing step stops everything and says where', () async {
    final outcome = await ScaffoldRunner().run(
      plan(const [
        RecipeStep(['git', 'no-such-subcommand']),
        RecipeStep(['git', 'init', '{dir}']),
      ]),
    );
    expect(outcome.ok, isFalse);
    expect(outcome.failedStep, 0);
    expect(outcome.message, contains('Si è fermato a: git no-such-subcommand'));
    expect(Directory('${root.path}/demo').existsSync(), isFalse);
  });

  test('a non-empty target folder is refused before anything runs', () async {
    File('${root.path}/demo/keep.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    var started = false;
    final outcome =
        await ScaffoldRunner(
          start:
              (exe, args, {required workingDirectory, required environment}) {
                started = true;
                return Process.start('true', const []);
              },
        ).run(
          plan(const [
            RecipeStep(['git', 'init', '{dir}']),
          ]),
        );
    expect(outcome.ok, isFalse);
    expect(started, isFalse);
    expect(outcome.message, contains('esiste già'));
  });

  test('the guard can refuse a step', () async {
    final outcome =
        await ScaffoldRunner(
          guard: (cmd) => cmd.contains('init') ? 'no' : null,
        ).run(
          plan(const [
            RecipeStep(['git', 'init', '{dir}']),
          ]),
        );
    expect(outcome.ok, isFalse);
    expect(outcome.message, contains('rifiutato'));
  });

  test(
    'stdin is closed: a step waiting for input gets EOF, not a hang',
    () async {
      final outcome =
          await ScaffoldRunner(
            // `git hash-object --stdin` reads stdin to EOF and prints a hash.
          ).run(
            plan(const [
              RecipeStep(['git', 'hash-object', '--stdin'], cwd: StepCwd.dir),
            ]),
          );
      expect(outcome.ok, isTrue, reason: outcome.message);
    },
  );

  test('cancel kills the whole process group, children included — through '
      'the real setsid start', () async {
    final pidFile = '${root.path}/child.pid';
    final cancel = ScaffoldCancel();
    // The default starter: `setsid bash -c …`. bash starts a background
    // sleep, records its pid, waits. Killing only bash would orphan sleep;
    // killing the group (pid == pgid under setsid) takes both.
    final runner = ScaffoldRunner(killGrace: const Duration(milliseconds: 300));
    final future = runner.run(
      plan([
        RecipeStep(['bash', '-c', 'sleep 30 & echo \$! > $pidFile; wait']),
      ]),
      cancel: cancel,
    );
    for (var i = 0; i < 100 && !File(pidFile).existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final child = int.parse(File(pidFile).readAsStringSync().trim());
    cancel.cancel();
    final outcome = await future;
    expect(outcome.cancelled, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final alive = Process.runSync('kill', ['-0', '$child']).exitCode == 0;
    expect(alive, isFalse, reason: 'sleep $child survived the cancel');
  });

  test('a step past its timeout is stopped and reported', () async {
    final outcome =
        await ScaffoldRunner(
          killGrace: const Duration(milliseconds: 200),
          start:
              (exe, args, {required workingDirectory, required environment}) =>
                  Process.start('setsid', ['sleep', '30']),
        ).run(
          plan(const [
            RecipeStep(['git', 'x'], timeout: Duration(milliseconds: 300)),
          ]),
        );
    expect(outcome.ok, isFalse);
    expect(outcome.message, contains('Troppo lento'));
  });

  test(
    'a generator that exits 0 without making the folder is a failure',
    () async {
      final outcome = await ScaffoldRunner().run(
        plan(const [
          RecipeStep(['git', '--version']),
        ]),
      );
      expect(outcome.ok, isFalse);
      expect(outcome.message, contains('senza creare'));
    },
  );

  group('off Linux there is no setsid', () {
    test('Linux keeps setsid in front of the step', () {
      final l = ScaffoldRunner(os: HostOs.linux).startOf(['git', 'init']);
      expect(l.executable, 'setsid');
      expect(l.arguments, ['git', 'init']);
      expect(l.ownGroup, isTrue);
    });

    test('macOS: the system perl gives the step its own group', () {
      final l = ScaffoldRunner(
        os: HostOs.macos,
        exists: (p) => p == ScaffoldRunner.macPerl,
      ).startOf(['npx', 'create-vite', 'x']);
      expect(l.executable, '/usr/bin/perl');
      expect(l.arguments.sublist(l.arguments.length - 4), [
        '--',
        'npx',
        'create-vite',
        'x',
      ]);
      expect(l.ownGroup, isTrue);
    });

    test('macOS without perl, and Windows: the step starts as it is', () {
      for (final runner in [
        ScaffoldRunner(os: HostOs.macos, exists: (_) => false),
        ScaffoldRunner(os: HostOs.windows),
      ]) {
        final l = runner.startOf(['flutter', 'create', 'x']);
        expect(l.executable, 'flutter');
        expect(l.arguments, ['create', 'x']);
        expect(l.ownGroup, isFalse);
      }
    });

    test(
      'the perl line really runs a step and reports its exit code',
      () async {
        if (!File(ScaffoldRunner.macPerl).existsSync()) return;
        final runner = ScaffoldRunner(os: HostOs.macos);
        final lines = <String>[];
        final ok = await runner.run(
          plan(const [
            RecipeStep(['git', 'init', '-q', '{dir}']),
          ]),
          onOutput: (_, l) => lines.add(l),
        );
        expect(ok.ok, isTrue, reason: ok.message);
        expect(Directory('${root.path}/demo/.git').existsSync(), isTrue);
        // The runner refuses a folder that is already there.
        Directory('${root.path}/demo').deleteSync(recursive: true);
        final ko = await runner.run(
          plan(const [
            RecipeStep(['false']),
          ]),
        );
        expect(ko.ok, isFalse);
        expect(ko.exitCode, 1);
        final missing = await runner.run(
          plan(const [
            RecipeStep(['no-such-program-xyz']),
          ]),
        );
        expect(missing.ok, isFalse);
        expect(missing.exitCode, 127);
      },
    );
  });
}
