// Pure Dart: the packages of a project — which it names, which it has,
// which have a newer version — and the command of every change to them.
//
// Reading is done on the project's own files; the names in them (and what
// a person types) go into a command only when they look like a package name,
// and always quoted.

import 'dart:convert';

import '../../../core/services/project_kind.dart' show shellQuote;
import 'version_range.dart';

/// The program that keeps a project's packages.
enum PackageManager {
  npm('npm', 'package.json'),
  pnpm('pnpm', 'package.json'),
  yarn('Yarn', 'package.json'),
  bun('Bun', 'package.json'),
  flutter('Flutter pub', 'pubspec.yaml'),
  dart('Dart pub', 'pubspec.yaml'),
  uv('uv', 'pyproject.toml'),
  pip('pip', 'requirements.txt'),
  cargo('Cargo', 'Cargo.toml'),
  go('Go modules', 'go.mod');

  final String label;

  /// Where the project names its packages.
  final String manifest;

  const PackageManager(this.label, this.manifest);

  bool get isNode => index <= bun.index;
  bool get isPub => this == flutter || this == dart;

  /// Whether the project keeps packages for development apart.
  bool get hasDev => this != pip && this != go;
}

/// The manager of a project whose folder holds [names]; null when the app
/// does not manage its packages (Maven, Gradle, CMake, plain files).
PackageManager? packageManagerOf(
  Set<String> names, {
  bool flutterProject = false,
}) {
  if (names.contains('pubspec.yaml')) {
    return flutterProject ? PackageManager.flutter : PackageManager.dart;
  }
  if (names.contains('package.json')) {
    if (names.contains('pnpm-lock.yaml')) return PackageManager.pnpm;
    if (names.contains('yarn.lock')) return PackageManager.yarn;
    if (names.contains('bun.lock') || names.contains('bun.lockb')) {
      return PackageManager.bun;
    }
    return PackageManager.npm;
  }
  if (names.contains('go.mod')) return PackageManager.go;
  if (names.contains('Cargo.toml')) return PackageManager.cargo;
  if (names.contains('uv.lock')) return PackageManager.uv;
  if (names.contains('requirements.txt')) return PackageManager.pip;
  return null;
}

class ProjectPackage {
  final String name;

  /// What the project asks for («^8.1.0»); null when it asks for nothing.
  final String? wanted;

  /// The version in the project now; null when it is not installed.
  final String? installed;

  /// The newest published, once someone asked for it.
  final String? latest;
  final bool dev;

  /// A package that is not from the registry (a folder, a git address):
  /// shown, never changed from here.
  final bool local;

  const ProjectPackage(
    this.name, {
    this.wanted,
    this.installed,
    this.latest,
    this.dev = false,
    this.local = false,
  });

  bool get missing => installed == null && !local;
  bool get outdated =>
      latest != null && installed != null && isNewer(latest!, installed!);

  ProjectPackage withInstalled(String? v) => ProjectPackage(
    name,
    wanted: wanted,
    installed: v,
    latest: latest,
    dev: dev,
    local: local,
  );

  ProjectPackage withLatest(String? v) => ProjectPackage(
    name,
    wanted: wanted,
    installed: installed,
    latest: v,
    dev: dev,
    local: local,
  );
}

// ---------------------------------------------------------------------------
// What the project names

/// The packages [manifest] (the text of [PackageManager.manifest]) names,
/// those for development last, each group in alphabetical order.
List<ProjectPackage> namedPackages(PackageManager pm, String manifest) {
  final list = switch (pm) {
    PackageManager.npm ||
    PackageManager.pnpm ||
    PackageManager.yarn ||
    PackageManager.bun => _packageJson(manifest),
    PackageManager.flutter || PackageManager.dart => _pubspec(manifest),
    PackageManager.pip => _requirements(manifest),
    PackageManager.uv => _pyproject(manifest),
    PackageManager.cargo => _cargoToml(manifest),
    PackageManager.go => _goMod(manifest),
  };
  return list..sort((a, b) {
    if (a.dev != b.dev) return a.dev ? 1 : -1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
}

Map<String, Object?> _json(String text) {
  try {
    final v = jsonDecode(text);
    return v is Map<String, Object?> ? v : const {};
  } on FormatException {
    return const {};
  }
}

List<ProjectPackage> _packageJson(String text) {
  final json = _json(text);
  final out = <ProjectPackage>[];
  for (final (key, dev) in [
    ('dependencies', false),
    ('optionalDependencies', false),
    ('devDependencies', true),
  ]) {
    final deps = json[key];
    if (deps is! Map) continue;
    for (final MapEntry(key: name, value: wanted) in deps.entries) {
      if (out.any((p) => p.name == name)) continue;
      final w = '$wanted';
      out.add(
        ProjectPackage(
          '$name',
          wanted: w,
          dev: dev,
          local: RegExp(
            r'^(?:file|link|workspace|portal|git|git\+\w+|https?|github):|/',
          ).hasMatch(w),
        ),
      );
    }
  }
  return out;
}

/// The direct children of the top-level [section] of a YAML file: the name
/// and the text after it. The rest of YAML is not read: a pubspec's
/// dependencies are always written like this.
List<(String, String, List<String>)> _yamlSection(String text, String section) {
  final out = <(String, String, List<String>)>[];
  var inside = false;
  int? depth;
  for (final raw in text.split('\n')) {
    final line = raw.trimRight();
    if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
    final indent = line.length - line.trimLeft().length;
    if (indent == 0) {
      inside = line.startsWith('$section:');
      depth = null;
      continue;
    }
    if (!inside) continue;
    depth ??= indent;
    if (indent == depth) {
      final m = RegExp(r'^([\w.-]+):\s*(.*)$').firstMatch(line.trim());
      if (m != null) {
        final value = m.group(2)!.replaceFirst(RegExp(r'\s+#.*$'), '');
        out.add((
          m.group(1)!,
          value.replaceAll(RegExp('^[\'"]|[\'"]\$'), ''),
          <String>[],
        ));
      }
    } else if (out.isNotEmpty) {
      out.last.$3.add(line.trim());
    }
  }
  return out;
}

List<ProjectPackage> _pubspec(String text) => [
  for (final (section, dev) in [
    ('dependencies', false),
    ('dev_dependencies', true),
  ])
    for (final (name, value, under) in _yamlSection(text, section))
      // `sdk: flutter` comes with the SDK: not a package to manage.
      if (!under.any((l) => l.startsWith('sdk:')))
        ProjectPackage(
          name,
          wanted: value.isEmpty
              ? under
                    .where((l) => l.startsWith('version:'))
                    .map((l) => l.substring(8).trim())
                    .firstOrNull
              : value,
          dev: dev,
          local: under.any((l) => RegExp(r'^(?:path|git):').hasMatch(l)),
        ),
];

final _requirement = RegExp(
  r'^([A-Za-z0-9][A-Za-z0-9._-]*)\s*(?:\[[^\]]*\])?\s*((?:[<>=!~]=?=?[^;#]*)?)',
);

List<ProjectPackage> _requirements(String text) {
  final out = <ProjectPackage>[];
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    // Options (`-r other.txt`, `-e .`) and addresses are not names.
    if (line.isEmpty || line.startsWith('#') || line.startsWith('-')) continue;
    if (line.contains('://') && !line.contains(' @ ')) continue;
    final m = _requirement.firstMatch(line);
    if (m == null) continue;
    final wanted = m.group(2)!.trim();
    out.add(
      ProjectPackage(
        m.group(1)!,
        wanted: wanted.isEmpty ? null : wanted,
        local: line.contains(' @ '),
      ),
    );
  }
  return out;
}

/// The strings of the array `[key] = [ … ]` inside `[table]` of a TOML.
List<String> _tomlArray(String text, String table, String key) {
  final body = _tomlTable(text, table);
  final m = RegExp(
    '^${RegExp.escape(key)}\\s*=\\s*\\[(.*?)^?\\s*\\]\\s*(?:#.*)?\$',
    multiLine: true,
    dotAll: true,
  ).firstMatch(body);
  if (m == null) return const [];
  return [
    for (final s in RegExp('"([^"]*)"|\'([^\']*)\'').allMatches(m.group(1)!))
      s.group(1) ?? s.group(2)!,
  ];
}

/// What is written under `[table]`, up to the next header.
String _tomlTable(String text, String table) {
  final out = StringBuffer();
  var inside = false;
  for (final line in text.split('\n')) {
    final header = RegExp(r'^\s*\[([^\[\]"]+)\]\s*(?:#.*)?$').firstMatch(line);
    if (header != null) {
      inside = header.group(1)!.trim() == table;
      continue;
    }
    if (inside) out.writeln(line);
  }
  return out.toString();
}

List<ProjectPackage> _pyproject(String text) => [
  for (final (items, dev) in [
    (_tomlArray(text, 'project', 'dependencies'), false),
    (_tomlArray(text, 'dependency-groups', 'dev'), true),
  ])
    for (final item in items)
      for (final p in _requirements(item))
        ProjectPackage(p.name, wanted: p.wanted, dev: dev, local: p.local),
];

List<ProjectPackage> _cargoToml(String text) {
  final out = <ProjectPackage>[];
  for (final (table, dev) in [
    ('dependencies', false),
    ('dev-dependencies', true),
  ]) {
    for (final line in _tomlTable(text, table).split('\n')) {
      final m = RegExp(
        r'^\s*([A-Za-z][\w-]*)(?:\.\w+)?\s*=\s*(.+)$',
      ).firstMatch(line);
      if (m == null) continue;
      final value = m.group(2)!;
      final version = value.trimLeft().startsWith('{')
          ? RegExp(r'version\s*=\s*"([^"]*)"').firstMatch(value)?.group(1)
          : RegExp(r'^"([^"]*)"').firstMatch(value.trim())?.group(1);
      out.add(
        ProjectPackage(
          m.group(1)!,
          wanted: version,
          dev: dev,
          local: RegExp(
            r'\b(?:path|git)\s*=|workspace\s*=\s*true',
          ).hasMatch(value),
        ),
      );
    }
  }
  return out;
}

List<ProjectPackage> _goMod(String text) => [
  for (final line in text.split('\n'))
    if (RegExp(
          r'^(?:require\s+|\s+)([\w.~/-]+)\s+(v[\w.+-]+)\s*(//.*)?$',
        ).firstMatch(line)
        case final m?)
      // `// indirect`: a package of a package.
      if (!(m.group(3) ?? '').contains('indirect'))
        ProjectPackage(
          m.group(1)!,
          wanted: m.group(2),
          // Go downloads what go.mod says: the version is that one.
          installed: m.group(2),
        ),
];

// ---------------------------------------------------------------------------
// What the project has

/// name → version of a `pubspec.lock`.
Map<String, String> pubLockVersions(String text) {
  final out = <String, String>{};
  for (final (name, _, under) in _yamlSection(text, 'packages')) {
    for (final l in under) {
      final m = RegExp(r'^version:\s*"?([^"\s]+)"?$').firstMatch(l);
      if (m != null) out[name] = m.group(1)!;
    }
  }
  return out;
}

/// name → version of a `Cargo.lock` or a `uv.lock` (the same format).
Map<String, String> tomlLockVersions(String text) => {
  for (final m in RegExp(
    r'^\[\[package\]\]\s*\nname = "([^"]+)"\s*\nversion = "([^"]+)"',
    multiLine: true,
  ).allMatches(text.replaceAll('\r\n', '\n')))
    m.group(1)!: m.group(2)!,
};

/// The version in a `node_modules/<name>/package.json`.
String? packageJsonVersion(String text) => _json(text)['version'] as String?;

/// name → version of `pip list --format json`.
Map<String, String> pipListVersions(String text) => {
  for (final p in _jsonList(text))
    if (p case {'name': final String name, 'version': final String version})
      pythonName(name): version,
};

/// `Flask_Login`, `flask.login` and `flask-login` are one package.
String pythonName(String name) =>
    name.toLowerCase().replaceAll(RegExp(r'[-_.]+'), '-');

List<Object?> _jsonList(String text) {
  final from = text.indexOf('[');
  if (from < 0) return const [];
  try {
    final v = jsonDecode(text.substring(from, text.lastIndexOf(']') + 1));
    return v is List ? v : const [];
  } catch (_) {
    return const [];
  }
}

// ---------------------------------------------------------------------------
// What has a newer version

/// The arguments that ask [pm] which packages have a newer version; the
/// answer is read by [latestVersions]. It is the only question that goes on
/// the network, and it is asked on a click.
List<String> outdatedArgs(PackageManager pm) => switch (pm) {
  PackageManager.npm => ['npm', 'outdated', '--json'],
  PackageManager.pnpm => ['pnpm', 'outdated', '--format', 'json'],
  PackageManager.yarn => ['yarn', 'outdated', '--json'],
  PackageManager.bun => ['bun', 'outdated'],
  PackageManager.flutter => ['flutter', 'pub', 'outdated', '--json'],
  PackageManager.dart => ['dart', 'pub', 'outdated', '--json'],
  PackageManager.uv => ['uv', 'pip', 'list', '--outdated', '--format', 'json'],
  PackageManager.pip => ['-m', 'pip', 'list', '--outdated', '--format', 'json'],
  PackageManager.cargo => ['cargo', 'update', '--dry-run', '--verbose'],
  PackageManager.go => ['go', 'list', '-m', '-u', '-json', 'all'],
};

/// name → newest version, from the answer of [outdatedArgs]. Null when the
/// answer is not one: «no package is old» and «I could not ask» are
/// different things.
Map<String, String>? latestVersions(PackageManager pm, String out) {
  switch (pm) {
    case PackageManager.npm:
    case PackageManager.pnpm:
      if (out.trim().isEmpty) return const {};
      final json = _json(_fromBrace(out));
      if (json.isEmpty) return out.trim() == '{}' ? const {} : null;
      if (json.keys.length == 1 && json.containsKey('error')) return null;
      return {
        for (final MapEntry(:key, :value) in json.entries)
          if (value case {'latest': final String latest}) key: latest,
      };
    case PackageManager.yarn:
      final latest = <String, String>{};
      for (final line in out.split('\n')) {
        if (_json(line) case {
          'type': 'table',
          'data': {'body': final List body},
        }) {
          for (final row in body) {
            if (row is List && row.length > 3) {
              latest['${row[0]}'] = '${row[3]}';
            }
          }
        }
      }
      // Yarn 2 and later have no `outdated`: they answer with an error.
      return latest.isEmpty && out.contains('rror') ? null : latest;
    case PackageManager.bun:
      return {
        for (final m in RegExp(
          r'^[|│]\s*(\S+)(?: \(\w+\))?\s*[|│]\s*[\d][\S]*\s*[|│]\s*\S+\s*[|│]'
          r'\s*(\d\S*)\s*[|│]',
          multiLine: true,
        ).allMatches(out))
          m.group(1)!: m.group(2)!,
      };
    case PackageManager.flutter:
    case PackageManager.dart:
      if (_json(_fromBrace(out)) case {'packages': final List packages}) {
        return {
          for (final p in packages)
            if (p case {
              'package': final String name,
              'latest': {'version': final String latest},
            })
              name: latest,
        };
      }
      return null;
    case PackageManager.uv:
    case PackageManager.pip:
      if (!out.contains('[')) return null;
      return {
        for (final p in _jsonList(out))
          if (p case {
            'name': final String name,
            'latest_version': final String latest,
          })
            pythonName(name): latest,
      };
    case PackageManager.cargo:
      if (!out.contains('Locking') && !out.contains('Updating')) return null;
      final latest = <String, String>{};
      for (final line in out.split('\n')) {
        final m = RegExp(
          r'^\s*(?:Updating|Unchanged)\s+(\S+)\s+v(\S+)(?:\s+->\s+v(\S+))?'
          r'(?:.*\(available: v([^)]+)\))?',
        ).firstMatch(line);
        final v = m?.group(4) ?? m?.group(3);
        if (v != null) latest[m!.group(1)!] = v;
      }
      return latest;
    case PackageManager.go:
      if (!out.contains('{')) return null;
      return {
        for (final block in out.split(RegExp(r'^\}\s*$', multiLine: true)))
          if (block.contains('{'))
            if (_json('${_fromBrace(block)}}') case {
              'Path': final String path,
              'Update': {'Version': final String latest},
            })
              path: latest,
      };
  }
}

String _fromBrace(String text) {
  final from = text.indexOf('{');
  return from < 0 ? '' : text.substring(from);
}

// ---------------------------------------------------------------------------
// The commands

final _names = {
  for (final pm in PackageManager.values)
    pm: switch (pm) {
      PackageManager.flutter ||
      PackageManager.dart => RegExp(r'^[a-z_][a-z0-9_]{0,63}$'),
      PackageManager.uv || PackageManager.pip => RegExp(
        r'^[A-Za-z0-9](?:[A-Za-z0-9._-]{0,98}[A-Za-z0-9])?$',
      ),
      PackageManager.cargo => RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,63}$'),
      PackageManager.go => RegExp(
        r'^[a-z0-9][a-z0-9-]*(?:\.[a-z0-9-]+)+(?:/[\w.~-]+)*$',
      ),
      _ => RegExp(
        r'^(?:@[a-z0-9~][a-z0-9._~-]*/)?[A-Za-z0-9~][A-Za-z0-9._~-]*$',
      ),
    },
};

final _versionText = RegExp(r'^[\^~]?[A-Za-z0-9][A-Za-z0-9.+_-]*$');

/// True when [name] can be the name of a package of [pm].
bool isPackageName(PackageManager pm, String name) =>
    name.length <= 214 && _names[pm]!.hasMatch(name);

/// «react», «react@19», «@types/node@22»: the name and the version a person
/// typed; null when it is neither.
({String name, String? version})? parsePackageInput(
  PackageManager pm,
  String input,
) {
  final text = input.trim();
  final at = text.lastIndexOf('@');
  final name = at > 0 ? text.substring(0, at) : text;
  final version = at > 0 ? text.substring(at + 1) : null;
  if (!isPackageName(pm, name)) return null;
  if (version != null && !_versionText.hasMatch(version)) return null;
  return (name: name, version: version);
}

enum PackageChange { add, update, remove }

/// The commands of a project's packages. [python] is the interpreter pip
/// goes through (the project's own `.venv`, when it has one), already a
/// path or a name of ours.
class PackageCommands {
  final PackageManager pm;
  final String python;

  const PackageCommands(this.pm, {this.python = 'python3'});

  String get _py => shellQuote(python);

  /// Puts in the project everything it names.
  String get installAll => switch (pm) {
    PackageManager.npm => 'npm install --no-audit --no-fund',
    PackageManager.pnpm => 'pnpm install',
    PackageManager.yarn => 'yarn install',
    PackageManager.bun => 'bun install',
    PackageManager.flutter => 'flutter pub get',
    PackageManager.dart => 'dart pub get',
    PackageManager.uv => 'uv sync',
    PackageManager.pip => '$_py -m pip install -r requirements.txt',
    PackageManager.cargo => 'cargo fetch',
    PackageManager.go => 'go mod download',
  };

  /// One [change] to the package [name], or null when [name] (or
  /// [version]) is not one: nothing odd ever reaches the shell.
  String? change(
    PackageChange change,
    String name, {
    String? version,
    bool dev = false,
  }) {
    if (!isPackageName(pm, name)) return null;
    if (version != null && !_versionText.hasMatch(version)) return null;
    final d = dev && pm.hasDev;
    final removing = change == PackageChange.remove;
    final updating = change == PackageChange.update;
    final at = version ?? (updating ? 'latest' : null);
    final q = shellQuote(removing || at == null ? name : '$name@$at');
    final n = shellQuote(name);
    switch (pm) {
      case PackageManager.npm:
        return removing
            ? 'npm uninstall $n'
            : 'npm install --no-audit --no-fund ${d ? '--save-dev ' : ''}$q';
      case PackageManager.pnpm:
        return removing ? 'pnpm remove $n' : 'pnpm add ${d ? '-D ' : ''}$q';
      case PackageManager.yarn:
        return removing ? 'yarn remove $n' : 'yarn add ${d ? '-D ' : ''}$q';
      case PackageManager.bun:
        return removing ? 'bun remove $n' : 'bun add ${d ? '-d ' : ''}$q';
      case PackageManager.flutter:
      case PackageManager.dart:
        final pub = pm == PackageManager.flutter ? 'flutter pub' : 'dart pub';
        if (removing) return '$pub remove $n';
        if (updating && version == null) {
          return '$pub upgrade --major-versions $n';
        }
        final spec = version == null ? name : '$name:$version';
        return '$pub add ${shellQuote('${d ? 'dev:' : ''}$spec')}';
      case PackageManager.uv:
        if (removing) return 'uv remove ${d ? '--dev ' : ''}$n';
        if (updating) return 'uv lock --upgrade-package $n && uv sync';
        return 'uv add ${d ? '--dev ' : ''}'
            '${shellQuote(version == null ? name : '$name==$version')}';
      case PackageManager.pip:
        if (removing) return '$_py -m pip uninstall -y $n';
        if (updating) return '$_py -m pip install --upgrade $n';
        return '$_py -m pip install '
            '${shellQuote(version == null ? name : '$name==$version')}';
      case PackageManager.cargo:
        if (removing) return 'cargo remove ${d ? '--dev ' : ''}$n';
        // `cargo add` on a crate the project has rewrites its version;
        // without one it would leave it as it is.
        if (updating && version == null) return 'cargo update -p $n';
        return 'cargo add ${d ? '--dev ' : ''}'
            '${shellQuote(version == null ? name : '$name@$version')}';
      case PackageManager.go:
        return 'go get ${shellQuote('$name@${removing ? 'none' : at ?? 'latest'}')}';
    }
  }
}

/// `requirements.txt` after a [change] to [name]: pip installs, but does not
/// write there what it did. The other lines (comments, options, markers)
/// stay as they are.
String requirementsAfter(
  String text,
  PackageChange change,
  String name, {
  String? version,
}) {
  final eol = text.contains('\r\n') ? '\r\n' : '\n';
  final key = pythonName(name);
  final lines = text.isEmpty ? <String>[] : text.split(RegExp(r'\r?\n'));
  bool isIt(String line) {
    final t = line.trim();
    if (t.isEmpty || t.startsWith('#') || t.startsWith('-')) return false;
    final m = _requirement.firstMatch(t);
    return m != null && pythonName(m.group(1)!) == key;
  }

  final at = lines.indexWhere(isIt);
  switch (change) {
    case PackageChange.remove:
      lines.removeWhere(isIt);
    case PackageChange.add || PackageChange.update when at < 0:
      while (lines.isNotEmpty && lines.last.trim().isEmpty) {
        lines.removeLast();
      }
      lines
        ..add(version == null ? name : '$name==$version')
        ..add('');
    case PackageChange.add || PackageChange.update:
      // Only a pinned version is moved: «>=2» already allows the new one.
      if (version != null) {
        lines[at] = lines[at].replaceFirst(
          RegExp(r'==\s*[^\s;#,]+'),
          '==$version',
        );
      }
  }
  return lines.join(eol);
}
