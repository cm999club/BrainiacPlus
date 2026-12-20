import 'package:brainiac_plus/features/ai_assistant/knowledge/agent_run_info.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/workspace3d/office/curriculum.dart';
import 'package:flutter_test/flutter_test.dart';

const alfa = '/ws/alfa';
const ricerca = AgentRef(
  kind: AgentRefKind.project,
  projectPath: alfa,
  agentId: 'ricerca',
);
const generalista = AgentRef(kind: AgentRefKind.generalist, projectPath: alfa);

AgentRunInfo run(
  String id, {
  String? outcome = 'completed',
  String agent = 'project:ricerca',
  String project = alfa,
  int? durationMs,
  int? modelMs,
  DateTime? startedAt,
  int? subtasks,
  RunVerdict? verdict,
  StopCode? stopCode,
}) => AgentRunInfo(
  nodeId: id,
  prompt: 'compito $id',
  outcome: outcome,
  agent: agent,
  project: project,
  durationMs: durationMs,
  startedAt: startedAt,
  subtasks: subtasks,
  verdict: verdict,
  stopCode: stopCode,
  orientation: modelMs == null
      ? null
      : RunOrientation(modelTurns: 3, modelMs: modelMs),
);

/// Cinque run di «Ricerca» (3 completate, 1 fermata, 1 fallita senza
/// durata), il contenitore di una squadra, un altro agente e lo stesso id
/// in un altro progetto.
final fixture = [
  run(
    'a',
    durationMs: 1000,
    modelMs: 500,
    startedAt: DateTime(2026, 11, 10, 9),
  ),
  run(
    'b',
    durationMs: 3000,
    modelMs: 1500,
    startedAt: DateTime(2026, 11, 8, 9),
  ),
  run('c', durationMs: 9000, startedAt: DateTime(2026, 11, 3, 18)),
  run(
    'd',
    outcome: 'stopped',
    durationMs: 240000,
    startedAt: DateTime(2026, 11, 5),
  ),
  run('e', outcome: 'failed', startedAt: DateTime(2026, 11, 6)),
  run(
    'squadra',
    durationMs: 99000,
    subtasks: 2,
    startedAt: DateTime(2026, 10, 1),
  ),
  run('altro', agent: 'project:altro', startedAt: DateTime(2026, 9, 1)),
  run('beta', project: '/ws/beta', startedAt: DateTime(2026, 9, 2)),
];

void main() {
  group('runIsOf', () {
    test('il suo id e il suo progetto, mai un contenitore di squadra', () {
      expect(runIsOf(fixture[0], ricerca), isTrue);
      expect(runIsOf(fixture[5], ricerca), isFalse, reason: 'contenitore');
      expect(runIsOf(fixture[6], ricerca), isFalse, reason: 'altro agente');
      expect(runIsOf(fixture[7], ricerca), isFalse, reason: 'altro progetto');
      expect(runIsOf(run('g', agent: 'project'), generalista), isTrue);
      expect(runIsOf(fixture[0], generalista), isFalse);
    });
  });

  group('curriculumOf', () {
    test('conta solo le sue run, per esito, e le mediane su chi ha il '
        'dato', () {
      final c = curriculumOf(fixture, ricerca, cap: 200);
      expect(c.runs, 5);
      expect(c.byWord, {'completata': 3, 'fermata': 1, 'fallita': 1});
      expect(c.wallSamples, 4);
      // [1000, 3000, 9000, 240000]: le due di mezzo.
      expect(c.medianWallMs, 6000);
      expect(c.modelSamples, 2);
      expect(c.medianModelMs, 1000);
      expect(c.since, DateTime(2026, 11, 3, 18));
      expect(c.windowFull, isFalse);
    });

    test('mediana di [1000, 3000, 9000] = 3000', () {
      final c = curriculumOf(
        [
          run('x', durationMs: 9000),
          run('y', durationMs: 1000),
          run('z', durationMs: 3000),
        ],
        ricerca,
        cap: 200,
      );
      expect(c.medianWallMs, 3000);
      expect(c.wallSamples, 3);
      expect(c.medianModelMs, isNull);
      expect(c.modelSamples, 0);
      expect(c.since, isNull);
    });

    test('esiti sconosciuti o assenti contano come «senza esito»', () {
      final c = curriculumOf(
        [
          run('x', outcome: null),
          run('y', outcome: 'boh'),
          run('z', outcome: 'cancelled'),
          run('w', outcome: 'interrupted'),
        ],
        ricerca,
        cap: 200,
      );
      expect(c.byWord, {'annullata': 1, 'interrotta': 1, 'senza esito': 2});
    });

    test('al tetto delle run in memoria la finestra è piena', () {
      final all = [
        for (var i = 0; i < 200; i++)
          run('r$i', agent: i.isEven ? 'project:ricerca' : 'project:altro'),
      ];
      final c = curriculumOf(all, ricerca, cap: 200);
      expect(c.windowFull, isTrue);
      expect(c.runs, 100);
      expect(
        curriculumLines(c),
        contains(
          'Contate solo le run ancora in memoria: le ultime 200 di tutta '
          'l\'app.',
        ),
      );
      expect(
        curriculumOf(all.skip(1).toList(), ricerca, cap: 200).windowFull,
        isFalse,
      );
    });
  });

  group('conta con la parola delle righe (il verdetto prima)', () {
    test('«completed» col verdetto fallita o con riserva non è «completata»: '
        'la stessa parola degli «Ultimi lavori»', () {
      final runs = [
        run('ok', verdict: RunVerdict.passed, stopCode: StopCode.done),
        run('vuota', verdict: RunVerdict.failed, stopCode: StopCode.noOp),
        run(
          'mezza',
          verdict: RunVerdict.passedWithConditions,
          stopCode: StopCode.deliverableMissing,
        ),
        run('ferma', verdict: RunVerdict.blocked),
      ];
      final c = curriculumOf(runs, ricerca, cap: 200);
      expect(c.byWord, {
        'passata': 1,
        'passata con riserva': 1,
        'bloccata': 1,
        'fallita': 1,
      });
      for (final r in runs) {
        expect(c.byWord.keys, contains(runToneOfInfo(r).word));
      }
      expect(
        curriculumLines(c).first,
        '4 run: 1 passata · 1 passata con riserva · 1 bloccata · 1 fallita',
      );
      final many = curriculumOf(
        [
          for (var i = 0; i < 2; i++)
            run(
              'm$i',
              verdict: RunVerdict.passedWithConditions,
              stopCode: StopCode.deliverableMissing,
            ),
        ],
        ricerca,
        cap: 200,
      );
      expect(curriculumLines(many).first, '2 run: 2 passate con riserva');
    });
  });

  group('curriculumLines', () {
    test('le righe esatte, mai un numero senza «su N»', () {
      final lines = curriculumLines(curriculumOf(fixture, ricerca, cap: 200));
      expect(lines, [
        '5 run: 3 completate · 1 fermata · 1 fallita',
        'Tempo (orologio, attese comprese): mediana 6 s su 4',
        'Tempo del modello: mediana 1 s su 2',
        'Dal 3 nov.',
      ]);
    });

    test('minuti e ore, plurali e zeri omessi', () {
      final c = curriculumOf(
        [
          for (var i = 0; i < 8; i++)
            run(
              'c$i',
              durationMs: 240000,
              modelMs: 120000,
              startedAt: DateTime(2026, 11, 3),
            ),
          for (var i = 0; i < 3; i++)
            run('s$i', outcome: 'stopped', durationMs: 240000, modelMs: 120000),
          run('f', outcome: 'failed', durationMs: 240000),
        ],
        ricerca,
        cap: 200,
      );
      expect(curriculumLines(c), [
        '12 run: 8 completate · 3 fermate · 1 fallita',
        'Tempo (orologio, attese comprese): mediana 4 min su 12',
        'Tempo del modello: mediana 2 min su 11',
        'Dal 3 nov.',
      ]);
      final long = curriculumOf(
        [run('l', durationMs: 4500000, outcome: 'cancelled')],
        ricerca,
        cap: 200,
      );
      expect(curriculumLines(long), [
        '1 run: 1 annullata',
        'Tempo (orologio, attese comprese): mediana 1 h 15 min su 1',
        'Tempo del modello: non registrato per queste run.',
      ]);
    });

    test('l\'anno solo se non è quello di oggi', () {
      final c = curriculumOf(
        [run('v', startedAt: DateTime(2025, 12, 30))],
        ricerca,
        cap: 200,
      );
      expect(
        curriculumLines(c, now: DateTime(2026, 11, 12)),
        contains('Dal 30 dic. 2025'),
      );
      expect(
        curriculumLines(c, now: DateTime(2025, 12, 31)),
        contains('Dal 30 dic.'),
      );
    });

    test('nessuna run: lo dice, e niente numeri', () {
      expect(curriculumLines(curriculumOf(const [], ricerca, cap: 200)), [
        'Nessuna run registrata per questo agente.',
      ]);
    });
  });
}
