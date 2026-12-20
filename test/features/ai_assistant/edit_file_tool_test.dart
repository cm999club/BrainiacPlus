import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart'
    show NativeToolCall;
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('edit_file'));
  tearDown(() => dir.deleteSync(recursive: true));

  AgentToolExecutor executor({bool readOnly = false}) => AgentToolExecutor(
    workspaceRoot: dir.path,
    runCommand: (_) async => ProcessRunResult.ok(''),
    readOnly: readOnly,
  );

  AgentToolCall edit(String path, String oldText, String newText) =>
      AgentToolCall(
        tool: ToolType.editFile,
        path: path,
        oldText: oldText,
        newText: newText,
      );

  File file(String name, String body) =>
      File('${dir.path}/$name')..writeAsStringSync(body);

  test('replaces the one exact passage and leaves the rest intact', () async {
    final f = file('a.dart', 'void a() {}\nvoid b() {}\nvoid c() {}\n');
    final r = await executor().execute(
      edit('a.dart', 'void b() {}', 'void b() => 1;'),
    );
    expect(r.ok, isTrue);
    expect(f.readAsStringSync(), 'void a() {}\nvoid b() => 1;\nvoid c() {}\n');
  });

  test('an edit that leaves the file as it was writes nothing, and says '
      'so', () async {
    final f = file('a.dart', 'x();\n');
    final past = DateTime(2020);
    f.setLastModifiedSync(past);

    final r = await executor().execute(edit('a.dart', 'x();', 'x();'));

    expect(r.ok, isTrue);
    expect(r.output, startsWith(ToolResult.unchangedPrefix));
    expect(f.lastModifiedSync(), past);
  });

  test('not found and ambiguous matches are refused with what to do', () async {
    final f = file('a.dart', 'x();\nx();\n');
    final missing = await executor().execute(edit('a.dart', 'y();', 'z();'));
    expect(missing.ok, isFalse);
    expect(missing.output, contains('read_file'));
    final twice = await executor().execute(edit('a.dart', 'x();', 'z();'));
    expect(twice.ok, isFalse);
    expect(twice.output, contains('2 times'));
    expect(f.readAsStringSync(), 'x();\nx();\n');
  });

  test('plan mode and protected files never touch disk', () async {
    final f = file('a.dart', 'old');
    final plan = await executor(
      readOnly: true,
    ).execute(edit('a.dart', 'old', 'new'));
    expect(plan.output, startsWith('PLAN'));
    expect(f.readAsStringSync(), 'old');

    Directory('${dir.path}/lib').createSync();
    file('lib/main.dart', 'main');
    final locked = await executor().execute(edit('lib/main.dart', 'main', 'x'));
    expect(locked.ok, isFalse);
    expect(locked.output, contains('protected'));
  });

  test(
    'a missing file points to write_file; escaping the workspace is refused',
    () async {
      final missing = await executor().execute(edit('nope.dart', 'a', 'b'));
      expect(missing.output, contains('write_file'));
      final escape = await executor().execute(edit('../x.dart', 'a', 'b'));
      expect(escape.output, contains('outside the workspace'));
    },
  );

  test('native and fenced calls carry old_text/new_text', () {
    final parser = ToolCallParser();
    final native = parser.parseNative([
      const NativeToolCall(
        id: '1',
        name: 'edit_file',
        arguments: '{"path":"a.dart","old_text":"x","new_text":"y"}',
      ),
    ]).single;
    expect(native.tool, ToolType.editFile);
    expect(native.oldText, 'x');
    expect(native.newText, 'y');
    expect(
      AgentToolSchemas.all.any((t) => t['function']['name'] == 'edit_file'),
      isTrue,
    );
  });
}
