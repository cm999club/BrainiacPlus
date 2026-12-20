import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/stack_detector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'displayName reads like a sentence, label stays the uppercase badge',
    () {
      expect(ProjectKind.flutter.displayName, 'Flutter');
      expect(ProjectKind.dart.displayName, 'Dart');
      expect(ProjectKind.node.displayName, 'Node');
      expect(ProjectKind.python.displayName, 'Python');
      expect(ProjectKind.go.displayName, 'Go');
      expect(ProjectKind.rust.displayName, 'Rust');
      expect(ProjectKind.java.displayName, 'Java');
      expect(ProjectKind.cpp.displayName, 'C/C++');
      expect(ProjectKind.asm.displayName, 'Assembly');
      expect(ProjectKind.unknown.displayName, 'sconosciuto');
      // Every kind has a name that is not the badge shouting.
      for (final k in ProjectKind.values) {
        expect(k.displayName, isNotEmpty);
      }
      expect(ProjectKind.rust.label, 'RUST');
    },
  );

  group('detectKindFromListing', () {
    ProjectKind detect(List<String> files, {bool flutter = false}) =>
        detectKindFromListing(files, pubspecHasFlutter: flutter);

    test('pubspec: flutter when the pubspec says so, dart otherwise', () {
      expect(detect(['pubspec.yaml'], flutter: true), ProjectKind.flutter);
      expect(detect(['pubspec.yaml']), ProjectKind.dart);
    });

    test('pubspec wins over package.json (flutter web carries both)', () {
      expect(
        detect(['pubspec.yaml', 'package.json'], flutter: true),
        ProjectKind.flutter,
      );
    });

    test('one marker per stack', () {
      expect(detect(['package.json']), ProjectKind.node);
      expect(detect(['pom.xml']), ProjectKind.java);
      expect(detect(['build.gradle.kts']), ProjectKind.java);
      expect(detect(['requirements.txt']), ProjectKind.python);
      expect(detect(['pyproject.toml']), ProjectKind.python);
      expect(detect(['CMakeLists.txt', 'main.cpp']), ProjectKind.cpp);
      expect(detect(['Makefile', 'main.c']), ProjectKind.cpp);
      expect(detect(['go.mod']), ProjectKind.go);
      expect(detect(['Cargo.toml']), ProjectKind.rust);
    });

    test('asm sources trump a plain Makefile', () {
      expect(detect(['Makefile', 'boot.asm']), ProjectKind.asm);
      expect(detect(['hello.asm']), ProjectKind.asm);
      expect(detect(['start.s']), ProjectKind.asm);
    });

    test('nothing recognizable -> unknown', () {
      expect(detect(['README.md', 'notes.txt']), ProjectKind.unknown);
    });
  });

  group('detectProjectKind on a real directory', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('kind'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('reads the pubspec to tell flutter from dart', () {
      File('${dir.path}/pubspec.yaml').writeAsStringSync(
        'name: x\ndependencies:\n  flutter:\n    sdk: flutter\n',
      );
      expect(detectProjectKind(dir.path), ProjectKind.flutter);
      File('${dir.path}/pubspec.yaml').writeAsStringSync('name: x\n');
      expect(detectProjectKind(dir.path), ProjectKind.dart);
    });

    test('missing folder -> unknown', () {
      expect(detectProjectKind('${dir.path}/nope'), ProjectKind.unknown);
    });
  });

  group('commandsForKind', () {
    test('python picks the real entrypoint and skips absent actions', () {
      final withMain = commandsForKind(
        ProjectKind.python,
        '/p',
        exists: (rel) => rel == 'main.py' || rel == 'requirements.txt',
      );
      expect(withMain.run, contains('python3 main.py'));
      expect(withMain.build, contains('pip install -r requirements.txt'));

      final bare = commandsForKind(
        ProjectKind.python,
        '/p',
        exists: (_) => false,
      );
      expect(bare.run, isNull);
      expect(bare.build, isNull);
      expect(bare.test, contains('pytest'));
    });

    test('java prefers gradle when a gradle build file exists', () {
      final gradle = commandsForKind(
        ProjectKind.java,
        '/p',
        exists: (rel) => rel == 'build.gradle',
      );
      expect(gradle.run, contains('./gradlew run'));
      final maven = commandsForKind(
        ProjectKind.java,
        '/p',
        exists: (_) => false,
      );
      expect(maven.build, contains('mvn -q package'));
    });

    test('asm assembles with nasm and links with ld', () {
      final asm = commandsForKind(ProjectKind.asm, '/p', exists: (_) => false);
      expect(asm.run, contains('nasm -f elf64'));
      expect(asm.run, contains('ld '));
      expect(asm.test, isNull);
    });

    test('node, go, rust, cpp all produce runnable commands', () {
      expect(
        commandsForKind(ProjectKind.node, '/p', exists: (_) => false).run,
        contains('npm start'),
      );
      expect(
        commandsForKind(ProjectKind.go, '/p', exists: (_) => false).run,
        contains('go run .'),
      );
      expect(
        commandsForKind(ProjectKind.rust, '/p', exists: (_) => false).test,
        contains('cargo test'),
      );
      expect(
        commandsForKind(
          ProjectKind.cpp,
          '/p',
          exists: (rel) => rel == 'CMakeLists.txt',
        ).build,
        contains('cmake --build build'),
      );
    });

    test('unknown has no commands', () {
      final none = commandsForKind(
        ProjectKind.unknown,
        '/p',
        exists: (_) => false,
      );
      expect(none.run, isNull);
      expect(none.build, isNull);
      expect(none.test, isNull);
    });
  });

  group('verifyCommandForKind', () {
    test('every toolchain gets its own gate; asm/unknown honestly none', () {
      CargoChecks.useProbe(() => true);
      addTearDown(CargoChecks.useProbe);
      expect(
        verifyCommandForKind(ProjectKind.flutter, '/p'),
        contains('flutter analyze && flutter test'),
      );
      expect(verifyCommandForKind(ProjectKind.go, '/p'), contains('go vet'));
      expect(
        verifyCommandForKind(ProjectKind.python, '/p'),
        contains('pytest'),
      );
      expect(verifyCommandForKind(ProjectKind.asm, '/p'), isNull);
      expect(verifyCommandForKind(ProjectKind.unknown, '/p'), isNull);
    });
  });

  group('the Rust check', () {
    tearDown(CargoChecks.useProbe);

    test('with clippy and rustfmt: format, clippy as errors, the tests', () {
      CargoChecks.useProbe(() => true);

      expect(
        verifyCommandForKind(ProjectKind.rust, '/p'),
        "cd '/p' && $rustVerify",
      );
      expect(
        rustVerify,
        'cargo fmt --check && cargo clippy --all-targets --quiet -- -D '
        'warnings && cargo test --quiet',
      );
      expect(verifyDescriptionForKind(ProjectKind.rust), rustVerify);
    });

    test('without either of them: cargo test, as before', () {
      CargoChecks.useProbe(() => false);

      expect(
        verifyCommandForKind(ProjectKind.rust, '/p'),
        "cd '/p' && cargo test",
      );
      expect(verifyDescriptionForKind(ProjectKind.rust), 'cargo test');
    });

    test('the path is quoted once, whatever the check', () {
      CargoChecks.useProbe(() => true);
      expect(
        verifyCommandForKind(ProjectKind.rust, "/a b/it's"),
        startsWith("cd '/a b/it'\\''s' && cargo fmt"),
      );
    });

    test('the kind and the stack read the same answer', () {
      for (final has in [true, false]) {
        CargoChecks.useProbe(() => has);
        final verify = has ? rustVerify : 'cargo test';
        expect(currentRustVerify(), verify);
        expect(verifyCommandForKind(ProjectKind.rust, '/p'), endsWith(verify));
        final stack = detectStackFromFiles({
          'Cargo.toml',
        }, (_) => '[package]\nname = "x"');
        expect(stack?.verify, verify);
      }
    });

    test('the probe runs once for a while, then again', () {
      var asked = 0;
      var now = DateTime(2026, 10, 18, 12);
      CargoChecks.useProbe(() {
        asked++;
        return asked.isOdd;
      }, () => now);

      expect(CargoChecks.available, isTrue);
      expect(CargoChecks.available, isTrue);
      expect(asked, 1);

      // The user installs (or removes) a tool: it is noticed, not at once
      // but soon.
      now = now.add(const Duration(seconds: 31));
      expect(CargoChecks.available, isFalse);
      expect(CargoChecks.available, isFalse);
      expect(asked, 2);
    });

    group('probeCargoChecks on a real PATH', () {
      late Directory bin;
      setUp(() {
        bin = Directory.systemTemp.createTempSync('fake_cargo');
        // The PATH is this folder alone: the machine's own cargo must not
        // answer. `timeout` is what the probe runs cargo through.
        Link('${bin.path}/timeout').createSync('/usr/bin/timeout');
      });
      tearDown(() => bin.deleteSync(recursive: true));

      /// A `cargo` that answers `--version` to the subcommands in [works]
      /// and fails the others, like cargo without the component.
      Map<String, String> envWith(Set<String> works, {bool cargo = true}) {
        if (cargo) {
          final cases = works.isEmpty
              ? ''
              : '  ${works.join('|')}) exit 0 ;;\n';
          final f = File('${bin.path}/cargo')
            ..writeAsStringSync(
              '#!/bin/sh\n'
              'case "\$1" in\n'
              '$cases'
              'esac\n'
              'echo "error: no such command: \$1" >&2\n'
              'exit 101\n',
            );
          Process.runSync('chmod', ['+x', f.path]);
        }
        return {'PATH': bin.path, 'HOME': bin.path};
      }

      test('both subcommands answer: yes', () {
        expect(probeCargoChecks(env: envWith({'clippy', 'fmt'})), isTrue);
      });

      test('either one missing: no', () {
        expect(probeCargoChecks(env: envWith({'fmt'})), isFalse);
        expect(probeCargoChecks(env: envWith({'clippy'})), isFalse);
        expect(probeCargoChecks(env: envWith({})), isFalse);
      });

      test('no cargo at all: no, and no exception', () {
        expect(probeCargoChecks(env: envWith({}, cargo: false)), isFalse);
      });

      test('a cargo that ignores SIGTERM is killed: no, within seconds', () {
        // The fake cargo traps TERM, then `exec`s a sleep of a minute.
        // The ignored TERM survives the exec, so only SIGKILL ends it.
        // Without `timeout -k` the probe waits the whole minute.
        final f = File('${bin.path}/cargo')
          ..writeAsStringSync("#!/bin/sh\ntrap '' TERM\nexec /bin/sleep 60\n");
        Process.runSync('chmod', ['+x', f.path]);
        final watch = Stopwatch()..start();
        expect(
          probeCargoChecks(env: {'PATH': bin.path, 'HOME': bin.path}),
          isFalse,
        );
        expect(watch.elapsed, lessThan(const Duration(seconds: 15)));
      }, timeout: const Timeout(Duration(seconds: 40)));
    });
  });
}
