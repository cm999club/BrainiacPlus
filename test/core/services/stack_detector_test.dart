import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/stack_detector.dart';
import 'package:flutter_test/flutter_test.dart';

/// A project as a map of relative path → content; directories are entries
/// with a trailing slash in [dirs].
DetectedStack? detect(
  Map<String, String> files, {
  Set<String> dirs = const {},
}) {
  final names = {for (final p in files.keys) p.split('/').first, ...dirs};
  return detectStackFromFiles(names, (rel) => files[rel]);
}

String pkg({
  Map<String, String> deps = const {},
  Map<String, String> devDeps = const {},
  Map<String, String> scripts = const {},
}) => jsonEncode({
  'name': 'x',
  'scripts': scripts,
  'dependencies': deps,
  'devDependencies': devDeps,
});

void main() {
  group('Node', () {
    test('Next.js: dev server on its own loopback port, not «npm start» — '
        'that serves a build that does not exist', () {
      final s = detect(
        {
          'package.json': pkg(
            deps: {'next': '15.5.0', 'react': '19.0.0'},
            scripts: {
              'dev': 'next dev',
              'build': 'next build',
              'lint': 'eslint',
            },
          ),
          'package-lock.json': '{}',
        },
        dirs: {'node_modules'},
      )!;

      expect(s.id, 'node.next');
      expect(s.label, 'Next.js');
      expect(s.manager, 'npm');
      expect(s.shape, RunShape.server);
      expect(s.needsPort, isTrue);
      expect(s.run, 'npm run dev -- --hostname 127.0.0.1 --port {port}');
      expect(s.build, 'npm run build');
      expect(s.verify, 'npm run lint && npm run build');
      expect(s.openPath, '/');
      expect(s.type, AppType.fullstack);
    });

    test('Vite had «npm start», which it does not define: «Avvia» failed', () {
      final s = detect(
        {
          'package.json': pkg(
            devDeps: {'vite': '7.0.0'},
            scripts: {'dev': 'vite', 'build': 'tsc -b && vite build'},
          ),
        },
        dirs: {'node_modules'},
      )!;

      expect(s.id, 'node.vite');
      expect(
        s.run,
        'npm run dev -- --host 127.0.0.1 --port {port} --strictPort',
      );
      expect(s.verify, 'npm run build');
    });

    test('the lockfile decides the package manager', () {
      Map<String, String> files(String lock) => {
        'package.json': pkg(
          deps: {'next': '15.0.0'},
          scripts: {'dev': 'next dev'},
        ),
        lock: '',
      };
      expect(
        detect(files('pnpm-lock.yaml'), dirs: {'node_modules'})!.run,
        'pnpm run dev --hostname 127.0.0.1 --port {port}',
      );
      expect(
        detect(files('yarn.lock'), dirs: {'node_modules'})!.manager,
        'yarn',
      );
      expect(detect(files('bun.lock'), dirs: {'node_modules'})!.manager, 'bun');
    });

    test('without node_modules the dependencies are installed first, with '
        'the same manager', () {
      final s = detect({
        'package.json': pkg(
          deps: {'next': '15.0.0'},
          scripts: {'dev': 'next dev'},
        ),
        'pnpm-lock.yaml': '',
      })!;

      expect(
        s.run,
        'test -d node_modules || pnpm install; '
        'exec pnpm run dev --hostname 127.0.0.1 --port {port}',
      );
    });

    test('npm\'s placeholder test script is not a test', () {
      final s = detect(
        {
          'package.json': pkg(
            devDeps: {'vite': '7.0.0'},
            scripts: {
              'dev': 'vite',
              'test': 'echo "Error: no test specified" && exit 1',
            },
          ),
        },
        dirs: {'node_modules'},
      )!;

      expect(s.test, isNull);
    });

    test('a real test script joins the check', () {
      final s = detect(
        {
          'package.json': pkg(
            devDeps: {'vite': '7.0.0', 'vitest': '3.0.0'},
            scripts: {
              'dev': 'vite',
              'build': 'vite build',
              'test': 'vitest run',
            },
          ),
        },
        dirs: {'node_modules'},
      )!;

      expect(s.test, 'npm run test');
      expect(s.verify, 'npm run test && npm run build');
    });

    test('NestJS reads its port from PORT', () {
      final s = detect(
        {
          'package.json': pkg(
            deps: {'@nestjs/core': '11.0.0'},
            scripts: {'start': 'nest start', 'start:dev': 'nest start --watch'},
          ),
        },
        dirs: {'node_modules'},
      )!;

      expect(s.id, 'node.nest');
      expect(s.run, 'env PORT={port} HOST=127.0.0.1 npm run start:dev');
      expect(s.shape, RunShape.server);
    });

    test('Express without a dev script runs start, with PORT', () {
      final s = detect(
        {
          'package.json': pkg(
            deps: {'express': '5.0.0'},
            scripts: {'start': 'node server.js'},
          ),
        },
        dirs: {'node_modules'},
      )!;

      expect(s.id, 'node.server');
      expect(s.label, 'Node (Express)');
      expect(s.run, 'env PORT={port} HOST=127.0.0.1 npm run start');
    });

    test('a package.json with nothing to run is left to the kind', () {
      expect(detect({'package.json': pkg()}), isNull);
    });

    test('a broken package.json is left to the kind, not a crash', () {
      expect(detect({'package.json': '{ not json'}), isNull);
    });
  });

  group('Java', () {
    const springPom = '''
<project>
  <parent><artifactId>spring-boot-starter-parent</artifactId></parent>
  <dependencies>
    <dependency><artifactId>spring-boot-starter-web</artifactId></dependency>
    <dependency><artifactId>spring-boot-starter-actuator</artifactId></dependency>
  </dependencies>
</project>''';

    test('Spring Boot with Maven: spring-boot:run on its port — it was '
        'mvn exec:java, which needs a main class nobody configured', () {
      final s = detect({'pom.xml': springPom, 'mvnw': '#!/bin/sh'})!;

      expect(s.id, 'java.spring-maven');
      expect(s.label, 'Spring Boot (Maven)');
      expect(s.kind, ProjectKind.java);
      expect(
        s.run,
        'sh mvnw -q spring-boot:run '
        '-Dspring-boot.run.arguments="--server.port={port} '
        '--server.address=127.0.0.1"',
      );
      expect(s.test, 'sh mvnw -q test');
      expect(s.verify, 'sh mvnw -q test');
      expect(s.openPath, '/actuator/health');
      expect(s.type, AppType.api);
    });

    test('without the wrapper it uses mvn, and without actuator opens /', () {
      final s = detect({
        'pom.xml': springPom.replaceAll('spring-boot-starter-actuator', 'x'),
      })!;

      expect(s.run, startsWith('mvn -q spring-boot:run'));
      expect(s.openPath, '/');
    });

    test('Spring Boot with Gradle: bootRun — it was «gradle run», a task '
        'Spring projects do not have', () {
      final s = detect({
        'build.gradle.kts':
            'plugins { id("org.springframework.boot") version "3.5.0" }',
        'gradlew': '#!/bin/sh',
      })!;

      expect(s.id, 'java.spring-gradle');
      expect(
        s.run,
        "sh gradlew bootRun "
        "--args='--server.port={port} --server.address=127.0.0.1'",
      );
      expect(s.test, 'sh gradlew test');
    });

    test('plain Maven without exec-maven-plugin has no run, but builds and '
        'tests', () {
      final s = detect({'pom.xml': '<project></project>'})!;

      expect(s.id, 'java.maven');
      expect(s.run, isNull);
      expect(s.build, 'mvn -q -DskipTests package');
      expect(s.test, 'mvn -q test');
    });
  });

  group('Python', () {
    test('Django: runserver on loopback, check before the tests', () {
      final s = detect({
        'manage.py': 'import django',
        'requirements.txt': 'Django==5.2',
      })!;

      expect(s.id, 'python.django');
      expect(s.run, 'python3 manage.py runserver 127.0.0.1:{port}');
      expect(s.verify, 'python3 manage.py check && python3 manage.py test');
    });

    test('FastAPI with uv: fastapi dev on the entry it finds', () {
      final s = detect(
        {
          'pyproject.toml': '[project]\ndependencies = ["fastapi[standard]"]',
          'uv.lock': '',
          'app/main.py': 'app = FastAPI()',
        },
        dirs: {'app'},
      )!;

      expect(s.id, 'python.fastapi');
      expect(
        s.run,
        'uv run fastapi dev app/main.py --host 127.0.0.1 --port {port}',
      );
      expect(s.openPath, '/docs');
    });

    test('FastAPI without uv goes through uvicorn', () {
      final s = detect({
        'requirements.txt': 'fastapi\nuvicorn',
        'main.py': 'app = FastAPI()',
      })!;

      expect(
        s.run,
        'python3 -m uvicorn main:app --reload --host 127.0.0.1 '
        '--port {port}',
      );
    });

    test('Flask and Streamlit get their own servers', () {
      expect(
        detect({'requirements.txt': 'flask', 'app.py': ''})!.run,
        'python3 -m flask --app app run --host 127.0.0.1 --port {port}',
      );
      expect(
        detect({'requirements.txt': 'streamlit', 'app.py': ''})!.run,
        'python3 -m streamlit run app.py --server.address 127.0.0.1 '
        '--server.port {port} --server.headless true',
      );
    });

    test('a plain Python project is left to the kind', () {
      expect(detect({'requirements.txt': 'requests', 'main.py': ''}), isNull);
    });
  });

  group('everything else', () {
    test('a static site gets its own port, not the 8788 every site shared', () {
      final s = detect({'index.html': '<html></html>'})!;

      expect(s.id, 'web.static');
      expect(s.run, 'python3 -m http.server {port} --bind 127.0.0.1');
      expect(s.needsPort, isTrue);
    });

    test('Flutter: the targets are the platform folders it has; «Avvia» '
        'stays the target-aware flutter run', () {
      final s = detect(
        {
          'pubspec.yaml':
              'name: a\ndependencies:\n  flutter:\n    sdk: flutter',
        },
        dirs: {'android', 'linux', 'web', 'lib'},
      )!;

      expect(s.id, 'flutter.app');
      expect(s.targets, ['android', 'linux', 'web']);
      expect(s.run, isNull);
      expect(s.verify, 'flutter analyze && flutter test');
      expect(s.type, AppType.mobile);
    });

    test('Go and C++ keep their kind\'s commands', () {
      expect(detect({'go.mod': 'module x'}), isNull);
      expect(detect({'CMakeLists.txt': ''}), isNull);
    });
  });

  group('Rust', () {
    // The machine has clippy and rustfmt unless a test says otherwise: the
    // check is the real one, and no test depends on the machine running it.
    setUp(() => CargoChecks.useProbe(() => true));
    tearDown(CargoChecks.useProbe);

    const axumToml =
        '[package]\nname = "api"\nversion = "0.1.0"\nedition = "2021"\n\n'
        '[dependencies]\naxum = "0.8"\ntokio = { version = "1", '
        'features = ["macros", "rt-multi-thread"] }\n';

    test('Axum: a server on its own loopback port, opened on /health — '
        'and the check is fmt, clippy and the tests', () {
      final s = detect({
        'Cargo.toml': axumToml,
        'src/main.rs': 'fn main() {}',
      })!;

      expect(s.id, 'rust.axum');
      expect(s.label, 'Rust (Axum)');
      expect(s.kind, ProjectKind.rust);
      expect(s.type, AppType.api);
      expect(s.shape, RunShape.server);
      expect(s.needsPort, isTrue);
      expect(s.openPath, '/health');
      expect(s.run, 'env PORT={port} cargo run --quiet');
      expect(s.build, 'cargo build');
      expect(s.test, 'cargo test --quiet');
      expect(s.verify, rustVerify);
      expect(s.clean, 'cargo clean');
      // What the agent needs that the code does not say.
      expect(s.notes, contains('cargo add'));
      expect(s.notes, contains('Cargo.lock'));
      expect(s.notes, contains('clippy'));
      expect(s.notes, contains('cargo fmt'));
      expect(s.notes, contains('PORT'));
      expect(s.notes, contains('never run it'));
    });

    test('axum is found however the dependency is written', () {
      for (final deps in [
        '[dependencies]\naxum = { version = "0.8", features = ["ws"] }',
        '[dependencies]\naxum.version = "0.8"',
        '[dependencies]\ntokio = "1"\naxum = "0.8" # the router',
        '[dependencies.axum]\nversion = "0.8"\nfeatures = ["ws"]',
        '[dependencies]\r\naxum = "0.8"\r\n',
      ]) {
        expect(
          detect({'Cargo.toml': '[package]\nname = "a"\n\n$deps'})?.id,
          'rust.axum',
          reason: deps,
        );
      }
    });

    test('only [dependencies] makes a server: a dev-dependency, a build '
        'dependency or another crate named like it does not', () {
      for (final toml in [
        '[package]\nname = "a"\n[dev-dependencies]\naxum = "0.8"',
        '[package]\nname = "a"\n[build-dependencies]\naxum = "0.8"',
        '[package]\nname = "a"\n[dependencies]\naxum-extra = "0.10"',
        '[package]\nname = "axum"\n[dependencies]\nserde = "1"',
        '[package]\nname = "a"\n# axum = "0.8"\n[dependencies]\nserde = "1"',
      ]) {
        expect(detect({'Cargo.toml': toml})?.id, 'rust.bin', reason: toml);
      }
    });

    test('Actix Web is a server too, on the same terms', () {
      final s = detect({
        'Cargo.toml':
            '[package]\nname = "a"\n[dependencies]\nactix-web = "4"\n',
        'src/main.rs': '',
      })!;

      expect(s.id, 'rust.actix');
      expect(s.label, 'Rust (Actix Web)');
      expect(s.type, AppType.api);
      expect(s.shape, RunShape.server);
      expect(s.needsPort, isTrue);
      expect(s.openPath, '/health');
      expect(s.run, 'env PORT={port} cargo run --quiet');
      expect(s.verify, rustVerify);
      expect(s.notes, contains('never run it'));
      expect(s.notes, contains('cargo add'));
    });

    test('Axum wins when both web frameworks are there', () {
      final s = detect({
        'Cargo.toml':
            '[package]\nname = "a"\n[dependencies]\n'
            'actix-web = "4"\naxum = "0.8"\n',
      })!;
      expect(s.id, 'rust.axum');
    });

    test('a library: lib.rs and no main.rs — nothing to start, the tests '
        'are what runs', () {
      final s = detect({
        'Cargo.toml': '[package]\nname = "l"\n[dependencies]\nserde = "1"\n',
        'src/lib.rs': 'pub fn f() {}',
      })!;

      expect(s.id, 'rust.lib');
      expect(s.label, 'Crate Rust');
      expect(s.kind, ProjectKind.rust);
      expect(s.type, AppType.library);
      expect(s.shape, RunShape.oneShot);
      expect(s.run, isNull);
      expect(s.needsPort, isFalse);
      expect(s.test, 'cargo test --quiet');
      expect(s.verify, rustVerify);
      expect(s.notes, contains('cargo add'));
      expect(s.notes, contains('clippy'));
      expect(s.notes, contains('cargo fmt'));
      expect(s.notes, isNot(contains('never run it')));
    });

    test('lib.rs next to main.rs is a binary with a library inside', () {
      final s = detect({
        'Cargo.toml': '[package]\nname = "c"\n',
        'src/lib.rs': '',
        'src/main.rs': '',
      })!;

      expect(s.id, 'rust.bin');
      expect(s.label, 'Rust');
      expect(s.type, AppType.cli);
      expect(s.shape, RunShape.oneShot);
      expect(s.needsPort, isFalse);
      expect(s.run, 'cargo run --quiet');
      expect(s.build, 'cargo build');
      expect(s.test, 'cargo test --quiet');
      expect(s.verify, rustVerify);
      expect(s.notes, contains('cargo add'));
      expect(s.notes, contains('clippy'));
      expect(s.notes, contains('cargo fmt'));
    });

    test('a library with its own binaries still runs: [[bin]] or src/bin', () {
      expect(
        detect({
          'Cargo.toml': '[package]\nname = "l"\n\n[[bin]]\nname = "t"\n',
          'src/lib.rs': '',
        })?.id,
        'rust.bin',
      );
      expect(
        detect(
          {'Cargo.toml': '[package]\nname = "l"\n', 'src/lib.rs': ''},
          dirs: {'src/bin'},
        )?.id,
        'rust.bin',
      );
    });

    test('a Cargo.toml and nothing else is a binary, even an empty one', () {
      expect(detect({'Cargo.toml': '[package]\nname = "x"\n'})?.id, 'rust.bin');
      expect(detect({'Cargo.toml': ''})?.id, 'rust.bin');
    });

    test('a workspace: the commands run on every member, and the agent '
        'is told', () {
      final s = detect({
        'Cargo.toml':
            '[workspace]\nmembers = ["api", "core"]\nresolver = "2"\n\n'
            '[workspace.dependencies]\naxum = "0.8"\n',
        // Stray, in a manifest that has no package to own it.
        'src/lib.rs': '',
      })!;

      expect(s.id, 'rust.bin');
      expect(s.label, 'Rust (workspace)');
      expect(s.kind, ProjectKind.rust);
      expect(s.type, AppType.cli);
      expect(s.verify, rustVerify);
      expect(s.notes, contains('workspace'));
      expect(s.notes, contains('every member'));
      expect(s.notes, contains('-p <member>'));
      // A workspace-level dependency table is not the root crate's.
      expect(s.shape, isNot(RunShape.server));
    });

    test('a root crate that is also a workspace is judged by its package', () {
      final s = detect({
        'Cargo.toml':
            '[package]\nname = "r"\n[workspace]\nmembers = ["x"]\n'
            '[dependencies]\naxum = "0.8"\n',
      })!;
      expect(s.id, 'rust.axum');
    });

    test('without clippy or rustfmt the check is the tests alone — for '
        'every Rust stack, and the notes do not promise a lint', () {
      CargoChecks.useProbe(() => false);
      final stacks = [
        detect({'Cargo.toml': axumToml}),
        detect({
          'Cargo.toml': '[package]\nname = "a"\n[dependencies]\nactix-web="4"',
        }),
        detect({'Cargo.toml': '[package]\nname = "l"\n', 'src/lib.rs': ''}),
        detect({'Cargo.toml': '[package]\nname = "b"\n', 'src/main.rs': ''}),
      ];
      for (final s in stacks) {
        expect(s!.verify, 'cargo test', reason: s.id);
        expect(s.notes, contains('not installed'), reason: s.id);
        expect(s.notes, contains('cargo test'), reason: s.id);
      }
    });

    test('Cargo.toml still keeps a folder from being a static site', () {
      final s = detect({
        'Cargo.toml': '[package]\nname = "w"\n',
        'index.html': '<html></html>',
      });
      expect(s?.id, isNot('web.static'));
      expect(s?.kind, ProjectKind.rust);
      // No other manifest: the page alone is still a site.
      expect(detect({'index.html': '<html></html>'})?.id, 'web.static');
    });

    test('Go keeps its folder: go.mod wins, as it does for the kind', () {
      expect(
        detect({'go.mod': 'module x', 'Cargo.toml': '[package]\nname="x"'}),
        isNull,
      );
    });

    test('a Cargo.toml that cannot be read is left to the kind', () {
      final names = {'Cargo.toml'};
      expect(detectStackFromFiles(names, (_) => null), isNull);
    });

    test('on a real folder: src/bin counts, a missing Cargo.toml does not', () {
      final dir = Directory.systemTemp.createTempSync('rust_stack');
      addTearDown(() => dir.deleteSync(recursive: true));
      expect(detectStack(dir.path), isNull);

      File('${dir.path}/Cargo.toml').writeAsStringSync('[package]\nname="x"');
      Directory('${dir.path}/src').createSync();
      File('${dir.path}/src/lib.rs').writeAsStringSync('');
      expect(detectStack(dir.path)?.id, 'rust.lib');

      Directory('${dir.path}/src/bin').createSync();
      expect(detectStack(dir.path)?.id, 'rust.bin');
    });
  });

  test('fill puts the port in, and only there', () {
    expect(fillPort('x --port {port}', 5101), 'x --port 5101');
    expect(fillPort(null, 5101), isNull);
  });
}
