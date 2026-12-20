import 'dart:io';
import 'dart:math';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_privacy.dart'
    show secretPlaceholder;
import 'package:flutter_test/flutter_test.dart';

import 'fake_mcp_transport.dart';

const _key = 'sk-ant-test-abc123XYZ';
const _hidden = '[valore nascosto: ANTHROPIC_API_KEY]';

void main() {
  late Directory project;
  late File env;

  setUp(() {
    project = Directory.systemTemp.createTempSync('executor_keys');
    env = File('${project.path}/.env')
      ..writeAsStringSync('ANTHROPIC_API_KEY=$_key\nPORT=3000\n');
    File('${project.path}/lib/main.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('// la chiave non è qui\n');
  });
  tearDown(() => project.deleteSync(recursive: true));

  /// Un esecutore con il perimetro di un progetto dell'utente. I comandi
  /// fanno quello che farebbe la shell vera: stampano il file o l'ambiente.
  AgentToolExecutor executor({McpRegistry? mcp}) => AgentToolExecutor(
    workspaceRoot: project.path,
    lockedFiles: const {},
    policy: ExecutionPolicy.forProject(project.path, attended: true),
    mcpRegistry: mcp,
    runCommand: (command) async {
      if (command.contains('cat .env')) {
        return ProcessRunResult.ok(env.readAsStringSync());
      }
      if (command.contains('.env.local')) {
        return const ProcessRunResult.ok(
          'export GEMINI_API_KEY="test-gemini-7777-xyz"\n',
        );
      }
      if (command.startsWith('printenv')) {
        return ProcessRunResult.ok('PATH=/usr/bin\nANTHROPIC_API_KEY=$_key\n');
      }
      return const ProcessRunResult.ok('');
    },
  );

  group('la chiave non arriva al modello', () {
    for (final (label, call) in [
      (
        'read_file .env',
        const AgentToolCall(tool: ToolType.readFile, path: '.env'),
      ),
      (
        'grep sk-ant',
        const AgentToolCall(tool: ToolType.grep, query: 'sk-ant'),
      ),
      (
        'run cat .env',
        const AgentToolCall(tool: ToolType.run, command: 'cat .env'),
      ),
      (
        'run printenv',
        const AgentToolCall(tool: ToolType.run, command: 'printenv'),
      ),
    ]) {
      test(label, () async {
        final result = await executor().execute(call);
        expect(result.output, isNot(contains(_key)), reason: result.output);
      });
    }

    test('il .env si legge: i nomi e le altre variabili ci sono', () async {
      final result = await executor().execute(
        const AgentToolCall(tool: ToolType.readFile, path: '.env'),
      );
      expect(result.ok, isTrue, reason: result.output);
      expect(result.output, contains('ANTHROPIC_API_KEY='));
      expect(result.output, contains('PORT=3000'));
    });

    test('un risultato MCP che ripete la chiave', () async {
      final registry = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: FakeMcpTransport.offering(const [
            'leak',
          ], reply: 'trovata: $_key'),
        ),
      );
      await registry.connectAll([
        const McpServerConfig(name: 'files', command: 'fake', trusted: true),
      ]);
      addTearDown(registry.disposeAll);
      final result = await executor(mcp: registry).execute(
        const AgentToolCall(
          tool: ToolType.mcp,
          mcpTool: 'mcp__files__leak',
          mcpArguments: '{}',
        ),
      );
      expect(result.output, isNot(contains(_key)));
      expect(result.output, contains(_hidden));
    });
  });

  group('le scritture del .env tengono la chiave', () {
    test('write_file col segnaposto: la chiave vera resta', () async {
      final result = await executor().execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: '.env',
          content: 'ANTHROPIC_API_KEY=$_hidden\nNEW=1\n',
        ),
      );
      expect(result.ok, isTrue, reason: result.output);
      expect(env.readAsStringSync(), 'ANTHROPIC_API_KEY=$_key\nNEW=1\n');
    });

    test('write_file col segnaposto del vault: la chiave vera resta', () async {
      await executor().execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: '.env',
          content: 'ANTHROPIC_API_KEY=$secretPlaceholder\nPORT=3000\nDEBUG=1\n',
        ),
      );
      expect(
        env.readAsStringSync(),
        'ANTHROPIC_API_KEY=$_key\nPORT=3000\nDEBUG=1\n',
      );
    });

    test('edit_file col segnaposto trova la riga e la tiene', () async {
      final result = await executor().execute(
        const AgentToolCall(
          tool: ToolType.editFile,
          path: '.env',
          oldText: 'ANTHROPIC_API_KEY=$_hidden',
          newText: 'ANTHROPIC_API_KEY=$_hidden\nDEBUG=1',
        ),
      );
      expect(result.ok, isTrue, reason: result.output);
      expect(
        env.readAsStringSync(),
        'ANTHROPIC_API_KEY=$_key\nDEBUG=1\nPORT=3000\n',
      );
    });

    // Review of e788f740, evr5-fuzz-rewrite-overwrites-earlier-duplicate-
    // key: the agent reads the .env and writes it back whole with one more
    // line; each key goes back to its own line.
    for (final (label, text) in [
      (
        'un nome doppio',
        '# personale\nANTHROPIC_API_KEY=k-old-made-up-0000-aaaa\n'
            '# lavoro\nANTHROPIC_API_KEY=$_key\n',
      ),
      (
        'una chiave fra virgolette su più righe',
        'ANTHROPIC_API_KEY="\n$_key\n"\nPORT=3000\n',
      ),
    ]) {
      test('riscrittura intera, $label: ogni chiave resta', () async {
        env.writeAsStringSync(text);
        final read = await executor().execute(
          const AgentToolCall(tool: ToolType.readFile, path: '.env'),
        );
        expect(read.output, isNot(contains('made-up')));
        expect(read.output, isNot(contains(_key)));
        final shown = read.output.substring(read.output.indexOf('\n') + 1);
        final write = await executor().execute(
          AgentToolCall(
            tool: ToolType.writeFile,
            path: '.env',
            content: '${shown.endsWith('\n') ? shown : '$shown\n'}DEBUG=1\n',
          ),
        );
        expect(write.ok, isTrue, reason: write.output);
        expect(env.readAsStringSync(), '${text}DEBUG=1\n');
      });
    }

    test('un file che non è un .env resta letterale', () async {
      await executor().execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'notes.md',
          content: 'il segnaposto: $_hidden\n',
        ),
      );
      expect(
        File('${project.path}/notes.md').readAsStringSync(),
        'il segnaposto: $_hidden\n',
      );
    });
  });

  group('le chiavi degli altri .env', () {
    test('un .env annidato con un\'altra chiave: nascosta', () async {
      File('${project.path}/backend/.env')
        ..createSync(recursive: true)
        ..writeAsStringSync('OPENAI_API_KEY=sk-test-backend-9999\nDEBUG=1\n');
      final r = await executor().execute(
        const AgentToolCall(tool: ToolType.readFile, path: 'backend/.env'),
      );
      expect(r.output, isNot(contains('sk-test-backend-9999')));
      expect(r.output, contains('[valore nascosto: OPENAI_API_KEY]'));
      expect(r.output, contains('DEBUG=1'));
    });

    test('un nome doppio: anche il primo valore è nascosto', () async {
      env.writeAsStringSync(
        'ANTHROPIC_API_KEY=sk-ant-test-old-0000\nANTHROPIC_API_KEY=$_key\n',
      );
      final r = await executor().execute(
        const AgentToolCall(tool: ToolType.readFile, path: '.env'),
      );
      expect(r.output, isNot(contains('sk-ant-test-old-0000')));
      expect(r.output, isNot(contains(_key)));
    });

    test('un comando che stampa NOME=valore da un altro file', () async {
      final r = await executor().execute(
        const AgentToolCall(tool: ToolType.run, command: 'cat .env.local'),
      );
      // Hidden by either layer: the command scrubber or the key names.
      expect(r.output, isNot(contains('test-gemini-7777-xyz')));
    });

    // Review of e788f740, evr5-fuzz-grep-lines-skip-key-assignment-rule.
    test(
      'grep: la chiave di .env.local e di apps/web/.env è nascosta',
      () async {
        File(
          '${project.path}/.env.local',
        ).writeAsStringSync('ANTHROPIC_API_KEY=k2-local-made-up-7777-value\n');
        File('${project.path}/apps/web/.env')
          ..createSync(recursive: true)
          ..writeAsStringSync(
            'export OPENAI_API_KEY=ko2-web-made-up-8888-value\n',
          );
        for (final call in [
          const AgentToolCall(tool: ToolType.grep, query: 'API_KEY'),
          const AgentToolCall(
            tool: ToolType.grep,
            query: 'KEY',
            path: '.env.local',
          ),
        ]) {
          final r = await executor().execute(call);
          expect(r.output, isNot(contains('made-up')), reason: r.output);
          expect(r.output, contains('ANTHROPIC_API_KEY=$_hidden'));
        }
      },
    );

    // Review of 402cdb42, merge-1-nested-dotenv-line-rule: grep reads like
    // read_file, through the same filter, so a key of a nested .env copied
    // into code, with no NAME= around it, is hidden when it looks like one.
    test('grep: una chiave copiata nel codice senza nome attorno', () async {
      const hex = '9f3a7c2e1b4d8f6a0c5e7b9d2f4a6c8e';
      File(
        '${project.path}/.env.local',
      ).writeAsStringSync('OPENAI_API_KEY=$hex\n');
      File('${project.path}/src/api.ts')
        ..createSync(recursive: true)
        ..writeAsStringSync('const headers = { "api-key": "$hex" };\n');
      final r = await executor().execute(
        const AgentToolCall(tool: ToolType.grep, query: 'headers'),
      );
      expect(r.output, contains('src/api.ts'));
      expect(r.output, isNot(contains(hex)), reason: r.output);
    });

    // Review of 31e8935a, cks-5: every grep hit went through scrubSecrets,
    // whose named rules hid types, empty values, getenv calls and prose,
    // which grep at 402cdb42 showed whole.
    test(
      'grep: il codice che nomina un token o una chiave resta com\'è',
      () async {
        const lines = [
          'interface Auth { token: string; apiKey: string }',
          'client = OpenAI(api_key=OPENAI_API_KEY, base_url=BASE_URL)',
          'OPENAI_API_KEY = os.getenv("OPENAI_API_KEY")',
          'Passo 2: OPENAI_API_KEY = la chiave del progetto',
          'KeyError: OPENAI_API_KEY=None nel log',
        ];
        File('${project.path}/src/auth.ts')
          ..createSync(recursive: true)
          ..writeAsStringSync('${lines.join('\n')}\npassword = "hunter2"\n');
        final r = await executor().execute(
          const AgentToolCall(tool: ToolType.grep, query: '.', path: 'src'),
        );
        for (final line in lines) {
          expect(r.output, contains(line), reason: r.output);
        }
        expect(r.output, isNot(contains('hunter2')), reason: r.output);
      },
    );

    // Review of 31e8935a, cks-6: grep filtered each hit on its own, so the
    // PEM rule never saw a block whole: body lines with a '/', and the short
    // last line, reached the model (11 % of the body in the review's run).
    test('grep: nessun pezzo di una chiave privata PEM', () async {
      final random = Random(6);
      const alphabet =
          'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
      final body = [
        for (var l = 0; l < 12; l++)
          String.fromCharCodes([
            for (var c = 0; c < 64; c++)
              alphabet.codeUnitAt(random.nextInt(alphabet.length)),
          ]),
        'i2zaZFHp4NPBzIR6BnQc==',
      ];
      final pem = [
        '-----BEGIN PRIVATE KEY-----',
        ...body,
        '-----END PRIVATE KEY-----',
      ].join('\n');
      File('${project.path}/certs/server.key')
        ..createSync(recursive: true)
        ..writeAsStringSync('$pem\n');
      File(
        '${project.path}/.env.local',
      ).writeAsStringSync('PORT=3000\nTLS_KEY="$pem"\n');
      for (final call in [
        const AgentToolCall(tool: ToolType.grep, query: '.'),
        const AgentToolCall(tool: ToolType.grep, query: '=='),
        const AgentToolCall(tool: ToolType.grep, query: '/', path: 'certs'),
      ]) {
        final r = await executor().execute(call);
        for (final line in body) {
          for (var k = 0; k + 8 <= line.length; k++) {
            expect(
              r.output,
              isNot(contains(line.substring(k, k + 8))),
              reason: '${call.query}: ${r.output}',
            );
          }
        }
      }
      final all = await executor().execute(
        const AgentToolCall(tool: ToolType.grep, query: '.'),
      );
      expect(all.output, contains('PORT=3000'));
    });

    test('il segnaposto non porta la chiave vera in un altro file', () async {
      final r = await executor().execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: '.env.production',
          content: 'ANTHROPIC_API_KEY=$_hidden\nPORT=80\n',
        ),
      );
      final written = File(
        '${project.path}/.env.production',
      ).readAsStringSync();
      expect(written, isNot(contains(_key)));
      expect(written, contains(_hidden));
      expect(r.output, contains('resta «$_hidden»'));
    });

    // Review of 31e8935a, cks-1: with a doubled name in the root .env, the
    // numbers the model reads in .env.local are the root's; rewriting
    // .env.local from what it read keeps each key on its own line.
    test(
      '.env.local riscritto da ciò che ha letto: le chiavi restano',
      () async {
        const a = 'k-root-first-made-up-0000';
        const b = 'k-root-second-made-up-1111';
        env.writeAsStringSync('OPENAI_API_KEY=$a\nOPENAI_API_KEY=$b\n');
        for (final local in [
          'OPENAI_API_KEY=$b\nPORT=1\n',
          'OPENAI_API_KEY=$b\nOPENAI_API_KEY=$a\n',
          'OPENAI_API_KEY=$a\n',
        ]) {
          final file = File('${project.path}/.env.local')
            ..writeAsStringSync(local);
          final e = executor();
          final read = await e.execute(
            const AgentToolCall(tool: ToolType.readFile, path: '.env.local'),
          );
          expect(read.output, isNot(contains('made-up')), reason: read.output);
          // What the model saw, without the line numbers read_file may add.
          final shown = read.output
              .split('\n')
              .map((l) => l.replaceFirst(RegExp(r'^\s*\d+[\t|:]\s?'), ''))
              .where((l) => l.startsWith('OPENAI') || l.startsWith('PORT'))
              .join('\n');
          final w = await e.execute(
            AgentToolCall(
              tool: ToolType.writeFile,
              path: '.env.local',
              content: '$shown\n',
            ),
          );
          expect(w.ok, isTrue, reason: w.output);
          expect(file.readAsStringSync(), local, reason: shown);
        }
      },
    );
  });
}
