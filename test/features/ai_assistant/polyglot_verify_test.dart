import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_step_feed.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_result_format.dart';
import 'package:brainiac_plus/features/ai_assistant/services/verify_facts.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory ws;
  setUp(() => ws = Directory.systemTemp.createTempSync('polyglot'));
  tearDown(() => ws.deleteSync(recursive: true));

  test(
    'a creative project says what exports/ holds, and never «passed»',
    () async {
      Directory('${ws.path}/.brainiac').createSync();
      File('${ws.path}/.brainiac/project.json').writeAsStringSync(
        '{"schema": 1, "type": "creative", "recipe": "creative.brand", '
        '"kind": "generic", "shape": "none"}',
      );
      Directory('${ws.path}/exports').createSync();
      File('${ws.path}/exports/.gitkeep').createSync();
      final executor = AgentToolExecutor(
        workspaceRoot: ws.path,
        runCommand: (_) async => const ProcessRunResult.ok('ok'),
        lockedFiles: const {},
      );
      const call = AgentToolCall(tool: ToolType.verify);
      final empty = await executor.verify(call);
      expect(empty.output, contains(nothingDeliveredLine));
      expect(classifyVerify(empty).kind, VerifyKind.noGate);
      final said = agentStepMessage(
        AgentStep(assistantText: '', results: [empty]),
      ).content;
      expect(said, isNot(contains('passed')));
      expect(splitToolResults(said).$2.single.tool, ToolType.verify);

      File('${ws.path}/exports/poster.pdf').createSync();
      final made = await executor.verify(call);
      expect(made.output, contains('exports/ holds: poster.pdf.'));
      expect(made.output, isNot(contains(nothingDeliveredLine)));
    },
  );

  group('verify routes to the project kind toolchain', () {
    Future<(String?, ToolResult)> verifyIn(
      String marker,
      String content, {
      ProcessRunResult runnerReply = const ProcessRunResult.ok('ok'),
    }) async {
      File('${ws.path}/$marker').writeAsStringSync(content);
      String? captured;
      final executor = AgentToolExecutor(
        workspaceRoot: ws.path,
        runCommand: (cmd) async {
          captured = cmd;
          return runnerReply;
        },
        lockedFiles: const {},
      );
      final result = await executor.verify(
        const AgentToolCall(tool: ToolType.verify),
      );
      return (captured, result);
    }

    test(
      'go project runs go vet + go test, e il verdetto è l\'uscita',
      () async {
        final (cmd, result) = await verifyIn('go.mod', 'module x\n');
        expect(cmd, contains('go vet ./...'));
        expect(cmd, contains('go test ./...'));
        // Il marcatore VERIFY_OK non serve più: il gate esce con un codice.
        expect(cmd, isNot(contains('VERIFY_OK')));
        expect(result.ok, isTrue);
        expect(result.output, contains('GO'));
      },
    );

    test('python project gates on pytest e fallisce sull\'uscita', () async {
      final (cmd, result) = await verifyIn(
        'requirements.txt',
        'requests\n',
        runnerReply: const ProcessRunResult.failed('2 failed'),
      );
      expect(cmd, contains('pytest'));
      expect(result.ok, isFalse);
      expect(result.output, contains('FAILED'));
      expect(result.output, contains('exit 1'));
    });

    test('un gate che stampa «error» ma esce 0 non è un fallimento', () async {
      // Il caso che l'euristica a sottostringhe sbagliava: un output che
      // nomina un errore gestito, o un pacchetto che si chiama
      // «exception_templates», non è un verdetto.
      final (_, result) = await verifyIn(
        'go.mod',
        'module x\n',
        runnerReply: const ProcessRunResult.ok(
          'ok: recovered from error: retrying\nPASS',
        ),
      );
      expect(result.ok, isTrue);
    });

    test('asm project uses the build (nasm) as its gate', () async {
      final (cmd, result) = await verifyIn('hello.asm', 'section .text\n');
      expect(cmd, contains('nasm -f elf64'));
      expect(result.ok, isTrue);
    });
  });

  group('scanner recognizes every toolchain', () {
    test('one project per marker, each with its kind', () async {
      void mk(String folder, String marker, [String content = 'x']) {
        Directory('${ws.path}/$folder').createSync();
        File('${ws.path}/$folder/$marker').writeAsStringSync(content);
      }

      mk('app_flutter', 'pubspec.yaml', 'name: a\ndependencies:\n  flutter:\n');
      mk('api_node', 'package.json', '{"name":"api","description":"REST"}');
      mk('svc_java', 'pom.xml');
      mk('ml_python', 'pyproject.toml');
      mk('engine_cpp', 'CMakeLists.txt');
      mk('boot_asm', 'hello.asm');
      mk('srv_go', 'go.mod');
      mk('not_a_project', 'notes.txt');

      final projects = await WorkspaceScanner(ws.path).scan();
      final byName = {for (final p in projects) p.name: p.kind};
      expect(byName, {
        'app_flutter': ProjectKind.flutter,
        'api_node': ProjectKind.node,
        'svc_java': ProjectKind.java,
        'ml_python': ProjectKind.python,
        'engine_cpp': ProjectKind.cpp,
        'boot_asm': ProjectKind.asm,
        'srv_go': ProjectKind.go,
      });
      // node description comes from package.json.
      expect(
        projects.firstWhere((p) => p.name == 'api_node').description,
        'REST',
      );
    });
  });
}
