import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/heretic/heretic_install.dart';
import '../../../core/heretic/heretic_job.dart';
import '../../../core/heretic/heretic_journal.dart';
import '../../../core/heretic/heretic_progress.dart';
import '../../../core/heretic/io/heretic_process.dart';
import '../../../core/services/bookkeeping_io.dart' show appHomeDir;

/// What the controller is doing.
enum HereticActivity { installing, searching, saving }

/// How the last action ended, as data: the card says it in its language.
enum HereticOutcomeKind {
  installed,
  installFailed,
  noPython,
  searchDone,
  searchStopped,
  searchFailed,
  saved,
  saveFailed,

  /// The export restored a trial other than the one chosen: the model was
  /// not kept as the chosen one.
  saveMismatch,
}

class HereticOutcome {
  const HereticOutcome(this.kind, {this.detail});

  final HereticOutcomeKind kind;

  /// The error line, the step that failed, or the folder saved to.
  final String? detail;

  bool get ok =>
      kind == HereticOutcomeKind.installed ||
      kind == HereticOutcomeKind.searchDone ||
      kind == HereticOutcomeKind.saved;
}

class HereticState {
  const HereticState({
    this.installedVersion,
    this.installChecked = false,
    this.activity,
    this.since,
    this.installStep,
    this.progress = const HereticProgress(),
    this.model,
    this.study,
    this.savedTo,
    this.last,
    this.tail = const [],
    this.orphanPid,
  });

  /// A Heretic still working on [model] that this launch of the app did not
  /// start (it outlived the app that did): nothing else starts until it
  /// ends, and «Ferma» stops it.
  final int? orphanPid;

  /// The Heretic found in its environment («2.1.0»); null when none.
  final String? installedVersion;

  /// Whether the environment was looked at yet.
  final bool installChecked;
  final HereticActivity? activity;
  final DateTime? since;

  /// The installation step running (1-based) while installing.
  final int? installStep;
  final HereticProgress progress;

  /// The model of the job on the card.
  final HereticModelRef? model;

  /// Its checkpoint; null when it has none.
  final HereticStudy? study;

  /// Where its model was saved, when it was.
  final String? savedTo;
  final HereticOutcome? last;

  /// The last lines of output, for the card's log.
  final List<String> tail;

  bool get installed => installedVersion != null;
  bool get busy => activity != null;

  HereticState copyWith({
    String? installedVersion,
    bool clearInstalled = false,
    bool? installChecked,
    HereticActivity? activity,
    bool clearActivity = false,
    DateTime? since,
    int? installStep,
    HereticProgress? progress,
    HereticModelRef? model,
    HereticStudy? study,
    bool clearStudy = false,
    String? savedTo,
    bool clearSaved = false,
    HereticOutcome? last,
    bool clearLast = false,
    List<String>? tail,
    int? orphanPid,
    bool clearOrphan = false,
  }) => HereticState(
    installedVersion: clearInstalled
        ? null
        : (installedVersion ?? this.installedVersion),
    installChecked: installChecked ?? this.installChecked,
    activity: clearActivity ? null : (activity ?? this.activity),
    since: clearActivity ? null : (since ?? this.since),
    installStep: clearActivity ? null : (installStep ?? this.installStep),
    progress: progress ?? this.progress,
    model: model ?? this.model,
    study: clearStudy ? null : (study ?? this.study),
    savedTo: clearSaved ? null : (savedTo ?? this.savedTo),
    last: clearLast ? null : (last ?? this.last),
    tail: tail ?? this.tail,
    orphanPid: clearOrphan ? null : (orphanPid ?? this.orphanPid),
  );
}

/// The one path for installing Heretic, running a search and saving a
/// trial (spec 2026-12-05-heretic-design). One action at a time; Heretic
/// runs as its own program, never inside the app, with nobody to answer
/// its questions: every answer is in the configuration it reads.
///
/// A search takes hours and the GPU: the card starts it only when nothing
/// the app runs holds the GPU. Stopping it is Ctrl+C (SIGINT): Heretic ends
/// the trial and keeps its checkpoint, and «Riprendi» goes on from there.
class HereticController extends StateNotifier<HereticState> {
  HereticController({
    required HereticLauncher launcher,
    required HereticPaths paths,
    Map<String, String> baseEnvironment = const {},
    Duration stopGrace = const Duration(minutes: 2),
  }) : _launcher = launcher,
       _paths = paths,
       _env = baseEnvironment,
       _stopGrace = stopGrace,
       super(const HereticState());

  final HereticLauncher _launcher;
  final HereticPaths _paths;
  final Map<String, String> _env;
  final Duration _stopGrace;
  HereticRun? _run;
  bool _stopping = false;
  Timer? _killTimer;

  static const _tailLines = 400;

  HereticPaths get paths => _paths;

  /// Looks again at the environment and, with [model], at that job's
  /// checkpoint. Nothing while an action runs: it keeps its own state.
  Future<void> refresh({HereticModelRef? model}) async {
    if (state.busy) return;
    final version = await _installedVersion();
    final m = model ?? state.model;
    HereticStudy? study;
    String? saved;
    int? orphan;
    if (m != null) {
      orphan = await _liveHeretic(m);
      study = await _readStudy(m);
      if (await _launcher.exists('${_paths.modelDir(m)}/config.json')) {
        saved = _paths.modelDir(m);
      }
    }
    if (!mounted || state.busy) return;
    final changedModel = m?.id != state.model?.id;
    state = state.copyWith(
      installedVersion: version,
      clearInstalled: version == null,
      installChecked: true,
      model: m,
      study: study,
      clearStudy: study == null,
      savedTo: saved,
      clearSaved: saved == null,
      clearLast: changedModel,
      progress: changedModel ? const HereticProgress() : null,
      orphanPid: orphan,
      clearOrphan: orphan == null,
    );
  }

  /// The pid of [heretic.pid] when that process is alive and is this
  /// environment's Heretic; null otherwise.
  Future<int?> _liveHeretic(HereticModelRef model) async {
    final text = await _launcher.read(_paths.pidFile(model));
    final pid = int.tryParse(text?.trim() ?? '');
    if (pid == null || pid <= 0) return null;
    final cmd = await _launcher.commandLine(pid);
    return cmd != null && cmd.contains(_paths.binary) ? pid : null;
  }

  /// Stops the Heretic of [HereticState.orphanPid] (SIGINT).
  Future<void> stopOrphan() async {
    final model = state.model;
    final pid = state.orphanPid;
    if (model == null || pid == null) return;
    // Only that process, and only if it is still Heretic.
    if (await _liveHeretic(model) == pid) _launcher.interrupt(pid);
  }

  /// The version of the `heretic_llm-<v>.dist-info` in the environment.
  Future<String?> _installedVersion() async {
    if (!await _launcher.exists(_paths.binary)) return null;
    final lib = '${_paths.venv}/lib';
    for (final py in await _launcher.list(lib)) {
      if (!py.startsWith('python')) continue;
      for (final name in await _launcher.list('$lib/$py/site-packages')) {
        final m = RegExp(r'^heretic_llm-(.+)\.dist-info$').firstMatch(name);
        if (m != null) return m.group(1);
      }
    }
    return null;
  }

  Future<HereticStudy?> _readStudy(HereticModelRef model) async {
    final text = await _launcher.read(_paths.journalFile(model));
    return text == null ? null : HereticStudy.parse(text);
  }

  /// Installs Heretic: the environment, PyTorch from [torchIndex], then
  /// [kHereticPackage]. Every step's output goes to `install.log`.
  Future<HereticOutcome> install({required String? torchIndex}) async {
    if (state.busy) {
      return const HereticOutcome(HereticOutcomeKind.installFailed);
    }
    String? python;
    for (final c in systemPythonCandidates) {
      if (await _launcher.exists(c)) {
        python = c;
        break;
      }
    }
    if (python == null) {
      return _end(const HereticOutcome(HereticOutcomeKind.noPython));
    }
    final steps = hereticInstallSteps(
      _paths,
      systemPython: python,
      torchIndex: torchIndex,
    );
    final log = '${_paths.root}/install.log';
    state = state.copyWith(
      activity: HereticActivity.installing,
      since: DateTime.now(),
      installStep: 1,
      tail: const [],
      clearLast: true,
    );
    for (var i = 0; i < steps.length; i++) {
      final step = steps[i];
      state = state.copyWith(installStep: i + 1);
      await _launcher.append(log, '\n\$ $step\n');
      final code = await _runLogged(step.executable, step.args, log: log);
      if (code != 0) {
        return _end(
          HereticOutcome(
            HereticOutcomeKind.installFailed,
            detail: hereticErrorOf(state.tail) ?? step.toString(),
          ),
        );
      }
    }
    final version = await _installedVersion();
    state = state.copyWith(
      installedVersion: version,
      clearInstalled: version == null,
      installChecked: true,
    );
    return _end(
      version == null
          ? const HereticOutcome(HereticOutcomeKind.installFailed)
          : const HereticOutcome(HereticOutcomeKind.installed),
    );
  }

  /// Runs a search on [request.model]: [resume] goes on with the trials of
  /// an interrupted one, otherwise it starts again from nothing (and the
  /// old checkpoint goes).
  Future<HereticOutcome> search(
    HereticRequest request, {
    required bool resume,
  }) async {
    if (state.busy || !state.installed || state.orphanPid != null) {
      return const HereticOutcome(HereticOutcomeKind.searchFailed);
    }
    final model = request.model;
    await _launcher.write(
      _paths.configFile(model),
      hereticSearchConfig(request, _paths, resume: resume),
    );
    state = state.copyWith(
      activity: HereticActivity.searching,
      since: DateTime.now(),
      model: model,
      progress: const HereticProgress(),
      tail: const [],
      clearLast: true,
    );
    final code = await _runLogged(
      _paths.binary,
      const [],
      log: _paths.logFile(model),
      cwd: _paths.jobDir(model),
      config: _paths.configFile(model),
      pidFile: _paths.pidFile(model),
    );
    final study = await _readStudy(model);
    state = state.copyWith(study: study, clearStudy: study == null);
    if (study != null && study.finished && study.completed.isNotEmpty) {
      return _end(const HereticOutcome(HereticOutcomeKind.searchDone));
    }
    if (_stopping) {
      return _end(const HereticOutcome(HereticOutcomeKind.searchStopped));
    }
    return _end(
      HereticOutcome(
        HereticOutcomeKind.searchFailed,
        detail: hereticErrorOf(state.tail) ?? 'exit $code',
      ),
    );
  }

  /// Saves the trial at [position] of the finished search's Pareto front
  /// as a merged model in [HereticPaths.modelDir].
  Future<HereticOutcome> save(int position) async {
    final model = state.model;
    final study = model == null ? null : await _readStudy(model);
    final front = study?.paretoFront ?? const <HereticTrial>[];
    final settings = study?.settingsJson;
    if (state.busy ||
        state.orphanPid != null ||
        model == null ||
        study == null ||
        !study.finished ||
        settings == null ||
        position < 0 ||
        position >= front.length) {
      return const HereticOutcome(HereticOutcomeKind.saveFailed);
    }
    final chosen = front[position];
    final op = hereticSettingsOp(settings, trialIndex: position);
    if (op == null) {
      return _end(const HereticOutcome(HereticOutcomeKind.saveFailed));
    }
    final journal = _paths.journalFile(model);
    await _launcher.append(journal, '$op\n');
    await _launcher.write(
      _paths.configFile(model),
      hereticExportConfig(model, _paths),
    );
    state = state.copyWith(
      activity: HereticActivity.saving,
      since: DateTime.now(),
      progress: const HereticProgress(),
      tail: const [],
      clearLast: true,
    );
    final code = await _runLogged(
      _paths.binary,
      const [],
      log: _paths.logFile(model),
      cwd: _paths.jobDir(model),
      config: _paths.configFile(model),
      pidFile: _paths.pidFile(model),
    );
    // Back to no choice, so a later «continue» does not save by itself.
    final after = await _readStudy(model);
    final clear = hereticSettingsOp(
      after?.settingsJson ?? settings,
      trialIndex: null,
    );
    if (clear != null) await _launcher.append(journal, '$clear\n');
    final progress = state.progress;
    if (code == 0 && progress.stage == HereticStage.saved) {
      if (progress.restoredTrial != chosen.index) {
        return _end(
          HereticOutcome(
            HereticOutcomeKind.saveMismatch,
            detail: '${progress.restoredTrial}',
          ),
        );
      }
      final dir = progress.savedTo ?? _paths.modelDir(model);
      state = state.copyWith(savedTo: dir);
      return _end(HereticOutcome(HereticOutcomeKind.saved, detail: dir));
    }
    return _end(
      HereticOutcome(
        HereticOutcomeKind.saveFailed,
        detail: hereticErrorOf(state.tail) ?? 'exit $code',
      ),
    );
  }

  /// Stops what runs: Ctrl+C, then the hard stop after [stopGrace] (a
  /// trial of a big model can take minutes to end).
  void stop() {
    final run = _run;
    if (run == null || _stopping) return;
    _stopping = true;
    run.interrupt();
    _killTimer = Timer(_stopGrace, run.kill);
  }

  Future<int> _runLogged(
    String exe,
    List<String> args, {
    required String log,
    String? cwd,
    String? config,
    String? pidFile,
  }) async {
    final env = <String, String>{
      ..._env,
      'NO_COLOR': '1',
      'TERM': 'dumb',
      'PYTHONUNBUFFERED': '1',
      'COLUMNS': '160',
      'HERETIC_CONFIG_FILE': ?config,
    };
    final HereticRun run;
    try {
      run = await _launcher.start(
        exe,
        args,
        workingDirectory: cwd,
        environment: env,
      );
    } on Exception catch (e) {
      _addLines(['$e']);
      return -1;
    }
    _run = run;
    if (pidFile != null) await _launcher.write(pidFile, '${run.pid}\n');
    final buffer = StringBuffer();
    Timer? flush;
    Future<void> write() async {
      flush = null;
      if (buffer.isEmpty) return;
      final text = buffer.toString();
      buffer.clear();
      await _launcher.append(log, text);
    }

    final done = Completer<void>();
    run.lines.listen((line) {
      buffer.writeln(line);
      flush ??= Timer(const Duration(seconds: 1), write);
      _addLines([line]);
    }, onDone: done.complete);
    final code = await run.exitCode;
    await done.future.timeout(const Duration(seconds: 5), onTimeout: () {});
    flush?.cancel();
    await write();
    _killTimer?.cancel();
    _run = null;
    if (pidFile != null) await _launcher.write(pidFile, '');
    return code;
  }

  void _addLines(List<String> lines) {
    if (!mounted) return;
    var progress = state.progress;
    for (final l in lines) {
      progress = progress.read(l);
    }
    final tail = [...state.tail, ...lines];
    state = state.copyWith(
      progress: progress,
      tail: tail.length > _tailLines
          ? tail.sublist(tail.length - _tailLines)
          : tail,
    );
  }

  HereticOutcome _end(HereticOutcome outcome) {
    _stopping = false;
    if (mounted) {
      state = state.copyWith(clearActivity: true, last: outcome);
    }
    return outcome;
  }

  @override
  void dispose() {
    _run?.interrupt();
    _killTimer?.cancel();
    super.dispose();
  }
}

/// The launcher; a fake in tests.
final hereticLauncherProvider = Provider<HereticLauncher>(
  (ref) => const SystemHereticLauncher(),
);

/// The app's one Heretic controller. Not autoDispose: a search goes on for
/// hours after the Motore page closes.
final hereticControllerProvider =
    StateNotifierProvider<HereticController, HereticState>((ref) {
      final home = appHomeDir() ?? '/';
      return HereticController(
        launcher: ref.watch(hereticLauncherProvider),
        paths: HereticPaths(home),
      );
    });
