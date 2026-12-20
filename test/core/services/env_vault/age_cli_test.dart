import 'dart:convert';

import 'package:brainiac_plus/core/services/env_vault/age_cli.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/age_copy_fixture.dart';

/// Shape-valid fakes: 58 characters of the Bech32 alphabet. Not real keys.
final _secret = 'AGE-SECRET-KEY-1${'QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L' * 2}'
    .substring(0, 74);
final _public = 'age1${'qpzry9x8gf2tvdw0s3jn54khce6mua7l' * 2}'.substring(
  0,
  62,
);

/// A runner that records and answers [reply].
class _Age {
  _Age([AgeResult? reply])
    : reply = reply ?? const AgeResult(exitCode: 0, stdout: [], stderr: '');

  AgeResult reply;
  final calls = <(String, List<String>, List<int>?)>[];

  Future<AgeResult> call(
    String executable,
    List<String> args, {
    List<int>? input,
  }) async {
    calls.add((executable, args, input));
    return reply;
  }
}

AgeResult _out(String text) =>
    AgeResult(exitCode: 0, stdout: utf8.encode(text), stderr: '');

void main() {
  test('the fakes have the right shape', () {
    expect(_secret, hasLength(74));
    expect(_public, hasLength(62));
  });

  group('invocations', () {
    test('installed: age --version', () async {
      final age = _Age();
      expect(await AgeCli(age.call).installed(), isTrue);
      expect(age.calls.single.$1, 'age');
      expect(age.calls.single.$2, ['--version']);
      age.reply = const AgeResult(exitCode: 127, stdout: [], stderr: '');
      expect(await AgeCli(age.call).installed(), isFalse);
    });

    test('keygen parses age-keygen', () async {
      final text =
          '# created: 2026-11-23T22:00:00+01:00\n'
          '# public key: $_public\n'
          '$_secret\n';
      final age = _Age(_out(text));
      final id = await AgeCli(age.call).keygen();
      expect(id.secretKey, _secret);
      expect(id.recipient, _public);
      expect(id.fileText, text);
      expect(age.calls.single.$1, 'age-keygen');
      expect(age.calls.single.$2, isEmpty);
    });

    test('recipientOf: age-keygen -y, the key on stdin only', () async {
      final age = _Age(_out('$_public\n'));
      final identity = '$_secret\n';
      expect(await AgeCli(age.call).recipientOf(identity), _public);
      final (exe, args, input) = age.calls.single;
      expect(exe, 'age-keygen');
      expect(args, ['-y']);
      expect(utf8.decode(input!), identity);
      expect(args.join(' '), isNot(contains('AGE-SECRET')));
    });

    test('encrypt: age -e -a -r, the plaintext on stdin only', () async {
      final age = _Age(_out('-----BEGIN AGE ENCRYPTED FILE-----\nx\n'));
      final text = await AgeCli(
        age.call,
      ).encrypt(_public, utf8.encode('K=sk-test-0001\n'));
      expect(text, startsWith('-----BEGIN AGE ENCRYPTED FILE-----'));
      final (exe, args, input) = age.calls.single;
      expect(exe, 'age');
      expect(args, ['-e', '-a', '-r', _public]);
      expect(utf8.decode(input!), 'K=sk-test-0001\n');
      expect(args.join(' '), isNot(contains('sk-test-0001')));
    });

    test('encrypt refuses a recipient that is not one, before running', () {
      final age = _Age();
      expect(
        () => AgeCli(age.call).encrypt('-o /etc/x', const [1]),
        throwsArgumentError,
      );
      expect(age.calls, isEmpty);
    });

    test('decrypt: age -d -i PATH, the ciphertext on stdin', () async {
      final age = _Age(_out('K=v\n'));
      final plain = await AgeCli(
        age.call,
      ).decrypt('/home/x/.brainiac/env_vault/brainiac-env-key.txt', [9, 9]);
      expect(utf8.decode(plain), 'K=v\n');
      final (exe, args, input) = age.calls.single;
      expect(exe, 'age');
      expect(args, [
        '-d',
        '-i',
        '/home/x/.brainiac/env_vault/brainiac-env-key.txt',
      ]);
      expect(input, [9, 9]);
    });
  });

  group('errors', () {
    test('127 is AgeMissing', () {
      final age = _Age(
        const AgeResult(exitCode: 127, stdout: [], stderr: 'no age'),
      );
      expect(
        () => AgeCli(age.call).decrypt('/k', const []),
        throwsA(isA<AgeMissing>()),
      );
    });

    test('no identity matched is AgeNoMatch', () {
      final age = _Age(
        const AgeResult(
          exitCode: 1,
          stdout: [],
          stderr:
              'age: error: no identity matched any of the recipients\n'
              'age: report unexpected or unhelpful errors at https://filippo.io/age/report\n',
        ),
      );
      expect(
        () => AgeCli(age.call).decrypt('/k', const []),
        throwsA(isA<AgeNoMatch>()),
      );
    });

    test('anything else is AgeFailed with the first line, key hidden', () {
      final age = _Age(
        AgeResult(
          exitCode: 1,
          stdout: const [],
          stderr: '\nage: error: bad key $_secret here\nmore\n',
        ),
      );
      expect(
        () => AgeCli(age.call).decrypt('/k', const []),
        throwsA(
          isA<AgeFailed>().having(
            (e) => e.line,
            'line',
            'age: error: bad key $kAgeKeyHidden here',
          ),
        ),
      );
    });

    test('keygen without a key in its output fails', () {
      final age = _Age(_out('# nothing\n'));
      expect(() => AgeCli(age.call).keygen(), throwsA(isA<AgeFailed>()));
    });

    test('recipientOf without a public key fails', () {
      final age = _Age(_out('boh\n'));
      expect(
        () => AgeCli(age.call).recipientOf('$_secret\n'),
        throwsA(isA<AgeFailed>()),
      );
    });
  });

  group('shapes', () {
    test('isAgeSecretKey', () {
      expect(isAgeSecretKey(_secret), isTrue);
      expect(isAgeSecretKey(_secret.toLowerCase()), isFalse);
      expect(isAgeSecretKey(_secret.substring(0, 73)), isFalse);
      for (final bad in ['B', 'I', 'O', '1']) {
        expect(
          isAgeSecretKey('${_secret.substring(0, 73)}$bad'),
          isFalse,
          reason: bad,
        );
      }
    });

    test('isAgeRecipient', () {
      expect(isAgeRecipient(_public), isTrue);
      expect(isAgeRecipient(_public.toUpperCase()), isFalse);
      expect(isAgeRecipient('age1short'), isFalse);
    });

    test('secretKeyLineIn trims and upper-cases', () {
      expect(secretKeyLineIn('  $_secret  \n'), _secret);
      expect(secretKeyLineIn('# x\n${_secret.toLowerCase()}\n'), _secret);
      expect(secretKeyLineIn('$_public\n'), isNull);
      expect(secretKeyLineIn(''), isNull);
    });

    test('hideAgeSecretKeys hides keys in any case, keeps public ones', () {
      expect(
        hideAgeSecretKeys('a $_secret b ${_secret.toLowerCase()} $_public'),
        'a $kAgeKeyHidden b $kAgeKeyHidden $_public',
      );
      expect(hideAgeSecretKeys('nothing here'), 'nothing here');
    });

    // Review of 7a8aa9c6, P4: the first line alone let a .env through.
    group('isAgeFile reads the whole shape', () {
      test('an age file and its armor are age files', () {
        expect(isAgeFile(ageBinaryCopy()), isTrue);
        expect(isAgeFile(utf8.encode(ageArmoredCopy())), isTrue);
        // CRLF armor, and two stanzas.
        expect(
          isAgeFile(utf8.encode(ageArmoredCopy().replaceAll('\n', '\r\n'))),
          isTrue,
        );
        final two = utf8
            .decode(ageBinaryCopy(payload: 0), allowMalformed: true)
            .replaceFirst('--- ', '-> X25519 ${'A' * 43}\n${'B' * 43}\n--- ');
        expect(
          isAgeFile([...utf8.encode(two), ...ageBinaryCopy().skip(200)]),
          isTrue,
        );
      });

      test('the header followed by text is not one', () {
        const env = 'ANTHROPIC_API_KEY=sk-ant-made-up-0123456789\nB=2\n';
        expect(isAgeFile(ageHeaderThenPlain(env)), isFalse);
        expect(
          isAgeFile(utf8.encode(armorAge(ageHeaderThenPlain(env)))),
          isFalse,
        );
        // Armor around the .env itself, and the armor line then the .env.
        expect(isAgeFile(utf8.encode(armorAge(utf8.encode(env)))), isFalse);
        expect(
          isAgeFile(utf8.encode('-----BEGIN AGE ENCRYPTED FILE-----\n$env')),
          isFalse,
        );
        expect(isAgeFile(utf8.encode('age-encryption.org/v1\n$env')), isFalse);
      });

      // Review of 90b28ea0, publish-p4-padding: random bytes next to the .env
      // brought the share of text under the bar. Ciphertext never holds 24
      // printable bytes in a row; a .env does.
      test('the .env next to random bytes is not one', () {
        const env =
            'ANTHROPIC_API_KEY=sk-ant-made-up-0123456789abcdef\n'
            'OPENAI_API_KEY=sk-made-up-0123456789abcdef0123\n';
        final noise = ageBinaryCopy(seed: 3, payload: env.length).skip(168);
        final header = ageBinaryCopy(payload: 0);
        expect(isAgeFile([...header, ...utf8.encode(env), ...noise]), isFalse);
        expect(isAgeFile([...header, ...noise, ...utf8.encode(env)]), isFalse);
        expect(
          isAgeFile(
            utf8.encode(armorAge([...header, ...utf8.encode(env), ...noise])),
          ),
          isFalse,
        );
        // Real-shaped copies, short and long, still are.
        for (final size in [32, 96, 4096, 70000]) {
          expect(
            isAgeFile(ageBinaryCopy(seed: size, payload: size)),
            isTrue,
            reason: '$size',
          );
        }
      });

      test('a header that is not age\'s is not one', () {
        final good = utf8.decode(
          ageBinaryCopy(payload: 0),
          allowMalformed: true,
        );
        for (final header in [
          good.replaceFirst('age-encryption.org/v1', 'age-encryption.org/v2'),
          good.replaceFirst('--- ', '-- '),
          good.replaceFirst(RegExp(r'--- .*\n'), '--- short\n'),
          good.replaceFirst(RegExp(r'-> X25519 .*\n'), ''),
          // No stanza at all: the version line, then the MAC.
          good.replaceFirst(RegExp(r'-> X25519 .*\n[A-Za-z0-9+/]*\n'), ''),
          good.replaceFirst(
            RegExp(r'\n[A-Za-z0-9+/]{43}\n--- '),
            '\n${'A' * 70}\n--- ',
          ),
        ]) {
          expect(
            isAgeFile([...utf8.encode(header), ...ageBinaryCopy().skip(150)]),
            isFalse,
            reason: header,
          );
        }
        // Too short to hold a nonce and a tag.
        expect(isAgeFile(ageBinaryCopy(payload: 20)), isFalse);
        // Armor with a line that is not 64 columns before the last.
        final armor = ageArmoredCopy().split('\n');
        armor[1] = armor[1].substring(0, 60);
        expect(isAgeFile(utf8.encode(armor.join('\n'))), isFalse);
      });
    });

    test('looksLikeAgeFile', () {
      expect(
        looksLikeAgeFile(utf8.encode('age-encryption.org/v1\n-> X25519 x\n')),
        isTrue,
      );
      expect(
        looksLikeAgeFile(utf8.encode('-----BEGIN AGE ENCRYPTED FILE-----\n')),
        isTrue,
      );
      expect(looksLikeAgeFile(utf8.encode('KEY=value\n')), isFalse);
      expect(looksLikeAgeFile(const []), isFalse);
    });
  });

  group('runAgeProcess', () {
    test('a real program gets the bytes and gives them back', () async {
      final r = await runAgeProcess('cat', const [], input: const [1, 2, 3]);
      expect(r.exitCode, 0);
      expect(r.stdout, [1, 2, 3]);
    });

    test('without input stdin closes at once', () async {
      final r = await runAgeProcess('cat', const []);
      expect(r.exitCode, 0);
      expect(r.stdout, isEmpty);
    });

    test('a missing program is 127', () async {
      final r = await runAgeProcess('no-such-age-here', const []);
      expect(r.exitCode, 127);
    });

    test('appAge spawns nothing under flutter test', () async {
      final r = await appAge('age', const ['--version']);
      expect(r.exitCode, 127);
    });
  });
}
