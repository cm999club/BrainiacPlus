import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:path/path.dart' as p;

import '../../../core/platform/shell_service.dart';
import '../console/console_log.dart';
import '../console/console_service.dart';

/// Com'è finita l'ultima esecuzione. Misurata, non dedotta dal testo.
enum RunOutcome {
  /// Non è ancora stato eseguito niente.
  none,

  /// In corso.
  running,

  /// Uscito con codice 0.
  succeeded,

  /// Uscito con un codice diverso da 0.
  failed,

  /// Fermato dalla persona con il pulsante: non è un guasto.
  stopped,

  /// Non è nemmeno partito (bash mancante, permessi, cartella sparita).
  unstartable,
}

/// Live state of a project's run console.
class ProjectRunState {
  final String output;
  final bool running;

  /// Il codice di uscita così come lo ha dato il sistema operativo, o null
  /// quando non c'è (in corso, mai eseguito, o processo mai avviato).
  final int? exitCode;

  final RunOutcome outcome;

  /// The output as lines, read once as it came. Null when nobody read it
  /// ([lines] does then).
  final List<ConsoleLine>? log;

  /// What the output says about the service: address, version, troubles.
  final ServiceFacts facts;

  /// The command, and when it began and ended.
  final String? command;
  final DateTime? startedAt;
  final DateTime? endedAt;

  const ProjectRunState({
    this.output = '',
    this.running = false,
    this.exitCode,
    this.outcome = RunOutcome.none,
    this.log,
    this.facts = const ServiceFacts(),
    this.command,
    this.startedAt,
    this.endedAt,
  });

  List<ConsoleLine> get lines => log ?? linesOf(output);

  ProjectRunState copyWith({
    String? output,
    bool? running,
    int? exitCode,
    RunOutcome? outcome,
    List<ConsoleLine>? log,
    ServiceFacts? facts,
    DateTime? endedAt,
  }) => ProjectRunState(
    output: output ?? this.output,
    running: running ?? this.running,
    exitCode: exitCode ?? this.exitCode,
    outcome: outcome ?? this.outcome,
    log: log ?? this.log,
    facts: facts ?? this.facts,
    command: command,
    startedAt: startedAt,
    endedAt: endedAt ?? this.endedAt,
  );

  /// True solo quando il comando è finito male davvero.
  ///
  /// Prima l'esito veniva ricavato cercando «Process exited with code: N»
  /// nell'output, e in mancanza della riga si concludeva che era andata
  /// bene. Ma quella riga la scriveva solo il ramo di errore: un comando
  /// che non era mai partito produceva «Failed to execute command: …» e
  /// veniva mostrato come riuscito.
  bool get failed =>
      outcome == RunOutcome.failed || outcome == RunOutcome.unstartable;

  /// Come dirlo a chi guarda la console. Null mentre è in corso o prima
  /// della prima esecuzione: non c'è niente di vero da affermare.
  String? get verdict => switch (outcome) {
    RunOutcome.none || RunOutcome.running => null,
    RunOutcome.succeeded => 'Finito senza errori.',
    RunOutcome.failed => 'Uscito con codice $exitCode.',
    RunOutcome.stopped => 'Fermato da te.',
    RunOutcome.unstartable => 'Non sono riuscito ad avviarlo.',
  };
}

/// Builds the prompt sent to the assistant by the console's "Resolve with AI"
/// button: the last run's output (capped to the tail so a huge log doesn't
/// blow the context), framed as a fix request. Pure + testable.
///
/// Prima chiedeva «read_file … then write_file the corrected version» su
/// una coda di log che aveva perso metà degli errori: il modello
/// pianificava riscritture intere di file mai visti per intero, e in 12
/// passi non scriveva nulla. Ora si parte da verify, che dà ogni errore con
/// file:riga, e si correggono le righe citate con edit_file.
///
/// [typeApi] (F7 spec §4.4 c) sono le note di `typeApiNotes` sul log:
/// l'API dei tipi che gli errori nominano, calcolata dal chiamante. Va in
/// coda, intera, fuori dal tetto del log; senza (null o vuota) il prompt è
/// quello di prima, byte per byte.
String buildConsoleResolvePrompt(
  String output, {
  int? exitCode,
  String? typeApi,
}) {
  const maxChars = 4000;
  final trimmed = output.trim();
  final cut = trimmed.length > maxChars;
  final tail = cut
      ? '…[earlier output truncated]\n${trimmed.substring(trimmed.length - maxChars)}'
      : trimmed;
  final code = exitCode != null && exitCode != 0
      ? ' (exit code $exitCode)'
      : '';
  final notes = typeApi?.trim() ?? '';
  return 'The last command run in this project failed$code. '
      '${cut ? 'The log below is only its tail' : 'The log below may not list every error'}: '
      'start with `verify` to get every error with file:line. Fix each with '
      '`edit_file` at the cited lines (read_file with start_line around them '
      'first); use write_file only for a file you rewrite completely. Then '
      'verify again and done. Explain the fix briefly.\n\n'
      'Console log:\n```\n$tail\n```'
      '${notes.isEmpty ? '' : '\n\n$notes'}';
}

/// Runs a project's launch command and streams its output into state, so the
/// project screen can show a live console. Owns a [ShellService]; stop() kills
/// the running process (e.g. a `flutter run` session).
class ProjectRunController extends StateNotifier<ProjectRunState> {
  final ShellService _shell;
  StreamSubscription<String>? _sub;

  /// The text kept for the assistant and for «Copia»: the end of it. Whole,
  /// a chatty server copied megabytes at every line.
  static const maxOutput = 200000;

  /// At most one publication per frame of this length: a build writes
  /// thousands of lines a second, and the screen shows a few.
  static const _frame = Duration(milliseconds: 60);

  ConsoleLogBuffer _log = ConsoleLogBuffer();
  final StringBuffer _pending = StringBuffer();
  Timer? _flush;
  DateTime? _published;

  /// Which start the state is about: the end of an older command, still
  /// closing, does not end the newer one.
  int _generation = 0;
  Future<void>? _ending;

  /// What it is called to who closes the app («demo-web»).
  final String? label;

  static final Set<ProjectRunController> _live = {};

  /// What is running now in any project, by name.
  static List<String> get runningLabels => [
    for (final r in _live)
      if (r.state.running) ?r.label,
  ];

  /// Before the app goes: a server left behind kept its port, and the next
  /// «Avvia» found it taken.
  static void stopAll() {
    for (final r in [..._live]) {
      if (r.state.running) r.stop();
    }
  }

  ProjectRunController({ShellService? shell, this.label})
    : _shell = shell ?? ShellService(),
      super(const ProjectRunState()) {
    _live.add(this);
    _sub = _shell.outputStream.listen(_receive);
  }

  void _receive(String data) {
    _pending.write(data);
    if (_flush != null) return;
    final since = _published == null
        ? _frame
        : DateTime.now().difference(_published!);
    if (since >= _frame || since.isNegative) {
      _publish();
    } else {
      _flush = Timer(_frame - since, _publish);
    }
  }

  void _publish() {
    _flush?.cancel();
    _flush = null;
    if (!mounted || _pending.isEmpty) return;
    final data = _pending.toString();
    _pending.clear();
    _published = DateTime.now();
    _log.append(data);
    var output = state.output + stripTerminalCodes(data);
    if (output.length > maxOutput) {
      // From the start of a line, and a good piece at a time.
      final from = output.indexOf('\n', output.length - maxOutput * 3 ~/ 4);
      output = output.substring(
        from < 0 ? output.length - maxOutput : from + 1,
      );
    }
    state = state.copyWith(
      output: output,
      log: _log.snapshot(),
      facts: _log.facts,
    );
  }

  /// Starts [command], replacing any previous output. Returns when the process
  /// exits (or is stopped).
  /// [echo] is written first, as a terminal shows what was typed.
  Future<void> start(String command, {String? echo}) {
    final run = _start(command, echo);
    _ending = run;
    return run;
  }

  Future<void> _start(String command, String? echo) async {
    final generation = ++_generation;
    _publish();
    _log = ConsoleLogBuffer();
    state = ProjectRunState(
      running: true,
      outcome: RunOutcome.running,
      command: command,
      startedAt: DateTime.now(),
    );
    if (echo != null) {
      _pending.write('\$ $echo\n');
      _publish();
    }
    int? code;
    var startFailed = false;
    try {
      code = await _shell.executeCommand(command);
      startFailed = code == null;
    } catch (_) {
      startFailed = true;
    } finally {
      if (mounted &&
          generation == _generation &&
          state.outcome == RunOutcome.running) {
        // Se nel frattempo è arrivato stop(), il verdetto è già scritto:
        // una run interrotta non diventa «fallita» perché bash, ucciso,
        // restituisce 143.
        _publish();
        _end(
          startFailed
              ? RunOutcome.unstartable
              : code == 0
              ? RunOutcome.succeeded
              : RunOutcome.failed,
          exitCode: startFailed ? null : code,
        );
      }
    }
  }

  void _end(RunOutcome outcome, {int? exitCode}) {
    state = ProjectRunState(
      output: state.output,
      running: false,
      exitCode: exitCode,
      outcome: outcome,
      log: state.log,
      facts: state.facts,
      command: state.command,
      startedAt: state.startedAt,
      endedAt: DateTime.now(),
    );
  }

  void stop() {
    final wasRunning = state.running;
    _shell.killProcess();
    if (!mounted) return;
    // Nothing running: the verdict of the last command stays its own.
    if (!wasRunning && state.outcome != RunOutcome.none) return;
    _publish();
    _end(RunOutcome.stopped);
  }

  /// Stops the command and starts [command] (the same one by default) once
  /// the old one has really gone, and with it its port.
  Future<void> restart([String? command]) async {
    final next = command ?? state.command;
    if (next == null) return;
    final ending = _ending;
    final generation = _generation;
    if (state.running) stop();
    if (ending != null) {
      await ending.timeout(const Duration(seconds: 8), onTimeout: () {});
    }
    // Someone else started something while this one was closing.
    if (!mounted || generation != _generation) return;
    await start(next);
  }

  /// Sends a key to the command («r» reloads a `flutter run`).
  void sendKey(String key) {
    if (state.running) _shell.writeToProcess(key);
  }

  /// Empties the log. A command that is running goes on, and stays known as
  /// running.
  void clear() {
    _pending.clear();
    if (!state.running) {
      _log = ConsoleLogBuffer();
      state = const ProjectRunState();
      return;
    }
    final facts = state.facts;
    _log = ConsoleLogBuffer()..facts = facts;
    state = state.copyWith(output: '', log: const [], facts: facts);
  }

  @override
  void dispose() {
    _live.remove(this);
    _flush?.cancel();
    _sub?.cancel();
    _shell.dispose();
    super.dispose();
  }
}

/// One console per project path; auto-disposed when the screen closes (which
/// also kills any process still running).
final projectRunProvider = StateNotifierProvider.autoDispose
    .family<ProjectRunController, ProjectRunState, String>((ref, path) {
      final controller = ProjectRunController(label: p.basename(path));
      ref.onDispose(controller.stop);
      return controller;
    });
