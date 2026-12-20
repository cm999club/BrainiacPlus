import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';

/// The agent's `verify` on a project without a manifest: the detected
/// stack's check, before the bare language's.
void main() {
  late Directory ws;
  setUp(() => ws = Directory.systemTemp.createTempSync('verify_stack'));
  tearDown(() => ws.deleteSync(recursive: true));

  Future<String> verifyRuns() async {
    final ran = <String>[];
    final executor = AgentToolExecutor(
      workspaceRoot: ws.path,
      runCommand: (cmd) async {
        ran.add(cmd);
        return ProcessRunResult.ok('ok');
      },
      lockedFiles: const {},
    );
    await executor.execute(const AgentToolCall(tool: ToolType.verify));
    return ran.single;
  }

  test('Spring Boot: the Maven wrapper\'s tests — it was «./gradlew test || '
      'mvn -q test», and mvn is not installed here', () async {
    File('${ws.path}/pom.xml').writeAsStringSync(
      '<project><parent>spring-boot-starter-parent</parent></project>',
    );
    File('${ws.path}/mvnw').writeAsStringSync('#!/bin/sh');

    expect(await verifyRuns(), contains("&& sh mvnw -q test;"));
  });

  test(
    'Vite: lint and build, not «npm test» that it does not define',
    () async {
      File('${ws.path}/package.json').writeAsStringSync(
        jsonEncode({
          'devDependencies': {'vite': '7'},
          'scripts': {'dev': 'vite', 'build': 'vite build', 'lint': 'eslint .'},
        }),
      );
      Directory('${ws.path}/node_modules').createSync();

      expect(await verifyRuns(), contains('&& npm run lint && npm run build;'));
    },
  );

  group('verify runs through the timed runner', () {
    test('with verifyTimeout, so the sandbox can end the whole tree', () async {
      File('${ws.path}/pubspec.yaml').writeAsStringSync('name: x\n');
      final timed = <Duration>[];
      var plain = 0;
      final executor = AgentToolExecutor(
        workspaceRoot: ws.path,
        runCommand: (cmd) async {
          plain++;
          return ProcessRunResult.ok('ok');
        },
        timedRunCommand: (cmd, t) async {
          timed.add(t);
          return ProcessRunResult.ok('ok');
        },
        verifyTimeout: const Duration(seconds: 7),
        lockedFiles: const {},
      );
      await executor.execute(const AgentToolCall(tool: ToolType.verify));
      expect(timed, isNotEmpty);
      expect(timed.toSet(), {const Duration(seconds: 7)});
      expect(plain, 0);
    });

    test('a runner that times out ends verify with «timed out»', () async {
      File('${ws.path}/pubspec.yaml').writeAsStringSync('name: x\n');
      final executor = AgentToolExecutor(
        workspaceRoot: ws.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ok'),
        timedRunCommand: (cmd, t) async =>
            throw TimeoutException('tree killed', t),
        verifyTimeout: const Duration(seconds: 7),
        lockedFiles: const {},
      );
      final r = await executor.execute(
        const AgentToolCall(tool: ToolType.verify),
      );
      expect(r.ok, isFalse);
      expect(r.output, contains('timed out'));
    });
  });
}
