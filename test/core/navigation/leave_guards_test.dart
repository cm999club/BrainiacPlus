import 'dart:async';

import 'package:brainiac_plus/core/navigation/leave_guards.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LeaveGuards', () {
    test('nobody registered: the jump goes', () async {
      final guards = LeaveGuards();
      expect(guards.isEmpty, isTrue);
      expect(await guards.mayLeave(), isTrue);
    });

    test('the page on top is asked first and a no keeps everything', () async {
      final guards = LeaveGuards();
      final asked = <String>[];
      guards.register(() async {
        asked.add('bottom');
        return true;
      });
      guards.register(() async {
        asked.add('top');
        return false;
      });
      expect(await guards.mayLeave(), isFalse);
      expect(asked, ['top']);
    });

    test('unregistering removes the guard', () async {
      final guards = LeaveGuards();
      final remove = guards.register(() async => false);
      expect(await guards.mayLeave(), isFalse);
      remove();
      expect(guards.isEmpty, isTrue);
      expect(await guards.mayLeave(), isTrue);
    });

    // A broken page must never trap the user on itself: a guard that throws
    // counts as a yes, and the other guards are still asked.
    test('a guard that throws counts as a yes', () async {
      final guards = LeaveGuards();
      var othersAsked = 0;
      guards.register(() async {
        othersAsked++;
        return true;
      });
      guards.register(() async => throw StateError('disposed'));
      expect(await guards.mayLeave(), isTrue);
      expect(othersAsked, 1);
    });

    test('a guard that throws does not override a no below it', () async {
      final guards = LeaveGuards();
      guards.register(() async => false);
      guards.register(() async => throw StateError('disposed'));
      expect(await guards.mayLeave(), isFalse);
    });

    // Two voice commands in a row: the second one comes while the page's
    // «Scartare le modifiche?» is still open. It waits for that answer
    // instead of opening a second dialog over the first.
    test('a jump that comes while the question is open shares its answer '
        'instead of asking again', () async {
      final guards = LeaveGuards();
      var asked = 0;
      final answer = Completer<bool>();
      guards.register(() {
        asked++;
        return answer.future;
      });

      final first = guards.mayLeave();
      final second = guards.mayLeave();
      await Future<void>.delayed(Duration.zero);
      expect(asked, 1);

      answer.complete(false);
      expect(await first, isFalse);
      expect(await second, isFalse);

      // Answered: the next jump is a new question.
      expect(await guards.mayLeave(), isFalse);
      expect(asked, 2);
    });
  });
}
