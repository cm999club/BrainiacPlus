import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/autopilot_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_event.dart';
import 'package:brainiac_plus/features/workspace3d/office/task_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

final t0 = DateTime.utc(2026, 11, 13, 9);

DateTime at(int seconds) => t0.add(Duration(seconds: seconds));

BackgroundTask taskWith(
  List<TaskEvent> events, {
  TaskStatus status = TaskStatus.completed,
}) => BackgroundTask(
  id: 'bgtask:1',
  prompt: 'Fai rimbalzare la palla',
  projectPath: '/ws/rete7',
  planMode: true,
  status: status,
  createdAt: t0,
  events: events,
);

/// La sequenza del task 2 del piano: affidato, al lavoro, fermo, risposto
/// dopo un'ora, di nuovo al lavoro, finito.
final resumedOnce = [
  TaskEvent(TaskEventKind.given, at(0)),
  TaskEvent(TaskEventKind.started, at(5)),
  TaskEvent(TaskEventKind.paused, at(65), text: 'Quale motore?', steps: 4),
  TaskEvent(TaskEventKind.answered, at(3600), text: 'Postgres'),
  TaskEvent(TaskEventKind.started, at(3602)),
  TaskEvent(TaskEventKind.ended, at(3700), steps: 2, status: 'completed'),
];

void main() {
  group('taskTimeline', () {
    test('(a) un compito ripreso una volta: durate e parole esatte', () {
      final t = taskTimeline(taskWith(resumedOnce), now: at(9000));
      expect(t.recorded, isTrue);
      expect(t.queued, const Duration(seconds: 5 + 2));
      expect(t.working, const Duration(seconds: 60 + 98));
      expect(t.waitedYou, const Duration(seconds: 3535));
      expect(t.rounds, 2);
      expect(t.clockJumped, isFalse);
      expect(t.trimmed, isFalse);
      expect(
        [for (final e in t.entries) e.words],
        [
          'Hai affidato',
          'Al lavoro',
          'Si è fermato: Quale motore?',
          'Hai risposto: Postgres',
          'Di nuovo al lavoro',
          'Finito',
        ],
      );
      expect(
        [for (final e in t.entries) e.mark],
        [
          TimelineMark.person,
          TimelineMark.work,
          TimelineMark.waitsYou,
          TimelineMark.person,
          TimelineMark.work,
          TimelineMark.end,
        ],
      );
      expect(
        [for (final e in t.entries) e.at],
        [for (final e in resumedOnce) e.at],
      );
    });

    test('(b) l\'orologio va indietro: quel tratto non si conta', () {
      final t = taskWith([
        TaskEvent(TaskEventKind.given, DateTime.utc(2026, 11, 13, 9, 50)),
        TaskEvent(TaskEventKind.started, DateTime.utc(2026, 11, 13, 9, 51)),
        TaskEvent(TaskEventKind.paused, DateTime.utc(2026, 11, 13, 9, 53)),
        TaskEvent(TaskEventKind.resumed, DateTime.utc(2026, 11, 13, 9, 59)),
        TaskEvent(TaskEventKind.started, DateTime.utc(2026, 11, 13, 10)),
        // Indietro di due minuti.
        TaskEvent(
          TaskEventKind.ended,
          DateTime.utc(2026, 11, 13, 9, 58),
          status: 'completed',
        ),
      ]);
      final line = taskTimeline(t, now: DateTime.utc(2026, 11, 13, 11));
      expect(line.clockJumped, isTrue);
      // Solo il primo tratto al lavoro, 2 minuti.
      expect(line.working, const Duration(minutes: 2));
      expect(line.queued, const Duration(minutes: 2));
      expect(line.waitedYou, const Duration(minutes: 6));
      for (final d in [line.queued, line.working, line.waitedYou]) {
        expect(d.isNegative, isFalse);
      }
    });

    test('(b) anche un intervallo aperto con l\'orologio indietro', () {
      final t = taskWith([
        TaskEvent(TaskEventKind.given, at(0)),
        TaskEvent(TaskEventKind.started, at(100)),
      ], status: TaskStatus.running);
      final line = taskTimeline(t, now: at(40));
      expect(line.clockJumped, isTrue);
      expect(line.working, Duration.zero);
      expect(line.queued, const Duration(seconds: 100));
    });

    test('(c) un compito di prima, senza eventi: niente è inventato', () {
      final raw =
          jsonDecode(
                File(
                  'test/features/ai_assistant/fixtures/'
                  'background_tasks_v1.json',
                ).readAsStringSync(),
              )
              as List;
      for (final json in raw) {
        final task = BackgroundTask.fromJson(json as Map<String, dynamic>);
        final t = taskTimeline(task, now: DateTime.utc(2026, 11, 13));
        expect(t.recorded, isFalse);
        expect(t.entries, isEmpty);
        expect(t.queued, Duration.zero);
        expect(t.working, Duration.zero);
        expect(t.waitedYou, Duration.zero);
        expect(t.rounds, 0);
        expect(t.clockJumped, isFalse);
      }
    });

    test('(d) un intervallo aperto si chiude con now solo nello stato '
        'giusto', () {
      final events = [
        TaskEvent(TaskEventKind.given, DateTime.utc(2026, 11, 13, 9)),
        TaskEvent(TaskEventKind.started, DateTime.utc(2026, 11, 13, 9, 0, 5)),
        TaskEvent(TaskEventKind.paused, DateTime.utc(2026, 11, 13, 9, 1, 5)),
        TaskEvent(
          TaskEventKind.answered,
          DateTime.utc(2026, 11, 13, 10),
          text: 'Postgres',
        ),
      ];
      final now = DateTime.utc(2026, 11, 13, 10, 3);
      final queued = taskTimeline(
        taskWith(events, status: TaskStatus.queued),
        now: now,
      );
      expect(queued.queued, const Duration(minutes: 3, seconds: 5));
      final failed = taskTimeline(
        taskWith(events, status: TaskStatus.failed),
        now: now,
      );
      expect(failed.queued, const Duration(seconds: 5));
      expect(failed.clockJumped, isFalse);
    });

    test('(d) al lavoro e ad aspettarti, ancora aperti', () {
      final working = taskTimeline(
        taskWith([
          TaskEvent(TaskEventKind.given, at(0)),
          TaskEvent(TaskEventKind.started, at(10)),
        ], status: TaskStatus.running),
        now: at(70),
      );
      expect(working.working, const Duration(seconds: 60));
      final waiting = taskTimeline(
        taskWith([
          TaskEvent(TaskEventKind.given, at(0)),
          TaskEvent(TaskEventKind.started, at(10)),
          TaskEvent(TaskEventKind.asked, at(20), text: 'Quale database?'),
        ], status: TaskStatus.needsInput),
        now: at(320),
      );
      expect(waiting.waitedYou, const Duration(seconds: 300));
      expect(
        waiting.entries.last.words,
        'Si è fermato a chiederti: Quale database?',
      );
      // Interrotto da un riavvio: «al lavoro» resta aperto, mai contato.
      final interrupted = taskTimeline(
        taskWith([
          TaskEvent(TaskEventKind.given, at(0)),
          TaskEvent(TaskEventKind.started, at(10)),
        ], status: TaskStatus.interrupted),
        now: at(5000),
      );
      expect(interrupted.working, Duration.zero);
    });

    test('(e) un evento sconosciuto in mezzo non cambia niente', () {
      final strange = TaskEvent.fromJson({
        'kind': 'teleported',
        'at': at(30).toIso8601String(),
      })!;
      final plain = taskTimeline(taskWith(resumedOnce), now: at(9000));
      final mixed = taskTimeline(
        taskWith([...resumedOnce.take(2), strange, ...resumedOnce.skip(2)]),
        now: at(9000),
      );
      expect(mixed.queued, plain.queued);
      expect(mixed.working, plain.working);
      expect(mixed.waitedYou, plain.waitedYou);
      expect(mixed.entries.length, plain.entries.length);
    });

    test('le parole di ogni evento', () {
      final t = taskTimeline(
        taskWith([
          TaskEvent(TaskEventKind.retried, at(0), text: 'bgtask:0'),
          TaskEvent(TaskEventKind.started, at(1)),
          TaskEvent(TaskEventKind.asked, at(2)),
          TaskEvent(TaskEventKind.resumed, at(3)),
          TaskEvent(TaskEventKind.started, at(4)),
          TaskEvent(TaskEventKind.cancelled, at(5)),
          TaskEvent(TaskEventKind.ended, at(6), status: 'cancelled'),
          TaskEvent(TaskEventKind.queued, at(7)),
          TaskEvent(TaskEventKind.paused, at(8)),
          TaskEvent(TaskEventKind.letGo, at(9)),
          TaskEvent(TaskEventKind.ended, at(10), status: 'failed'),
          TaskEvent(TaskEventKind.ended, at(11), status: 'interrupted'),
          TaskEvent(TaskEventKind.answered, at(12)),
        ]),
        now: at(20),
      );
      expect(
        [for (final e in t.entries) e.words],
        [
          'Hai riprovato',
          'Al lavoro',
          'Si è fermato a chiederti',
          'Hai ripreso',
          'Di nuovo al lavoro',
          'Hai annullato',
          'Annullato',
          'In coda',
          'Si è fermato',
          'Hai lasciato stare',
          'Fermo',
          'Interrotto',
          'Hai risposto',
        ],
      );
      expect(t.entries[7].mark, TimelineMark.queue);
    });

    test('una risposta di più righe sta su una riga; «decidi tu» si dice '
        'così', () {
      final t = taskTimeline(
        taskWith([
          TaskEvent(
            TaskEventKind.answered,
            at(0),
            text: '"Quale database?" → "Postgres"\n"Dove?" → "Render"',
          ),
          TaskEvent(TaskEventKind.answered, at(1), text: kAskSkippedOutput),
        ]),
        now: at(2),
      );
      expect(
        [for (final e in t.entries) e.words],
        [
          'Hai risposto: "Quale database?" → "Postgres" · "Dove?" → "Render"',
          'Hai risposto: decidi tu',
        ],
      );
    });

    test('oltre il tetto degli eventi: il tratto dopo il primo non si '
        'conta', () {
      var events = <TaskEvent>[TaskEvent(TaskEventKind.given, at(0))];
      // 48 eventi dopo «Hai affidato»: uno è dovuto uscire.
      var s = 1000;
      for (var i = 0; i < 24; i++) {
        events = appendTaskEvent(
          events,
          TaskEvent(TaskEventKind.started, at(s)),
        );
        events = appendTaskEvent(
          events,
          TaskEvent(TaskEventKind.paused, at(s + 10)),
        );
        s += 100;
      }
      expect(events, hasLength(kTaskEventsMax));
      expect(events.first.kind, TaskEventKind.given);
      expect(events.first.cut, isTrue);
      final t = taskTimeline(
        taskWith(events, status: TaskStatus.needsInput),
        now: at(s + 10),
      );
      expect(t.trimmed, isTrue);
      // Mai i 1000 s fra «Hai affidato» e un «Al lavoro» forse lontano.
      expect(t.queued, Duration.zero);
      // Il segno resta dopo un salvataggio.
      final back = TaskEvent.fromJson(
        jsonDecode(jsonEncode(events.first.toJson())),
      )!;
      expect(back.cut, isTrue);
    });

    test('esattamente al tetto, senza che niente sia uscito: tutto si '
        'conta', () {
      var events = <TaskEvent>[TaskEvent(TaskEventKind.given, at(0))];
      events = appendTaskEvent(events, TaskEvent(TaskEventKind.started, at(5)));
      var s = 100;
      // given + started + 15 giri di domanda, risposta, ripartenza + ended.
      for (var i = 0; i < 15; i++) {
        for (final e in [
          TaskEvent(TaskEventKind.asked, at(s)),
          TaskEvent(TaskEventKind.answered, at(s + 10)),
          TaskEvent(TaskEventKind.started, at(s + 11)),
        ]) {
          events = appendTaskEvent(events, e);
        }
        s += 100;
      }
      events = appendTaskEvent(
        events,
        TaskEvent(TaskEventKind.ended, at(s), status: 'completed'),
      );
      expect(events, hasLength(kTaskEventsMax));
      expect(events.first.cut, isFalse);
      final t = taskTimeline(taskWith(events), now: at(s + 10));
      expect(t.trimmed, isFalse);
      // 5 s fra «Hai affidato» e il primo «Al lavoro», 1 s a ogni ripresa.
      expect(t.queued, const Duration(seconds: 5 + 15));
    });
  });

  group('timelineClockWords', () {
    test('tutto in un giorno: solo l\'ora', () {
      final a = DateTime(2026, 11, 13, 9, 5);
      final words = timelineClockWords([a, a.add(const Duration(hours: 2))]);
      expect(words, ['09:05', '11:05']);
    });

    test('una domanda che aspetta fino al giorno dopo: la data sulla prima '
        'riga e dove il giorno cambia', () {
      final asked = DateTime(2026, 11, 13, 18, 40);
      final answered = DateTime(2026, 11, 14, 9, 5);
      final words = timelineClockWords([
        asked.subtract(const Duration(minutes: 10)),
        asked,
        answered,
        answered.add(const Duration(minutes: 2)),
      ]);
      expect(words, ['13 nov 18:30', '18:40', '14 nov 09:05', '09:07']);
    });

    test('nessuna riga, nessuna parola', () {
      expect(timelineClockWords(const []), isEmpty);
    });
  });

  group('durationWords', () {
    test('secondi, minuti, ore', () {
      expect(durationWords(Duration.zero), '0 s');
      expect(durationWords(const Duration(seconds: 45)), '45 s');
      expect(
        durationWords(const Duration(minutes: 3, seconds: 10)),
        '3 min 10 s',
      );
      expect(durationWords(const Duration(minutes: 3)), '3 min');
      expect(durationWords(const Duration(hours: 2, minutes: 5)), '2 h 5 min');
      expect(
        durationWords(const Duration(hours: 2, minutes: 5, seconds: 40)),
        '2 h 5 min',
      );
      expect(durationWords(const Duration(hours: 2)), '2 h');
      expect(durationWords(const Duration(milliseconds: 900)), '0 s');
      expect(durationWords(const Duration(seconds: -5)), '0 s');
    });
  });

  group('meterRows', () {
    AutopilotMeter meter({int? tokens = 41000, int segments = 3}) =>
        AutopilotMeter(
          segments: segments,
          maxSegments: 8,
          activeSeconds: 12 * 60 + 40,
          maxMinutes: 90,
          generatedTokens: tokens,
          maxGeneratedTokens: 300000,
          segmentSteps: 7,
          maxSegmentSteps: 12,
          at: t0,
        );

    test('le quattro righe, con le loro parole', () {
      final rows = meterRows(meter());
      expect(
        [for (final r in rows) '${r.label} ${r.value}'],
        [
          'Segmenti 3 di 8',
          'Tempo 12 di 90 min',
          'Token 41K di 300K',
          'Passi del segmento 7 di 12',
        ],
      );
      expect(rows[0].fraction, closeTo(3 / 8, 1e-9));
      expect(rows[1].fraction, closeTo(760 / 5400, 1e-9));
      expect(rows[2].fraction, closeTo(41000 / 300000, 1e-9));
      expect(rows[3].fraction, closeTo(7 / 12, 1e-9));
    });

    test('(f) token che il motore non riporta: niente barra, mai «0K»', () {
      final rows = meterRows(meter(tokens: null));
      final tokens = rows[2];
      expect(tokens.label, 'Token');
      expect(tokens.value, 'il motore non li riporta');
      expect(tokens.fraction, isNull);
      for (final r in rows) {
        expect(r.value, isNot(contains('0K')));
      }
    });

    test('a giro in corso «Tempo» dice quando è stato letto', () {
      final m = meter();
      final live = meterRows(m, live: true)[1].value;
      expect(live, '${meterRows(m)[1].value} · alle ${clockWords(m.at)}');
    });

    test('pochi token si dicono interi, mai «0K»', () {
      expect(meterRows(meter(tokens: 0))[2].value, '0 di 300K');
      expect(meterRows(meter(tokens: 400))[2].value, '400 di 300K');
    });

    test('meno di un minuto si dice in secondi; oltre il tetto la barra è '
        'piena', () {
      final short = AutopilotMeter(
        segments: 9,
        maxSegments: 8,
        activeSeconds: 45,
        maxMinutes: 90,
        generatedTokens: null,
        maxGeneratedTokens: 300000,
        segmentSteps: 0,
        maxSegmentSteps: 0,
        at: t0,
      );
      final rows = meterRows(short);
      expect(rows[0].fraction, 1.0);
      expect(rows[1].value, '45 s di 90 min');
      // Un tetto a zero non ha una barra.
      expect(rows[3].fraction, isNull);
    });
  });
}
