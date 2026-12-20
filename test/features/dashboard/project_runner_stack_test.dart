import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/port_allocator.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/features/dashboard/services/project_runner.dart';
import 'package:flutter_test/flutter_test.dart';

/// Projects without a manifest: what «Avvia», «Build», «Test» and «Pulisci»
/// run now comes from the detected stack before the bare language.
void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('stack_runner'));
  tearDown(() => root.deleteSync(recursive: true));

  Directory project(
    String name,
    Map<String, String> files, {
    List<String> dirs = const [],
  }) {
    final d = Directory('${root.path}/$name')..createSync();
    files.forEach((rel, content) {
      File('${d.path}/$rel')
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
    });
    for (final sub in dirs) {
      Directory('${d.path}/$sub').createSync(recursive: true);
    }
    return d;
  }

  String pkg(Map<String, String> deps, Map<String, String> scripts) =>
      jsonEncode({'dependencies': deps, 'scripts': scripts});

  test('Vite: «Avvia» starts the dev server on the project\'s own port — '
      'it was «npm start», which Vite does not define', () {
    final d = project(
      'keynote',
      {
        'package.json': pkg(
          {'vite': '7'},
          {'dev': 'vite', 'build': 'vite build'},
        ),
      },
      dirs: ['node_modules'],
    );
    final port = stablePortFor(d.path);

    expect(
      ProjectRunner.commandFor(d.path),
      "cd '${d.path}' && exec npm run dev -- --host 127.0.0.1 "
      '--port $port --strictPort',
    );
    expect(ProjectRunner.canRun(d.path), isTrue);
    expect(
      ProjectRunner.buildCommandFor(d.path),
      "cd '${d.path}' && exec npm run build",
    );
    expect(ProjectRunner.serverUrlFor(d.path), 'http://127.0.0.1:$port/');
    // Nessuno script di test: niente «Test», non il «npm test» del
    // linguaggio che fallirebbe.
    expect(ProjectRunner.testCommandFor(d.path), isNull);
  });

  test(
    'when cd fails, nothing else runs: compound commands are grouped',
    () async {
      final d = project('gone', {
        'package.json': pkg({'next': '15'}, {'dev': 'next dev'}),
      });
      final cmd = ProjectRunner.commandFor(d.path);
      d.deleteSync(recursive: true);

      final r = await Process.run('bash', [
        '-c',
        cmd.replaceAll('pnpm', 'echo').replaceAll('npm', 'echo RAN'),
      ]);
      expect(r.stdout.toString(), isNot(contains('RAN')));
      d.createSync();
    },
  );

  test('a plain Maven library has nothing to run: «Avvia» is not offered, '
      'not the «mvn exec:java» that needs a main class', () {
    final d = project('lib_java', {'pom.xml': '<project></project>'});

    expect(ProjectRunner.canRun(d.path), isFalse);
    expect(
      ProjectRunner.testCommandFor(d.path),
      "cd '${d.path}' && exec mvn -q test",
    );
  });

  test('without node_modules the dependencies are installed first, and '
      '«Ferma» still stops the server: the last command is exec\'d', () async {
    final d = project('next_app', {
      'package.json': pkg({'next': '15'}, {'dev': 'next dev'}),
      'pnpm-lock.yaml': '',
    });
    final cmd = ProjectRunner.commandFor(d.path);

    expect(
      cmd,
      "cd '${d.path}' && { test -d node_modules || pnpm install; "
      'exec pnpm run dev --hostname 127.0.0.1 --port ${stablePortFor(d.path)}; }',
    );
    // È shell valida.
    final syntax = await Process.run('bash', ['-n', '-c', cmd]);
    expect(syntax.exitCode, 0, reason: syntax.stderr.toString());
  });

  test('Spring Boot: tests through the Maven wrapper, run with the port', () {
    final d = project('shop', {
      'pom.xml':
          '<project><parent>spring-boot-starter-parent</parent></project>',
      'mvnw': '#!/bin/sh',
    });

    expect(
      ProjectRunner.testCommandFor(d.path),
      "cd '${d.path}' && exec sh mvnw -q test",
    );
    expect(
      ProjectRunner.commandFor(d.path),
      contains('--server.port=${stablePortFor(d.path)}'),
    );
    expect(ProjectRunner.canClean(d.path, ProjectKind.java), isTrue);
    expect(
      ProjectRunner.cleanCommand(d.path),
      "cd '${d.path}' && exec sh mvnw -q clean",
    );
  });

  test('a static site gets its own port, not the 8788 every site shared', () {
    final a = project('site_a', {'index.html': '<html></html>'});
    final b = project('site_b', {'index.html': '<html></html>'});

    expect(ProjectRunner.commandFor(a.path), isNot(contains('8788')));
    expect(stablePortFor(a.path), isNot(stablePortFor(b.path)));
  });

  test('the manifest still wins over the detected stack', () {
    final d = project(
      'vite_adopted',
      {
        'package.json': pkg({'vite': '7'}, {'dev': 'vite'}),
      },
      dirs: ['node_modules'],
    );
    const ProjectManifest(
      type: 'web',
      recipe: 'web.vite-react',
      kind: ProjectKind.node,
      shape: RunShape.server,
      port: 5150,
      run: 'npm run dev -- --port 5150',
      open: 'http://127.0.0.1:5150/',
    ).save(d.path);

    expect(
      ProjectRunner.commandFor(d.path),
      "cd '${d.path}' && exec npm run dev -- --port 5150",
    );
    expect(ProjectRunner.serverUrlFor(d.path), 'http://127.0.0.1:5150/');
  });

  test('Flutter keeps the target-aware flutter run', () {
    final d = project(
      'app',
      {
        'pubspec.yaml':
            'name: app\ndependencies:\n  flutter:\n    sdk: flutter',
      },
      dirs: ['linux', 'android'],
    );

    expect(ProjectRunner.commandFor(d.path), contains('flutter run -d linux'));
    expect(ProjectRunner.serverUrlFor(d.path), isNull);
  });

  test('a project the detector does not know keeps its kind\'s commands', () {
    final d = project('tool', {'go.mod': 'module tool'});

    expect(ProjectRunner.commandFor(d.path), "cd '${d.path}' && exec go run .");
  });

  group('stablePortFor', () {
    test('is the same every time, in 5100–5199, never a reserved port', () {
      for (final name in ['a', 'b', 'c', 'progetto con spazi', 'x' * 80]) {
        final p = stablePortFor('/home/u/$name');
        expect(p, stablePortFor('/home/u/$name'));
        expect(p, inInclusiveRange(5100, 5199));
        expect(reservedPorts, isNot(contains(p)));
      }
    });

    test('skips ports other projects already claim', () {
      final first = stablePortFor('/p');
      expect(stablePortFor('/p', claimed: {first}), isNot(first));
    });
  });
}
