import 'package:brainiac_plus/core/model_params/token_limit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TokenLimit', () {
    test('a limit compares by its number, «no limit» by being it', () {
      expect(const TokenLimit.limited(8192), const TokenLimit.limited(8192));
      expect(
        const TokenLimit.limited(8192).hashCode,
        const TokenLimit.limited(8192).hashCode,
      );
      expect(
        const TokenLimit.limited(8192),
        isNot(const TokenLimit.limited(4096)),
      );
      expect(TokenLimit.unlimited, TokenLimit.unlimited);
      expect(TokenLimit.unlimited.hashCode, TokenLimit.unlimited.hashCode);
      expect(TokenLimit.unlimited, isNot(const TokenLimit.limited(8192)));
    });

    test('tokens is null only when there is no limit', () {
      expect(const TokenLimit.limited(600).tokens, 600);
      expect(const TokenLimit.limited(600).isUnlimited, isFalse);
      expect(TokenLimit.unlimited.tokens, isNull);
      expect(TokenLimit.unlimited.isUnlimited, isTrue);
    });

    test('doubled doubles a limit and leaves no limit alone', () {
      expect(
        const TokenLimit.limited(600).doubled(),
        const TokenLimit.limited(1200),
      );
      expect(TokenLimit.unlimited.doubled(), TokenLimit.unlimited);
    });

    test('writes the number, or the marker «unlimited»', () {
      expect(const TokenLimit.limited(4096).toJson(), 4096);
      expect(TokenLimit.unlimited.toJson(), 'unlimited');
    });

    test('says what it is when printed', () {
      expect(const TokenLimit.limited(64).toString(), '64 token');
      expect(TokenLimit.unlimited.toString(), 'nessun limite');
    });

    group('parse', () {
      const fallback = TokenLimit.limited(8192);
      TokenLimit parse(Object? raw) =>
          TokenLimit.parse(raw, fallback: fallback, min: 64, max: 262144);

      test('reads a whole number in range', () {
        expect(parse(64), const TokenLimit.limited(64));
        expect(parse(262144), const TokenLimit.limited(262144));
        expect(parse(1000.0), const TokenLimit.limited(1000));
      });

      test('reads the written marker, and only that', () {
        expect(parse('unlimited'), TokenLimit.unlimited);
        for (final other in ['none', 'server', 'Unlimited', '', 'infinite']) {
          expect(parse(other), fallback, reason: other);
        }
      });

      test('null, a wrong type or a number out of range is the fallback, '
          'never «no limit»', () {
        for (final bad in <Object?>[
          null,
          true,
          'abc',
          <Object?>[],
          <String, Object?>{},
          1.5,
          -1,
          0,
          63,
          262145,
          double.nan,
          double.infinity,
        ]) {
          expect(parse(bad), fallback, reason: '$bad');
        }
      });
    });
  });
}
