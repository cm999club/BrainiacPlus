import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/suspended_run_codec.dart';
import 'package:flutter_test/flutter_test.dart';

/// O2 (plan 2026-11-13, task 5): the run an office agent stopped at to ask
/// is written to disk, so the answer given after a restart goes on from the
/// question. What goes in must come out identical; what a newer build wrote
/// must never be read as ours.
void main() {
  SuspendedRun sample() => const SuspendedRun(
    conversation: [
      AgentTurn('system', 'Sei un agente. Regole…'),
      AgentTurn('user', 'scegli il DB'),
      AgentTurn('assistant', 'Leggo.\n```tool\n{"tool":"read_file"}\n```'),
      AgentTurn('user', '[OK] read_file a.txt\nA'),
      AgentTurn('assistant', 'Chiedo.\n```tool\n{"tool":"ask"}\n```'),
      AgentTurn('user', 'Domande consegnate alla persona: «è» → ✓'),
      AgentTurn('assistant', 'In attesa.'),
    ],
    request: 1,
    dirty: {'/home/u/progetto', '/home/u/altro'},
    gateRefusals: 2,
    resumes: 3,
    endReason: SegmentEndReason.asked,
    verifyErrors: 'lib/a.dart:3: errore',
    verifyRed: true,
    fixPending: true,
    reasoningOff: true,
  );

  /// Through real JSON text, as the file holds it.
  Object? viaText(Map<String, Object?> json) => jsonDecode(jsonEncode(json));

  void expectSame(SuspendedRun a, SuspendedRun b) {
    expect(b.conversation.length, a.conversation.length);
    for (var i = 0; i < a.conversation.length; i++) {
      expect(b.conversation[i].role, a.conversation[i].role);
      expect(b.conversation[i].content, a.conversation[i].content);
    }
    expect(b.request, a.request);
    expect(b.dirty, a.dirty);
    expect(b.gateRefusals, a.gateRefusals);
    expect(b.resumes, a.resumes);
    expect(b.endReason, a.endReason);
    expect(b.verifyErrors, a.verifyErrors);
    expect(b.verifyRed, a.verifyRed);
    expect(b.fixPending, a.fixPending);
    expect(b.reasoningOff, a.reasoningOff);
  }

  test('a run round-trips field by field', () {
    final run = sample();
    final json = encodeSuspendedRun(run);

    expect(json['format'], kSuspendedRunFormat);
    expect(json['version'], kSuspendedRunVersion);
    expectSame(run, decodeSuspendedRun(viaText(json)));
  });

  test('the defaults round-trip too (no verify errors, nothing dirty)', () {
    const run = SuspendedRun(
      conversation: [AgentTurn('system', 's'), AgentTurn('user', 'u')],
      request: 1,
    );

    final back = decodeSuspendedRun(viaText(encodeSuspendedRun(run)));

    expectSame(run, back);
    expect(back.verifyErrors, isNull);
  });

  test('a newer version is not ours to read', () {
    final json = encodeSuspendedRun(sample())..['version'] = 2;

    expect(
      () => decodeSuspendedRun(viaText(json)),
      throwsA(isA<NewerSuspendedRunException>()),
    );
  });

  group('anything else broken is a FormatException', () {
    Map<String, Object?> good() =>
        viaText(encodeSuspendedRun(sample()))! as Map<String, Object?>;

    final cases = <String, void Function(Map<String, Object?>)>{
      'a role outside system|user|assistant': (j) =>
          ((j['conversation']! as List).first as Map)['role'] = 'tool',
      'an unknown endReason': (j) => j['endReason'] = 'teleported',
      'a request outside the conversation': (j) => j['request'] = 7,
      'a negative request': (j) => j['request'] = -1,
      'another format': (j) => j['format'] = 'brainiac.chat',
      'no version': (j) => j.remove('version'),
      'a turn that is not a map': (j) => (j['conversation']! as List).add(3),
      'a content that is not text': (j) =>
          ((j['conversation']! as List).first as Map)['content'] = 4,
      'a dirty entry that is not text': (j) => j['dirty'] = [1],
      'an empty conversation': (j) => j['conversation'] = <Object?>[],
    };
    for (final MapEntry(key: name, value: breakIt) in cases.entries) {
      test(name, () {
        final json = good();
        breakIt(json);
        expect(() => decodeSuspendedRun(json), throwsFormatException);
      });
    }

    test('something that is not a map', () {
      expect(() => decodeSuspendedRun([1, 2]), throwsFormatException);
      expect(() => decodeSuspendedRun(null), throwsFormatException);
    });
  });
}
