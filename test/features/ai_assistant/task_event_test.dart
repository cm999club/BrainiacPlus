import 'package:brainiac_plus/features/ai_assistant/models/autopilot_meter.dart';
import 'package:brainiac_plus/features/ai_assistant/models/task_event.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime.utc(2026, 11, 13, 10);

  group('TaskEvent', () {
    test('appendTaskEvent keeps at most 48, and never drops the first '
        '«given»: the oldest after it go', () {
      var events = <TaskEvent>[TaskEvent(TaskEventKind.given, t0)];
      for (var i = 1; i < kTaskEventsMax; i++) {
        events = appendTaskEvent(
          events,
          TaskEvent(
            i.isOdd ? TaskEventKind.started : TaskEventKind.paused,
            t0.add(Duration(seconds: i)),
          ),
        );
      }
      expect(events, hasLength(kTaskEventsMax));
      final secondBefore = events[1];

      final after = appendTaskEvent(
        events,
        TaskEvent(TaskEventKind.ended, t0.add(const Duration(hours: 1))),
      );
      expect(after, hasLength(kTaskEventsMax));
      expect(after.first.kind, TaskEventKind.given);
      expect(after.first.at, t0);
      expect(after.contains(secondBefore), isFalse);
      expect(after[1].at, t0.add(const Duration(seconds: 2)));
      expect(after.last.kind, TaskEventKind.ended);
      // The list it was given is not touched.
      expect(events, hasLength(kTaskEventsMax));
      expect(events[1], same(secondBefore));
    });

    test('a «retried» first event is kept the same way', () {
      var events = <TaskEvent>[
        TaskEvent(TaskEventKind.retried, t0, text: 'bgtask:1'),
      ];
      for (var i = 1; i < 60; i++) {
        events = appendTaskEvent(
          events,
          TaskEvent(TaskEventKind.started, t0.add(Duration(seconds: i))),
        );
      }
      expect(events, hasLength(kTaskEventsMax));
      expect(events.first.kind, TaskEventKind.retried);
      expect(events.last.at, t0.add(const Duration(seconds: 59)));
    });

    test('without a «given» the oldest go first', () {
      var events = <TaskEvent>[];
      for (var i = 0; i < 50; i++) {
        events = appendTaskEvent(
          events,
          TaskEvent(TaskEventKind.queued, t0.add(Duration(seconds: i))),
        );
      }
      expect(events, hasLength(kTaskEventsMax));
      expect(events.first.at, t0.add(const Duration(seconds: 2)));
    });

    test('text longer than 160 characters is cut to 160, ending with «…»', () {
      final e = TaskEvent(TaskEventKind.answered, t0, text: 'a' * 300);
      expect(e.text, hasLength(kTaskEventTextMax));
      expect(e.text, endsWith('…'));
      expect(e.text!.startsWith('a' * 159), isTrue);
      final short = TaskEvent(TaskEventKind.answered, t0, text: 'Postgres');
      expect(short.text, 'Postgres');
      // The cut never leaves half of a surrogate pair.
      final emoji = TaskEvent(
        TaskEventKind.answered,
        t0,
        text: '${'a' * 158}😀😀😀',
      );
      expect(emoji.text!.length, lessThanOrEqualTo(kTaskEventTextMax));
      expect(emoji.text, endsWith('…'));
      expect(
        emoji.text!.codeUnits.where((u) => u >= 0xD800 && u <= 0xDBFF),
        hasLength(
          emoji.text!.codeUnits.where((u) => u >= 0xDC00 && u <= 0xDFFF).length,
        ),
      );
    });

    test('at is always UTC, even when built from a local time', () {
      final local = DateTime(2026, 11, 13, 11, 30);
      final e = TaskEvent(TaskEventKind.started, local);
      expect(e.at.isUtc, isTrue);
      expect(e.at, local.toUtc());
      expect(e.toJson()['at'], endsWith('Z'));
    });

    test('byPerson is true only for the six actions of the person', () {
      const person = {
        TaskEventKind.given,
        TaskEventKind.retried,
        TaskEventKind.answered,
        TaskEventKind.resumed,
        TaskEventKind.letGo,
        TaskEventKind.cancelled,
      };
      for (final k in TaskEventKind.values) {
        expect(TaskEvent(k, t0).byPerson, person.contains(k), reason: '$k');
      }
      final unknown = TaskEvent.fromJson({'kind': 'teleported', 'at': 'x'})!;
      expect(unknown.byPerson, isFalse);
    });

    test('JSON round-trips kind, at, text, steps and status', () {
      final e = TaskEvent(
        TaskEventKind.ended,
        t0,
        text: 'fatto',
        steps: 4,
        status: 'completed',
      );
      final back = TaskEvent.fromJson(e.toJson())!;
      expect(back.kind, TaskEventKind.ended);
      expect(back.at, t0);
      expect(back.text, 'fatto');
      expect(back.steps, 4);
      expect(back.status, 'completed');
      expect(back.raw, isNull);
      // Absent fields are not written.
      expect(TaskEvent(TaskEventKind.started, t0).toJson().keys, {
        'kind',
        'at',
      });
    });

    test('an unknown kind or an unreadable time is kept raw and rewritten '
        'as it was; a non-map is null', () {
      final unknown = {
        'kind': 'teleported',
        'at': '2026-11-13T10:00:00Z',
        'who': 'z',
      };
      final e = TaskEvent.fromJson(unknown)!;
      expect(e.kind, isNull);
      expect(e.raw, unknown);
      expect(e.toJson(), unknown);

      final badTime = {'kind': 'started', 'at': 'ieri'};
      final b = TaskEvent.fromJson(badTime)!;
      expect(b.kind, isNull);
      expect(b.toJson(), badTime);

      expect(TaskEvent.fromJson(7), isNull);
      expect(TaskEvent.fromJson('started'), isNull);
      expect(TaskEvent.fromJson(null), isNull);
    });

    test('a known event keeps the fields a newer build added', () {
      final json = {
        'kind': 'answered',
        'at': '2026-11-13T10:00:00.000Z',
        'text': 'Postgres',
        'by': 'phone',
      };
      final e = TaskEvent.fromJson(json)!;
      expect(e.kind, TaskEventKind.answered);
      expect(e.raw, isNull);
      expect(e.toJson(), json);
    });
  });

  group('AutopilotMeter', () {
    final meter = AutopilotMeter(
      segments: 3,
      maxSegments: 8,
      activeSeconds: 720,
      maxMinutes: 90,
      generatedTokens: null,
      maxGeneratedTokens: 300000,
      segmentSteps: 7,
      maxSegmentSteps: 12,
      at: t0,
    );

    test('JSON round-trips, and unknown tokens stay unknown — never 0', () {
      final back = AutopilotMeter.fromJson(meter.toJson())!;
      expect(back, meter);
      expect(back.generatedTokens, isNull);
      expect(meter.toJson().containsKey('generatedTokens'), isFalse);
      final counted = AutopilotMeter.fromJson(
        (meter.toJson()..['generatedTokens'] = 41000),
      )!;
      expect(counted.generatedTokens, 41000);
    });

    test('withStep adds one step to the segment, nothing else', () {
      final next = meter.withStep();
      expect(next.segmentSteps, 8);
      expect(next.segments, 3);
      expect(next.activeSeconds, 720);
      expect(next.at, t0);
    });

    test('what does not read is null', () {
      expect(AutopilotMeter.fromJson(null), isNull);
      expect(AutopilotMeter.fromJson('x'), isNull);
      expect(
        AutopilotMeter.fromJson(meter.toJson()..remove('segments')),
        isNull,
      );
      expect(AutopilotMeter.fromJson(meter.toJson()..['at'] = 'ieri'), isNull);
    });
  });
}
