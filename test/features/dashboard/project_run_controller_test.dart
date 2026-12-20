import 'dart:async';

import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_run_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// Una shell finta che risponde con l'esito che il test vuole, senza
/// avviare processi.
class FakeShell extends ShellService {
  FakeShell({this.code = 0});

  /// Il codice restituito da executeCommand; null = mai partito.
  int? code;

  /// Se valorizzato, executeCommand non torna finché il test non lo completa.
  Completer<void>? hold;

  /// Se true, executeCommand lancia invece di tornare.
  bool throws = false;

  final commands = <String>[];
  int kills = 0;

  @override
  Future<int?> executeCommand(String command, {bool sudo = false}) async {
    commands.add(command);
    if (hold != null) await hold!.future;
    if (throws) throw StateError('bash non trovato');
    return code;
  }

  @override
  void killProcess() => kills++;

  @override
  void dispose() {}
}

void main() {
  test('uscita 0 è un successo misurato', () async {
    final shell = FakeShell(code: 0);
    final c = ProjectRunController(shell: shell);

    await c.start('flutter test');

    expect(c.state.running, isFalse);
    expect(c.state.outcome, RunOutcome.succeeded);
    expect(c.state.exitCode, 0);
    expect(c.state.failed, isFalse);
    expect(shell.commands, ['flutter test']);
    c.dispose();
  });

  test('uscita non-zero è un fallimento, col codice del sistema', () async {
    final shell = FakeShell(code: 65);
    final c = ProjectRunController(shell: shell);

    await c.start('flutter build linux');

    expect(c.state.outcome, RunOutcome.failed);
    expect(c.state.exitCode, 65);
    expect(c.state.failed, isTrue);
    c.dispose();
  });

  test('un processo mai avviato non passa per riuscito', () async {
    final shell = FakeShell(code: null);
    final c = ProjectRunController(shell: shell);

    await c.start('cargo build');

    expect(c.state.outcome, RunOutcome.unstartable);
    expect(c.state.exitCode, isNull);
    expect(c.state.failed, isTrue);
    c.dispose();
  });

  test('un\'eccezione della shell è «non avviato», non un successo', () async {
    final shell = FakeShell()..throws = true;
    final c = ProjectRunController(shell: shell);

    await c.start('make');

    expect(c.state.outcome, RunOutcome.unstartable);
    expect(c.state.failed, isTrue);
    c.dispose();
  });

  test('fermare una run non la fa diventare fallita', () async {
    // Un processo ucciso esce con 143: senza distinguere lo stop, la
    // schermata avrebbe annunciato un errore che nessuno ha commesso.
    final shell = FakeShell(code: 143)..hold = Completer<void>();
    final c = ProjectRunController(shell: shell);

    final running = c.start('flutter run -d linux');
    await Future<void>.delayed(Duration.zero);
    expect(c.state.outcome, RunOutcome.running);

    c.stop();
    expect(c.state.outcome, RunOutcome.stopped);

    shell.hold!.complete();
    await running;

    expect(shell.kills, 1);
    expect(c.state.outcome, RunOutcome.stopped);
    expect(c.state.failed, isFalse);
    c.dispose();
  });

  test('una nuova esecuzione azzera il verdetto precedente', () async {
    final shell = FakeShell(code: 1);
    final c = ProjectRunController(shell: shell);
    await c.start('flutter test');
    expect(c.state.failed, isTrue);

    shell.code = 0;
    await c.start('flutter test');

    expect(c.state.outcome, RunOutcome.succeeded);
    expect(c.state.failed, isFalse);
    c.dispose();
  });
}
