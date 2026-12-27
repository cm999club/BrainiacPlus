import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../core/platform/host_os_kind.dart';
import '../../../core/platform/system_open.dart';
import '../../../core/emulator/android_devices.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/project_recipes/recipe.dart';
import '../../../core/services/port_allocator.dart';
import '../../../core/services/project_manifest.dart';
import '../../../core/services/stack_detector.dart';
import '../../terminal/services/command_guard.dart';
import '../console/project_toolbox.dart' show projectPython;
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Where to run a project. Maps to a `flutter run` device.
enum RunTarget { linux, web, android }

/// The run targets the project bar offers: those the manifest's `targets`
/// name (`linux` | `web` | `android`, in [RunTarget.values] order). Unknown
/// ids (`windows`, `ios`) are ignored; with nothing usable, all three.
List<RunTarget> offeredRunTargets(List<String> manifestTargets) {
  final named = {for (final id in manifestTargets) id};
  final offered = [
    for (final t in RunTarget.values)
      if (named.contains(t.name)) t,
  ];
  return offered.isEmpty ? RunTarget.values : offered;
}

/// [wanted] when it is among [offered], else the first offered target.
RunTarget pickRunTarget(RunTarget wanted, List<RunTarget> offered) =>
    offered.isEmpty || offered.contains(wanted) ? wanted : offered.first;

extension RunTargetX on RunTarget {
  /// The `flutter run -d <id>` device id.
  String get deviceId => switch (this) {
    RunTarget.linux => 'linux',
    RunTarget.web => 'chrome',
    RunTarget.android => 'android',
  };

  String get label => switch (this) {
    RunTarget.linux => 'Linux',
    RunTarget.web => 'Web',
    RunTarget.android => 'Android',
  };

  IconData get icon => switch (this) {
    RunTarget.linux => Icons.desktop_windows,
    RunTarget.web => Icons.language,
    RunTarget.android => Icons.phone_android,
  };
}

/// Builds the shell command that runs a workspace project.
///
/// SECURITY: every project path goes through [shellQuote]. Folder names are
/// attacker-reachable — the agent creates folders with write_file, and this
/// file (not commandsForKind) is what the dashboard Run/Clean/Launch buttons
/// call, with no CommandGuard in between. The command is run
/// inside the project's own console panel so its log streams live and can be
/// stopped — `flutter run -d <device>` for Flutter apps (Linux/Web/Android),
/// `dart run` for plain Dart.
class ProjectRunner {
  ProjectRunner._();

  /// A command from the project's manifest, ready for the console: run in
  /// the project folder, `exec`'d when it is a single command (so «Ferma»
  /// stops the process itself, not just its shell). Null when the manifest
  /// has none — or when CommandGuard refuses it: a manifest is a file in
  /// the project, and nothing else stands between it and «Avvia».
  static String? manifestCommand(String projectPath, String? command) {
    if (command == null || command.trim().isEmpty) return null;
    if (CommandGuard().assess(command).isDangerous) return null;
    final single = !RegExp(r'&&|\|\||[;|&]').hasMatch(command);
    // Più comandi vanno raggruppati: «cd X && a || b; c» esegue b e c nella
    // cartella sbagliata quando cd fallisce.
    return withProjectTools(
      projectPath,
      'cd ${shellQuote(projectPath)} && '
      '${single ? 'exec $command' : '{ $command; }'}',
    );
  }

  /// [command] with the project's own Python first in PATH, when it has an
  /// environment (`.venv`): without it «Avvia» started the system's Python,
  /// which has none of the project's packages. On Windows there is no
  /// `python3`: there it is `python`.
  static String withProjectTools(
    String projectPath,
    String command, {
    HostOs? os,
  }) {
    final host = os ?? hostOsFrom(Platform.operatingSystem);
    var out = command;
    if (host == HostOs.windows) {
      out = out.replaceAll(
        RegExp(r'(?<![\w./\\-])python3(?![\w.-])'),
        'python',
      );
    }
    final python = projectPython(projectPath, host);
    if (python == null) return out;
    final bin = python.substring(0, python.lastIndexOf(RegExp(r'[/\\]')));
    final first =
        'export PATH=${shellQuote(shellPath(bin, host))}:"\$PATH" && ';
    return out.startsWith(first) ? out : '$first$out';
  }

  /// A command of the console: the project's tools, and Flutter when it can
  /// be found, in PATH.
  static String forConsole(String projectPath, String command) =>
      _withFlutterPath(withProjectTools(projectPath, command));

  /// [path] as Bash wants it inside PATH: Git Bash splits PATH on «:», and
  /// `C:\flutter\bin` became two folders that do not exist.
  static String shellPath(String path, HostOs os) {
    if (os != HostOs.windows) return path;
    final slashes = path.replaceAll('\\', '/');
    final drive = RegExp(r'^([A-Za-z]):/').firstMatch(slashes);
    return drive == null
        ? slashes
        : '/${drive.group(1)!.toLowerCase()}/${slashes.substring(3)}';
  }

  /// The detected stack of [projectPath], read at most every few seconds:
  /// the project screen asks for several commands on every rebuild, and
  /// each detection lists the folder and parses its manifests.
  static DetectedStack? stackOf(String projectPath) {
    final now = DateTime.now();
    final hit = _stackCache[projectPath];
    if (hit != null && now.difference(hit.$1) < const Duration(seconds: 3)) {
      return hit.$2;
    }
    final stack = detectStack(projectPath);
    _stackCache[projectPath] = (now, stack);
    return stack;
  }

  static final _stackCache = <String, (DateTime, DetectedStack?)>{};

  /// A stack is known and owns this project's commands: what it lacks (no
  /// test script, no run for a plain Maven library) stays lacking — falling
  /// back to the language's guess ran «npm test» where none is defined.
  /// Flutter keeps its own target-aware commands, and so does a project
  /// with a manifest.
  static bool _stackKnown(String projectPath) {
    final stack = stackOf(projectPath);
    return stack != null &&
        stack.kind != ProjectKind.flutter &&
        ProjectManifest.load(projectPath) == null;
  }

  /// A command from the detected stack, for a project without a manifest:
  /// its port filled, then guarded and `exec`'d like a manifest's. Flutter
  /// keeps its own target-aware commands below, so it is skipped here.
  static String? _stackCommand(
    String projectPath,
    String? Function(DetectedStack s) pick,
  ) {
    if (!_stackKnown(projectPath)) return null;
    final stack = stackOf(projectPath)!;
    final template = pick(stack);
    if (template == null) return null;
    final port = stack.needsPort ? stablePortFor(projectPath) : null;
    return manifestCommand(projectPath, fillPort(template, port));
  }

  /// Where a running server project is opened: the manifest's address, or
  /// for a project without one the detected stack's on its stable port.
  /// Null when the project is not a server.
  static String? serverUrlFor(String projectPath) {
    final m = ProjectManifest.load(projectPath);
    if (m != null) return isLoopbackUrl(m.open) ? m.open : null;
    final stack = stackOf(projectPath);
    if (stack == null || stack.shape != RunShape.server || !stack.needsPort) {
      return null;
    }
    return 'http://127.0.0.1:${stablePortFor(projectPath)}'
        '${stack.openPath ?? '/'}';
  }

  /// Why the manifest's [command] is not offered, or null when it is.
  static String? blockedReason(String? command) =>
      command == null ? null : CommandGuard().assess(command).reason;

  /// True when the pubspec declares a Flutter dependency or SDK constraint.
  static bool isFlutterProject(String pubspecContent) {
    return RegExp(r'^\s*flutter\s*:', multiLine: true).hasMatch(pubspecContent);
  }

  /// The package name declared in a pubspec, or null.
  static String? packageName(String pubspecContent) {
    final m = RegExp(
      r'^name:\s*(\S+)',
      multiLine: true,
    ).firstMatch(pubspecContent);
    return m?.group(1);
  }

  /// The shell command to run [projectPath] on [target].
  ///
  /// Dart/Flutter keep the historical behavior (target-aware `flutter run`).
  /// Every other recognized toolchain gets its own run command from
  /// [commandsForKind] — the project console streams it the same way.
  static String commandFor(
    String projectPath, {
    RunTarget target = RunTarget.linux,
    String? device,
  }) {
    final fromManifest = manifestCommand(
      projectPath,
      ProjectManifest.load(projectPath)?.run,
    );
    if (fromManifest != null) return fromManifest;
    if (_stackKnown(projectPath)) {
      return _stackCommand(projectPath, (s) => s.run) ??
          'echo "Questo progetto non ha un comando per avviarsi"';
    }
    final pubspec = File('$projectPath/pubspec.yaml');
    final content = pubspec.existsSync() ? pubspec.readAsStringSync() : '';

    // `exec` replaces the shell with the runner process, so stopping the
    // console (which kills the shell) actually kills flutter/dart too.
    if (isFlutterProject(content)) {
      return _withFlutterPath(
        'cd ${shellQuote(projectPath)} && '
        // A chosen device serial comes from adb output: quoted like any
        // other outside string. The built-in ids are constants.
        'exec flutter run -d '
        '${device == null ? target.deviceId : shellQuote(device)}',
      );
    }
    if (pubspec.existsSync()) {
      return _withFlutterPath('cd ${shellQuote(projectPath)} && exec dart run');
    }
    final kind = detectProjectKind(projectPath);
    final run = commandsForKind(kind, projectPath).run;
    return run ?? 'echo "No run command for ${kind.label} project"';
  }

  /// Whether «Avvia» has something real to start. Dart/Flutter always do;
  /// other kinds only when their toolchain has a run command — otherwise the
  /// button ran an `echo "No run command…"` that looked like a broken app.
  static bool canRun(String projectPath) {
    final m = ProjectManifest.load(projectPath);
    if (manifestCommand(projectPath, m?.run) != null) return true;
    if (_stackKnown(projectPath)) {
      return _stackCommand(projectPath, (s) => s.run) != null;
    }
    if (File('$projectPath/pubspec.yaml').existsSync()) return true;
    final kind = detectProjectKind(projectPath);
    return commandsForKind(kind, projectPath).run != null;
  }

  /// Build command for the project's toolchain, or null when none applies.
  static String? buildCommandFor(String projectPath) {
    final m = ProjectManifest.load(projectPath);
    if (m != null && m.build != null) {
      return manifestCommand(projectPath, m.build);
    }
    if (_stackKnown(projectPath)) {
      return _stackCommand(projectPath, (s) => s.build);
    }
    final kind = detectProjectKind(projectPath);
    final cmd = commandsForKind(kind, projectPath).build;
    return _isDartish(kind) && cmd != null ? _withFlutterPath(cmd) : cmd;
  }

  /// Test command for the project's toolchain, or null when none applies.
  static String? testCommandFor(String projectPath) {
    final m = ProjectManifest.load(projectPath);
    if (m != null && m.test != null) {
      return manifestCommand(projectPath, m.test);
    }
    if (_stackKnown(projectPath)) {
      return _stackCommand(projectPath, (s) => s.test);
    }
    final kind = detectProjectKind(projectPath);
    final cmd = commandsForKind(kind, projectPath).test;
    return _isDartish(kind) && cmd != null ? _withFlutterPath(cmd) : cmd;
  }

  /// Whether «Pulisci la build» has a real command: the manifest's, or
  /// `flutter clean` for a Flutter project.
  static bool canClean(String projectPath, ProjectKind kind) =>
      manifestCommand(projectPath, ProjectManifest.load(projectPath)?.clean) !=
          null ||
      _stackCommand(projectPath, (s) => s.clean) != null ||
      kind == ProjectKind.flutter;

  static bool _isDartish(ProjectKind kind) =>
      kind == ProjectKind.flutter || kind == ProjectKind.dart;

  /// Command that clears a project's build artifacts (`flutter clean`). Useful
  /// when a moved or stale build has a mismatched CMake cache.
  static String cleanCommand(String projectPath) {
    final fromManifest = manifestCommand(
      projectPath,
      ProjectManifest.load(projectPath)?.clean,
    );
    if (fromManifest != null) return fromManifest;
    final fromStack = _stackCommand(projectPath, (s) => s.clean);
    if (fromStack != null) return fromStack;
    return _withFlutterPath(
      'cd ${shellQuote(projectPath)} && exec flutter clean',
    );
  }

  /// Prepends the flutter bin to PATH when we can locate it, so `flutter`/
  /// `dart` resolve even when the app was launched from a GUI session whose
  /// PATH doesn't include the SDK (the cause of "command not found" / 127).
  static String _withFlutterPath(String command) {
    final dir = flutterBinDir();
    if (dir == null) return command;
    final path = shellPath(dir, hostOsFrom(Platform.operatingSystem));
    return 'export PATH="$path:\$PATH" && $command';
  }

  /// Best-effort location of the Flutter SDK's bin directory, or null.
  static String? flutterBinDir() {
    final home = userHomeDir() ?? '';
    final candidates = [
      '$home/flutter/bin',
      '$home/development/flutter/bin',
      '$home/snap/flutter/common/flutter/bin',
      '$home/fvm/default/bin',
      '/opt/flutter/bin',
      '/usr/local/flutter/bin',
    ];
    for (final c in candidates) {
      if (File('$c/flutter').existsSync()) return c;
    }
    return null;
  }

  /// Path to an already-built artifact for [target], or null when the project
  /// hasn't been built for it yet.
  ///   Linux  → the bundle executable
  ///   Web    → build/web (a served directory)
  ///   Android→ the flutter-apk output
  static String? builtArtifact(String projectPath, RunTarget target) {
    switch (target) {
      case RunTarget.linux:
        return _linuxExecutable(projectPath);
      case RunTarget.web:
        final index = File('$projectPath/build/web/index.html');
        return index.existsSync() ? '$projectPath/build/web' : null;
      case RunTarget.android:
        for (final apk in ['app-release.apk', 'app-debug.apk']) {
          final f = File('$projectPath/build/app/outputs/flutter-apk/$apk');
          if (f.existsSync()) return f.path;
        }
        return null;
    }
  }

  /// True when a fast (no-rebuild) launch is possible for [target].
  static bool canFastLaunch(String projectPath, RunTarget target) =>
      builtArtifact(projectPath, target) != null;

  /// Command that launches the already-built artifact for [target] without
  /// recompiling, or null when nothing is built. Runs in the project console.
  static String? fastLaunchCommand(
    String projectPath,
    RunTarget target, {
    String? device,
  }) {
    final artifact = builtArtifact(projectPath, target);
    if (artifact == null) return null;

    switch (target) {
      case RunTarget.linux:
        final dir = File(artifact).parent.path;
        final name = artifact.split('/').where((s) => s.isNotEmpty).last;
        return 'cd ${shellQuote(dir)} && exec ${shellQuote("./$name")}';
      case RunTarget.web:
        // Serve the built output and open the browser at it.
        const port = 8091;
        final (opener, _) = systemOpenCommand(
          hostOsFrom(Platform.operatingSystem),
          '',
        );
        return 'cd ${shellQuote(artifact)} && '
            '(sleep 1 && $opener "http://localhost:$port" >/dev/null 2>&1 &) && '
            'exec python3 -m http.server $port';
      case RunTarget.android:
        // Install the APK on the chosen device, then open it: installing
        // alone left the user hunting for the icon in the app drawer.
        final on = device == null ? '' : '-s ${shellQuote(device)} ';
        final install = 'adb ${on}install -r ${shellQuote(artifact)}';
        final id = androidApplicationId(projectPath);
        if (id == null) return install;
        return '$install && adb ${on}shell monkey -p ${shellQuote(id)} '
            '-c android.intent.category.LAUNCHER 1';
    }
  }

  /// Executable in the Linux release/debug bundle, or null.
  static String? _linuxExecutable(String projectPath) {
    for (final mode in ['release', 'debug']) {
      final bundle = Directory('$projectPath/build/linux/x64/$mode/bundle');
      if (!bundle.existsSync()) continue;
      try {
        for (final entity in bundle.listSync()) {
          if (entity is! File || entity.path.endsWith('.so')) continue;
          if (entity.statSync().modeString().contains('x')) return entity.path;
        }
      } catch (_) {
        // ignore unreadable bundle dirs
      }
    }
    return null;
  }
}
