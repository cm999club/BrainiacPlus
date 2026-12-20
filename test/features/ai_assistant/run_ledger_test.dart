import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/run_ledger.dart';
import 'package:flutter_test/flutter_test.dart';

ToolResult _r(
  ToolType tool, {
  String? path,
  String? command,
  bool ok = true,
  String output = 'ok',
}) => ToolResult(
  call: AgentToolCall(tool: tool, path: path, command: command),
  ok: ok,
  output: output,
);

void main() {
  test('nothing before the first kept step: no note', () {
    final ledger = RunLedger()..record(3, [_r(ToolType.readFile, path: 'a')]);
    expect(ledger.noteBefore(3), isNull);
    expect(RunLedger().noteBefore(10), isNull);
  });

  test('files written, failed writes, reads, verify and commands', () {
    final ledger = RunLedger()
      ..record(1, [
        _r(ToolType.readFile, path: 'lib/a.dart'),
        _r(ToolType.writeFile, path: 'lib/b.dart'),
        _r(ToolType.editFile, path: 'lib/c.dart', ok: false),
      ])
      ..record(2, [
        _r(ToolType.run, command: 'flutter test', ok: false),
        _r(ToolType.verify, ok: false, output: 'lib/b.dart:3: error: x\nmore'),
      ])
      ..record(5, [_r(ToolType.writeFile, path: 'lib/late.dart')]);
    final note = ledger.noteBefore(3)!;
    expect(note, contains('files written: lib/b.dart'));
    expect(note, contains('writes that failed: lib/c.dart'));
    expect(note, contains('files read: lib/a.dart'));
    expect(note, contains('last verify: failed: lib/b.dart:3: error: x'));
    expect(note, contains('run `flutter test` FAILED'));
    expect(note, isNot(contains('late.dart')));
  });

  test('a write that later succeeds is no longer a failed write', () {
    final ledger = RunLedger()
      ..record(1, [_r(ToolType.editFile, path: 'x', ok: false)])
      ..record(2, [_r(ToolType.editFile, path: 'x')]);
    final note = ledger.noteBefore(3)!;
    expect(note, contains('files written: x'));
    expect(note, isNot(contains('failed')));
  });

  test('unchanged writes are not work', () {
    final ledger = RunLedger()
      ..record(1, [
        _r(ToolType.writeFile, path: 'x', output: 'Unchanged: same content'),
      ]);
    expect(ledger.noteBefore(2), isNull);
  });

  test('too many commands: the newest kept, the rest counted', () {
    final ledger = RunLedger();
    for (var i = 0; i < 100; i++) {
      ledger.record(i, [_r(ToolType.run, command: 'echo $i')]);
    }
    final note = ledger.noteBefore(100, maxChars: 400)!;
    expect(note.length, lessThanOrEqualTo(400));
    expect(note, contains('echo 99'));
    expect(note, isNot(contains('echo 0 ')));
    expect(note, contains('older actions not listed'));
  });
}
