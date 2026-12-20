@Tags(['real-process'])
library;

import 'dart:async';

import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Il caso del log del 2026-12-08: una console chiusa (dispose) mentre un
/// processo figlio, sopravvissuto all'uccisione di bash, scrive ancora.
/// Ogni sua riga finiva in un controller chiuso e lanciava «Bad state:
/// Cannot add new events after calling close» (1197 volte di fila).
void main() {
  test('dopo dispose le righe di un figlio ancora vivo non lanciano', () async {
    final errors = <Object>[];
    final seen = Completer<void>();
    // Un errore nella zona protetta non attraversa il suo confine: la fine
    // si segnala da qui, così un fallimento si legge invece di appendersi.
    final finished = Completer<void>();

    unawaited(
      runZonedGuarded(
        () async {
          final shell = ShellService();
          shell.outputStream.listen((_) {
            if (!seen.isCompleted) seen.complete();
          });
          // Il ciclo gira in un sottoprocesso: uccidere bash non lo ferma, e
          // lui tiene aperte le pipe e continua a scrivere.
          final run = shell.executeCommand(
            '(for i in \$(seq 1 60); do echo riga \$i; echo err \$i >&2; '
            'sleep 0.01; done) & wait',
          );
          await seen.future.timeout(const Duration(seconds: 5));

          shell.dispose();

          // executeCommand si chiude senza aspettare il tetto del drain.
          final started = DateTime.now();
          expect(await run, isNotNull);
          expect(
            DateTime.now().difference(started),
            lessThan(const Duration(milliseconds: 1500)),
          );
          // Il figlio scrive ancora per qualche centinaio di millisecondi.
          await Future<void>.delayed(const Duration(milliseconds: 900));
          finished.complete();
        },
        (error, _) {
          errors.add(error);
          // Il primo errore basta: il resto è la stessa riga ripetuta.
          if (!finished.isCompleted) finished.complete();
        },
      ),
    );
    await finished.future;
    // Lascia arrivare le righe che il figlio stava ancora scrivendo.
    await Future<void>.delayed(const Duration(milliseconds: 300));

    expect(errors, isEmpty);
  });

  test('dispose due volte non lancia, e dopo non parte più nulla', () async {
    final shell = ShellService();
    shell.dispose();
    shell.dispose();

    expect(await shell.executeCommand('echo dopo'), isNull);
  });
}
