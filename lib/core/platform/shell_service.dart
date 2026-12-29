import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../services/process_runner.dart';
import '../services/project_kind.dart' show shellQuote;
import '../services/tool_env.dart';
import 'host_shell.dart';
import 'process_tree.dart';

/// Shell execution service
class ShellService {
  /// The environment commands run with: the app's own, plus the per-user
  /// toolchain folders (nvm's node, ~/go/bin, flutter, bun…) that a GUI
  /// session's PATH lacks. Without them «Avvia», the scaffolder and the
  /// agent's `run`/`verify` failed with «command not found» whenever the app
  /// was started from the menu instead of a terminal.
  ///
  /// Read at every command: a tool installed while the app is open may be
  /// in a folder that was not there before.
  Map<String, String> get environment => _environment ?? toolEnv();
  final Map<String, String>? _environment;

  /// The Bash the commands go to; on Windows the one of Git for Windows,
  /// or none ([HostShell.missingReason] is then what every command says).
  final HostShell shell;

  ShellService({Map<String, String>? environment, HostShell? shell})
    : _environment = environment,
      shell = shell ?? _hostShell;

  static final HostShell _hostShell = hostShell();

  /// UTF-8 on every system: it is what node, flutter, python and git write,
  /// also on Windows, where the system's own decoder read «➜» as three
  /// signs. A byte that is not text becomes «�» instead of ending the log.
  static const _decoder = Utf8Decoder(allowMalformed: true);

  Process? _currentProcess;

  /// Where Git Bash writes its own number for each command (Windows only):
  /// [killProcess] needs it to find what the command started.
  final Map<Process, File> _shellPids = {};

  /// The processes [killProcess] stopped: their exit code is ours, not an
  /// error to write in the log.
  final Set<Process> _killed = {};
  final StreamController<String> _outputController =
      StreamController<String>.broadcast();
  final List<String> _history = [];

  /// Gli ascolti di stdout e stderr delle esecuzioni ancora aperte. Un
  /// processo ucciso può lasciare vivi i figli (`a && b`, `npm run`, un
  /// server in background), che tengono la pipe e continuano a scrivere:
  /// senza disdire questi ascolti in [dispose], ogni loro riga finiva in un
  /// controller già chiuso («Cannot add new events after calling close»,
  /// visto 1197 volte di fila nel log dopo la chiusura di una console).
  /// Per ognuno, il segnale «flusso finito» che executeCommand aspetta.
  final Map<StreamSubscription<String>, Completer<void>> _pipes = {};
  bool _disposed = false;

  Stream<String> get outputStream => _outputController.stream;
  List<String> get history => List.unmodifiable(_history);

  /// Esegue [command] trasmettendo l'output, e restituisce l'ESITO reale:
  /// il codice di uscita del processo, oppure null se non è mai partito.
  ///
  /// Prima tornava void, e l'unica traccia dell'esito era una riga di testo
  /// scritta nell'output *solo in caso di errore*. Chi doveva giudicare
  /// finiva a dedurre «nessuna riga, quindi è andata bene» — vero per un
  /// comando riuscito, ma anche per uno che non è nemmeno partito.
  Future<int?> executeCommand(String command, {bool sudo = false}) async {
    if (_disposed || command.trim().isEmpty) return null;

    // Add to history
    _history.add(command);
    if (_history.length > 100) {
      _history.removeAt(0);
    }

    final actualCommand = sudo ? 'sudo -S $command' : command;

    final bash = shell.executable;
    if (bash == null) {
      _emit('${shell.missingReason}\n');
      return null;
    }

    Process? started;
    final pidFile = Platform.isWindows ? _newPidFile() : null;
    try {
      final process = started = await Process.start(
        bash,
        [
          '-c',
          if (pidFile == null)
            actualCommand
          else
            'echo \$\$ > ${shellQuote(pidFile.path.replaceAll(r'\', '/'))}; '
                '$actualCommand',
        ],
        mode: ProcessStartMode.normal,
        environment: environment,
      );
      _currentProcess = process;
      if (pidFile != null) _shellPids[process] = pidFile;

      // Le ultime righe possono arrivare dopo l'uscita del processo: senza
      // aspettare che i due flussi si chiudano, la console perde la coda
      // dell'errore proprio quando serve.
      //
      // La chiusura si segna qui dentro, in onDone, e non con asFuture()
      // dopo aver atteso l'uscita: asFuture aggancia l'evento «done» nel
      // momento in cui viene chiamato, e se quel done è già passato non si
      // completa mai. Verificato: resta appeso.
      final outDone = Completer<void>();
      final errDone = Completer<void>();

      void drained(StreamSubscription<String> sub, Completer<void> done) {
        _pipes.remove(sub);
        if (!done.isCompleted) done.complete();
      }

      late final StreamSubscription<String> outSub;
      outSub = process.stdout
          .transform(_decoder)
          .listen(
            _emit,
            onError: (error) => _emit('Error: $error\n'),
            onDone: () => drained(outSub, outDone),
          );
      late final StreamSubscription<String> errSub;
      errSub = process.stderr
          .transform(_decoder)
          .listen(
            _emit,
            onError: (_) => drained(errSub, errDone),
            onDone: () => drained(errSub, errDone),
          );
      _pipes[outSub] = outDone;
      _pipes[errSub] = errDone;

      // Wait for completion
      final exitCode = await process.exitCode;

      // Il tetto c'è perché un nipote che tiene aperta la pipe non deve
      // poter bloccare la schermata.
      const drainCap = Duration(seconds: 2);
      await outDone.future.timeout(drainCap, onTimeout: () {});
      await errDone.future.timeout(drainCap, onTimeout: () {});
      // Scaduto il tetto, un processo in background può ancora scrivere:
      // la console continua a mostrarlo finché il servizio vive, e
      // [dispose] disdice ciò che resta in [_pipes].

      if (exitCode != 0 && !_killed.contains(process)) {
        _emit('\nProcess exited with code: $exitCode\n');
      }
      return exitCode;
    } catch (e) {
      _emit('Failed to execute command: $e\n');
      return null;
    } finally {
      // Another command may have started in the meantime: it stays.
      if (identical(_currentProcess, started)) _currentProcess = null;
      _killed.remove(started);
      _shellPids.remove(started);
      try {
        if (pidFile?.existsSync() ?? false) pidFile!.deleteSync();
      } on FileSystemException {
        // A line in the temporary folder, which the system empties.
      }
    }
  }

  /// Esegue un comando e restituisce l'ESITO, non solo il testo.
  ///
  /// Prima tornava una stringa: chi doveva decidere se l'operazione era
  /// riuscita finiva a cercare la parola «error» dentro l'output. Un `kill`
  /// negato dal kernel («Operation not permitted») quella parola non la
  /// contiene, e veniva annunciato come riuscito. Il codice di uscita è
  /// l'unica cosa che il sistema garantisce.
  Future<ProcessRunResult> executeSync(String command) async {
    final bash = shell.executable;
    if (bash == null) {
      return ProcessRunResult(
        exitCode: 127,
        stdout: '',
        stderr: shell.missingReason ?? '',
      );
    }
    try {
      final result = await Process.run(bash, [
        '-c',
        command,
      ], environment: environment);
      return ProcessRunResult(
        exitCode: result.exitCode,
        stdout: result.stdout.toString(),
        stderr: result.stderr.toString(),
      );
    } catch (e) {
      // Nemmeno partito: exit code convenzionale «comando non eseguibile».
      return ProcessRunResult(exitCode: 127, stdout: '', stderr: '$e');
    }
  }

  /// Solo il testo, per chi deve leggere l'output (ps, df, du) e non
  /// giudicare un esito.
  Future<String> readOutput(String command) async =>
      (await executeSync(command)).combined;

  /// Una sola porta verso la console: dopo [dispose] ciò che arriva ancora
  /// (la coda di un processo ucciso, l'esito di un comando in corso) si
  /// scarta invece di lanciare.
  void _emit(String data) {
    if (_outputController.isClosed) return;
    _outputController.add(data);
  }

  /// Write to process stdin (for interactive commands)
  void writeToProcess(String input) {
    if (_currentProcess != null) {
      _currentProcess!.stdin.write('$input\n');
    }
  }

  static int _pidFiles = 0;

  static File _newPidFile() => File(
    '${Directory.systemTemp.path}/brainiac-shell-$pid-${_pidFiles++}.pid',
  );

  /// Stops the current process and what it started.
  void killProcess() {
    final process = _currentProcess;
    if (process == null) return;
    _killed.add(process);
    _currentProcess = null;
    killProcessTree(
      process,
      bash: shell.executable,
      shellPid: _shellPids[process],
    );
    _emit('\n^C Process killed\n');
  }

  /// Check if process is running
  bool get isProcessRunning => _currentProcess != null;

  /// Dispose resources
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    killProcess();
    // Disdetti, i flussi non mandano più «done»: lo si segna qui, così
    // executeCommand in corso non resta ad aspettare il tetto del drain.
    for (final MapEntry(key: pipe, value: done) in _pipes.entries) {
      pipe.cancel();
      if (!done.isCompleted) done.complete();
    }
    _pipes.clear();
    _outputController.close();
  }
}
