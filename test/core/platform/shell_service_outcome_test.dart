@Tags(['real-process'])
library;

import 'dart:async';

import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Questi test avviano bash davvero: sono l'unico modo di dimostrare che
/// l'esito riportato è quello del sistema operativo e non una deduzione.
void main() {
  late ShellService shell;
  late List<String> output;
  late StreamSubscription<String> sub;

  setUp(() {
    shell = ShellService();
    output = [];
    sub = shell.outputStream.listen(output.add);
  });

  tearDown(() async {
    await sub.cancel();
    shell.dispose();
  });

  test('un comando riuscito restituisce 0', () async {
    final code = await shell.executeCommand('echo ciao');

    expect(code, 0);
    expect(output.join(), contains('ciao'));
  });

  test('un comando fallito restituisce il suo codice', () async {
    final code = await shell.executeCommand('exit 3');

    expect(code, 3);
  });

  test('un comando inesistente è 127, non un successo', () async {
    final code = await shell.executeCommand('comando-che-non-esiste-xyz');

    expect(code, 127);
  });

  test('l\'ultima riga di output non va persa', () async {
    // Il caso che il drain protegge: la coda arriva a ridosso dell'uscita.
    await shell.executeCommand('echo prima; echo ULTIMA-RIGA >&2');

    expect(output.join(), contains('ULTIMA-RIGA'));
  });

  test('un comando breve non paga il tetto del drain', () async {
    // Se i future del drain fossero agganciati dopo l'attesa dell'uscita,
    // ogni comando breve ci metterebbe i 2 secondi del timeout.
    final started = DateTime.now();
    await shell.executeCommand('echo veloce');
    final elapsed = DateTime.now().difference(started);

    expect(elapsed, lessThan(const Duration(milliseconds: 1500)));
  });

  test('stdout e stderr finiscono entrambi nella console', () async {
    await shell.executeCommand('echo su-stdout; echo su-stderr >&2');

    final all = output.join();
    expect(all, contains('su-stdout'));
    expect(all, contains('su-stderr'));
  });
}
