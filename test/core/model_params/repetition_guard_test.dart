import 'dart:math';

import 'package:brainiac_plus/core/model_params/repetition_guard.dart';
import 'package:flutter_test/flutter_test.dart';

/// [n] characters of varied text: letters and digits with a word break now
/// and then, from a seeded generator (so it is the same on every run).
String _varied(int n, {int seed = 1}) {
  final r = Random(seed);
  const alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';
  final out = StringBuffer();
  while (out.length < n) {
    final word = List.generate(
      3 + r.nextInt(7),
      (_) => alphabet[r.nextInt(alphabet.length)],
    ).join();
    out.write(r.nextInt(6) == 0 ? '$word\n' : '$word ');
  }
  return out.toString().substring(0, n);
}

/// Feeds [text] to a fresh guard in chunks of [chunk] characters and says
/// after how many characters it tripped, or null if it never did.
int? _trippedAt(String text, {int chunk = 1, int? limit}) {
  final guard = RepetitionGuard();
  var fed = 0;
  while (fed < text.length) {
    final end = min(fed + chunk, text.length);
    final tripped = guard.add(text.substring(fed, end));
    fed = end;
    if (tripped) return fed;
    if (limit != null && fed >= limit) break;
  }
  return null;
}

void main() {
  final block = _varied(512, seed: 7);

  group('a stretch of 512 characters that comes back', () {
    test('512 × 3 trips', () {
      expect(RepetitionGuard().add(block * 3), isTrue);
    });

    test('× 2 does not', () {
      expect(RepetitionGuard().add(block * 2), isFalse);
      expect(_trippedAt(block * 2 + _varied(2000, seed: 9)), isNull);
    });

    test('is seen as it arrives, at the first check after the third copy', () {
      // Checks run every 256 new characters; 3 × 512 = 6 × 256.
      expect(_trippedAt(block * 3), 1536);
    });

    test('is seen whatever the size of the deltas', () {
      for (final size in [1, 3, 17, 100, 255, 256, 300, 1000]) {
        expect(
          _trippedAt(block * 4, chunk: size),
          isNotNull,
          reason: 'chunks of $size',
        );
      }
    });

    test('is seen after text that was not a loop, at the next check once '
        'three copies are in', () {
      final head = _varied(3000, seed: 3);
      // A loop that goes on: the third copy is in the window by the check
      // after it ends, whatever the alignment.
      expect(_trippedAt(head + block * 4), isNotNull);
      expect(_trippedAt(head + block * 2), isNull);
    });

    test('stays tripped: the stream is already cancelled', () {
      final guard = RepetitionGuard();
      expect(guard.add(block * 3), isTrue);
      expect(guard.add('anything else'), isTrue);
      expect(guard.add(''), isTrue);
    });

    test('an empty delta changes nothing', () {
      final guard = RepetitionGuard();
      expect(guard.add(''), isFalse);
      expect(guard.add(block * 2), isFalse);
      expect(guard.add(''), isFalse);
    });

    test('a short loop is a loop too, once it has run long enough', () {
      expect(_trippedAt('abcabcabc' * 400, chunk: 40), isNotNull);
      expect(
        _trippedAt('I will now check the file. ' * 100, chunk: 9),
        isNotNull,
      );
    });
  });

  group('what does not count', () {
    test('whitespace-heavy stretch does not count', () {
      expect(_trippedAt('\n' * 5000, chunk: 50), isNull);
      expect(_trippedAt(' ' * 5000, chunk: 50), isNull);
      // Punctuation and symbols too: a rule, a table border, an ellipsis.
      expect(_trippedAt('-' * 5000, chunk: 50), isNull);
      expect(_trippedAt('=*' * 3000, chunk: 50), isNull);
      expect(_trippedAt('│ ' * 3000, chunk: 50), isNull);
      // Mostly padding around a little text.
      final padded = ('word${' ' * 508}') * 6;
      expect(padded.length, 6 * 512);
      expect(_trippedAt(padded, chunk: 64), isNull);
    });

    test('the line is «more than half»: exactly half still counts', () {
      // 256 letters + 256 spaces, three times: counted, trips.
      final half =
          _varied(256, seed: 4).replaceAll(RegExp(r'\s'), 'x') + ' ' * 256;
      expect(half.length, 512);
      expect(RepetitionGuard().add(half * 3), isTrue);
      // 255 letters + 257 spaces: more than half, never counted.
      final more =
          _varied(255, seed: 4).replaceAll(RegExp(r'\s'), 'x') + ' ' * 257;
      expect(more.length, 512);
      expect(RepetitionGuard().add(more * 3), isFalse);
    });

    test('100 000 varied chars never trip', () {
      for (final seed in [1, 2, 3]) {
        expect(
          _trippedAt(_varied(100000, seed: seed), chunk: 23),
          isNull,
          reason: 'seed $seed',
        );
      }
    });

    test('code with a lot of structure but no 512-character twin does not '
        'trip', () {
      final lines = [
        for (var i = 0; i < 600; i++)
          'final value$i = compute($i, "item-$i") + offset$i;',
      ].join('\n');
      expect(lines.length, greaterThan(20000));
      expect(_trippedAt(lines, chunk: 31), isNull);
    });

    test('a delta bigger than the whole window is read once, and its last '
        'part is what counts', () {
      expect(RepetitionGuard().add(_varied(50000, seed: 5)), isFalse);
      expect(
        RepetitionGuard().add(_varied(20000, seed: 5) + block * 5),
        isTrue,
      );
    });
  });

  group('the window', () {
    test('holds the last 12 000 characters: a loop longer than a third of '
        'it is not seen, a shorter one is', () {
      final long = _varied(6000, seed: 11); // 3 × 6 000 > 12 000
      expect(_trippedAt(long * 4, chunk: 97), isNull);
      final shorter = _varied(4000, seed: 11);
      expect(_trippedAt(shorter * 4, chunk: 97), isNotNull);
    });

    test('the thresholds are the documented ones', () {
      expect(kRepetitionWindow, 12000);
      expect(kRepetitionStretch, 512);
      expect(kRepetitionEvery, 256);
      expect(kRepetitionCopies, 3);
    });
  });

  group('reasoning and answer add up', () {
    test('a stretch said twice in the reasoning and once in the answer is '
        'a loop', () {
      final guard = RepetitionGuard();
      var tripped = false;
      // The reasoning, delta by delta…
      for (var i = 0; i < 2; i++) {
        for (var j = 0; j < block.length; j += 40) {
          tripped |= guard.add(block.substring(j, min(j + 40, block.length)));
        }
      }
      expect(tripped, isFalse);
      // …then the answer takes it up again, and goes on a little: the check
      // that follows the third copy sees it.
      final again = block + block.substring(0, 300);
      for (var j = 0; j < again.length; j += 40) {
        tripped |= guard.add(again.substring(j, min(j + 40, again.length)));
      }
      expect(tripped, isTrue);
    });
  });
}
