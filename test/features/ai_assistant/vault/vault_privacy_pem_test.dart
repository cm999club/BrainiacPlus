// Review fixes 3, H7: one PEM private-key rule for the vault and both
// filters, whatever the spaces, the indentation or the line breaks, in
// linear time. The cases live in gateway/contract/pem_cases.json, which the
// Go gateway's front_test.go reads too: the two layers cannot drift apart.
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/outgoing_scrub.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_privacy.dart';
import 'package:flutter_test/flutter_test.dart';

typedef PemCase = ({
  String name,
  String input,
  List<String> hidden,
  List<String> kept,
});

List<PemCase> readPemCases() {
  final doc =
      jsonDecode(File('gateway/contract/pem_cases.json').readAsStringSync())
          as Map<String, dynamic>;
  return [
    for (final c in (doc['cases'] as List).cast<Map<String, dynamic>>())
      (
        name: c['name'] as String,
        input: c['input'] as String,
        hidden: (c['hidden'] as List).cast<String>(),
        kept: (c['kept'] as List).cast<String>(),
      ),
  ];
}

/// What [out] still shows of [secret]: [secret] itself when it is shorter
/// than 20 characters, else any 20 characters of it in a row; null when
/// nothing.
String? survivorOf(String secret, String out) {
  const window = 20;
  if (secret.length < window) return out.contains(secret) ? secret : null;
  for (var i = 0; i + window <= secret.length; i++) {
    final piece = secret.substring(i, i + window);
    if (out.contains(piece)) return piece;
  }
  return null;
}

/// What the vault's own pass may hide besides: base64 or hexadecimal of 32
/// characters or more that looks random, such as a public key's.
final RegExp _randomLookingRun = RegExp(r'[A-Za-z0-9+/_-]{32}');

void main() {
  final cases = readPemCases();
  final filters = <String, String Function(String)>{
    'hideKnownSecretForms': hideKnownSecretForms,
    'scrubSecretValues': (t) => scrubSecretValues(t, known: const []),
    'scrubOutgoing': (t) => scrubOutgoing(t, known: const []),
  };

  test('the shared fixture has both kinds of case', () {
    expect(cases.where((c) => c.hidden.isNotEmpty), isNotEmpty);
    expect(cases.where((c) => c.hidden.isEmpty), isNotEmpty);
  });

  group('shared PEM cases', () {
    for (final c in cases) {
      test(c.name, () {
        filters.forEach((name, filter) {
          final out = filter(c.input);
          for (final secret in c.hidden) {
            expect(survivorOf(secret, out), isNull, reason: '$name: $out');
          }
          for (final text in c.kept) {
            expect(out, contains(text), reason: name);
          }
        });
        // The vault hides at least what the rule hides; of what must stay,
        // its «looks random» pass may also take a public key's base64, so
        // it keeps the rest: the BEGIN line and the text after the block.
        final vault = scrubSecrets(c.input);
        for (final secret in c.hidden) {
          expect(survivorOf(secret, vault), isNull, reason: vault);
        }
        if (c.hidden.isEmpty) {
          for (final text in c.kept) {
            if (_randomLookingRun.hasMatch(text)) continue;
            expect(vault, contains(text), reason: 'scrubSecrets');
          }
        }
      });
    }
  });

  // Final review, M46: the whole-block rule reads at most 64 KiB between the
  // header lines and the END. Generated here and in the Go gateway's
  // TestRedactPEMWholeBlockLimit, the same way, rather than written in the
  // fixture: a body on one line is hidden up to the limit and not one
  // character past it (the line rule needs line breaks), while a key in
  // lines past the limit is still hidden whole, line by line.
  group('the 64 KiB limit of a whole block', () {
    const line =
        'MIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQBYARZG7vpT4Nl+';
    const begin = '-----BEGIN PRIVATE KEY-----';
    const end = '-----END PRIVATE KEY-----';

    /// A key on one line whose body, from the BEGIN dashes to the END, is
    /// [length] characters: a blank and 64 of base64, again and again, and a
    /// blank last.
    String oneLine(int length) {
      final runs = ' $line' * (length ~/ (line.length + 1) + 1);
      return 'chiave: $begin${runs.substring(0, length - 1)} $end fine.';
    }

    test('64 KiB on one line: hidden', () {
      final input = oneLine(64 * 1024);
      for (final out in [
        hideKnownSecretForms(input),
        scrubSecretValues(input, known: const []),
        scrubOutgoing(input, known: const []),
      ]) {
        expect(out, 'chiave: $secretPlaceholder fine.');
      }
    });

    test('one character past it on one line: nothing hidden', () {
      final input = oneLine(64 * 1024 + 1);
      expect(hideKnownSecretForms(input), input);
      expect(scrubSecretValues(input, known: const []), input);
      expect(scrubOutgoing(input, known: const []), input);
    });

    test('past it in lines: hidden whole, line by line', () {
      final input = 'chiave:\n$begin\n${'$line\n' * 1100}$end\nfine.';
      expect(input.length, greaterThan(70000));
      expect(hideKnownSecretForms(input), 'chiave:\n$secretPlaceholder\nfine.');
    });
  });

  group('under a second on 1 MiB', () {
    const line =
        'MIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQBYARZG7vpT4Nl+';
    final short = line.substring(0, 16);
    String mib(String unit) => unit * ((1 << 20) ~/ unit.length);
    final inputs = {
      'a chain of headers': mib('-----BEGIN PRIVATE KEY-----\nX: y'),
      'BEGIN lines without END': mib('-----BEGIN PRIVATE KEY-----\n$short\n'),
      'one BEGIN, then base64 without END':
          '-----BEGIN PRIVATE KEY-----\n${mib('$line\n')}',
      'sparse END lines': mib(
        '${'-----BEGIN PRIVATE KEY-----\n$short\n' * 50}'
        '-----END PRIVATE KEY-----\n',
      ),
      'base64 without a header': mib('$line\n'),
    };
    inputs.forEach((name, input) {
      test(name, () {
        final watch = Stopwatch()..start();
        hideKnownSecretForms(input);
        expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      });
    });

    test('the vault too, on the chain of headers', () {
      final watch = Stopwatch()..start();
      scrubSecrets(inputs['a chain of headers']!);
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });
  });
}
