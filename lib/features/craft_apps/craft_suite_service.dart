import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/services/process_runner.dart';
import 'craft_suite.dart';

/// Starts a process that outlives the caller. Injectable so tests never open
/// a real window.
typedef StartDetached =
    Future<void> Function(String executable, List<String> args);

/// Outcome of opening a craft app, for the card's SnackBar and the agent.
class CraftLaunchResult {
  const CraftLaunchResult.ok(this.message) : ok = true;
  const CraftLaunchResult.failed(this.message) : ok = false;

  final bool ok;

  /// Italian, shown to the user or returned to the model as is.
  final String message;
}

/// `flatpak list` failed: the message carries what flatpak said.
class CraftSuiteException implements Exception {
  const CraftSuiteException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Lists and opens the ArtCraft suite, installed as user Flatpaks.
///
/// Same posture as `Ds4ControlService`: a fixed absolute executable (the
/// Flatpak exports `bin/` is not on PATH), argv lists and never a shell
/// string, and a refusal with a reason instead of an exception for the UI.
class CraftSuiteService {
  CraftSuiteService({
    ProcessRunner? runner,
    StartDetached? startDetached,
    this.flatpakPath = '/usr/bin/flatpak',
    bool? isLinux,
    bool Function(String path)? pathExists,
    bool Function(String path)? isRegularFile,
    String Function(String path)? resolvePath,
  }) : _runner = runner ?? const SystemProcessRunner(),
       _startDetached = startDetached ?? _startDetachedProcess,
       _isLinux = isLinux ?? Platform.isLinux,
       _pathExists = pathExists ?? ((path) => File(path).existsSync()),
       _isRegularFile = isRegularFile ?? _isRegularFileOnDisk,
       _resolvePath = resolvePath ?? _resolvePathOnDisk;

  final String flatpakPath;

  /// The apps whose Flatpak ids [installed] recognizes. The suite
  /// controller sets it to the catalogue merged with the Launcher's before
  /// each read, so a Flatpak of an app only the Launcher knows is seen too.
  List<CraftApp> knownApps = craftCatalogue;

  final ProcessRunner _runner;
  final StartDetached _startDetached;
  final bool _isLinux;
  final bool Function(String path) _pathExists;
  final bool Function(String path) _isRegularFile;
  final String Function(String path) _resolvePath;

  static const _listArgs = [
    'list',
    '--app',
    '--columns=application,version,installation',
  ];

  static const _listTimeout = Duration(seconds: 20);

  /// Only the spawn is awaited, never the exit: the app must outlive
  /// BrainiacPlus and never block a tool call (a detached process has no
  /// exitCode anyway). Awaiting the spawn turns a missing executable into a
  /// ProcessException that [launch] reports.
  static Future<void> _startDetachedProcess(
    String executable,
    List<String> args,
  ) async {
    await Process.start(executable, args, mode: ProcessStartMode.detached);
  }

  static bool _isRegularFileOnDisk(String path) =>
      FileSystemEntity.typeSync(path, followLinks: true) ==
      FileSystemEntityType.file;

  /// The canonical path, as the OS sees it: every link followed and every `..`
  /// applied after the link it follows. Throws [FileSystemException] when the
  /// path does not exist or a link is broken or loops.
  static String _resolvePathOnDisk(String path) =>
      File(path).resolveSymbolicLinksSync();

  /// Why the suite cannot be listed or opened here, phrased for the user;
  /// null when it can. Only «not Linux» blocks everything: without Flatpak
  /// the Launcher's AppImages still open ([flatpakMissingReason]).
  String? get unavailableReason =>
      _isLinux ? null : 'Le app creative funzionano solo su Linux.';

  /// Why the Flatpak apps cannot be listed or opened; null when flatpak is
  /// there.
  String? get flatpakMissingReason {
    if (!_isLinux || _pathExists(flatpakPath)) return null;
    return 'Flatpak non trovato in $flatpakPath: si aprono solo le app che '
        'il Launcher ha installato come AppImage.';
  }

  /// The suite apps installed on this machine, keyed by [CraftApp.id].
  ///
  /// One `flatpak list` call. Empty when the service is unavailable; throws
  /// [CraftSuiteException] when flatpak fails or does not answer.
  Future<Map<String, CraftInstall>> installed() async {
    if (unavailableReason != null || flatpakMissingReason != null) {
      return const <String, CraftInstall>{};
    }
    final ProcessRunResult r;
    try {
      r = await _runner.run(flatpakPath, _listArgs, timeout: _listTimeout);
    } on TimeoutException {
      throw CraftSuiteException(
        'flatpak non ha risposto entro ${_listTimeout.inSeconds} secondi.',
      );
    } on Exception catch (e) {
      throw CraftSuiteException('flatpak list non ha risposto: $e');
    }
    if (!r.ok) {
      final said = r.combined;
      throw CraftSuiteException(
        'flatpak list è uscito con codice ${r.exitCode}'
        '${said.isEmpty ? '' : ': $said'}',
      );
    }
    return parseFlatpakList(r.stdout, catalogue: knownApps);
  }

  /// Opens [app] by running [executable] detached: an AppImage the Launcher
  /// installed, or the Launcher itself. With [file] and/or [files] the
  /// program gets the resolved paths as its arguments (no sandbox to forward
  /// to).
  Future<CraftLaunchResult> launchExecutable(
    CraftApp app,
    String executable, {
    String? file,
    List<String> files = const [],
  }) async {
    final all = [?file, ...files];
    if (!_isLinux) {
      return const CraftLaunchResult.failed(
        'Le app creative funzionano solo su Linux.',
      );
    }
    if (all.isNotEmpty && app.kind == CraftAppKind.launcher) {
      return CraftLaunchResult.failed(
        '${app.name} non apre file: serve a installare e aggiornare la suite.',
      );
    }
    if (!p.isAbsolute(executable) || _regularFileTarget(executable) == null) {
      return CraftLaunchResult.failed(
        'Non trovo ${app.name} in $executable: riaprilo dall\'ArtCraft '
        'Launcher, o reinstallalo da lì.',
      );
    }
    final targets = _targetsOf(all);
    if (targets is CraftLaunchResult) return targets;
    try {
      await _startDetached(executable, targets as List<String>);
    } on Exception catch (e) {
      return CraftLaunchResult.failed('Avvio non riuscito: $e');
    }
    return CraftLaunchResult.ok(_openedMessage(app, all));
  }

  /// The resolved targets of [files], in order, or the refusal for the first
  /// one that is not a regular file.
  Object _targetsOf(List<String> files) {
    final targets = <String>[];
    for (final file in files) {
      final target = _regularFileTarget(file);
      if (target == null) {
        return CraftLaunchResult.failed(
          'Non trovo il file ${p.normalize(p.absolute(file))} '
          '(o non è un file normale).',
        );
      }
      targets.add(target);
    }
    return targets;
  }

  /// «Aperta X», «… con a.png», «… con 3 file»: the files the caller named,
  /// not the links' targets.
  static String _openedMessage(CraftApp app, List<String> files) =>
      switch (files.length) {
        0 => 'Aperta ${app.name}',
        1 => 'Aperta ${app.name} con ${p.basename(files.single)}',
        final n => 'Aperta ${app.name} con $n file',
      };

  /// The absolute, link-free path of [file] when it is a regular file; null
  /// when it is missing, a directory, or a broken or looping link.
  ///
  /// The path is resolved before it is normalized: `link/../x` is decided by
  /// the OS after following `link`, which normalizing the text cannot know.
  String? _regularFileTarget(String file) {
    try {
      final resolved = p.normalize(_resolvePath(p.absolute(file)));
      return _isRegularFile(resolved) ? resolved : null;
    } on FileSystemException {
      return null;
    }
  }

  /// Opens [app] detached, optionally with [file] and/or [files] (all of
  /// them in one window: the app gets every path as an argument).
  ///
  /// With a file it goes through `--file-forwarding … @@ <file> @@`, like the
  /// app's own `.desktop` entry: the document portal grants the sandbox that
  /// one file, so the app can read and save it on the host. [installed] is
  /// the map the caller already holds; when null it is read here.
  ///
  /// The file is handed over with its links resolved: the portal exports the
  /// target's inode under the target's name, so a link's own name would reach
  /// the app as a path that does not exist, and a save through it would land
  /// in a stray file next to the link instead of on the target.
  Future<CraftLaunchResult> launch(
    CraftApp app, {
    String? file,
    List<String> files = const [],
    Map<String, CraftInstall>? installed,
  }) async {
    final reason = unavailableReason ?? flatpakMissingReason;
    if (reason != null) return CraftLaunchResult.failed(reason);
    final all = [?file, ...files];
    if (all.isNotEmpty && app.kind == CraftAppKind.launcher) {
      return CraftLaunchResult.failed(
        '${app.name} non apre file: serve a installare e aggiornare la suite.',
      );
    }
    final checked = _targetsOf(all);
    if (checked is CraftLaunchResult) return checked;
    final targets = checked as List<String>;
    final Map<String, CraftInstall> apps;
    try {
      apps = installed ?? await this.installed();
    } on CraftSuiteException catch (e) {
      return CraftLaunchResult.failed(
        'Non so se ${app.name} è installata: ${e.message}',
      );
    }
    if (!apps.containsKey(app.id)) {
      return CraftLaunchResult.failed(
        '${app.name} non è installata. ${app.installHint}',
      );
    }
    // Several files go between one pair of `@@`: the portal grants each.
    final args = targets.isEmpty
        ? ['run', app.flatpakId]
        : ['run', '--file-forwarding', app.flatpakId, '@@', ...targets, '@@'];
    try {
      await _startDetached(flatpakPath, args);
    } on Exception catch (e) {
      return CraftLaunchResult.failed('Avvio non riuscito: $e');
    }
    return CraftLaunchResult.ok(_openedMessage(app, all));
  }
}
