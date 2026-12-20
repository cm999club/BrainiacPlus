import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late AgentToolExecutor exec;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('nav_tools');
    Directory('${dir.path}/lib/src').createSync(recursive: true);
    Directory('${dir.path}/build').createSync();
    File(
      '${dir.path}/lib/a.dart',
    ).writeAsStringSync('class HomeController {}\nvoid main() {}\n');
    File(
      '${dir.path}/lib/src/b.dart',
    ).writeAsStringSync('class OtherController {}\n');
    File(
      '${dir.path}/build/gen.dart',
    ).writeAsStringSync('class GeneratedController {}\n');
    exec = AgentToolExecutor(
      workspaceRoot: dir.path,
      runCommand: (_) async => ProcessRunResult.ok(''),
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('grep finds file:line matches and skips generated folders', () async {
    final r = await exec.execute(
      const AgentToolCall(tool: ToolType.grep, query: r'class \w+Controller'),
    );
    expect(r.ok, isTrue);
    expect(r.output, contains('lib/a.dart:1: class HomeController {}'));
    expect(r.output, contains('lib/src/b.dart:1:'));
    expect(r.output, isNot(contains('build/gen.dart')));
  });

  test('grep can be scoped, and refuses to leave the workspace', () async {
    final scoped = await exec.execute(
      const AgentToolCall(
        tool: ToolType.grep,
        query: 'Controller',
        path: 'lib/src',
      ),
    );
    expect(scoped.output, isNot(contains('lib/a.dart')));
    final escape = await exec.execute(
      const AgentToolCall(tool: ToolType.grep, query: 'x', path: '..'),
    );
    expect(escape.ok, isFalse);
  });

  test('grep on a file searches just that file', () async {
    // «Chat 1» perse un passo intero su due «No such folder» per un grep su
    // lib/game/game_screen.dart.
    final r = await exec.execute(
      const AgentToolCall(
        tool: ToolType.grep,
        query: 'Controller',
        path: 'lib/a.dart',
      ),
    );
    expect(r.ok, isTrue);
    expect(r.output, contains('lib/a.dart:1: class HomeController {}'));
    expect(r.output, isNot(contains('lib/src/b.dart')));
    expect(r.output, isNot(contains('No such folder')));
  });

  test('list_dir shows folders and files, marking skipped ones', () async {
    final r = await exec.execute(
      const AgentToolCall(tool: ToolType.listDir, path: '.'),
    );
    expect(r.output, contains('lib/'));
    expect(r.output, contains('build/  (skipped)'));
  });

  test('tool names resolve', () {
    expect(AgentToolCall.typeFromName('grep'), ToolType.grep);
    expect(AgentToolCall.typeFromName('list_dir'), ToolType.listDir);
  });
}
