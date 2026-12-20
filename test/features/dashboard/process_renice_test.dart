import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/dashboard/controllers/process_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// Una shell che risponde come il sistema, senza toccare processi veri.
class _ScriptedShell implements ShellService {
  final ProcessRunResult reply;
  final commands = <String>[];

  _ScriptedShell(this.reply);

  @override
  Future<ProcessRunResult> executeSync(String command) async {
    commands.add(command);
    return reply;
  }

  @override
  Future<String> readOutput(String command) async => reply.combined;

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'abbassa la priorità: renice verso il basso di 10, su un PID vero',
    () async {
      final shell = _ScriptedShell(
        const ProcessRunResult(exitCode: 0, stdout: '', stderr: ''),
      );
      final controller = ProcessController(shell: shell);

      expect(await controller.reniceProcess('1234'), isTrue);
      expect(shell.commands, ['renice -n 10 -p 1234']);
      expect(controller.lastReniceFailure, isNull);
    },
  );

  test('un rifiuto del sistema (altro utente) non è un successo e dice il '
      'motivo com\'è', () async {
    final shell = _ScriptedShell(
      const ProcessRunResult(
        exitCode: 1,
        stdout: '',
        stderr:
            'renice: failed to set priority for 77 (process ID): '
            'Operation not permitted',
      ),
    );
    final controller = ProcessController(shell: shell);

    expect(await controller.reniceProcess('77'), isFalse);
    expect(controller.lastReniceFailure, contains('Operation not permitted'));
  });

  test('un fallimento muto dice almeno il codice', () async {
    final shell = _ScriptedShell(
      const ProcessRunResult(exitCode: 2, stdout: '', stderr: ''),
    );
    final controller = ProcessController(shell: shell);

    expect(await controller.reniceProcess('7'), isFalse);
    expect(controller.lastReniceFailure, contains('2'));
  });

  test('come kill: solo un PID vero arriva a renice, mai un gruppo o una '
      'shell', () async {
    final shell = _ScriptedShell(
      const ProcessRunResult(exitCode: 0, stdout: '', stderr: ''),
    );
    final controller = ProcessController(shell: shell);

    for (final pid in ['0', '-1', '', ' 12', '12; rm x', r'$(id)', '012']) {
      expect(await controller.reniceProcess(pid), isFalse, reason: pid);
      expect(controller.lastReniceFailure, contains('PID non valido'));
    }
    expect(shell.commands, isEmpty, reason: 'la shell non è mai partita');
  });
}
