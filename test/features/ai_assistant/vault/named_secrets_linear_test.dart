// The gateway's third round, open item 1: the named-secret rules of
// scrubSecrets run on every result of `run` and `verify`, which has no size
// limit, and in the vault export, so each must take linear time on any
// text. The keyword rule grew every keyword to the whole word around it,
// and read the value after it from there: «token» glued 64 KiB long took
// 1.1 s, 1 MiB about 5 minutes. Each named rule gets the texts that hit it:
// its word glued to itself, and assignments in a row with no blank, whose
// values run on to the end of the text.
import 'package:brainiac_plus/features/ai_assistant/vault/vault_privacy.dart';
import 'package:flutter_test/flutter_test.dart';

/// [unit] repeated to [size] characters, about.
String Function(int size) repeated(String unit) =>
    (size) => unit * (size ~/ unit.length);

/// Hostile texts by name, one or more for each named rule.
final Map<String, String Function(int size)> hostile = {
  'keyword glued: token': repeated('token'),
  'keyword glued: TOKEN_': repeated('TOKEN_'),
  'keyword glued: api_key': repeated('api_key'),
  'keyword glued: secret-': repeated('secret-'),
  'keyword glued: Bearer': repeated('Bearer'),
  'keyword inside one word': (size) => 'x${'token' * (size ~/ 5)}y=1',
  'keyword assignments in a row: password=': repeated('password='),
  'keyword assignments in a row: token:': repeated('token:'),
  'keyword and a quote: secret="': repeated('secret="'),
  'capitals in a row: TOKEN=': repeated('TOKEN='),
  'capitals in a row: A=': repeated('A='),
  'assigned password names: db_pass=': repeated('db_pass='),
  'options glued: --token=': repeated('--token='),
  'options in a row: --password x': repeated('--password x'),
  'said secrets: password is ': repeated('password is '),
  'sql passwords: password ': repeated("password '"),
  'openssl: pass:': repeated('pass:'),
  'urls: a://b:': repeated('a://b:'),
  'bearer and a long value': (size) => 'Bearer ${'a' * size}',
  'a long word, then a password': (size) => '${'a' * size} password=hunter2xyz',
};

/// [run] on [what] takes less than three seconds: a linear rule needs well
/// under one, a quadratic one minutes, and a shared CI machine is slow.
void inLinearTime(String what, Object? Function() run) {
  final watch = Stopwatch()..start();
  run();
  expect(watch.elapsed, lessThan(const Duration(seconds: 3)), reason: what);
}

void main() {
  group('linear on 1 MiB', () {
    hostile.forEach((name, text) {
      test(name, () {
        // 64 KiB first: a quadratic rule fails there in seconds, not in the
        // minutes it would take on 1 MiB.
        for (final size in [64 << 10, 1 << 20]) {
          final input = text(size);
          for (final commandShapes in [false, true]) {
            inLinearTime(
              'scrubSecrets, $size, commandShapes: $commandShapes',
              () => scrubSecrets(input, commandShapes: commandShapes),
            );
          }
        }
      });
    });
  });

  test('a secret after a long word is still hidden', () {
    final out = scrubSecrets('${'a' * (1 << 20)} password=hunter2xyz');
    expect(out, isNot(contains('hunter2xyz')));
    expect(out, contains(secretPlaceholder));
  });

  test('a plain value ends at a blank, a quote, a comma or a semicolon', () {
    for (final stop in [' ', '"', "'", ',', ';']) {
      final out = scrubSecrets('password=hunter2xyz${stop}next=visible');
      expect(out, isNot(contains('hunter2xyz')), reason: stop);
      expect(out, contains('next=visible'), reason: stop);
    }
    final capitals = scrubSecrets('TOKEN=k8madeupvalue,next=visible');
    expect(capitals, isNot(contains('k8madeupvalue')));
    expect(capitals, isNot(contains('next=visible')), reason: r'\S+ goes on');
  });

  group('what the keyword rule hides, glued or not', () {
    for (final (text, secret) in [
      ('api_key=k1-made-up-value', 'k1-made-up-value'),
      ('"client_secret": "k2-made-up-value"', 'k2-made-up-value'),
      ('Authorization: Bearer k3madeupvalue0123', 'k3madeupvalue0123'),
      ('xtokenx=k4-made-up-value', 'k4-made-up-value'),
      ('password=password=k5-made-up-value', 'k5-made-up-value'),
      ('TOKEN_TOKEN=k6-made-up-value', 'k6-made-up-value'),
      ('mybearer k7madeupvalue0123', 'k7madeupvalue0123'),
    ]) {
      test(text, () {
        final out = scrubSecrets(text);
        expect(out, isNot(contains(secret)), reason: out);
      });
    }
  });
}
