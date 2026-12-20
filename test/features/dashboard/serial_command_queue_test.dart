import 'dart:async';

import 'package:brainiac_plus/features/dashboard/providers/serial_command_queue.dart';
import 'package:flutter_test/flutter_test.dart';

/// A runner that spawns nothing: it records each command it is handed and
/// answers with a [Completer] the test completes by hand.
class _Runner {
  final List<String> calls = [];
  final Map<String, Completer<String>> completers = {};

  Future<String> call(String command) {
    calls.add(command);
    return (completers[command] = Completer<String>()).future;
  }
}

void main() {
  test('one at a time, in order', () async {
    final runner = _Runner();
    final queue = SerialCommandQueue(runner.call);

    final a = queue.run('a');
    final b = queue.run('b');
    final c = queue.run('c');
    await pumpEventQueue();
    expect(runner.calls, ['a']);

    runner.completers['a']!.complete('out a');
    await pumpEventQueue();
    expect(runner.calls, ['a', 'b']);

    runner.completers['b']!.complete('out b');
    await pumpEventQueue();
    expect(runner.calls, ['a', 'b', 'c']);

    runner.completers['c']!.complete('out c');
    expect(await a, 'out a');
    expect(await b, 'out b');
    expect(await c, 'out c');
  });

  test('a failing command does not block the next', () async {
    final runner = _Runner();
    final queue = SerialCommandQueue(runner.call);

    final a = queue.run('a');
    final b = queue.run('b');
    await pumpEventQueue();

    runner.completers['a']!.completeError(StateError('boom'));
    await expectLater(a, throwsStateError);

    await pumpEventQueue();
    expect(runner.calls, ['a', 'b']);
    runner.completers['b']!.complete('out b');
    expect(await b, 'out b');
  });

  test(
    'a runner that throws before it returns does not block the next',
    () async {
      final queue = SerialCommandQueue((command) {
        if (command == 'a') throw StateError('no shell');
        return Future.value('out $command');
      });

      final a = queue.run('a');
      final b = queue.run('b');

      await expectLater(a, throwsStateError);
      expect(await b, 'out b');
    },
  );

  test('a command already waiting or running runs once', () async {
    final runner = _Runner();
    final queue = SerialCommandQueue(runner.call);

    final a = queue.run('a');
    final b1 = queue.run('b');
    final b2 = queue.run('b');
    expect(b2, same(b1), reason: 'b is waiting: the second ask joins it');

    await pumpEventQueue();
    expect(queue.run('a'), same(a), reason: 'a is running: the ask joins it');

    runner.completers['a']!.complete('out a');
    await pumpEventQueue();
    runner.completers['b']!.complete('out b');
    expect(await b1, 'out b');
    expect(await b2, 'out b');
    expect(runner.calls, ['a', 'b']);
  });

  test('a command that finished runs again when asked again', () async {
    final runner = _Runner();
    final queue = SerialCommandQueue(runner.call);

    final first = queue.run('a');
    await pumpEventQueue();
    runner.completers['a']!.complete('one');
    expect(await first, 'one');

    final second = queue.run('a');
    expect(second, isNot(same(first)));
    await pumpEventQueue();
    runner.completers['a']!.complete('two');
    expect(await second, 'two');
    expect(runner.calls, ['a', 'a']);
  });

  test('a command that failed runs again when asked again', () async {
    final runner = _Runner();
    final queue = SerialCommandQueue(runner.call);

    final first = queue.run('a');
    await pumpEventQueue();
    runner.completers['a']!.completeError(StateError('boom'));
    await expectLater(first, throwsStateError);

    final second = queue.run('a');
    await pumpEventQueue();
    runner.completers['a']!.complete('fine');
    expect(await second, 'fine');
    expect(runner.calls, ['a', 'a']);
  });

  test('nothing starts inside run: the runner is called a turn later', () {
    final runner = _Runner();
    final queue = SerialCommandQueue(runner.call);

    queue.run('a');

    expect(runner.calls, isEmpty);
  });
}
