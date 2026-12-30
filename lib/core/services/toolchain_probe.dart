import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/host_os_kind.dart';
import 'project_kind.dart';
import 'tool_env.dart';

enum ToolState { ok, missing, tooOld }

/// A tool the project recipes may need, and how to get it when it's missing.
class ToolSpec {
  final String id;

  /// The binary looked up on PATH.
  final String binary;
  final List<String> versionArgs;

  /// Said to the user when the tool is missing; never run automatically.
  final String installHint;

  /// The apt packages that provide the tool, in the order `apt install`
  /// should get them. Empty when apt can't give it (Flutter, Node, Go...):
  /// those are installed by hand, never by the app.
  final List<String> aptPackages;

  const ToolSpec(
    this.id,
    this.binary,
    this.installHint, {
    this.versionArgs = const ['--version'],
    this.aptPackages = const [],
  });

  static const all = <ToolSpec>[
    ToolSpec(
      'flutter',
      'flutter',
      'Installa Flutter: https://docs.flutter.dev/get-started/install/linux',
    ),
    ToolSpec('dart', 'dart', 'Arriva con Flutter (flutter/bin/dart).'),
    ToolSpec('node', 'node', 'Installa Node con nvm: nvm install --lts'),
    ToolSpec('npm', 'npm', 'Arriva con Node (nvm install --lts).'),
    ToolSpec('bun', 'bun', 'Installa Bun: https://bun.sh/docs/installation'),
    ToolSpec(
      'uv',
      'uv',
      'Installa uv: https://docs.astral.sh/uv/getting-started/installation/',
    ),
    ToolSpec(
      'python3',
      'python3',
      'sudo apt install python3',
      aptPackages: ['python3'],
    ),
    ToolSpec(
      'go',
      'go',
      'Scarica Go da https://go.dev/dl/',
      versionArgs: ['version'],
    ),
    ToolSpec(
      'cmake',
      'cmake',
      'sudo apt install cmake ninja-build',
      aptPackages: ['cmake', 'ninja-build'],
    ),
    ToolSpec(
      'ninja',
      'ninja',
      'sudo apt install ninja-build',
      aptPackages: ['ninja-build'],
    ),
    ToolSpec(
      'gcc',
      'g++',
      'sudo apt install build-essential',
      aptPackages: ['build-essential'],
    ),
    ToolSpec('git', 'git', 'sudo apt install git', aptPackages: ['git']),
    ToolSpec('curl', 'curl', 'sudo apt install curl', aptPackages: ['curl']),
    ToolSpec(
      'unzip',
      'unzip',
      'sudo apt install unzip',
      aptPackages: ['unzip'],
    ),
    ToolSpec('docker', 'docker', 'https://docs.docker.com/engine/install/'),
    // apt's Rust is older than what the recipes ask (1.75 on Ubuntu 24.04).
    ToolSpec('cargo', 'cargo', 'Installa Rust: https://rustup.rs'),
    ToolSpec('blood', 'blood', 'Installa Blood: https://blood-lang.org'),
    // What Blood links its programs with: 16 or newer.
    ToolSpec(
      'clang',
      'clang',
      'sudo apt install clang lld',
      aptPackages: ['clang', 'lld'],
    ),
    ToolSpec(
      'java',
      'java',
      'sudo apt install openjdk-21-jdk',
      versionArgs: ['-version'],
      aptPackages: ['openjdk-21-jdk'],
    ),
    ToolSpec(
      'nasm',
      'nasm',
      'sudo apt install nasm',
      versionArgs: ['-v'],
      aptPackages: ['nasm'],
    ),
  ];

  static ToolSpec? byId(String id) {
    for (final t in all) {
      if (t.id == id) return t;
    }
    return null;
  }
}

/// The apt packages that would bring every tool in [missingToolIds], each
/// named once, in the order first met — or null when any of them can't come
/// from apt (the whole offer is then off: a half install helps nobody).
List<String>? aptPackagesFor(Iterable<String> missingToolIds) {
  final packages = <String>[];
  for (final id in missingToolIds) {
    final spec = ToolSpec.byId(id);
    if (spec == null || spec.aptPackages.isEmpty) return null;
    for (final p in spec.aptPackages) {
      if (!packages.contains(p)) packages.add(p);
    }
  }
  return packages;
}

class ToolCheck {
  final String tool;
  final ToolState state;
  final String? path;

  /// The version found, when it was asked for.
  final String? found;
  final String? need;
  final String installHint;

  const ToolCheck(
    this.tool,
    this.state, {
    this.path,
    this.found,
    this.need,
    this.installHint = '',
  });

  bool get ok => state == ToolState.ok;
}

/// «1.10.0» > «1.9.9»; missing parts count as 0 («22.12» == «22.12.0»).
int compareVersions(String a, String b) {
  List<int> parts(String v) =>
      v.split('.').map((x) => int.tryParse(x) ?? 0).toList();
  final pa = parts(a), pb = parts(b);
  final n = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < n; i++) {
    final d = (i < pa.length ? pa[i] : 0) - (i < pb.length ? pb[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// Which tools this machine has, looked up on [toolEnv]'s PATH — the one the
/// app's own commands run with. Finding a binary starts no process; a
/// version is asked (3 s timeout) only when a minimum is required. Results
/// are cached for the session; [clear] re-checks («Ricontrolla»).
class ToolchainProbe {
  final HostOs _os;
  final Map<String, String>? _base;
  final List<String>? _jdkCandidates;
  Map<String, String> _env;
  final Future<String?> Function(String exe, List<String> args) _runVersion;
  final _cache = <String, ToolCheck>{};

  ToolchainProbe({
    Map<String, String>? env,
    Future<String?> Function(String exe, List<String> args)? runVersion,
    List<String>? jdkCandidates,
    HostOs? os,
  }) : _os = os ?? hostOsFrom(Platform.operatingSystem),
       _base = env,
       _jdkCandidates = jdkCandidates,
       _env = toolEnv(base: env, jdkCandidates: jdkCandidates, os: os),
       _runVersion = runVersion ?? _defaultRunVersion;

  static Future<String?> _defaultRunVersion(
    String exe,
    List<String> args,
  ) async {
    try {
      final r = await Process.run(
        exe,
        args,
      ).timeout(const Duration(seconds: 3));
      return '${r.stdout}\n${r.stderr}';
    } catch (_) {
      return null;
    }
  }

  /// Looks again, folders included: an install may have just made the
  /// first program of `~/.local/bin`.
  void clear() {
    _cache.clear();
    _env = toolEnv(base: _base, jdkCandidates: _jdkCandidates, os: _os);
  }

  String? which(String binary) {
    if (_os == HostOs.windows) return _whichOnWindows(binary);
    for (final dir in (_env['PATH'] ?? '').split(':')) {
      if (dir.isEmpty) continue;
      final f = File('$dir/$binary');
      if (f.existsSync() && f.statSync().modeString().contains('x')) {
        return f.path;
      }
    }
    return null;
  }

  /// Windows: folders are separated by `;` (a `:` is part of `C:\\`), a
  /// program is known by its extension, and Python's is `python`: `python3`
  /// there is only the Store's placeholder, which opens a shop.
  String? _whichOnWindows(String binary) {
    final path = _env.entries
        .firstWhere(
          (e) => e.key.toUpperCase() == 'PATH',
          orElse: () => const MapEntry('PATH', ''),
        )
        .value;
    final name = binary == 'python3' ? 'python' : binary;
    for (final dir in path.split(';')) {
      if (dir.isEmpty) continue;
      if (name == 'python' && dir.contains(r'Microsoft\WindowsApps')) continue;
      for (final ext in const ['.exe', '.cmd', '.bat']) {
        final f = '$dir\\$name$ext';
        if (File(f).existsSync()) return f;
      }
    }
    return null;
  }

  Future<ToolCheck> check(String id, {String? min}) async {
    final key = '$id@${min ?? ''}';
    final cached = _cache[key];
    if (cached != null) return cached;
    final spec = ToolSpec.byId(id) ?? ToolSpec(id, id, '');
    final path = which(spec.binary);
    ToolCheck result;
    if (path == null) {
      result = ToolCheck(
        id,
        ToolState.missing,
        need: min,
        installHint: spec.installHint,
      );
    } else if (min == null) {
      result = ToolCheck(id, ToolState.ok, path: path);
    } else {
      final out = await _runVersion(path, spec.versionArgs);
      final found = out == null
          ? null
          : RegExp(r'(\d+\.\d+(?:\.\d+)?)').firstMatch(out)?.group(1);
      // A version we can't read is not «too old»: the tool is there.
      final old = found != null && compareVersions(found, min) < 0;
      result = ToolCheck(
        id,
        old ? ToolState.tooOld : ToolState.ok,
        path: path,
        found: found,
        need: min,
        installHint: spec.installHint,
      );
    }
    return _cache[key] = result;
  }
}

/// The tool a [ProjectKind] can't be created or built without, or null for
/// kinds that need none (web, generic).
String? requiredToolFor(ProjectKind kind) => switch (kind) {
  ProjectKind.flutter => 'flutter',
  ProjectKind.dart => 'dart',
  ProjectKind.node => 'node',
  ProjectKind.python => 'python3',
  ProjectKind.go => 'go',
  ProjectKind.rust => 'cargo',
  ProjectKind.blood => 'blood',
  ProjectKind.cpp => 'cmake',
  ProjectKind.java => 'java',
  ProjectKind.asm => 'nasm',
  ProjectKind.web || ProjectKind.generic || ProjectKind.unknown => null,
};

final toolchainProbeProvider = Provider<ToolchainProbe>(
  (ref) => ToolchainProbe(),
);

/// Which kinds this machine can't build, with the check that says why.
final missingKindsProvider = FutureProvider<Map<ProjectKind, ToolCheck>>((
  ref,
) async {
  final probe = ref.watch(toolchainProbeProvider);
  final missing = <ProjectKind, ToolCheck>{};
  for (final kind in ProjectKind.values) {
    final tool = requiredToolFor(kind);
    if (tool == null) continue;
    final check = await probe.check(tool);
    if (!check.ok) missing[kind] = check;
  }
  return missing;
});
