import 'dart:convert';
import 'dart:io';

import '../project_recipes/app_type.dart';
import '../project_recipes/recipe.dart';
import 'project_kind.dart';

/// What a project is built WITH, one level below [ProjectKind]: not «Node»
/// but «Next.js con pnpm», not «Java» but «Spring Boot con Maven».
///
/// [ProjectKind] knows the language, and its commands were the only ones a
/// project without a manifest had: «Avvia» ran `npm start` on a Vite app
/// (no such script), `gradle run` on Spring Boot (no such task), and every
/// static site on the same port. A stack carries the commands the
/// framework really uses, as templates in the manifest's own format: run
/// inside the project folder, `{port}` filled with the project's port, and
/// no leading `exec` (ProjectRunner.manifestCommand adds it).
class DetectedStack {
  /// Stable id, recorded in an adopted manifest as `adopted.<id>`.
  final String id;

  /// Italian label for the HUD: «Next.js», «Spring Boot (Maven)».
  final String label;

  /// The package manager the lockfile names, for Node; null elsewhere.
  final String? manager;

  final ProjectKind kind;
  final AppType type;
  final RunShape shape;
  final bool needsPort;

  /// Where the browser opens on a server («/docs», «/actuator/health»).
  final String? openPath;

  /// `flutter run` targets: the platform folders the project has.
  final List<String> targets;

  final String? run;
  final String? build;
  final String? test;
  final String? verify;
  final String? clean;

  /// Conventions told to the chat and the agent working on this project —
  /// what a recipe's agentNotes are for a project the wizard made.
  final String notes;

  const DetectedStack({
    required this.id,
    required this.label,
    required this.kind,
    required this.type,
    this.manager,
    this.shape = RunShape.none,
    this.needsPort = false,
    this.openPath,
    this.targets = const [],
    this.run,
    this.build,
    this.test,
    this.verify,
    this.clean,
    this.notes = '',
  });

  /// «Next.js · pnpm», or just the label.
  String get title => manager == null ? label : '$label · $manager';
}

/// [template] with its `{port}` filled, or null.
String? fillPort(String? template, int? port) =>
    template == null || port == null
    ? template
    : template.replaceAll('{port}', '$port');

/// Reads the real folder and detects its stack.
DetectedStack? detectStack(String projectPath) {
  try {
    final dir = Directory(projectPath);
    if (!dir.existsSync()) return null;
    final names = {
      for (final e in dir.listSync(followLinks: false))
        e.uri.pathSegments.where((s) => s.isNotEmpty).last,
    };
    // The one nested entry a stack asks about: a crate with src/bin has
    // binaries of its own, whatever else src/ holds.
    if (names.contains('Cargo.toml') &&
        Directory('$projectPath/src/bin').existsSync()) {
      names.add('src/bin');
    }
    return detectStackFromFiles(names, (rel) {
      try {
        final f = File('$projectPath/$rel');
        // Abbastanza per un manifest; un file enorme non è un manifest.
        if (!f.existsSync() || f.lengthSync() > 512 * 1024) return null;
        return f.readAsStringSync();
      } catch (_) {
        return null;
      }
    });
  } catch (_) {
    return null;
  }
}

/// The testable core: [names] are the entries directly in the project
/// folder, [read] returns a file's content by relative path (null when
/// missing). Null when nothing more than the [ProjectKind] is recognised —
/// the kind's own commands still apply then.
DetectedStack? detectStackFromFiles(
  Set<String> names,
  String? Function(String relativePath) read,
) {
  if (names.contains('pubspec.yaml')) return _flutter(names, read);
  if (names.contains('package.json')) return _node(names, read);
  if (names.contains('pom.xml')) return _maven(names, read);
  for (final g in ['build.gradle.kts', 'build.gradle']) {
    if (names.contains(g)) return _gradle(names, read(g) ?? '');
  }
  // After go.mod and before Python, as in kindMarkers: the stack never
  // names a toolchain the project's kind does not.
  if (names.contains('Cargo.toml') && !names.contains('go.mod')) {
    return _rust(names, read);
  }
  if ((names.contains('package.blood') || names.contains('workspace.blood')) &&
      !names.contains('go.mod')) {
    return _blood(names);
  }
  if (names.contains('pyproject.toml') ||
      names.contains('requirements.txt') ||
      names.contains('manage.py')) {
    return _python(names, read);
  }
  if (names.contains('index.html') &&
      !names.contains('go.mod') &&
      !names.contains('Cargo.toml') &&
      !names.contains('CMakeLists.txt')) {
    return const DetectedStack(
      id: 'web.static',
      label: 'Sito statico',
      kind: ProjectKind.web,
      type: AppType.web,
      shape: RunShape.server,
      needsPort: true,
      openPath: '/',
      run: 'python3 -m http.server {port} --bind 127.0.0.1',
      notes:
          'Static site: plain HTML, CSS and JavaScript served as files, no '
          'build step. Keep pages self-contained and links relative.',
    );
  }
  return null;
}

// ---------------------------------------------------------------------------
// Flutter

DetectedStack? _flutter(Set<String> names, String? Function(String) read) {
  final pubspec = read('pubspec.yaml') ?? '';
  if (!RegExp(r'^\s*flutter\s*:', multiLine: true).hasMatch(pubspec)) {
    return null; // Dart puro: i comandi del kind bastano.
  }
  const platforms = ['android', 'linux', 'web', 'windows', 'macos', 'ios'];
  final targets = [
    for (final p in platforms)
      if (names.contains(p)) p,
  ];
  final mobile = targets.contains('android') || targets.contains('ios');
  return DetectedStack(
    id: 'flutter.app',
    label: 'Flutter',
    kind: ProjectKind.flutter,
    type: mobile ? AppType.mobile : AppType.desktop,
    shape: RunShape.device,
    targets: targets,
    // «Avvia» resta il flutter run consapevole del dispositivo scelto.
    build: 'flutter build linux',
    test: 'flutter test',
    verify: 'flutter analyze && flutter test',
    clean: 'flutter clean',
  );
}

// ---------------------------------------------------------------------------
// Node

/// The placeholder `npm init` writes: not a test suite.
bool _isPlaceholderTest(String script) => script.contains('no test specified');

DetectedStack? _node(Set<String> names, String? Function(String) read) {
  Map<String, dynamic> pkg;
  try {
    final decoded = jsonDecode(read('package.json') ?? '');
    if (decoded is! Map<String, dynamic>) return null;
    pkg = decoded;
  } catch (_) {
    return null;
  }
  Map<String, dynamic> section(String k) =>
      pkg[k] is Map<String, dynamic> ? pkg[k] as Map<String, dynamic> : {};
  final deps = {...section('dependencies'), ...section('devDependencies')};
  final scripts = {
    for (final e in section('scripts').entries)
      if (e.value is String) e.key: e.value as String,
  };
  bool has(String dep) => deps.containsKey(dep);

  final manager = names.contains('pnpm-lock.yaml')
      ? 'pnpm'
      : names.contains('yarn.lock')
      ? 'yarn'
      : names.contains('bun.lock') || names.contains('bun.lockb')
      ? 'bun'
      : 'npm';
  // npm vuole «--» prima degli argomenti per lo script; pnpm, yarn e bun
  // li passano da sé (e pnpm passerebbe «--» letteralmente).
  final sep = manager == 'npm' ? ' --' : '';
  String script(String name) => '$manager run $name';
  // Senza node_modules il primo «Avvia» moriva su «next: not found».
  final install = names.contains('node_modules')
      ? ''
      : 'test -d node_modules || $manager install; ';
  // Un comando solo, senza «exec»: lo aggiunge manifestCommand, e «exec
  // exec» fallirebbe. Con l'installazione davanti i comandi sono due, e
  // l'exec dell'ultimo va scritto qui perché «Ferma» fermi il server.
  String launch(String command) =>
      install.isEmpty ? command : '${install}exec $command';
  String serve(String name, String args) => launch('${script(name)}$sep $args');
  // `env`, non «PORT=… comando»: davanti a exec un'assegnazione non è un
  // comando.
  String withPort(String name) =>
      launch('env PORT={port} HOST=127.0.0.1 ${script(name)}');

  final test =
      scripts.containsKey('test') && !_isPlaceholderTest(scripts['test']!)
      ? script('test')
      : null;
  final build = scripts.containsKey('build') ? script('build') : null;
  final verify = [
    if (scripts.containsKey('lint')) script('lint'),
    ?test,
    ?build,
  ];

  // Il gestore del lockfile, sempre: un `npm install` in un progetto pnpm
  // crea un secondo lockfile e due alberi di dipendenze.
  final useManager =
      'Use $manager (the lockfile\'s package manager) for every install '
      'and script; never mix package managers.';
  String notesFor(String conventions) => '$conventions $useManager'.trim();

  DetectedStack server(
    String id,
    String label,
    String? run, {
    AppType type = AppType.web,
    String conventions = '',
  }) => DetectedStack(
    id: id,
    label: label,
    manager: manager,
    kind: ProjectKind.node,
    type: type,
    shape: RunShape.server,
    needsPort: true,
    openPath: '/',
    run: run,
    build: build,
    test: test,
    verify: verify.isEmpty ? null : verify.join(' && '),
    notes: notesFor(conventions),
  );

  final dev = scripts.containsKey('dev') ? 'dev' : null;
  if (has('next') && dev != null) {
    return server(
      'node.next',
      'Next.js',
      serve(dev, '--hostname 127.0.0.1 --port {port}'),
      type: AppType.fullstack,
      conventions:
          'Next.js with the App Router: routes are page.tsx files under '
          'app/ (or src/app/), API routes are route.ts files; Server '
          "Components by default, 'use client' only for state or browser "
          'APIs. Read AGENTS.md in the project when there is one.',
    );
  }
  if (has('nuxt') && dev != null) {
    return server(
      'node.nuxt',
      'Nuxt',
      serve(dev, '--host 127.0.0.1 --port {port}'),
      conventions:
          'Nuxt: routes in pages/, endpoints in server/api/, shared logic '
          'in composables/.',
    );
  }
  if (has('astro') && dev != null) {
    return server(
      'node.astro',
      'Astro',
      serve(dev, '--host 127.0.0.1 --port {port}'),
      conventions:
          'Astro: pages in src/pages/, components in src/components/; '
          'client-side islands only where interactivity is needed.',
    );
  }
  if (has('@angular/core') && scripts.containsKey('start')) {
    return server(
      'node.angular',
      'Angular',
      serve('start', '--host 127.0.0.1 --port {port}'),
      conventions:
          'Angular: standalone components, services injected with '
          'inject(); `npx ng generate` for new pieces.',
    );
  }
  if ((has('vite') || has('@sveltejs/kit')) && dev != null) {
    return server(
      'node.vite',
      has('@sveltejs/kit') ? 'SvelteKit' : 'Vite',
      serve(dev, '--host 127.0.0.1 --port {port} --strictPort'),
      conventions:
          'Vite: components under src/, one per file, entry src/main.*; '
          'the build is the check.',
    );
  }
  if (has('@nestjs/core')) {
    final s = scripts.containsKey('start:dev') ? 'start:dev' : 'start';
    if (!scripts.containsKey(s)) return null;
    return server(
      'node.nest',
      'NestJS',
      withPort(s),
      type: AppType.api,
      conventions:
          'NestJS: one module per feature with its controller and '
          'providers, DTOs validated with class-validator; the port comes '
          'from the PORT variable.',
    );
  }
  const servers = {
    'express': 'Express',
    'fastify': 'Fastify',
    'koa': 'Koa',
    'hono': 'Hono',
  };
  for (final e in servers.entries) {
    if (!has(e.key)) continue;
    final s = dev ?? (scripts.containsKey('start') ? 'start' : null);
    if (s == null) return null;
    return server(
      'node.server',
      'Node (${e.value})',
      withPort(s),
      type: AppType.api,
      conventions:
          '${e.value} HTTP server: the port comes from PORT and the host '
          'from HOST; routes and handlers in separate modules.',
    );
  }
  if (has('electron') && scripts.containsKey('start')) {
    return DetectedStack(
      id: 'node.electron',
      label: 'Electron',
      manager: manager,
      kind: ProjectKind.node,
      type: AppType.desktop,
      shape: RunShape.window,
      run: launch(script('start')),
      build: build,
      test: test,
      verify: verify.isEmpty ? null : verify.join(' && '),
      notes: notesFor(
        'Electron: main process and renderer are separate; never enable '
        'nodeIntegration in the renderer, use a preload script.',
      ),
    );
  }
  final entry = dev ?? (scripts.containsKey('start') ? 'start' : null);
  if (entry == null && verify.isEmpty) return null;
  return DetectedStack(
    id: 'node.app',
    label: 'Node',
    manager: manager,
    kind: ProjectKind.node,
    type: AppType.cli,
    shape: entry == null ? RunShape.none : RunShape.oneShot,
    run: entry == null ? null : launch(script(entry)),
    build: build,
    test: test,
    verify: verify.isEmpty ? null : verify.join(' && '),
    notes: notesFor(
      'Node project: the package.json scripts are the entry points.',
    ),
  );
}

// ---------------------------------------------------------------------------
// Java

const _springArgs = '--server.port={port} --server.address=127.0.0.1';

String _javaNotes(String wrapper, String tool) =>
    'Java with $tool: sources in src/main/java, tests in src/test/java with '
    'JUnit 5. Build and test through `$wrapper`, never a global '
    '${tool == 'Maven' ? 'mvn' : 'gradle'}; Java comes from the JDK the app '
    'exports as JAVA_HOME.';

const _springNotes =
    'Spring Boot: one @RestController per resource, logic in @Service '
    'classes, request and response bodies as records, Bean Validation on '
    'inputs, configuration in application.properties. ';

DetectedStack _maven(Set<String> names, String? Function(String) read) {
  final pom = read('pom.xml') ?? '';
  // `sh mvnw`, non `./mvnw`: uno zip estratto senza il bit di esecuzione
  // fallirebbe con «Permission denied».
  final mvn = names.contains('mvnw') ? 'sh mvnw' : 'mvn';
  if (pom.contains('spring-boot')) {
    return DetectedStack(
      id: 'java.spring-maven',
      label: 'Spring Boot (Maven)',
      kind: ProjectKind.java,
      type: AppType.api,
      shape: RunShape.server,
      needsPort: true,
      openPath: pom.contains('spring-boot-starter-actuator')
          ? '/actuator/health'
          : '/',
      run:
          '$mvn -q spring-boot:run '
          '-Dspring-boot.run.arguments="$_springArgs"',
      build: '$mvn -q -DskipTests package',
      test: '$mvn -q test',
      verify: '$mvn -q test',
      clean: '$mvn -q clean',
      notes: '$_springNotes${_javaNotes(mvn, 'Maven')}',
    );
  }
  return DetectedStack(
    id: 'java.maven',
    label: 'Java (Maven)',
    kind: ProjectKind.java,
    type: AppType.cli,
    shape: pom.contains('exec-maven-plugin') ? RunShape.oneShot : RunShape.none,
    run: pom.contains('exec-maven-plugin') ? '$mvn -q compile exec:java' : null,
    build: '$mvn -q -DskipTests package',
    test: '$mvn -q test',
    verify: '$mvn -q test',
    clean: '$mvn -q clean',
    notes: _javaNotes(mvn, 'Maven'),
  );
}

DetectedStack _gradle(Set<String> names, String script) {
  final gradle = names.contains('gradlew') ? 'sh gradlew' : 'gradle';
  if (script.contains('org.springframework.boot')) {
    return DetectedStack(
      id: 'java.spring-gradle',
      label: 'Spring Boot (Gradle)',
      kind: ProjectKind.java,
      type: AppType.api,
      shape: RunShape.server,
      needsPort: true,
      openPath: script.contains('actuator') ? '/actuator/health' : '/',
      run: "$gradle bootRun --args='$_springArgs'",
      build: '$gradle build -x test',
      test: '$gradle test',
      verify: '$gradle test',
      clean: '$gradle clean',
      notes: '$_springNotes${_javaNotes(gradle, 'Gradle')}',
    );
  }
  final app = RegExp(r'''\bapplication\b''').hasMatch(script);
  return DetectedStack(
    id: 'java.gradle',
    label: 'Java (Gradle)',
    kind: ProjectKind.java,
    type: AppType.cli,
    shape: app ? RunShape.oneShot : RunShape.none,
    run: app ? '$gradle run' : null,
    build: '$gradle build -x test',
    test: '$gradle test',
    verify: '$gradle test',
    clean: '$gradle clean',
    notes: _javaNotes(gradle, 'Gradle'),
  );
}

// ---------------------------------------------------------------------------
// Blood

DetectedStack _blood(Set<String> names) {
  final workspace = names.contains('workspace.blood');
  return DetectedStack(
    id: 'blood',
    label: workspace ? 'Blood (workspace)' : 'Blood',
    kind: ProjectKind.blood,
    type: AppType.cli,
    shape: RunShape.oneShot,
    run: 'blood run',
    build: 'blood build',
    test: 'blood test',
    verify: bloodVerify,
    notes:
        'Blood, a young language you do not know from training: it is not '
        'Rust. Before writing any, read `blood guide list` and the topics '
        'you need (`blood guide language`, `std`, `effects`): they are '
        'offline and of the version in use. Add packages with `blood pkg '
        'add`. Leave `toolchain:` as it is: it fixes the version of this '
        'project. The app runs it once in the console; if it serves, never '
        'start it yourself, it would not return. There is no formatter.',
  );
}

// ---------------------------------------------------------------------------
// Rust

/// What a Cargo.toml says that a stack needs: not a TOML parser, a scan of
/// its table headers and of the dependency names under `[dependencies]`.
class _CargoManifest {
  /// Keys of `[dependencies]` and names of `[dependencies.<name>]` tables.
  /// Dev, build, target-specific and workspace tables are not the crate's
  /// own runtime.
  final Set<String> dependencies = {};
  bool hasPackage = false;
  bool hasWorkspace = false;

  /// An explicit `[[bin]]` target.
  bool hasBinTable = false;

  _CargoManifest(String toml) {
    var table = '';
    for (var line in toml.split('\n')) {
      line = line.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.startsWith('[')) {
        final array = line.startsWith('[[');
        final close = line.indexOf(array ? ']]' : ']');
        table = close < 0
            ? ''
            : line.substring(array ? 2 : 1, close).trim().toLowerCase();
        if (array) {
          if (table == 'bin') hasBinTable = true;
          table = '[$table]';
        } else if (table == 'package') {
          hasPackage = true;
        } else if (table == 'workspace') {
          hasWorkspace = true;
        } else if (table.startsWith('dependencies.')) {
          dependencies.add(table.substring('dependencies.'.length));
        }
        continue;
      }
      if (table != 'dependencies') continue;
      // `axum = …`, `axum.version = …`, `"axum" = …`.
      final key = RegExp(r'''^["']?([A-Za-z0-9_-]+)["']?\s*[.=]''');
      final m = key.firstMatch(line);
      if (m != null) dependencies.add(m.group(1)!.toLowerCase());
    }
  }

  bool get isVirtualWorkspace => hasWorkspace && !hasPackage;
}

/// The Rust check on this machine, said to the agent in the notes: the
/// check line of the stack block carries the command itself.
String _rustCheckNotes(String verify) => verify == rustVerify
    ? 'Keep `cargo fmt` and `cargo clippy` clean: the check runs both, '
          'clippy warnings are errors, and `cargo fmt` fixes the formatting.'
    : 'clippy and rustfmt are not installed on this machine, so the check is '
          '`cargo test` alone; when they are, `cargo fmt` and `cargo clippy` '
          'are part of it.';

const _rustCommon =
    'Add crates with `cargo add`, never by editing Cargo.lock; follow the '
    'conventions the code already has.';

DetectedStack? _rust(Set<String> names, String? Function(String) read) {
  final text = read('Cargo.toml');
  if (text == null) return null; // Too big or unreadable: the kind decides.
  final cargo = _CargoManifest(text);
  final verify = currentRustVerify();
  final check = _rustCheckNotes(verify);

  // A server is started by the app on the project's port: the binding goes
  // through PORT and stays on loopback, and the agent never starts it.
  DetectedStack server(String id, String label, String conventions) =>
      DetectedStack(
        id: id,
        label: label,
        kind: ProjectKind.rust,
        type: AppType.api,
        shape: RunShape.server,
        needsPort: true,
        openPath: '/health',
        // `env`, not `PORT=… cargo run`: manifestCommand puts `exec` in
        // front of a single command, and `exec` takes a program, not an
        // assignment.
        run: 'env PORT={port} cargo run --quiet',
        build: 'cargo build',
        test: 'cargo test --quiet',
        verify: verify,
        clean: 'cargo clean',
        notes:
            '$conventions The app starts the server itself on 127.0.0.1 with '
            'PORT set to the project\'s port: bind to that address and port '
            'and never run it yourself, it would not return. $_rustCommon '
            '$check',
      );

  if (cargo.dependencies.contains('axum')) {
    return server(
      'rust.axum',
      'Rust (Axum)',
      'Rust API on Axum and Tokio: handlers are async fns returning Json<T> '
          'or impl IntoResponse, state is shared with Router::with_state, '
          'and tests call the Router in-process through '
          'tower::ServiceExt::oneshot, no socket needed.',
    );
  }
  if (cargo.dependencies.contains('actix-web')) {
    return server(
      'rust.actix',
      'Rust (Actix Web)',
      'Rust API on Actix Web: handlers are async fns, routes are registered '
          'on the App (configure() per area), shared state goes in '
          'web::Data, and tests build the App with actix_web::test.',
    );
  }

  final lib = read('src/lib.rs') != null;
  final main = read('src/main.rs') != null;
  final ownBinaries = cargo.hasBinTable || names.contains('src/bin');
  if (lib && !main && !ownBinaries && !cargo.isVirtualWorkspace) {
    return DetectedStack(
      id: 'rust.lib',
      label: 'Crate Rust',
      kind: ProjectKind.rust,
      type: AppType.library,
      // Nothing to start in a library; the tests are what runs.
      shape: RunShape.oneShot,
      build: 'cargo build',
      test: 'cargo test --quiet',
      verify: verify,
      clean: 'cargo clean',
      notes:
          'Rust library crate: the public API is in src/lib.rs, every public '
          'item has a /// doc comment with a runnable example (doc-tests run '
          'under `cargo test`), unit tests sit next to the code in '
          '#[cfg(test)] modules and integration tests go in tests/. '
          '$_rustCommon $check',
    );
  }

  final workspace = cargo.isVirtualWorkspace;
  return DetectedStack(
    id: 'rust.bin',
    label: workspace ? 'Rust (workspace)' : 'Rust',
    kind: ProjectKind.rust,
    type: AppType.cli,
    shape: RunShape.oneShot,
    run: 'cargo run --quiet',
    build: 'cargo build',
    test: 'cargo test --quiet',
    verify: verify,
    clean: 'cargo clean',
    notes:
        '${workspace ? _rustWorkspaceNotes : _rustBinaryNotes} '
        'The app runs it once in the console; if it serves, never start it '
        'yourself, it would not return: use `cargo test` or `cargo check`. '
        '$_rustCommon $check',
  );
}

const _rustBinaryNotes =
    'Rust binary crate: the entry point is src/main.rs, kept thin, with the '
    'logic in functions the tests can call.';

/// A virtual manifest: no package of its own, so cargo's commands act on all
/// the members, and `run` needs to be told which one.
const _rustWorkspaceNotes =
    'Cargo workspace: build, test, fmt and clippy run on every member; '
    '`cargo run` needs `-p <member>` when there is more than one binary.';

// ---------------------------------------------------------------------------
// Python

DetectedStack? _python(Set<String> names, String? Function(String) read) {
  final deps = [
    read('pyproject.toml') ?? '',
    read('requirements.txt') ?? '',
  ].join('\n').toLowerCase();
  bool dep(String name) => RegExp(
    '(^|[^a-z0-9_-])${RegExp.escape(name)}([^a-z0-9_-]|\$)',
  ).hasMatch(deps);
  final uv = names.contains('uv.lock') || deps.contains('[tool.uv]');
  final py = uv ? 'uv run python' : 'python3';

  String? entry(List<String> candidates) {
    for (final c in candidates) {
      if (read(c) != null) return c;
    }
    return null;
  }

  final pyNotes = uv
      ? 'Add packages with `uv add`, never pip; run tools with `uv run`.'
      : 'Add packages to requirements.txt.';

  DetectedStack server(
    String id,
    String label,
    String run,
    String open,
    String conventions,
  ) => DetectedStack(
    id: id,
    label: label,
    kind: ProjectKind.python,
    type: AppType.api,
    shape: RunShape.server,
    needsPort: true,
    openPath: open,
    run: run,
    test: dep('pytest') ? '$py -m pytest -q' : null,
    verify: dep('pytest') ? '$py -m pytest -q' : null,
    notes: '$conventions $pyNotes',
  );

  if (names.contains('manage.py')) {
    return DetectedStack(
      id: 'python.django',
      label: 'Django',
      kind: ProjectKind.python,
      type: AppType.web,
      shape: RunShape.server,
      needsPort: true,
      openPath: '/',
      run: '$py manage.py runserver 127.0.0.1:{port}',
      test: '$py manage.py test',
      verify: '$py manage.py check && $py manage.py test',
      notes:
          'Django: apps with models, views and urls; schema changes through '
          'makemigrations and migrate; tests with manage.py test. $pyNotes',
    );
  }
  if (dep('fastapi')) {
    final main = entry(['main.py', 'app/main.py', 'app.py', 'src/main.py']);
    if (main == null) return null;
    final module = main.replaceAll('.py', '').replaceAll('/', '.');
    return server(
      'python.fastapi',
      'FastAPI',
      uv
          ? 'uv run fastapi dev $main --host 127.0.0.1 --port {port}'
          : 'python3 -m uvicorn $module:app --reload '
                '--host 127.0.0.1 --port {port}',
      '/docs',
      'FastAPI: one router per resource, pydantic models for bodies, tests '
          'with fastapi.testclient.',
    );
  }
  if (dep('flask')) {
    final main = entry(['app.py', 'main.py', 'wsgi.py']);
    if (main == null) return null;
    return server(
      'python.flask',
      'Flask',
      '$py -m flask --app ${main.replaceAll('.py', '')} run '
          '--host 127.0.0.1 --port {port}',
      '/',
      'Flask: blueprints per area, the app factory when there is one; tests '
          'with the test client.',
    );
  }
  if (dep('streamlit')) {
    final main = entry(['app.py', 'streamlit_app.py', 'main.py']);
    if (main == null) return null;
    return server(
      'python.streamlit',
      'Streamlit',
      '$py -m streamlit run $main --server.address 127.0.0.1 '
          '--server.port {port} --server.headless true',
      '/',
      'Streamlit: the script re-runs top to bottom on every interaction; '
          'state goes in st.session_state.',
    );
  }
  return null;
}
