import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/services/project_runner.dart';
import 'package:flutter_test/flutter_test.dart';

/// Project paths reach shell commands from the workspace scanner AND from the
/// agent, which can create folders with arbitrary names via write_file. These
/// tests prove the generated commands treat the path as data, not as script.
void main() {
  group('shellQuote', () {
    test('wraps in single quotes and escapes embedded quotes', () {
      expect(shellQuote('/a/b'), "'/a/b'");
      expect(shellQuote("/tmp/l'app"), r"'/tmp/l'\''app'");
    });
  });

  group('command substitution in a folder name is inert', () {
    const nasty = r'/tmp/evil$(touch /tmp/should_not_exist)';

    test('every kind quotes the path in run/build/test', () {
      for (final kind in ProjectKind.values) {
        final cmds = commandsForKind(kind, nasty, exists: (_) => true);
        for (final cmd in [cmds.run, cmds.build, cmds.test]) {
          if (cmd == null) continue;
          expect(
            cmd,
            contains(shellQuote(nasty)),
            reason: '$kind must single-quote the project path',
          );
          expect(
            cmd,
            isNot(contains('"$nasty"')),
            reason: '$kind still uses double quotes: substitution would run',
          );
        }
      }
    });

    test('verify gate quotes the path exactly once', () {
      final go = verifyCommandForKind(ProjectKind.go, nasty)!;
      expect(go, startsWith("cd '$nasty'"));
      // The historical bug: a pre-quoted argument produced cd ''path''.
      expect(go, isNot(contains("''")));
    });
  });

  group('proof by execution', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('quoting'));
    tearDown(() => root.deleteSync(recursive: true));

    test(
      'the generated command does NOT execute an injected substitution',
      () async {
        final marker = File('${root.path}/pwned');
        // A folder whose NAME is a command substitution — exactly what an
        // agent could create inside its workspace. The payload writes a
        // RELATIVE path (a folder name cannot contain '/'), so the shell runs
        // with root as its working directory.
        final project = Directory('${root.path}/app\$(touch pwned)')
          ..createSync();

        // `make` fails (no Makefile) — irrelevant: what matters is whether the
        // substitution ran while the shell parsed the command.
        final cmd = commandsForKind(
          ProjectKind.cpp,
          project.path,
          exists: (_) => false,
        ).build!;
        final result = await Process.run('sh', [
          '-c',
          cmd,
        ], workingDirectory: root.path);

        expect(
          marker.existsSync(),
          isFalse,
          reason: 'INJECTION: the folder name executed as a command',
        );
        // And the cd actually landed in the real directory (it did not fail
        // with "can't cd to /tmp/.../app" — the truncated, unquoted path).
        expect(
          '${result.stdout}${result.stderr}',
          isNot(contains("can't cd")),
          reason: 'the path was mangled instead of being passed intact',
        );
      },
    );

    test('Run/Clean on a poisoned FLUTTER project execute nothing', () async {
      final marker = File('${root.path}/pwned_run');
      final project = Directory('${root.path}/myapp\$(touch pwned_run)')
        ..createSync();
      // A real pubspec: this is what makes ProjectRunner take the Flutter
      // branch — the branch that skipped the first round of hardening.
      File('${project.path}/pubspec.yaml').writeAsStringSync(
        'name: myapp\ndependencies:\n  flutter:\n    sdk: flutter\n',
      );

      // The adversarial review caught the first version of this file giving
      // false confidence: it drove commandsForKind directly, but the Run
      // button never goes there for Flutter — ProjectRunner short-circuits.
      // This is the path the user actually clicks.
      for (final cmd in [
        ProjectRunner.commandFor(project.path),
        ProjectRunner.cleanCommand(project.path),
      ]) {
        expect(cmd, contains(shellQuote(project.path)));
        expect(
          cmd,
          isNot(contains('"${project.path}"')),
          reason: 'double quotes: the folder name would execute on Run',
        );
        // `exec flutter …` fails (no SDK guarantee here) — irrelevant: the
        // question is whether the substitution fires during word expansion.
        await Process.run('sh', ['-c', cmd], workingDirectory: root.path);
        expect(
          marker.existsSync(),
          isFalse,
          reason: 'INJECTION on the dashboard Run/Clean path',
        );
      }
    });

    test(
      'a folder with an apostrophe survives the verify gate command',
      () async {
        final project = Directory("${root.path}/l'app")..createSync();
        final cmd = verifyCommandForKind(ProjectKind.go, project.path)!
            // Keep only the cd: `go` may not exist on the test machine.
            .split(' && ')
            .first;
        final result = await Process.run('sh', ['-c', '$cmd && pwd']);

        expect(result.exitCode, 0, reason: 'cd failed: ${result.stderr}');
        expect((result.stdout as String).trim(), project.path);
      },
    );
  });
}
