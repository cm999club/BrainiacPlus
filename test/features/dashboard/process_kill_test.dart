import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/dashboard/controllers/process_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// Una shell che risponde come il kernel, senza toccare processi veri.
class _ScriptedShell implements ShellService {
  final ProcessRunResult reply;
  String? lastCommand;

  _ScriptedShell(this.reply);

  @override
  Future<ProcessRunResult> executeSync(String command) async {
    lastCommand = command;
    return reply;
  }

  @override
  Future<String> readOutput(String command) async => reply.combined;

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('un kill negato dal kernel NON è un successo', () async {
    // Il difetto vero: il giudizio era `!output.contains('error')`, e
    // «kill: (1234) - Operation not permitted» quella parola non la
    // contiene. La schermata annunciava in verde un processo ancora vivo.
    final shell = _ScriptedShell(
      const ProcessRunResult(
        exitCode: 1,
        stdout: '',
        stderr: 'kill: (1234) - Operation not permitted',
      ),
    );
    final controller = ProcessController(shell: shell);

    expect(await controller.killProcess('1234'), isFalse);
    // E il motivo è quello del sistema, non una parafrasi.
    expect(controller.lastKillFailure, contains('Operation not permitted'));
    expect(shell.lastCommand, 'kill -- 1234');
  });

  test('un kill riuscito lo è anche con rumore su stderr', () async {
    final shell = _ScriptedShell(
      const ProcessRunResult(exitCode: 0, stdout: '', stderr: 'warning: bla'),
    );
    final controller = ProcessController(shell: shell);

    expect(await controller.killProcess('999'), isTrue);
    expect(controller.lastKillFailure, isNull);
  });

  test('un fallimento muto dice almeno il codice', () async {
    final shell = _ScriptedShell(
      const ProcessRunResult(exitCode: 137, stdout: '', stderr: ''),
    );
    final controller = ProcessController(shell: shell);

    expect(await controller.killProcess('7'), isFalse);
    expect(controller.lastKillFailure, contains('137'));
  });

  test('a kill arriva solo un PID vero: mai un gruppo, tutti i processi o '
      'un pezzo di shell', () async {
    final shell = _ScriptedShell(
      const ProcessRunResult(exitCode: 0, stdout: '', stderr: ''),
    );
    final controller = ProcessController(shell: shell);

    for (final pid in ['0', '-1', '', ' 12', '12; rm x', r'$(id)', '012']) {
      expect(await controller.killProcess(pid), isFalse, reason: pid);
      expect(controller.lastKillFailure, contains('PID non valido'));
    }
    expect(shell.lastCommand, isNull, reason: 'la shell non è mai partita');
  });
}
