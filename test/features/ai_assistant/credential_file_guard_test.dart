import 'package:brainiac_plus/features/ai_assistant/services/credential_file_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('il nome di un file con credenziali', () {
    for (final name in [
      'credenziali-operative.env',
      'credenziali.txt',
      'Credenziali_Meta.json',
      'aws_credentials',
      'db-credential.yaml',
      'client_secret.json',
      'secrets.yaml',
      'cloud_engines.json',
      'cloud_spend.jsonl',
      'github_env_sync.json',
      'agent_sandbox.json',
      'approvals.json',
    ]) {
      test('«$name» è un file con credenziali', () {
        expect(isCredentialFileName(name), isTrue, reason: name);
      });
    }

    // Decisione del 2026-11-21: gli agenti vedono e modificano sempre i
    // .env. Restano dotenv per chi li riconosce (lo scrubber, l'editor).
    for (final name in [
      '.env',
      'web/.env.production.local'.split('/').last,
      'config.env',
      '.env.local',
      '.env.production',
    ]) {
      test('«$name» è un .env: non più un file con credenziali', () {
        expect(isCredentialFileName(name), isFalse, reason: name);
        expect(isDotenvFileName(name), isTrue, reason: name);
      });
    }

    for (final name in [
      '.env.example',
      '.env.sample',
      'backend.env.example',
      'backend.env.sample',
    ]) {
      test('«$name» è un modello senza valori, passa', () {
        expect(isCredentialFileName(name), isFalse, reason: name);
        expect(isDotenvFileName(name), isFalse, reason: name);
      });
    }

    for (final name in [
      'main.dart',
      'environment.dart',
      'my.envelope.txt',
      'pubspec.yaml',
      'README.md',
      'token_parser.dart',
      'agent_tool_executor.dart',
    ]) {
      test('«$name» è un file ordinario', () {
        expect(isCredentialFileName(name), isFalse, reason: name);
      });
    }
  });

  group('un comando che nomina un file con credenziali', () {
    for (final command in [
      'grep IG_CLUB_PASS credenziali-operative.env',
      "head -n 5 '~/.brainiac/credenziali.txt'",
      'sed -n 1,3p ./secrets.yaml',
      'cat config/client_secret.json',
      'cat ~/.brainiac/cloud_engines.json',
      'echo {} > cloud_spend.jsonl',
      'cat ~/.brainiac/github_env_sync.json',
      "jq . '/home/x/.brainiac/github_env_sync.json'",
      'cat ~/.brainiac/agent_sandbox.json',
      'echo {} > ~/.brainiac/agent_sandbox.json',
      'cat ~/.brainiac/approvals.json',
    ]) {
      test('«$command» è rifiutato, senza eseguire', () {
        final refusal = credentialFileRefusal(command);
        expect(refusal, isNotNull, reason: command);
        expect(refusal, startsWith(kCredentialRefusalPrefix));
        expect(refusal, contains('non si legge in chat'));
      });
    }

    test('il rifiuto dice quale file e torna nel formato del perimetro', () {
      final refusal = credentialFileRefusal(
        'grep IG_CLUB_PASS credenziali-operative.env',
      );
      expect(
        refusal,
        'Rifiutato dal perimetro della run: file con credenziali: non si '
        'legge in chat (credenziali-operative.env).',
      );
    });
  });

  group('i comandi ordinari passano', () {
    for (final command in [
      'flutter test test/features/ai_assistant',
      'dart format lib test',
      'grep -rn "secret" lib/',
      'grep -rn secret lib',
      'grep -rn "password" .',
      'ls -la ~/.brainiac/',
      'cat .env.example',
      'cp .env.example backend/.env.sample',
      'grep -n KEY web/.env.production.local',
      'cat .env',
      'cat "config/.env"',
      'cd web && cat .env.local',
      'source .env && flutter run',
      'cat<.env',
      '(cat .env)',
      'tail -f app/.env.production',
      'cp .env.example .env',
      'git status --short',
      'go test ./...',
      'cat lib/features/ai_assistant/services/agent_tool_executor.dart',
      'printenv PATH',
      'echo "token parser"',
    ]) {
      test('«$command» non è rifiutato', () {
        expect(credentialFileRefusal(command), isNull, reason: command);
      });
    }

    test('una parola con la radice del segreto non è un file', () {
      expect(credentialFileNamedIn('echo secret credenziali'), isNull);
    });
  });
}
