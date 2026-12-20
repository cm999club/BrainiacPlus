// Review of 31e8935a, cks-5: grep ran scrubSecrets on every hit, whose named
// rules hide any value after `token`, `password`, `api_key` or a KEY name,
// so grep showed type annotations, empty values, getenv calls and prose
// as placeholders, and an edit_file with old_text copied from them failed.
// scrubSecretsInCode keeps the named rules for values that may be secrets.
import 'package:brainiac_plus/features/ai_assistant/vault/vault_privacy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('code that names a token or a key stays as written', () {
    for (final line in [
      '  token: string',
      '  password: ""',
      'interface Auth { token: string; apiKey: string }',
      'client = OpenAI(api_key=OPENAI_API_KEY, base_url=BASE_URL)',
      'OPENAI_API_KEY = os.getenv("OPENAI_API_KEY")',
      '      OPENAI_API_KEY: \${OPENAI_API_KEY}',
      'const headers = { Authorization: `Bearer \${token}` };',
      'api_key = settings.api_key',
      'Passo 2: OPENAI_API_KEY = la chiave del progetto',
      'nota: valore da chiedere al team',
    ]) {
      expect(scrubSecretsInCode(line), line, reason: line);
    }
  });

  test('a literal that may be a secret is still hidden', () {
    for (final (line, secret) in [
      ('password = "hunter2"', 'hunter2'),
      ("token: 'a1b2c3d4e5'", 'a1b2c3d4e5'),
      ('DB_PASSWORD=s3cr3tpass', 's3cr3tpass'),
      ('Authorization: Bearer abc123def456ghi', 'abc123def456ghi'),
      ('la password è S3cretPw', 'S3cretPw'),
      (
        'const k = "9f3a7c2e1b4d8f6a0c5e7b9d2f4a6c8e";',
        '9f3a7c2e1b4d8f6a0c5e7b9d2f4a6c8e',
      ),
      ('key = "sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123"', 'sk-ant-api03'),
    ]) {
      final out = scrubSecretsInCode(line);
      expect(out, isNot(contains(secret)), reason: line);
      expect(out, contains(secretPlaceholder), reason: line);
    }
  });

  test('scrubbing twice changes nothing', () {
    const line = 'password = "hunter2"; token: string';
    final once = scrubSecretsInCode(line);
    expect(scrubSecretsInCode(once), once);
    expect(once, contains('token: string'));
  });
}
