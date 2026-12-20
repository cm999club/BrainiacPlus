import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:flutter_test/flutter_test.dart';

InteractionRequest _req(String id, {String? session}) => InteractionRequest(
  id: id,
  kind: InteractionKind.question,
  title: 'Q $id?',
  sessionId: session,
);

void main() {
  test('an answer completes its request and leaves nothing pending', () async {
    final broker = InteractionBroker();
    final future = broker.request(_req('a'));
    expect(broker.pending.map((r) => r.id), ['a']);
    const answer = InteractionAnswer(
      choices: {
        'Q a?': ['x'],
      },
    );
    broker.answer('a', answer);
    expect(await future, same(answer));
    expect(broker.pending, isEmpty);
  });

  test('two requests answered out of order each get their own', () async {
    final broker = InteractionBroker();
    final first = broker.request(_req('1'));
    final second = broker.request(_req('2'));
    broker.answer('2', const InteractionAnswer(texts: {'Q 2?': 'due'}));
    broker.answer('1', const InteractionAnswer(texts: {'Q 1?': 'uno'}));
    expect((await first)!.texts['Q 1?'], 'uno');
    expect((await second)!.texts['Q 2?'], 'due');
  });

  test('cancelSession completes only that session with null', () async {
    final broker = InteractionBroker();
    final s1 = broker.request(_req('a', session: 's1'));
    // Never answered: it is the request that must stay pending.
    unawaited(broker.request(_req('b', session: 's2')));
    broker.cancelSession('s1');
    expect(await s1, isNull);
    expect(broker.pending.map((r) => r.id), ['b']);
  });

  test('a second answer or one to an unknown id is ignored', () async {
    final broker = InteractionBroker();
    final future = broker.request(_req('a'));
    broker.answer('a', const InteractionAnswer(skipped: true));
    broker.answer('a', const InteractionAnswer());
    broker.answer('zzz', const InteractionAnswer());
    expect((await future)!.skipped, isTrue);
  });

  test('cancel completes with null', () async {
    final broker = InteractionBroker();
    final future = broker.request(_req('a'));
    broker.cancel('a');
    expect(await future, isNull);
  });

  test('changes emits after each request and answer', () async {
    final broker = InteractionBroker();
    final seen = <List<String>>[];
    final sub = broker.changes.listen(
      (list) => seen.add([for (final r in list) r.id]),
    );
    unawaited(broker.request(_req('a')));
    broker.answer('a', const InteractionAnswer());
    await Future<void>.delayed(Duration.zero);
    expect(seen, [
      ['a'],
      <String>[],
    ]);
    await sub.cancel();
  });

  test('viewers count the mounted chat panels, never below zero', () {
    final broker = InteractionBroker();
    expect(broker.viewers, 0);
    broker.addViewer();
    broker.addViewer();
    broker.removeViewer();
    expect(broker.viewers, 1);
    broker.removeViewer();
    broker.removeViewer();
    expect(broker.viewers, 0);
  });

  test('dispose completes everything with null', () async {
    final broker = InteractionBroker();
    final future = broker.request(_req('a'));
    broker.dispose();
    expect(await future, isNull);
  });
}
