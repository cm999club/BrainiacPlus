import 'dart:io';

import '../browser/dedicated_chrome.dart';
import '../services/ollama_install.dart';
import '../services/toolchain_probe.dart';
import 'dependencies.dart';
import 'docker_locator.dart';
import 'host_os_kind.dart';
import 'tool_download_installer.dart';
import 'tool_downloads.dart';

/// One program of the page, as it is on this computer now.
class DependencyState {
  const DependencyState(this.dependency, {this.path, this.ours, this.newer});

  final Dependency dependency;

  /// Where it was found; null when it is missing.
  final String? path;

  /// Its version when the app itself brought it (`kToolDownloads`).
  final String? ours;

  /// The version the app fixes now, when [ours] is an older one.
  final String? newer;

  bool get present => path != null;
}

/// Looks for the programs of `kDependencies` where the app itself does,
/// without starting any.
class DependencyProbe {
  DependencyProbe({
    required this.os,
    required this.probe,
    required this.downloads,
    Map<String, String>? environment,
    bool Function(String path)? exists,
  }) : _env = environment ?? Platform.environment,
       _exists =
           exists ??
           ((f) =>
               FileSystemEntity.typeSync(f) != FileSystemEntityType.notFound);

  final HostOs os;
  final ToolchainProbe probe;
  final ToolDownloadInstaller downloads;
  final Map<String, String> _env;
  final bool Function(String path) _exists;

  DependencyState look(Dependency d) {
    final path = _find(d);
    final ours = os == HostOs.linux && path != null
        ? downloads.versionHere(d.id)
        : null;
    final fixed = toolDownloadFor(d.id)?.version;
    return DependencyState(
      d,
      path: path,
      ours: ours,
      newer: ours != null && fixed != null && compareVersions(fixed, ours) > 0
          ? fixed
          : null,
    );
  }

  String? _find(Dependency d) {
    for (final name in d.programs) {
      final path = probe.which(name);
      if (path != null && !_isMacStub(name, path)) return path;
    }
    if (os == HostOs.macos && d.macApp != null) {
      final app = '/Applications/${d.macApp}';
      if (_exists(app)) return app;
    }
    // Where each one's own installer puts it, off PATH.
    final places = switch (d.id) {
      'docker' => dockerCandidates(os: os, env: _env),
      'ollama' => ollamaCandidates(os, _env),
      'chrome' => [
        for (final c in chromeCandidates(os.name, _env))
          if (c.contains(os == HostOs.windows ? r'\' : '/')) c,
      ],
      'lmstudio' when os == HostOs.windows => [
        for (final root in [
          '${_env['LOCALAPPDATA']}\\Programs',
          '${_env['ProgramFiles']}',
        ])
          '$root\\LM Studio\\LM Studio.exe',
      ],
      _ => const <String>[],
    };
    for (final c in places) {
      if (_exists(c)) return c;
    }
    return null;
  }

  /// A Mac has a `git`, a `g++`, a `python3` and a `java` in /usr/bin that
  /// only open a window offering the real ones.
  bool _isMacStub(String name, String path) {
    if (os != HostOs.macos || !path.startsWith('/usr/bin/')) return false;
    return switch (name) {
      'git' || 'g++' || 'clang' || 'python3' =>
        !_exists('/Library/Developer/CommandLineTools/usr/bin/$name') &&
            !_exists('/Applications/Xcode.app'),
      'java' =>
        !_exists('/Library/Java/JavaVirtualMachines') ||
            _emptyFolder('/Library/Java/JavaVirtualMachines'),
      _ => false,
    };
  }

  static bool _emptyFolder(String path) {
    try {
      return Directory(path).listSync().isEmpty;
    } on FileSystemException {
      return true;
    }
  }
}
