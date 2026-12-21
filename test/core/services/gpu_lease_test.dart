import 'dart:async';

import 'package:brainiac_plus/core/services/gpu_lease.dart';
import 'package:flutter_test/flutter_test.dart';

const _local = 'http://127.0.0.1:8081';

void main() {
  late GpuLease lease;
  setUp(() => lease = GpuLease());

  test('generations take turns, in the order they asked', () async {
    final first = (await lease.takeTurn())!;
    final order = <String>[];
    unawaited(
      lease.takeTurn().then((t) {
        order.add('second');
        t!.end();
      }),
    );
    unawaited(
      lease.takeTurn().then((t) {
        order.add('third');
        t!.end();
      }),
    );
    await pumpEventQueue();
    expect(order, isEmpty);
    expect(lease.waiting, 2);
    first.end();
    await pumpEventQueue();
    expect(order, ['second', 'third']);
    expect(lease.busy, isFalse);
  });

  test('a cancelled generation leaves the line, the others go on', () async {
    final first = (await lease.takeTurn())!;
    final cancel = Completer<void>();
    final second = lease.takeTurn(cancelled: cancel.future);
    final third = lease.takeTurn();
    cancel.complete();
    expect(await second, isNull);
    first.end();
    expect(await third, isNotNull);
  });

  test('a local text call waits while the text model is paused', () async {
    final turn = (await lease.takeTurn())!..pauseText();
    var in_ = false;
    final call = lease.textCall(_local).then((c) {
      in_ = true;
      return c;
    });
    await pumpEventQueue();
    expect(in_, isFalse);
    turn.end();
    expect(await call, isNotNull);
    expect(lease.textCalls, 1);
  });

  test('a cloud call never waits and is never counted', () async {
    (await lease.takeTurn())!.pauseText();
    expect(await lease.textCall('https://api.anthropic.com'), isNotNull);
    expect(lease.textCalls, 0);
  });

  test('a call cancelled while it waits never starts', () async {
    final turn = (await lease.takeTurn())!..pauseText();
    final cancel = Completer<void>();
    final call = lease.textCall(_local, cancelled: cancel.future);
    cancel.complete();
    expect(await call, isNull);
    turn.end();
    expect(lease.textCalls, 0);
  });

  test('the pause waits for the reply that is already running', () async {
    final reply = (await lease.textCall(_local))!;
    final turn = (await lease.takeTurn())!..pauseText();
    var idle = false;
    final waiting = turn.textIdle().then((v) => idle = v);
    await pumpEventQueue();
    expect(idle, isFalse);
    reply
      ..end()
      ..end();
    await waiting;
    expect(idle, isTrue);
    expect(lease.textCalls, 0);
  });

  test('a turn without a pause lets the text calls through', () async {
    await lease.takeTurn();
    expect(await lease.textCall(_local), isNotNull);
  });

  test('says each change of the pause once', () async {
    final said = <bool>[];
    lease.changes.listen(said.add);
    final turn = (await lease.takeTurn())!
      ..pauseText()
      ..pauseText();
    turn
      ..end()
      ..end();
    expect(said, [true, false]);
  });

  test('a turn can leave the pause to the generation in line', () async {
    final first = (await lease.takeTurn())!..pauseText();
    final second = lease.takeTurn();
    unawaited(lease.textCall(_local));
    await pumpEventQueue();
    expect(lease.textWaiting, 1);
    first.end(keepPause: true);
    final turn = (await second)!;
    expect(lease.textPaused, isTrue);
    turn.end(keepPause: true);
    expect(lease.textPaused, isFalse, reason: 'nobody in line');
    await lease.whenTextResumes();
    expect(lease.textWaiting, 0);
  });
}
