import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/shell_service.dart';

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

  const ProjectRunState({
    this.output = '',
    this.running = false,
    this.exitCode,
    this.outcome = RunOutcome.none,
  });

  ProjectRunState copyWith({
    String? output,
    bool? running,
    int? exitCode,
    RunOutcome? outcome,
  }) => ProjectRunState(
    output: output ?? this.output,
    running: running ?? this.running,
    exitCode: exitCode ?? this.exitCode,
    outcome: outcome ?? this.outcome,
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

  ProjectRunController({ShellService? shell})
    : _shell = shell ?? ShellService(),
      super(const ProjectRunState()) {
    _sub = _shell.outputStream.listen((data) {
      state = state.copyWith(output: state.output + data);
    });
  }

  /// Starts [command], replacing any previous output. Returns when the process
  /// exits (or is stopped).
  Future<void> start(String command) async {
    state = const ProjectRunState(
      output: '',
      running: true,
      outcome: RunOutcome.running,
    );
    int? code;
    var startFailed = false;
    try {
      code = await _shell.executeCommand(command);
      startFailed = code == null;
    } catch (_) {
      startFailed = true;
    } finally {
      if (mounted && state.outcome == RunOutcome.running) {
        // Se nel frattempo è arrivato stop(), il verdetto è già scritto:
        // una run interrotta non diventa «fallita» perché bash, ucciso,
        // restituisce 143.
        state = ProjectRunState(
          output: state.output,
          running: false,
          exitCode: startFailed ? null : code,
          outcome: startFailed
              ? RunOutcome.unstartable
              : code == 0
              ? RunOutcome.succeeded
              : RunOutcome.failed,
        );
      }
    }
  }

  void stop() {
    _shell.killProcess();
    if (mounted) {
      state = ProjectRunState(
        output: state.output,
        running: false,
        outcome: RunOutcome.stopped,
      );
    }
  }

  void clear() {
    state = const ProjectRunState();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _shell.dispose();
    super.dispose();
  }
}

/// One console per project path; auto-disposed when the screen closes (which
/// also kills any process still running).
final projectRunProvider = StateNotifierProvider.autoDispose
    .family<ProjectRunController, ProjectRunState, String>((ref, path) {
      final controller = ProjectRunController();
      ref.onDispose(controller.stop);
      return controller;
    });
