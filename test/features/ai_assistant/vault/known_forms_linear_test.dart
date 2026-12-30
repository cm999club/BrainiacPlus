// Final review of review fixes 3, F1: the known secret forms run on every
// message to a model (hideKnownSecretForms, inside scrubSecretValues and
// scrubOutgoing, on the UI isolate) and on every MCP answer, so each must
// take linear time on any text. The JWT form once let a token start at every
// `eyJ` inside a base64url run and rescanned the run from each one: `_eyJ`
// repeated took about 5 s on 64 KiB and about 20 minutes on 1 MiB.
//
// Each form has its own hostile texts, built from its prefix and how its
// value repeats: glued, so every prefix is a start and the value runs on, or
// one character short at every start. The PEM rule, a hand-written scanner,
// has its own texts in vault_privacy_pem_test.dart.
import 'package:brainiac_plus/features/ai_assistant/services/outgoing_scrub.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_privacy.dart';
import 'package:flutter_test/flutter_test.dart';

/// [unit] repeated to [size] characters, about.
String Function(int size) repeated(String unit) =>
    (size) => unit * (size ~/ unit.length);

typedef HostileForm = ({
  String name,
  String sample,
  Map<String, String Function(int size)> texts,
});

/// One entry per known form: a [sample] only that form hides (it ties the
/// entry to its form), and its hostile texts by name. Every form also gets
/// its sample glued to the next by `_` ([hostileTexts]): thousands of
/// matches inside one word, which each grow to that whole word.
final List<HostileForm> forms = [
  (
    name: 'sk-',
    sample: 'sk-ant-api03-${'A1b2C3d4E5' * 3}',
    texts: {
      '_sk- glued': repeated('_sk-'),
      'one short': repeated('sk-${'a' * 19}.'),
    },
  ),
  (
    name: 'ghp_',
    sample: 'ghp_${'A1b2C3d4E5' * 3}',
    texts: {
      'ghp_ glued': repeated('ghp_'),
      'one short': repeated('ghp_${'a' * 19}.'),
    },
  ),
  (
    name: 'github_pat_',
    sample: 'github_pat_${'A1b2C3d4E5' * 3}',
    texts: {
      'github_pat_ glued': repeated('github_pat_'),
      'one short': repeated('.github_pat_${'a' * 19}'),
    },
  ),
  (
    name: 'GitLab',
    sample: 'glpat-${'A1b2C3d4E5' * 3}.01.0a1b2c3d4',
    texts: {
      'glpat- glued': repeated('glpat-'),
      'one short': repeated('.glpat-${'a' * 19}'),
      'dots': (size) => 'glpat-${'a' * 20}${'.' * size}',
      'parts': (size) => 'glpat-${'a' * 20}${'.a' * (size ~/ 2)}!',
    },
  ),
  (
    name: 'sbp_',
    sample: 'sbp_${'a1b2c3d4e5' * 4}',
    texts: {
      'sbp_ glued': repeated('sbp_'),
      'one short': repeated('.sbp_${'a' * 39}'),
    },
  ),
  (
    name: 'sb_secret_',
    sample: 'sb_secret_${'A1b2C3d4E5' * 3}',
    texts: {
      'sb_secret_ glued': repeated('sb_secret_'),
      'one short': repeated('.sb_secret_${'a' * 19}'),
    },
  ),
  (
    name: 'Meta',
    sample: 'EAAB${'A1b2C3d4E5' * 6}',
    texts: {
      'EAA glued': repeated('_EAA'),
      'one short': repeated('.EAA${'b' * 59}'),
      'a binary file': repeated('.EAA${'A' * 90}'),
    },
  ),
  (
    name: 'xoxb-',
    sample: 'xoxb-1234567890-abcdefghij',
    texts: {
      'xoxb- glued': repeated('xoxb-'),
      'one short': repeated('.xoxb-${'a' * 9}'),
    },
  ),
  (
    name: 'AKIA',
    sample: 'AKIAABCDEFGH23456789',
    texts: {
      'AKIA glued': repeated('AKIA'),
      'one short': repeated('.AKIA${'A' * 15}'),
    },
  ),
  (
    name: 'AIza',
    sample: 'AIza${'A1b2C3d4E5' * 3}A1b2C',
    texts: {
      '_AIza glued': repeated('_AIza'),
      'one short': repeated('.AIza${'a' * 34}'),
    },
  ),
  (
    name: 'age secret key',
    sample: 'AGE-SECRET-KEY-1${'QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L' * 2}'
        .substring(0, 16 + 58),
    texts: {
      'AGE-SECRET-KEY-1 glued': repeated('AGE-SECRET-KEY-1'),
      'one short': repeated('AGE-SECRET-KEY-1${'q' * 57}.'),
    },
  ),
  (
    name: 'JWT',
    sample: 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnbmF0dXJlX3ZhbHVl',
    texts: {
      '_eyJ glued': repeated('_eyJ'),
      '-eyJ glued': repeated('-eyJ'),
      'eyJ with one segment': repeated('.eyJaaaaa'),
      'one dot, then a long run': (size) => '.eyJaaaaa.${'b' * size}',
      'a run without a dot': repeated(' eyJ${'a' * 64}'),
    },
  ),
  (
    name: 'Slack webhook',
    sample: 'https://hooks.slack.com/services/T0000/B0000/XXXXXXXXXXXX',
    texts: {
      'glued': repeated('hooks.slack.com/services/'),
      'one short': repeated('https://hooks.slack.com/services/.'),
    },
  ),
];

/// The hostile texts of [f]: its own, and its sample glued by `_`.
Map<String, String Function(int size)> hostileTexts(HostileForm f) => {
  ...f.texts,
  'samples in one word': repeated('${f.sample}_'),
};

/// [run] on [what] takes less than three seconds, on a slow machine too: a
/// quadratic rule takes minutes.
void inLinearTime(String what, Object? Function() run) {
  final watch = Stopwatch()..start();
  run();
  expect(watch.elapsed, lessThan(const Duration(seconds: 3)), reason: what);
}

void main() {
  test('every known form has hostile texts of its own', () {
    for (final form in debugKnownSecretForms) {
      final owners = [
        for (final f in forms)
          if (form.hasMatch(f.sample)) f.name,
      ];
      expect(owners, hasLength(1), reason: form.pattern);
    }
    expect(forms, hasLength(debugKnownSecretForms.length));
  });

  group('linear on 1 MiB', () {
    for (final f in forms) {
      hostileTexts(f).forEach((name, text) {
        test('${f.name}: $name', () {
          final form = debugKnownSecretForms.singleWhere(
            (r) => r.hasMatch(f.sample),
          );
          // 64 KiB first: a quadratic form fails there in seconds, not in
          // the minutes it would take on 1 MiB.
          for (final size in [64 << 10, 1 << 20]) {
            final input = text(size);
            inLinearTime(
              'the form alone, $size',
              () => form.allMatches(input).length,
            );
            inLinearTime(
              'hideKnownSecretForms, $size',
              () => hideKnownSecretForms(input),
            );
            inLinearTime(
              'scrubSecretValues, $size',
              () => scrubSecretValues(input, known: const []),
            );
            inLinearTime(
              'scrubOutgoing, $size',
              () => scrubOutgoing(input, known: const []),
            );
          }
        });
      });
    }
  });

  group('a JWT is still hidden', () {
    const jwt = 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnbmF0dXJlX3ZhbHVl';
    for (final text in [
      jwt,
      'Authorization: Bearer $jwt',
      'token="$jwt"',
      "jwt: '$jwt'",
      'access_token=$jwt&x=1',
      'jwt:$jwt',
      '($jwt)',
      'https://example.com/cb#id_token=$jwt',
      '{"token":"$jwt"}',
    ]) {
      test(text, () {
        final out = hideKnownSecretForms(text);
        expect(out, isNot(contains('eyJzdWIiOiIxIn0')));
        expect(out, contains(secretPlaceholder));
      });
    }
  });
}
