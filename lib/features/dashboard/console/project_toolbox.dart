import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/host_os_kind.dart';
import '../../../core/platform/host_shell.dart';
import '../../../core/platform/user_home.dart';
import '../../../core/services/process_runner.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/services/tool_env.dart';
import '../../../core/services/toolchain_probe.dart';
import 'project_packages.dart';
import 'project_sdks.dart';

/// The project's own Python, or null when it has no environment.
String? projectPython(String projectPath, HostOs os) {
  for (final dir in const ['.venv', 'venv']) {
    final python = os == HostOs.windows
        ? '$projectPath\\$dir\\Scripts\\python.exe'
        : '$projectPath/$dir/bin/python';
    if (File(python).existsSync()) return python;
  }
  return null;
}

/// The packages of a project, as its files say.
class PackagesReading {
  final PackageManager? manager;
  final List<ProjectPackage> packages;

  /// A pip project without an environment of its own: its packages would
  /// go into the system's Python, which refuses them (and rightly).
  final bool needsVenv;
  final String python;

  const PackagesReading({
    required this.manager,
    this.packages = const [],
    this.needsVenv = false,
    this.python = 'python3',
  });

  int get missing => packages.where((p) => p.missing).length;
  int get outdated => packages.where((p) => p.outdated).length;

  PackageCommands get commands =>
      PackageCommands(manager!, python: needsVenv ? _venvPython : python);

  String get _venvPython =>
      python == 'python' ? '.venv/Scripts/python.exe' : '.venv/bin/python';

  /// Everything the project names, the environment first when it has none.
  String get installAll => needsVenv
      ? '$python -m venv .venv && ${commands.installAll}'
      : commands.installAll;

  PackagesReading withLatest(Map<String, String> latest) => PackagesReading(
    manager: manager,
    needsVenv: needsVenv,
    python: python,
    packages: [
      for (final p in packages)
        p.withLatest(
          latest[p.name] ??
              latest[pythonName(p.name)] ??
              // Asked for, and not in the list of the old ones: it is the
              // newest already.
              p.installed,
        ),
    ],
  );
}

/// What reads the packages and the SDKs of a project. The files are read
/// where they are; [checkLatest] and [latestSdk] are the only two that ask
/// the network, and only a click calls them.
class ProjectToolbox {
  ProjectToolbox({
    HostOs? os,
    HostShell? shell,
    ToolchainProbe? probe,
    ProcessRunner runner = const KillOnTimeoutProcessRunner(
      allowMalformed: true,
    ),
    Future<String?> Function(Uri address)? fetch,
    Map<String, String>? environment,
  }) : os = os ?? hostOsFrom(Platform.operatingSystem),
       _shell = shell ?? hostShell(),
       probe = probe ?? ToolchainProbe(),
       _runner = runner,
       _fetch = fetch ?? _get,
       _env = environment ?? toolEnv();

  final HostOs os;
  final HostShell _shell;
  final ToolchainProbe probe;
  final ProcessRunner _runner;
  final Future<String?> Function(Uri address) _fetch;
  final Map<String, String> _env;

  static Set<String> namesIn(String projectPath) {
    try {
      return {
        for (final e in Directory(projectPath).listSync(followLinks: false))
          e.uri.pathSegments.where((s) => s.isNotEmpty).last,
      };
    } on FileSystemException {
      return const {};
    }
  }

  /// A small file of the project, or null: a manifest of megabytes is not
  /// one.
  static String? readIn(
    String projectPath,
    String file, {
    int limit = 4 * 1024 * 1024,
  }) {
    try {
      final f = File('$projectPath/$file');
      if (!f.existsSync() || f.lengthSync() > limit) return null;
      return utf8.decode(f.readAsBytesSync(), allowMalformed: true);
    } on FileSystemException {
      return null;
    }
  }

  /// Runs [command] with Bash inside the project; null when it could not.
  Future<ProcessRunResult?> _ask(String projectPath, String command) async {
    final bash = _shell.executable;
    if (bash == null) return null;
    try {
      return await _runner.run(
        bash,
        ['-c', 'cd ${shellQuote(projectPath)} && $command'],
        timeout: const Duration(seconds: 90),
        environment: _env,
      );
    } catch (_) {
      return null;
    }
  }

  Future<PackagesReading> readPackages(String projectPath) async {
    final names = namesIn(projectPath);
    final pm = packageManagerOf(
      names,
      flutterProject: detectProjectKind(projectPath) == ProjectKind.flutter,
    );
    final systemPython = os == HostOs.windows ? 'python' : 'python3';
    if (pm == null) {
      return PackagesReading(manager: null, python: systemPython);
    }
    final named = namedPackages(pm, readIn(projectPath, pm.manifest) ?? '');
    final venv = projectPython(projectPath, os);
    Map<String, String> have = const {};
    switch (pm) {
      case PackageManager.npm:
      case PackageManager.pnpm:
      case PackageManager.yarn:
      case PackageManager.bun:
        have = {
          for (final p in named)
            // The name comes from the project's file: it is a path here.
            if (isPackageName(pm, p.name))
              if (packageJsonVersion(
                    readIn(
                          projectPath,
                          'node_modules/${p.name}/package.json',
                        ) ??
                        '',
                  )
                  case final String v)
                p.name: v,
        };
      case PackageManager.flutter:
      case PackageManager.dart:
        // The lock says which versions, `.dart_tool` that they were taken.
        if (File('$projectPath/.dart_tool/package_config.json').existsSync()) {
          have = pubLockVersions(readIn(projectPath, 'pubspec.lock') ?? '');
        }
      case PackageManager.cargo:
        have = tomlLockVersions(readIn(projectPath, 'Cargo.lock') ?? '');
      case PackageManager.uv:
        if (venv != null) {
          have = tomlLockVersions(readIn(projectPath, 'uv.lock') ?? '');
        }
      case PackageManager.pip:
        if (venv != null) {
          final r = await _ask(
            projectPath,
            '${shellQuote(venv)} -m pip list --format json '
            '--disable-pip-version-check',
          );
          have = pipListVersions(r?.stdout ?? '');
        }
      case PackageManager.go:
        break;
    }
    return PackagesReading(
      manager: pm,
      needsVenv: pm == PackageManager.pip && venv == null,
      python: venv ?? systemPython,
      packages: [
        for (final p in named)
          pm == PackageManager.go
              ? p
              : p.withInstalled(have[p.name] ?? have[pythonName(p.name)]),
      ],
    );
  }

  /// [reading] with the newest version of each package, asked now to the
  /// registry; null when the answer did not come.
  Future<PackagesReading?> checkLatest(
    String projectPath,
    PackagesReading reading,
  ) async {
    final pm = reading.manager;
    if (pm == null) return null;
    var args = outdatedArgs(pm);
    if (pm == PackageManager.pip) {
      if (reading.needsVenv) return null;
      args = [reading.python, ...args];
    }
    // npm and pnpm end with 1 when something is old: the text decides.
    final r = await _ask(projectPath, args.map(shellQuote).join(' '));
    if (r == null || r.exitCode == 127) return null;
    final latest = latestVersions(
      pm,
      pm == PackageManager.cargo ? r.combined : r.stdout,
    );
    if (latest == null || (latest.isEmpty && r.exitCode > 1)) return null;
    return reading.withLatest(latest);
  }

  Future<List<SdkStatus>> readSdks(String projectPath) async {
    final names = namesIn(projectPath);
    final kind = detectProjectKind(projectPath);
    final pm = packageManagerOf(
      names,
      flutterProject: kind == ProjectKind.flutter,
    );
    final needs = sdkNeeds(
      kind,
      pm,
      names,
      (f) => readIn(projectPath, f, limit: 512 * 1024),
    );
    return Future.wait([for (final need in needs) _readSdk(projectPath, need)]);
  }

  Future<SdkStatus> _readSdk(String projectPath, SdkNeed need) async {
    final spec = ToolSpec.byId(need.id) ?? ToolSpec(need.id, need.id, '');
    final path =
        (need.id == 'python3' ? projectPython(projectPath, os) : null) ??
        probe.which(spec.binary);
    if (path == null) return SdkStatus(need);
    if (need.id == 'flutter' || need.id == 'dart') {
      final v = _flutterFile(path, need.id);
      if (v != null) return SdkStatus(need, path: path, version: v);
    }
    try {
      if (need.id == 'blood' && need.range != null) {
        // Blood runs a project with the version it names, when it is here.
        final r = await _runner.run(
          path,
          const ['toolchain', 'list'],
          timeout: const Duration(seconds: 20),
          environment: _env,
        );
        if (r.stdout.split(RegExp(r'\s+')).contains(need.range)) {
          return SdkStatus(need, path: path, version: need.range);
        }
      }
      final r = await _runner.run(
        path,
        spec.versionArgs,
        timeout: const Duration(seconds: 20),
        environment: _env,
      );
      return SdkStatus(need, path: path, version: versionIn(r.combined));
    } catch (_) {
      return SdkStatus(need, path: path);
    }
  }

  /// The version Flutter writes next to itself: `flutter --version` takes
  /// seconds, and can start to update itself.
  static String? _flutterFile(String path, String id) {
    try {
      final bin = File(File(path).resolveSymbolicLinksSync()).parent.path;
      final text = File('$bin/cache/flutter.version.json').readAsStringSync();
      final json = jsonDecode(text) as Map;
      return versionIn(
        '${json[id == 'dart' ? 'dartSdkVersion' : 'flutterVersion']}',
      );
    } catch (_) {
      return null;
    }
  }

  /// [sdks] with the newest version each maker publishes.
  Future<List<SdkStatus>> latestSdk(List<SdkStatus> sdks) async {
    final pages = <Uri, Future<String?>>{};
    return Future.wait([
      for (final sdk in sdks)
        () async {
          final address = latestSdkAddress(sdk.need.id);
          if (address == null) return sdk;
          final body = await (pages[address] ??= _fetch(address));
          return body == null
              ? sdk
              : sdk.withLatest(latestSdkVersion(sdk.need.id, body));
        }(),
    ]);
  }

  static Future<String?> _get(Uri address) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..userAgent = 'BrainiacPlus';
    try {
      final request = await client.getUrl(address);
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != 200) return null;
      return await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  String get home => userHomeDir() ?? '';

  SdkWay? wayFor(SdkStatus sdk) => sdk.missing
      ? installWay(sdk.need.id, os)
      : updateWay(sdk, os, home: home, exists: (p) => File(p).existsSync());
}

final projectToolboxProvider = Provider<ProjectToolbox>(
  (ref) => ProjectToolbox(probe: ref.watch(toolchainProbeProvider)),
);
