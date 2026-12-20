// Review fixes 3, H1 (regress-1, regress-2, links-3): the text the person
// typed reaches the model whole, except real secrets; tool results keep the
// short-value rule.
import 'dart:io';

import 'package:brainiac_plus/core/gateway/gateway_client.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show authoredContextFor;
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/ai_assistant/services/cloud_key_scrubber.dart';
import 'package:brainiac_plus/features/ai_assistant/services/outgoing_scrub.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_privacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// Shape-valid fake age key, not a real one.
final _age = 'AGE-SECRET-KEY-1${'QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L' * 2}'
    .substring(0, 'AGE-SECRET-KEY-1'.length + 58);

final _antKey = 'sk-ant-api03-${'A1b2C3d4E5' * 9}${'x' * 5}';
const _pem =
    '-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAA\n'
    '-----END OPENSSH PRIVATE KEY-----';

String scrubOutgoingNoKnown(String t) => scrubOutgoing(t, known: const []);

void main() {
  late String? Function() previousHome;
  late Directory base;
  late Directory home;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    base = Directory.systemTemp.createTempSync('typed_scrub');
    home = Directory('${base.path}/home')..createSync();
    previousHome = appHomeDir;
    appHomeDir = () => home.path;
  });
  tearDown(() {
    appHomeDir = previousHome;
    base.deleteSync(recursive: true);
  });

  group('looksLikeCloudKey', () {
    test('real shapes', () {
      expect(looksLikeCloudKey(_antKey), isTrue);
      expect(looksLikeCloudKey('sk-proj-${'a1B2' * 10}'), isTrue);
      expect(looksLikeCloudKey('AIza${'a1B2c3D4e5' * 3}a1B2c'), isTrue);
      expect(
        looksLikeCloudKey('aB3dE5gH7jK9mN1pQ3sT5vW7yZ9bD2fH4jL6nP8r'),
        isTrue,
      );
    });

    test('dummies', () {
      for (final v in [
        'lm-studio',
        'changeme',
        'ollama',
        'your-openai-key-here',
        'sk-xxxx',
        'abcdefghijklmnopqrstuvwxyzabcdefghijklmn',
      ]) {
        expect(looksLikeCloudKey(v), isFalse, reason: v);
      }
    });
  });

  group('scrubSecretValues', () {
    const kept = [
      'OPENAI_API_KEY = os.getenv("OPENAI_API_KEY")',
      'os.environ["OPENAI_API_KEY"]',
      'ANTHROPIC_API_KEY = ENV.fetch("ANTHROPIC_API_KEY")',
      'const k = process.env.OPENAI_API_KEY',
      '    OPENAI_API_KEY = os.getenv("OPENAI_API_KEY")',
      'OPENAI_API_KEY=your-openai-key-here',
      'OPENAI_API_KEY=<la tua chiave>',
      'commit 0123456789abcdef0123456789abcdef01234567',
      'sha256 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
    ];
    for (final line in kept) {
      test('keeps: $line', () {
        expect(scrubSecretValues(line, known: const []), line);
      });
    }

    test('hides real secrets, idempotently', () {
      final token = newGatewayToken();
      final text =
          'a $token b $_age c $_antKey d\n$_pem\n'
          '-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA\n-----END RSA PRIVATE KEY-----';
      final once = scrubSecretValues(text, known: const []);
      for (final s in [token, _age, _antKey, 'MIIEowIBAAKCAQEA', 'b3BlbnNz']) {
        expect(once, isNot(contains(s)), reason: s);
      }
      expect(scrubSecretValues(once, known: const []), once);
    });

    test('an age key keeps its own placeholder', () {
      final out = scrubSecretValues(_age, known: const []);
      expect(out, isNot(contains(secretPlaceholder)));
      expect(out, isNot(contains(_age)));
    });

    test('hides the real .env value, keeps a dummy one and the path', () {
      final proj = Directory('${base.path}/lm-studio-app')..createSync();
      File('${proj.path}/.env').writeAsStringSync(
        'OPENAI_API_KEY=lm-studio\nANTHROPIC_API_KEY=$_antKey\n',
      );
      const rule = 'Il backend locale è lm-studio sulla porta 1234.';
      expect(
        scrubSecretValues(
          '${proj.path}\n$rule\nusa $_antKey',
          projectPath: proj.path,
          known: const [],
        ),
        '${proj.path}\n$rule\nusa [valore nascosto: ANTHROPIC_API_KEY]',
      );
      // Tool results keep the 8-character rule.
      expect(
        CloudKeyScrubber(proj.path).scrub('api_key: lm-studio'),
        'api_key: [valore nascosto: OPENAI_API_KEY]',
      );
      expect(
        CloudKeyScrubber(proj.path).scrub('OPENAI_API_KEY=lm-studio'),
        'OPENAI_API_KEY=[valore nascosto: OPENAI_API_KEY]',
      );
    });
  });

  test('scrubOutgoing hides a PEM block', () {
    final out = scrubOutgoing('x\n$_pem\ny', known: const []);
    expect(out, isNot(contains('b3BlbnNz')));
    expect(out, isNot(contains('BEGIN OPENSSH')));
  });

  test('hideKnownSecretForms leaves shas alone', () {
    const sha = 'commit 0123456789abcdef0123456789abcdef01234567';
    expect(hideKnownSecretForms(sha), sha);
    expect(hideKnownSecretForms('k $_antKey'), 'k $secretPlaceholder');
  });

  group('the PEM form hides private key material only', () {
    const b = 'MIIEowIBAAKCAQEAu1SU1LfVLPHCozMxH2Mo4lgOEePzNm0t';
    const after = 'dopo il blocco resta tutto';
    String both(String t) => scrubSecretValues(t, known: const []);

    for (final (name, text) in [
      (
        'RSA',
        '-----BEGIN RSA PRIVATE KEY-----\n$b\n$b\n-----END RSA PRIVATE KEY-----',
      ),
      (
        'OPENSSH',
        '-----BEGIN OPENSSH PRIVATE KEY-----\r\n$b\r\n'
            '-----END OPENSSH PRIVATE KEY-----',
      ),
      ('truncated', '-----BEGIN PRIVATE KEY-----\n$b\n$b'),
      (
        'JSON escaped',
        '{"private_key": "-----BEGIN PRIVATE KEY-----\\n$b\\n$b\\n'
            '-----END PRIVATE KEY-----\\n", "x": 1}',
      ),
      (
        'legacy encrypted',
        '-----BEGIN RSA PRIVATE KEY-----\nProc-Type: 4,ENCRYPTED\n'
            'DEK-Info: AES-128-CBC,0123456789ABCDEF\n\n$b\n'
            '-----END RSA PRIVATE KEY-----',
      ),
      (
        'PGP',
        '-----BEGIN PGP PRIVATE KEY BLOCK-----\nVersion: GnuPG v2\n\n$b\n'
            '=abcd\n-----END PGP PRIVATE KEY BLOCK-----',
      ),
    ]) {
      test('hidden, text after survives: $name', () {
        for (final f in [both, scrubSecrets, scrubOutgoingNoKnown]) {
          final out = f('prima\n$text\n$after');
          expect(out, isNot(contains(b)), reason: name);
          expect(out, isNot(contains('PRIVATE KEY')), reason: name);
          expect(out, contains('prima'));
          expect(out, endsWith('\n$after'), reason: name);
        }
      });
    }

    for (final (name, text) in [
      (
        'rules line',
        'Mai committare file con -----BEGIN RSA PRIVATE KEY----- dentro.\n'
            'Regola due: rispondi in italiano.',
      ),
      (
        'typed question',
        'Il file inizia con -----BEGIN OPENSSH PRIVATE KEY----- ma ssh dice '
            'invalid format\nCosa sbaglio?',
      ),
      (
        'literals',
        'HEADER = "-----BEGIN PRIVATE KEY-----"\n'
            'FOOTER = "-----END PRIVATE KEY-----"',
      ),
      (
        'public key',
        '-----BEGIN PUBLIC KEY-----\n$b\n-----END PUBLIC KEY-----\n$after',
      ),
      (
        'certificate',
        '-----BEGIN CERTIFICATE-----\n$b\n-----END CERTIFICATE-----\n$after',
      ),
    ]) {
      test('kept: $name', () {
        for (final f in [both, scrubSecrets, scrubOutgoingNoKnown]) {
          final out = f(text);
          if (name == 'public key' || name == 'certificate') {
            // The vault's other rules may hide the base64 of a public key.
            expect(
              out,
              contains(
                '-----BEGIN ${name == 'public key' ? 'PUBLIC KEY' : 'CERTIFICATE'}-----',
              ),
            );
            expect(out, endsWith(after));
          } else {
            expect(out, text);
          }
        }
      });
    }
  });

  // Final review, minor 8: the chat's history went through scrubSecretValues
  // one message at a time without the token values, so each message read
  // the token files again. They are read once for the send.
  test('a chat send reads the token files once, however long the '
      'history', () async {
    /// The reads of the token files in one send: gatewayKnownSecrets asks
    /// for the app home once for each.
    Future<int> readsFor(int pairs) async {
      final h = ChatHarness.create(
        mode: AgentMode.chat,
        seed: [
          for (var i = 0; i < pairs; i++) ...[
            seedMessage('u$i', 'user', 'domanda $i'),
            seedMessage('a$i', 'assistant', 'risposta $i'),
          ],
        ],
      );
      addTearDown(h.dispose);
      await h.ready();
      var reads = 0;
      final home = appHomeDir;
      appHomeDir = () {
        if (StackTrace.current.toString().contains('gatewayKnownSecrets')) {
          reads++;
        }
        return home();
      };
      try {
        await h.chat.sendComposed('ciao');
        await h.until(() => h.llm.chatSystems.isNotEmpty);
      } finally {
        appHomeDir = home;
      }
      expect(h.llm.chatCalls.single.length, greaterThan(pairs));
      return reads;
    }

    final short = await readsFor(1);
    final long = await readsFor(5);
    expect(short, greaterThan(0));
    expect(long, short);
  });

  for (final mode in [AgentMode.agent, AgentMode.chat]) {
    test('wiring in ${mode.name}: whole code, real keys hidden', () async {
      final h = ChatHarness.create(mode: mode);
      addTearDown(h.dispose);
      // Value `chat_send` sits in the project path: a dummy, shown whole.
      File('${h.project}/.env').writeAsStringSync('OPENAI_API_KEY=chat_send\n');
      final token = newGatewayToken();
      const code = 'OPENAI_API_KEY = os.getenv("OPENAI_API_KEY")';
      await h.ready();
      await h.chat.sendComposed('guarda $code e $_antKey $_age $token');
      if (mode == AgentMode.agent) {
        await h.until(() => h.agent.calls.isNotEmpty);
      } else {
        await h.until(() => h.llm.chatSystems.isNotEmpty);
      }
      final seen = mode == AgentMode.agent
          ? h.agent.transcript
          : [...h.llm.chatSystems, ...h.llm.chatUsers].join('\n');
      expect(seen, contains(code));
      // The header the prompt carries («Project:» and «Location:»).
      expect(
        authoredContextFor(h.project, const []),
        contains('Location: ${h.project}'),
      );
      for (final s in [_antKey, _age, token]) {
        expect(seen, isNot(contains(s)));
      }
    });
  }
}
