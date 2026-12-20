import 'package:brainiac_plus/core/utils/edit_history.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EditHistory', () {
    late DateTime now;
    EditHistory<String> history([String initial = '']) =>
        EditHistory(initial, clock: () => now);

    setUp(() => now = DateTime(2026, 12, 8, 10));

    test('undo goes back step by step to the start, redo comes back', () {
      final h = history();
      h.record('a');
      h.record('ab');
      expect(h.undo(), 'a');
      expect(h.undo(), '');
      expect(h.undo(), isNull);
      expect(h.redo(), 'a');
      expect(h.redo(), 'ab');
      expect(h.redo(), isNull);
    });

    test('keystrokes close together are one step; a pause opens a new one', () {
      final h = history();
      for (final v in ['c', 'ci', 'cia', 'ciao']) {
        h.record(v, typing: true);
        now = now.add(const Duration(milliseconds: 200));
      }
      now = now.add(const Duration(seconds: 2));
      h.record('ciao!', typing: true);
      expect(h.undo(), 'ciao');
      expect(h.undo(), '');
    });

    test('a space closes the word: the next one is its own step', () {
      final h = history();
      h.record('ciao', typing: true);
      h.record('ciao ', typing: true, closes: true);
      h.record('ciao m', typing: true);
      h.record('ciao mo', typing: true);
      expect(h.undo(), 'ciao ');
      expect(h.undo(), '');
    });

    test('a new edit after undo drops the redo', () {
      final h = history();
      h.record('a');
      h.undo();
      h.record('b');
      expect(h.canRedo, isFalse);
      expect(h.undo(), '');
    });

    test('reset starts over: nothing to undo', () {
      final h = history('FILE A');
      h.record('FILE A edited');
      h.reset('FILE B');
      expect(h.canUndo, isFalse);
      expect(h.undo(), isNull);
      expect(h.current, 'FILE B');
    });

    test('keeps at most [limit] steps back', () {
      final h = EditHistory<int>(0, limit: 3);
      for (var i = 1; i <= 10; i++) {
        h.record(i);
      }
      expect([h.undo(), h.undo(), h.undo(), h.undo()], [9, 8, 7, null]);
    });

    test('updateAll changes every step, back and forward', () {
      final h = history();
      h.record('x');
      h.record('xy');
      h.undo();
      h.updateAll((v) => v.toUpperCase());
      expect(h.current, 'X');
      expect(h.redo(), 'XY');
      h.undo();
      expect(h.undo(), '');
    });
  });

  group('typingStep', () {
    test('one letter added is typing, a space closes the word', () {
      expect(typingStep('cia', 'ciao'), (typing: true, closes: false));
      expect(typingStep('ciao', 'ciao '), (typing: true, closes: true));
      expect(typingStep('ciao', 'ciao\n'), (typing: true, closes: true));
    });

    test('a deletion is typing; a paste or a replacement is not', () {
      expect(typingStep('ciao', 'cia'), (typing: true, closes: false));
      expect(typingStep('', 'un blocco incollato'), (
        typing: false,
        closes: false,
      ));
      expect(typingStep('abc', 'xyz'), (typing: false, closes: false));
      expect(typingStep('ab', 'xb'), (typing: false, closes: false));
    });

    test('a letter typed in the middle is typing', () {
      expect(typingStep('cao', 'ciao'), (typing: true, closes: false));
    });
  });
}
