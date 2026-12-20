import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/features/activity/models/activity_entry.dart';
import 'package:brainiac_plus/features/terminal/controllers/terminal_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records executed commands instead of spawning real processes.
class FakeShellService extends ShellService {
  final executed = <String>[];

  /// L'esito che il finto processo restituisce.
  int? exitCode = 0;

  @override
  Future<int?> executeCommand(String command, {bool sudo = false}) async {
    executed.add(command);
    return exitCode;
  }
}

void main() {
  late FakeShellService shell;
  late TerminalController controller;

  setUp(() {
    shell = FakeShellService();
    controller = TerminalController(shellService: shell);
  });

  tearDown(() {
    controller.dispose();
  });

  test('safe commands are executed immediately', () async {
    await controller.executeCommand('ls -la');
    expect(shell.executed, ['ls -la']);
  });

  test(
    'dangerous commands are blocked with a warning on first attempt',
    () async {
      await controller.executeCommand('rm -rf /tmp/x');

      expect(shell.executed, isEmpty);
      expect(controller.state.last.output.join(), contains('⚠️'));
      expect(controller.state.last.isProcessRunning, isFalse);
    },
  );

  test(
    'repeating the same dangerous command confirms and executes it',
    () async {
      await controller.executeCommand('rm -rf /tmp/x');
      await controller.executeCommand('rm -rf /tmp/x');

      expect(shell.executed, ['rm -rf /tmp/x']);
    },
  );

  test(
    'a different command in between cancels the pending confirmation',
    () async {
      await controller.executeCommand('rm -rf /tmp/x');
      await controller.executeCommand('ls');
      await controller.executeCommand('rm -rf /tmp/x');

      // 'ls' ran, but the dangerous command was re-blocked, not executed.
      expect(shell.executed, ['ls']);
      expect(controller.state.last.output.join(), contains('⚠️'));
    },
  );

  test('executed commands are reported to the activity log', () async {
    final logged = <ActivityEntry>[];
    final c = TerminalController(shellService: shell, onActivity: logged.add);

    await c.executeCommand('ls -la');
    await c.executeCommand('rm -rf /tmp/x'); // blocked: must NOT be logged

    expect(logged, hasLength(1));
    expect(logged.single.type, ActivityType.terminal);
    expect(logged.single.description, 'ls -la');

    c.dispose();
  });

  test(
    'il registro dice se il comando è fallito, non solo che è partito',
    () async {
      final logged = <ActivityEntry>[];
      final c = TerminalController(shellService: shell, onActivity: logged.add);

      shell.exitCode = 2;
      await c.executeCommand('grep pippo /etc/passwd');

      // Prima il registro scriveva «Command executed» nell'istante in cui il
      // comando partiva: un fallimento risultava eseguito lo stesso.
      expect(logged.single.title, 'Command failed');
      expect(logged.single.description, contains('exit 2'));

      c.dispose();
    },
  );

  test('un comando che non parte non risulta eseguito', () async {
    final logged = <ActivityEntry>[];
    final c = TerminalController(shellService: shell, onActivity: logged.add);

    shell.exitCode = null;
    await c.executeCommand('qualcosa');

    expect(logged.single.title, 'Command did not start');
    expect(c.state.last.lastExitCode, isNull);

    c.dispose();
  });

  test(
    'la sessione ricorda il codice di uscita, e lo azzera al comando dopo',
    () async {
      shell.exitCode = 3;
      await controller.executeCommand('exit 3');
      expect(controller.state.last.lastExitCode, 3);
      expect(controller.state.last.isProcessRunning, isFalse);

      shell.exitCode = 0;
      await controller.executeCommand('true');
      expect(controller.state.last.lastExitCode, 0);
    },
  );
}
