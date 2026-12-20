import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final at = DateTime(2026, 11, 9, 14, 5);

  test('shorten: first non-empty line, cut with an ellipsis', () {
    expect(RunningWorkItem.shorten('\n  Fai X  \nsecondo'), 'Fai X');
    expect(RunningWorkItem.shorten('   '), 'Compito senza titolo');
    final cut = RunningWorkItem.shorten('a' * 100);
    expect(cut.length, RunningWorkItem.maxLabel);
    expect(cut.endsWith('…'), isTrue);
  });

  test('json round trip; junk reads as no reminder', () {
    final r = CloseReminder(at: at, labels: const ['A', 'B']);
    final back = CloseReminder.fromJson(r.toJson())!;
    expect(back.at, at);
    expect(back.labels, ['A', 'B']);
    expect(CloseReminder.fromJson('x'), isNull);
    expect(CloseReminder.fromJson({'at': 'no', 'labels': []}), isNull);
    expect(CloseReminder.fromJson({'at': at.toIso8601String()}), isNull);
  });

  test('message: one, many, three names and a count, the day', () {
    final today = DateTime(2026, 11, 9, 18);
    expect(
      CloseReminder(at: at, labels: const ['A']).message(today),
      startsWith('Un lavoro era in corso alla chiusura di oggi (alle 14:05)'),
    );
    final many = CloseReminder(
      at: at,
      labels: const ['A', 'B', 'C', 'D', 'E'],
    ).message(DateTime(2026, 11, 10, 9));
    expect(many, contains('5 lavori erano in corso'));
    expect(many, contains('di ieri'));
    expect(many, contains('«A», «B», «C» e altri 2'));
    expect(
      CloseReminder(
        at: at,
        labels: const ['A'],
      ).message(DateTime(2026, 11, 20)),
      contains('del 09/11'),
    );
  });

  test('prefs store: take returns once, then nothing', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PrefsCloseReminderStore();
    expect(await store.take(), isNull);
    await store.save(CloseReminder(at: at, labels: const ['A']));
    expect((await store.take())!.labels, ['A']);
    expect(await store.take(), isNull);
  });
}
