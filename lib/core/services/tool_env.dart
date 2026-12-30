import 'dart:io';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Per-user toolchain folders that a desktop session's PATH doesn't have.
///
/// Launched from the app menu, BrainiacPlus inherits the GUI session's PATH
/// (~/.local/bin and the system dirs). Tools installed per user live
/// elsewhere — nvm's node, ~/go/bin, ~/flutter/bin, bun — so «Avvia» on a
/// Node or Go project failed with «command not found», while the same
/// project ran fine from a terminal. These are the folders to add, when
/// they exist.
///
/// On macOS also Homebrew's folders: an app opened from the Finder gets
/// `/usr/bin:/bin:/usr/sbin:/sbin` only, and node, uv, go and docker from
/// Homebrew answered «command not found».
///
/// On Windows the folders winget's installers use: PATH is read once, when
/// the app opens, so what was installed after that is not on it until the
/// app is opened again.
List<String> toolDirs({
  Map<String, String>? env,
  HostOs? os,
  bool Function(String path)? isDirectory,
}) {
  final there = isDirectory ?? (d) => Directory(d).existsSync();
  final e = env ?? Platform.environment;
  final host = os ?? hostOsFrom(Platform.operatingSystem);
  final home = userHomeFrom(e) ?? '';
  if (host == HostOs.windows) {
    return [
      for (final d in _windowsToolDirs(e, home))
        if (there(d)) d,
    ];
  }
  final candidates = <String>[
    if (host == HostOs.macos) ...['/opt/homebrew/bin', '/usr/local/bin'],
    if (home.isNotEmpty) ...[
      '$home/flutter/bin',
      '$home/development/flutter/bin',
      '$home/.local/bin',
      '$home/go/bin',
      if ((e['GOPATH'] ?? '').isNotEmpty) '${e['GOPATH']}/bin',
      '$home/.bun/bin',
      '$home/.cargo/bin',
      '$home/.blood/bin',
      '$home/.deno/bin',
      ?_nvmBin(home),
    ],
  ];
  final seen = <String>{};
  return [
    for (final c in candidates)
      if (seen.add(c) && there(c)) c,
  ];
}

Set<String> _windowsToolDirs(Map<String, String> env, String home) {
  final local = windowsVariable(env, 'LOCALAPPDATA');
  final programs = windowsVariable(env, 'ProgramFiles') ?? r'C:\Program Files';
  return {
    if (local != null) ...[
      // One link per program that comes as a plain file: uv, Bun, Ninja,
      // FFmpeg, age, adb, llama-server, lychee.
      '$local\\Microsoft\\WinGet\\Links',
      '$local\\Programs\\Python\\Python313',
      '$local\\Programs\\Ollama',
      // Unpacked by hand: winget does not have it.
      '$local\\Programs\\Obscura',
      // Its own installer: winget does not have it.
      '$local\\Programs\\Blood\\bin',
      '$local\\bin\\NASM',
    ],
    '$programs\\nodejs',
    '$programs\\Go\\bin',
    '$programs\\Git\\cmd',
    '$programs\\GitHub CLI',
    '$programs\\CMake\\bin',
    '$programs\\LLVM\\bin',
    '$programs\\NASM',
    if (home.isNotEmpty) ...[
      '$home\\.cargo\\bin',
      '$home\\.bun\\bin',
      '$home\\go\\bin',
      '$home\\flutter\\bin',
    ],
  };
}

/// Windows spells its variables as it likes (`Path`, `ProgramFiles`).
String? windowsVariable(Map<String, String> env, String name) {
  for (final MapEntry(:key, :value) in env.entries) {
    if (key.toUpperCase() == name.toUpperCase() && value.isNotEmpty) {
      return value;
    }
  }
  return null;
}

/// nvm's node for this user: the version the `default` alias pins when it
/// names one, otherwise the newest installed.
String? _nvmBin(String home) {
  final versions = Directory('$home/.nvm/versions/node');
  if (!versions.existsSync()) return null;
  final installed = versions
      .listSync()
      .whereType<Directory>()
      .map((d) => d.uri.pathSegments.where((s) => s.isNotEmpty).last)
      .where((v) => v.startsWith('v'))
      .toList();
  if (installed.isEmpty) return null;
  final alias = File('$home/.nvm/alias/default');
  if (alias.existsSync()) {
    final pinned = alias.readAsStringSync().trim();
    final match = installed.where(
      (v) => v == pinned || v == 'v$pinned' || v.startsWith('$pinned.'),
    );
    if (match.isNotEmpty) return '${versions.path}/${match.first}/bin';
  }
  installed.sort((a, b) => _compare(a.substring(1), b.substring(1)));
  return '${versions.path}/${installed.last}/bin';
}

int _compare(String a, String b) {
  final pa = a.split('.').map((x) => int.tryParse(x) ?? 0).toList();
  final pb = b.split('.').map((x) => int.tryParse(x) ?? 0).toList();
  for (var i = 0; i < 3; i++) {
    final d = (i < pa.length ? pa[i] : 0) - (i < pb.length ? pb[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// Where a JDK usually sits on a machine that never installed one with apt:
/// Android Studio ships its own (JetBrains Runtime) and it is enough to
/// build and run a Maven or Gradle project.
List<String> defaultJdkCandidates(String home) => [
  '$home/.sdkman/candidates/java/current',
  '/snap/android-studio/current/jbr',
  '$home/android-studio/jbr',
  '/opt/android-studio/jbr',
  '/usr/lib/jvm/default-java',
];

/// The JDK to export as JAVA_HOME, or null when there is nothing to do:
/// the user set one, or `java` is already on [env]'s PATH, or no candidate
/// has a `bin/java`.
String? javaHomeFor(Map<String, String> env, {List<String>? jdkCandidates}) {
  if ((env['JAVA_HOME'] ?? '').isNotEmpty) return null;
  final onPath = (env['PATH'] ?? '')
      .split(':')
      .any((d) => d.isNotEmpty && File('$d/java').existsSync());
  if (onPath) return null;
  final candidates =
      jdkCandidates ?? defaultJdkCandidates(userHomeFrom(env) ?? '');
  for (final c in candidates) {
    if (File('$c/bin/java').existsSync()) return c;
  }
  return null;
}

/// The tool folders [base]'s PATH doesn't already contain.
List<String> _missing(
  Map<String, String> base,
  String? javaHome, {
  HostOs? os,
  bool Function(String path)? isDirectory,
}) {
  final windows =
      (os ?? hostOsFrom(Platform.operatingSystem)) == HostOs.windows;
  final path = base[pathVariableName(base)] ?? '';
  String same(String d) => windows ? d.toLowerCase() : d;
  final have = splitPathList(path, windows: windows).map(same).toSet();
  return [
    for (final d in toolDirs(env: base, os: os, isDirectory: isDirectory))
      if (!have.contains(same(d))) d,
    if (javaHome != null && !have.contains('$javaHome/bin')) '$javaHome/bin',
  ];
}

/// [base] (the process environment by default) with the tool folders
/// appended to PATH. Appended, not prepended: the user's own order wins
/// when a tool exists in both places.
///
/// Also JAVA_HOME, when Java is nowhere on PATH but a JDK sits where
/// Android Studio installs one: Spring Boot and every Gradle or Maven
/// wrapper need it, and «Avvia» said «java: command not found».
Map<String, String> toolEnv({
  Map<String, String>? base,
  List<String>? jdkCandidates,
  HostOs? os,
  bool Function(String path)? isDirectory,
}) {
  final env = Map<String, String>.of(base ?? Platform.environment);
  final javaHome = javaHomeFor(env, jdkCandidates: jdkCandidates);
  if (javaHome != null) env['JAVA_HOME'] = javaHome;
  final extra = _missing(env, javaHome, os: os, isDirectory: isDirectory);
  if (extra.isEmpty) return env;
  final name = pathVariableName(env);
  final path = env[name] ?? '';
  final windows =
      (os ?? hostOsFrom(Platform.operatingSystem)) == HostOs.windows;
  env[name] = [
    if (path.isNotEmpty) path,
    ...extra,
  ].join(pathListSeparator(windows: windows));
  return env;
}

/// `export PATH="$PATH:<missing dirs>" && ` for a `bash -c` command, or ''
/// when nothing is missing. The folders come from the filesystem and are
/// quoted together with $PATH. JAVA_HOME is exported the same way.
String toolPathPrefix({Map<String, String>? env, List<String>? jdkCandidates}) {
  final base = env ?? Platform.environment;
  final javaHome = javaHomeFor(base, jdkCandidates: jdkCandidates);
  // A `C:\…` folder means nothing in a Bash PATH: there the environment
  // of the process ([toolEnv]) carries them.
  final extra = hostOsFrom(Platform.operatingSystem) == HostOs.windows
      ? const <String>[]
      : _missing(base, javaHome);
  if (extra.isEmpty) return '';
  final joined = extra.map((d) => d.replaceAll(r'"', r'\"')).join(':');
  final java = javaHome == null
      ? ''
      : 'export JAVA_HOME="${javaHome.replaceAll(r'"', r'\"')}" && ';
  return '${java}export PATH="\$PATH:$joined" && ';
}
