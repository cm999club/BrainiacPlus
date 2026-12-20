import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_runs_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/day_recap.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 8, 28, 20, 0);

AgentRunInfo run({
  required Duration ago,
  RunVerdict? verdict,
  StopCode? stopCode,
}) => AgentRunInfo(
  nodeId: 'n${ago.inMinutes}${verdict?.name}${stopCode?.name}',
  prompt: 'qualcosa',
  startedAt: _now.subtract(ago),
  verdict: verdict,
  stopCode: stopCode,
);

DayRecap recap(List<AgentRunInfo> runs) => summariseDay(runs, now: _now);

void main() {
  group('la finestra delle 24 ore', () {
    test('senza run non inventa niente da riferire', () {
      final r = recap([]);
      expect(r.isEmpty, isTrue);
      expect(r.headline, contains('Niente da riferire'));
    });

    test('quello che è successo ieri l\'altro non conta come oggi', () {
      final r = recap([
        run(ago: const Duration(hours: 2), verdict: RunVerdict.passed),
        run(ago: const Duration(hours: 30), verdict: RunVerdict.failed),
      ]);

      expect(r.total, 1);
      expect(r.failed, 0);
    });

    test('una run senza data non viene contata: non si può collocare', () {
      // Contarla comunque gonfierebbe «oggi» con run di un giorno qualsiasi.
      const undated = AgentRunInfo(nodeId: 'x', prompt: 'vecchia');
      expect(recap([undated]).total, 0);
    });

    test('una run nel futuro non entra nel passato', () {
      final r = recap([
        AgentRunInfo(
          nodeId: 'f',
          prompt: 'domani',
          startedAt: _now.add(const Duration(hours: 1)),
          verdict: RunVerdict.passed,
        ),
      ]);
      expect(r.total, 0);
    });
  });

  group('conteggi e giudizio', () {
    test('tutto a posto lo dice, senza elencare zeri', () {
      final r = recap([
        run(ago: const Duration(hours: 1), verdict: RunVerdict.passed),
        run(ago: const Duration(hours: 3), verdict: RunVerdict.passed),
      ]);

      expect(r.allClear, isTrue);
      expect(r.headline, contains('tutte a posto'));
      expect(r.headline, isNot(contains('0')));
    });

    test('«bloccata» non fa scattare l\'allarme come un fallimento', () {
      // Annullare una run è una decisione: non deve colorare la giornata.
      final r = recap([
        run(ago: const Duration(hours: 1), verdict: RunVerdict.blocked),
      ]);
      expect(r.allClear, isTrue);
      expect(r.blocked, 1);
    });

    test('fallimenti e riserve compaiono entrambi nella frase', () {
      final r = recap([
        run(ago: const Duration(hours: 1), verdict: RunVerdict.failed),
        run(
          ago: const Duration(hours: 2),
          verdict: RunVerdict.passedWithConditions,
        ),
      ]);

      expect(r.allClear, isFalse);
      expect(r.headline, contains('1 fallita'));
      expect(r.headline, contains('1 con riserva'));
    });

    test('il singolare e il plurale sono giusti', () {
      expect(
        recap([
          run(ago: const Duration(hours: 1), verdict: RunVerdict.passed),
        ]).headline,
        contains('una run'),
      );
      expect(
        recap([
          run(ago: const Duration(hours: 1), verdict: RunVerdict.failed),
          run(ago: const Duration(hours: 2), verdict: RunVerdict.failed),
        ]).headline,
        contains('2 fallite'),
      );
    });

    test('le run vecchie senza verdetto sono contate come non classificate, '
        'non date per riuscite', () {
      final r = recap([
        run(ago: const Duration(hours: 1)),
        run(ago: const Duration(hours: 2)),
      ]);

      expect(r.unclassified, 2);
      expect(r.passed, 0);
    });
  });

  group('il motivo dominante', () {
    test('nomina la causa più frequente, non solo il numero', () {
      // È la differenza fra «tre fallimenti» e «tre fallimenti, tutti perché
      // il modello era spento».
      final r = recap([
        run(
          ago: const Duration(hours: 1),
          verdict: RunVerdict.failed,
          stopCode: StopCode.backendUnavailable,
        ),
        run(
          ago: const Duration(hours: 2),
          verdict: RunVerdict.failed,
          stopCode: StopCode.backendUnavailable,
        ),
        run(
          ago: const Duration(hours: 3),
          verdict: RunVerdict.passedWithConditions,
          stopCode: StopCode.noOp,
        ),
      ]);

      expect(r.dominantReason?.code, StopCode.backendUnavailable);
      expect(r.dominantReason?.count, 2);
      expect(r.reasonLine, contains('modello non raggiungibile'));
      expect(r.reasonLine, contains('2 volte'));
    });

    test('«completata» non è un motivo: non compare mai come causa', () {
      final r = recap([
        run(
          ago: const Duration(hours: 1),
          verdict: RunVerdict.passed,
          stopCode: StopCode.done,
        ),
      ]);

      expect(r.dominantReason, isNull);
      expect(r.reasonLine, isEmpty);
    });

    test('una giornata pulita non ha nessuna riga di motivo', () {
      expect(
        recap([
          run(ago: const Duration(hours: 1), verdict: RunVerdict.passed),
        ]).reasonLine,
        isEmpty,
      );
    });
  });
}
