// Pure Dart: the programs a project needs to run (Node, Flutter, Python…),
// the version it asks for, and the command that brings or updates each one
// on Linux, macOS and Windows.

import 'dart:convert';

import '../../../core/platform/host_os_kind.dart';
import '../../../core/platform/system_install.dart';
import '../../../core/services/project_kind.dart';
import 'project_packages.dart';
import 'version_range.dart';

/// Quotes only where the shell needs them: `npm run dev`, as people write.
String _plain(String a) =>
    RegExp(r'^[\w./=:-]+$').hasMatch(a) ? a : shellQuote(a);

/// A program the project relies on. [id] is the one of `ToolSpec` and
/// `kInstallables`.
class SdkNeed {
  final String id;
  final String name;

  /// The versions the project accepts, as its own file writes them.
  final String? range;

  /// The file that says so.
  final String? saidBy;

  const SdkNeed(this.id, this.name, {this.range, this.saidBy});
}

/// What the machine has of an [SdkNeed].
class SdkStatus {
  final SdkNeed need;

  /// Where the program is; null when it is missing.
  final String? path;
  final String? version;

  /// The newest stable one, once someone asked for it.
  final String? latest;

  const SdkStatus(this.need, {this.path, this.version, this.latest});

  bool get missing => path == null;

  /// The project asks for another version than this one.
  bool get outOfRange =>
      version != null &&
      need.range != null &&
      satisfies(version!, need.range!) == false;

  bool get outdated =>
      latest != null && version != null && isNewer(latest!, version!);

  SdkStatus withLatest(String? v) =>
      SdkStatus(need, path: path, version: version, latest: v);
}

/// The programs the project needs, the one that runs it first.
///
/// [names] are the entries of its folder, [read] gives a file's text.
List<SdkNeed> sdkNeeds(
  ProjectKind kind,
  PackageManager? pm,
  Set<String> names,
  String? Function(String file) read,
) {
  String? line(String file, RegExp pattern) =>
      pattern.firstMatch(read(file) ?? '')?.group(1)?.trim();
  Map<String, Object?> json(String file) {
    try {
      final v = jsonDecode(read(file) ?? '');
      return v is Map<String, Object?> ? v : const {};
    } on FormatException {
      return const {};
    }
  }

  SdkNeed need(String id, String name, [List<(String, String?)>? from]) {
    for (final (file, range) in from ?? const <(String, String?)>[]) {
      if (range != null && range.isNotEmpty) {
        return SdkNeed(id, name, range: range, saidBy: file);
      }
    }
    return SdkNeed(id, name);
  }

  final needs = <SdkNeed>[];
  switch (kind) {
    case ProjectKind.flutter:
    case ProjectKind.dart:
      if (kind == ProjectKind.flutter) {
        needs.add(
          need('flutter', 'Flutter', [
            (
              'pubspec.yaml',
              line(
                'pubspec.yaml',
                RegExp('^  flutter:\\s*["\']?([^"\'\\n]+)', multiLine: true),
              ),
            ),
          ]),
        );
      }
      needs.add(
        need('dart', 'Dart', [
          (
            'pubspec.yaml',
            line(
              'pubspec.yaml',
              RegExp('^  sdk:\\s*["\']?([\\d^>=~][^"\'\\n]*)', multiLine: true),
            ),
          ),
        ]),
      );
    case ProjectKind.node:
      final package = json('package.json');
      final engines = package['engines'];
      final node = engines is Map ? engines['node'] : null;
      needs.add(
        need('node', 'Node.js', [
          ('package.json', node is String ? node : null),
          for (final f in const ['.nvmrc', '.node-version'])
            (f, line(f, RegExp(r'^\s*(v?\d[\d.]*)'))),
        ]),
      );
      final manager = switch (pm) {
        PackageManager.pnpm => ('pnpm', 'pnpm'),
        PackageManager.yarn => ('yarn', 'Yarn'),
        PackageManager.bun => ('bun', 'Bun'),
        _ => ('npm', 'npm'),
      };
      final pinned = RegExp(
        r'^(\w+)@(\d+)',
      ).firstMatch('${package['packageManager'] ?? ''}');
      needs.add(
        need(manager.$1, manager.$2, [
          (
            'package.json',
            pinned?.group(1) == manager.$1 ? pinned!.group(2) : null,
          ),
        ]),
      );
    case ProjectKind.python:
      needs.add(
        need('python3', 'Python', [
          (
            'pyproject.toml',
            line(
              'pyproject.toml',
              RegExp(
                r'''^requires-python\s*=\s*["']([^"']+)''',
                multiLine: true,
              ),
            ),
          ),
          (
            '.python-version',
            line('.python-version', RegExp(r'^\s*(\d[\d.]*)')),
          ),
        ]),
      );
      if (pm == PackageManager.uv) needs.add(const SdkNeed('uv', 'uv'));
    case ProjectKind.go:
      final go = line('go.mod', RegExp(r'^go\s+(\d[\d.]*)', multiLine: true));
      needs.add(need('go', 'Go', [('go.mod', go == null ? null : '>=$go')]));
    case ProjectKind.rust:
      final rust = line(
        'Cargo.toml',
        RegExp(r'^rust-version\s*=\s*"([\d.]+)"', multiLine: true),
      );
      needs.add(
        need('cargo', 'Rust', [
          ('Cargo.toml', rust == null ? null : '>=$rust'),
        ]),
      );
    case ProjectKind.blood:
      final pin = RegExp(
        r'^\s*toolchain:\s*"(\d+\.\d+\.\d+)"',
        multiLine: true,
      );
      needs.add(
        need('blood', 'Blood', [
          for (final f in const ['workspace.blood', 'package.blood'])
            (f, line(f, pin)),
        ]),
      );
      needs.add(const SdkNeed('clang', 'Clang', range: '>=16'));
    case ProjectKind.java:
      needs.add(const SdkNeed('java', 'Java'));
    case ProjectKind.cpp:
      if (names.contains('CMakeLists.txt')) {
        needs.add(const SdkNeed('cmake', 'CMake'));
      }
      needs.add(const SdkNeed('gcc', 'g++'));
    case ProjectKind.asm:
      needs.add(const SdkNeed('nasm', 'NASM'));
    case ProjectKind.web:
      // «Avvia» on a static site serves it with Python.
      needs.add(const SdkNeed('python3', 'Python'));
    case ProjectKind.generic:
    case ProjectKind.unknown:
      break;
  }
  if (composeFileIn(names) != null) {
    needs.add(const SdkNeed('docker', 'Docker'));
  }
  return needs;
}

/// The Compose file of a folder, in the order Docker looks for it.
String? composeFileIn(Set<String> names) => const [
  'compose.yaml',
  'compose.yml',
  'docker-compose.yaml',
  'docker-compose.yml',
].where(names.contains).firstOrNull;

/// The version in the answer of `<program> --version`.
String? versionIn(String text) =>
    RegExp(r'(\d+\.\d+(?:\.\d+)?)').firstMatch(text)?.group(1);

/// How an SDK gets here, or gets newer.
sealed class SdkWay {
  const SdkWay();
}

/// A command the console runs, in sight.
class SdkCommand extends SdkWay {
  final String command;
  const SdkCommand(this.command);
}

/// apt, which asks for the password in its own window (polkit).
class SdkApt extends SdkWay {
  final List<String> packages;
  const SdkApt(this.packages);
}

/// The app's own installer, with ids of `kToolDownloads` (Linux).
class SdkDownload extends SdkWay {
  final InstallRecipe recipe;
  const SdkDownload(this.recipe);
}

/// By hand, from its own site.
class SdkPage extends SdkWay {
  final String url;
  const SdkPage(this.url);
}

const _pages = {
  'java': 'https://adoptium.net/temurin/releases/',
  'nasm': 'https://www.nasm.us/pub/nasm/releasebuilds/',
  'node': 'https://nodejs.org/en/download',
  'npm': 'https://nodejs.org/en/download',
  'bun': 'https://bun.sh/docs/installation',
  'uv': 'https://docs.astral.sh/uv/getting-started/installation/',
  'go': 'https://go.dev/dl/',
  'cargo': 'https://rustup.rs',
  'gcc': 'https://gcc.gnu.org/install/binaries.html',
  'dart': 'https://dart.dev/get-dart',
  'pnpm': 'https://pnpm.io/installation',
  'yarn': 'https://yarnpkg.com/getting-started/install',
};

/// [recipe] as a command that asks nothing: the console has no one to
/// answer a question of brew or winget.
String? _unattended(InstallRecipe recipe, {bool upgrade = false}) {
  if (!recipeNamesAreSafe(recipe)) return null;
  String all(List<List<String>> runs) =>
      [for (final argv in runs) argv.map(_plain).join(' ')].join(' && ');
  final runs = switch (recipe.via) {
    InstallVia.brew || InstallVia.brewCask => installArgvs(recipe, 'brew'),
    InstallVia.winget => installArgvs(recipe, 'winget.exe'),
    InstallVia.apt ||
    InstallVia.aptDocker ||
    InstallVia.download ||
    InstallVia.ollamaScript ||
    InstallVia.page => const <List<String>>[],
  };
  if (runs.isEmpty) return null;
  return all([
    for (final argv in runs)
      [argv.first, upgrade ? 'upgrade' : 'install', ...argv.skip(2)],
  ]);
}

/// How the missing program [id] is installed on [os].
SdkWay? installWay(String id, HostOs os) {
  // Dart comes inside Flutter, npm inside Node: the recipe of the whole.
  final recipe = installRecipeFor(id, os);
  if (recipe == null) {
    final page = _pages[id];
    return page == null ? null : SdkPage(page);
  }
  return switch (recipe.via) {
    InstallVia.page => SdkPage(recipe.url!),
    InstallVia.apt => SdkApt(recipe.packages),
    InstallVia.download => SdkDownload(recipe),
    _ => switch (_unattended(recipe)) {
      final String c => SdkCommand(c),
      null => null,
    },
  };
}

/// How [sdk], which is there, gets a newer version on [os]: with the same
/// program that brought it, read from where it is. Null when only the
/// person can know (then its page is the way).
SdkWay? updateWay(
  SdkStatus sdk,
  HostOs os, {
  required String home,
  bool Function(String path)? exists,
}) {
  final has = exists ?? (_) => false;
  final id = sdk.need.id;
  final path = sdk.path ?? '';
  if (id == 'flutter') {
    // apt, snap and brew keep Flutter as a git copy too: it updates itself.
    return const SdkCommand('flutter upgrade');
  }
  if (id == 'dart' && path.contains('flutter')) {
    return const SdkCommand('flutter upgrade');
  }
  if (id == 'cargo') {
    final win = os == HostOs.windows;
    final rustup = win
        ? '$home\\.cargo\\bin\\rustup.exe'
        : '$home/.cargo/bin/rustup';
    if (path.contains('.cargo') && has(rustup)) {
      return const SdkCommand('rustup update stable');
    }
  }
  if (id == 'blood' && !sdk.missing && os != HostOs.windows) {
    // The project names its version, and Blood keeps several side by side:
    // the one asked for is added, the others stay.
    final pin = sdk.need.range;
    if (pin != null) return SdkCommand('blood toolchain install $pin');
  }
  if (id == 'uv' && path.startsWith('$home/.local/bin')) {
    return const SdkCommand('uv self update');
  }
  if (id == 'bun' && path.contains('.bun')) {
    return const SdkCommand('bun upgrade');
  }
  if (id == 'node' && path.contains('/.nvm/')) {
    // nvm is a function of the shell, not a program: it is read first.
    final major = versionParts(sdk.latest ?? '')?.firstOrNull;
    final version = major == null ? '--lts' : '$major';
    return SdkCommand(
      '. "\$HOME/.nvm/nvm.sh" && nvm install $version && '
      'nvm alias default ${major ?? "'lts/*'"}',
    );
  }
  final recipe = installRecipeFor(id, os);
  switch (os) {
    case HostOs.macos:
      final brewed =
          path.startsWith('/opt/homebrew/') || path.startsWith('/usr/local/');
      if (recipe != null && brewed) {
        final c = _unattended(recipe, upgrade: true);
        if (c != null) return SdkCommand(c);
      }
    case HostOs.windows:
      if (recipe != null) {
        final c = _unattended(recipe, upgrade: true);
        if (c != null) return SdkCommand(c);
      }
    case HostOs.linux:
      if (recipe?.via == InstallVia.apt && path.startsWith('/usr/bin/')) {
        return SdkApt(recipe!.packages);
      }
    default:
      break;
  }
  final page = recipe?.url ?? _pages[id];
  return page == null ? null : SdkPage(page);
}

/// Where the newest stable version of [id] is read, on a click. Only what
/// has an address of its own maker; the others say nothing.
Uri? latestSdkAddress(String id) => switch (id) {
  'node' => Uri.https('nodejs.org', '/dist/index.json'),
  'go' => Uri.https('go.dev', '/dl/', {'mode': 'json'}),
  'flutter' || 'dart' => Uri.https(
    'storage.googleapis.com',
    '/flutter_infra_release/releases/releases_linux.json',
  ),
  _ => null,
};

/// The version in the answer of [latestSdkAddress]; Node's is the newest
/// long-term one.
String? latestSdkVersion(String id, String body) {
  final Object? json;
  try {
    json = jsonDecode(body);
  } on FormatException {
    return null;
  }
  String? clean(Object? v) => v is String ? versionIn(v) : null;
  switch (id) {
    case 'node' when json is List:
      for (final r in json) {
        if (r is Map && r['lts'] is String) return clean(r['version']);
      }
    case 'go' when json is List:
      for (final r in json) {
        if (r is Map && r['stable'] == true) return clean(r['version']);
      }
    case 'flutter' || 'dart' when json is Map:
      final current = json['current_release'];
      final releases = json['releases'];
      if (current is! Map || releases is! List) return null;
      for (final r in releases) {
        if (r is Map && r['hash'] == current['stable']) {
          return clean(r[id == 'dart' ? 'dart_sdk_version' : 'version']);
        }
      }
  }
  return null;
}

// ---------------------------------------------------------------------------

/// A command one click away, written by the project itself or usual for
/// its technology.
class QuickCommand {
  /// What the project calls it («dev», «lint») or the command itself.
  final String label;
  final String command;

  const QuickCommand(this.label, this.command);
}

/// The commands offered for a project: its own scripts first, then the
/// usual ones of its technology and of Docker Compose.
List<QuickCommand> quickCommands(
  ProjectKind kind,
  PackageManager? pm,
  Set<String> names,
  String? Function(String file) read, {
  String python = 'python3',
}) {
  final out = <QuickCommand>[];
  if (pm != null && pm.isNode) {
    Object? scripts;
    try {
      final package = jsonDecode(read('package.json') ?? '');
      scripts = package is Map ? package['scripts'] : null;
    } on FormatException {
      scripts = null;
    }
    if (scripts is Map) {
      for (final name in scripts.keys.whereType<String>()) {
        // npm's own hooks, and names that are not one word, are left out.
        if (!RegExp(r'^[\w][\w:.-]*$').hasMatch(name)) continue;
        if (RegExp(
          r'^(?:pre|post)(?:install|build|test|pack|publish)$',
        ).hasMatch(name)) {
          continue;
        }
        out.add(QuickCommand(name, '${pm.name} run ${_plain(name)}'));
      }
    }
    // What is known to be unsafe among the packages: asked to the registry,
    // so only when someone presses it.
    if (pm == PackageManager.npm || pm == PackageManager.pnpm) {
      out.add(QuickCommand('${pm.name} audit', '${pm.name} audit'));
    }
  }
  void add(String command) => out.add(QuickCommand(command, command));
  switch (kind) {
    case ProjectKind.flutter:
      add('flutter analyze');
      add('flutter test');
      add('flutter doctor');
      add('flutter devices');
      add('flutter pub outdated');
      add('flutter clean');
    case ProjectKind.dart:
      add('dart analyze');
      add('dart test');
      add('dart format .');
    case ProjectKind.python when names.contains('manage.py'):
      final py = pm == PackageManager.uv ? 'uv run python' : shellQuote(python);
      for (final c in ['migrate', 'makemigrations', 'check']) {
        out.add(QuickCommand(c, '$py manage.py $c'));
      }
    case ProjectKind.rust:
      add('cargo check');
      add('cargo clippy');
      add('cargo fmt');
    case ProjectKind.blood:
      add('blood check');
      add('blood lint');
      add('blood test');
      add('blood toolchain list');
    case ProjectKind.go:
      add('go vet ./...');
      add('go mod tidy');
      add('go test ./...');
    default:
      break;
  }
  if (composeFileIn(names) != null) {
    add('docker compose up -d');
    add('docker compose ps');
    add('docker compose logs --tail 100');
    add('docker compose down');
  }
  return out;
}
