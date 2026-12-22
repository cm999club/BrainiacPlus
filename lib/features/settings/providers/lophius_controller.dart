import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/lophius/io/lophius_process.dart';
import '../../../core/lophius/lophius.dart';
import '../../../core/platform/host_os.dart';
import '../../../core/services/bookkeeping_io.dart' show appHomeDir;
import 'generation_handover.dart';

/// What the controller is doing.
enum LophiusActivity {
  installing,

  /// In line for the card, or the text model is leaving it.
  waiting,

  /// The notebook server is starting.
  starting,

  /// The notebook is there to use.
  open,

  /// The server and its kernels are ending.
  closing,
}

/// How the last action ended, as data: the card says it in its language.
enum LophiusOutcomeKind {
  installed,
  installFailed,

  /// No Python from 3.10 to 3.14.
  noPython,

  /// This system's Python cannot make an environment (`python3-venv`).
  noVenv,
  openFailed,
  portBusy,

  /// The text model did not leave the card, or it is taken.
  cardRefused,

  /// The server ended while nobody asked it to.
  endedAlone,
}

class LophiusOutcome {
  const LophiusOutcome(this.kind, {this.detail});

  final LophiusOutcomeKind kind;
  final String? detail;

  bool get ok => kind == LophiusOutcomeKind.installed;
}

class LophiusState {
  const LophiusState({
    this.checked = false,
    this.installedVersion,
    this.activity,
    this.installStep = 1,
    this.model,
    this.page,
    this.last,
  });

  /// Whether the environment was looked at yet.
  final bool checked;
  final String? installedVersion;
  final LophiusActivity? activity;

  /// The installation step running (1-based).
  final int installStep;

  /// The model of the open notebook.
  final String? model;

  /// The notebook's address, token included: for the view and the browser,
  /// never shown. Only while [LophiusActivity.open].
  final Uri? page;
  final LophiusOutcome? last;

  bool get installed => installedVersion != null;
  bool get busy => activity != null;
  bool get isOpen => activity == LophiusActivity.open;
}

/// Runs its body with the card to itself, as [GenerationHandover.run]:
/// null when cancelled before it began.
typedef CardTurn =
    Future<void> Function(
      Future<void> Function() body, {
      required Future<void> cancelled,
    });

/// Installs Lophius, opens it on a model and closes it (spec
/// 2026-12-22-lophius-design). One at a time.
///
/// While it is open the card is Lophius's: the text model leaves it and
/// comes back when the person closes Lophius, through the same handover as
/// a generation. The server lives on the app's end of its stdin: whatever
/// way the app goes, it goes too.
class LophiusController extends StateNotifier<LophiusState> {
  LophiusController({
    required LophiusMachine machine,
    required LophiusPaths paths,
    required CardTurn card,
    Map<String, String> environment = const {},
    Duration poll = const Duration(milliseconds: 400),
    Duration startTimeout = const Duration(minutes: 2),
    Duration closeGrace = const Duration(seconds: 25),
    this.allowRoot = false,
  }) : _machine = machine,
       _paths = paths,
       _card = card,
       _env = environment,
       _poll = poll,
       _startTimeout = startTimeout,
       _closeGrace = closeGrace,
       super(const LophiusState());

  final LophiusMachine _machine;
  final LophiusPaths _paths;
  final CardTurn _card;
  final Map<String, String> _env;
  final Duration _poll;
  final Duration _startTimeout;
  final Duration _closeGrace;

  /// For the live check in a container, where everything runs as root.
  final bool allowRoot;

  LophiusRun? _run;
  Completer<void>? _cancel;
  Timer? _killTimer;

  LophiusPaths get paths => _paths;

  /// Looks at the environment.
  Future<void> refresh() async {
    if (state.busy) return;
    final version = await _installedVersion();
    if (!mounted || state.busy) return;
    state = LophiusState(
      checked: true,
      installedVersion: version,
      last: state.last,
    );
  }

  Future<String?> _installedVersion() async {
    if (!await _machine.exists(_paths.python)) return null;
    final v = await _machine.ask(_paths.python, lophiusInstalledProbe);
    return v == null || v.isEmpty ? null : v.split('\n').last.trim();
  }

  /// Installs everything; PyTorch comes from [torch].
  Future<void> install(LophiusTorch torch) async {
    if (state.busy) return;
    _set(activity: LophiusActivity.installing);
    String? python;
    for (final c in lophiusPythonCandidates(_paths.os, _env)) {
      if (!await _machine.exists(c)) continue;
      if (lophiusPythonFits(await _machine.ask(c, lophiusVersionProbe) ?? '')) {
        python = c;
        break;
      }
    }
    if (python == null) {
      return _set(last: const LophiusOutcome(LophiusOutcomeKind.noPython));
    }
    final steps = lophiusInstallSteps(
      _paths,
      systemPython: python,
      torchIndex: torch.index,
    );
    for (final (i, step) in steps.indexed) {
      if (!mounted) return;
      _set(activity: LophiusActivity.installing, installStep: i + 1);
      final tail = <String>[];
      final code = await _logged(
        step.executable,
        step.args,
        tail: tail,
        title: [step.executable, ...step.args].join(' '),
      );
      if (code != 0) {
        return _set(
          last: LophiusOutcome(
            // Debian and Ubuntu keep it in a package of its own.
            i == 0 && tail.any((l) => l.contains('ensurepip'))
                ? LophiusOutcomeKind.noVenv
                : LophiusOutcomeKind.installFailed,
            detail: lophiusErrorOf(tail) ?? 'exit $code',
          ),
        );
      }
    }
    await _machine.createFolder(_paths.notebooks);
    final version = await _installedVersion();
    _set(
      installedVersion: version,
      last: LophiusOutcome(
        version == null
            ? LophiusOutcomeKind.installFailed
            : LophiusOutcomeKind.installed,
      ),
    );
  }

  /// Opens [model]'s notebook, made with [text] when there is none, and
  /// answers its address once it can be used; null when it did not open
  /// ([LophiusState.last] says why, nothing when it was called off).
  /// [usesCard]: false on a machine where it runs on the processor.
  Future<Uri?> open(
    String model, {
    required LophiusNotebookText text,
    required bool usesCard,
  }) async {
    if (state.busy || !state.installed) return null;
    final ready = Completer<Uri?>();
    final cancel = _cancel = Completer<void>();
    _set(activity: LophiusActivity.waiting, model: model);
    unawaited(() async {
      LophiusOutcome? outcome;
      try {
        Future<void> body() async {
          outcome = await _serve(model, text, ready);
        }

        await (usesCard ? _card(body, cancelled: cancel.future) : body());
      } on HandoverRefused catch (e) {
        outcome = LophiusOutcome(
          LophiusOutcomeKind.cardRefused,
          detail: e.message,
        );
      } on Exception catch (e) {
        outcome = LophiusOutcome(LophiusOutcomeKind.openFailed, detail: '$e');
      }
      _cancel = null;
      _set(last: outcome);
      if (!ready.isCompleted) ready.complete(null);
    }());
    return ready.future;
  }

  /// The server's whole life; how it ended, null when the person closed it.
  Future<LophiusOutcome?> _serve(
    String model,
    LophiusNotebookText text,
    Completer<Uri?> ready,
  ) async {
    bool cancelled() => _cancel?.isCompleted ?? true;
    if (cancelled()) return null;
    _set(activity: LophiusActivity.starting, model: model);
    if (!await _machine.portFree(kLophiusPort)) {
      return const LophiusOutcome(
        LophiusOutcomeKind.portBusy,
        detail: '$kLophiusPort',
      );
    }
    await _writeFiles(model, text);
    final token = _newToken();
    final tail = <String>[];
    var ended = false;
    final exit = _logged(
      _paths.python,
      ['-I', _paths.serveScript],
      tail: tail,
      title: 'JupyterLab, $model',
      cwd: _paths.notebooks,
      environment: _paths.environment,
      input:
          '${jsonEncode({'port': kLophiusPort, 'root': _paths.notebooks, 'token': token, if (allowRoot) 'allow_root': true})}\n',
      secret: token,
    ).whenComplete(() => ended = true);

    final waited = Stopwatch()..start();
    while (!ended && !cancelled() && waited.elapsed < _startTimeout) {
      if (await _machine.serverAnswers(kLophiusPort)) break;
      await Future<void>.delayed(_poll);
    }
    if (!ended && !cancelled()) {
      if (waited.elapsed >= _startTimeout) {
        _end();
        await exit;
        return LophiusOutcome(
          LophiusOutcomeKind.openFailed,
          detail: lophiusErrorOf(tail),
        );
      }
      final page = lophiusPageUrl('${lophiusNotebookStem(model)}.ipynb', token);
      _set(activity: LophiusActivity.open, model: model, page: page);
      ready.complete(page);
    }
    final code = await exit;
    if (cancelled()) return null;
    return LophiusOutcome(
      ready.isCompleted
          ? LophiusOutcomeKind.endedAlone
          : LophiusOutcomeKind.openFailed,
      detail: lophiusErrorOf(tail) ?? 'exit $code',
    );
  }

  Future<void> _writeFiles(String model, LophiusNotebookText text) async {
    await _machine.write(_paths.serveScript, lophiusServeScript);
    await _machine.write(_paths.startupFile, lophiusStartupScript);
    if (!await _machine.exists(_paths.themeFile)) {
      await _machine.write(_paths.themeFile, lophiusThemeSettings);
    }
    if (!await _machine.exists(_paths.noticesFile)) {
      await _machine.write(_paths.noticesFile, lophiusNoticesSettings);
    }
    await _machine.createFolder(_paths.notebooks);
    final notebook = _paths.notebookFor(model);
    if (!await _machine.exists(notebook)) {
      await _machine.write(notebook, lophiusNotebook(model, text));
    }
  }

  /// Closes Lophius, or calls off an opening. The card goes back once the
  /// server is gone.
  void close() {
    final cancel = _cancel;
    if (cancel == null || cancel.isCompleted) return;
    cancel.complete();
    _set(activity: LophiusActivity.closing, model: state.model);
    _end();
  }

  void _end() {
    final run = _run;
    if (run == null) return;
    unawaited(run.closeInput());
    _killTimer ??= Timer(_closeGrace, run.kill);
  }

  Future<int> _logged(
    String executable,
    List<String> args, {
    required List<String> tail,
    required String title,
    String? cwd,
    Map<String, String>? environment,
    String? input,
    String? secret,
  }) async {
    await _machine.append(_paths.log, '\n\$ $title\n');
    final LophiusRun run;
    try {
      run = await _machine.start(
        executable,
        args,
        workingDirectory: cwd,
        environment: environment,
        input: input,
      );
    } on Exception catch (e) {
      tail.add('$e');
      return -1;
    }
    _run = run;
    // Called off while it was being started.
    if (input != null && (_cancel?.isCompleted ?? true)) _end();
    var written = Future<void>.value();
    final read = Completer<void>();
    run.lines.listen((raw) {
      final line = secret == null ? raw : raw.replaceAll(secret, '…');
      tail.add(line);
      if (tail.length > 200) tail.removeAt(0);
      written = written
          .then((_) => _machine.append(_paths.log, '$line\n'))
          .catchError((_) {});
    }, onDone: read.complete);
    final code = await run.exitCode;
    _killTimer?.cancel();
    _killTimer = null;
    _run = null;
    await read.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    await written;
    return code;
  }

  static String _newToken() {
    final r = Random.secure();
    return [
      for (var i = 0; i < 32; i++)
        r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  void _set({
    LophiusActivity? activity,
    int installStep = 1,
    String? installedVersion,
    String? model,
    Uri? page,
    LophiusOutcome? last,
  }) {
    if (!mounted) return;
    state = LophiusState(
      checked: true,
      // Known from the last look ([refresh]), unless this is a new one.
      installedVersion: installedVersion ?? state.installedVersion,
      activity: activity,
      installStep: installStep,
      model: model,
      page: page,
      last: last,
    );
  }

  @override
  void dispose() {
    final cancel = _cancel;
    if (cancel != null && !cancel.isCompleted) cancel.complete();
    _end();
    super.dispose();
  }
}

/// The machine; a fake in tests.
final lophiusMachineProvider = Provider<LophiusMachine>(
  (ref) => const SystemLophiusMachine(),
);

/// The app's one Lophius. Not autoDispose: it stays open when the Motore
/// page closes.
final lophiusControllerProvider =
    StateNotifierProvider<LophiusController, LophiusState>((ref) {
      final env = Platform.environment;
      final runtime = env['XDG_RUNTIME_DIR'];
      return LophiusController(
        machine: ref.watch(lophiusMachineProvider),
        paths: LophiusPaths(
          appHomeDir() ?? '/',
          os: ref.watch(hostOsProvider),
          runtimeHome: runtime != null && runtime.startsWith('/')
              ? runtime
              : null,
        ),
        environment: env,
        card: (body, {required cancelled}) => ref
            .read(generationHandoverProvider.notifier)
            .run<void>(body: body, cancelled: cancelled, workbench: true),
      );
    });
