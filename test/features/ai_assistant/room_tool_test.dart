import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart'
    show isChangingTool;
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/room_tool.dart';
import 'package:flutter_test/flutter_test.dart';

class _Desk implements RoomDesk {
  final proposed = <({String ops, String rationale, String model})>[];
  bool accept = true;

  @override
  Future<String> describe() async => 'Room «Principale».';

  @override
  Future<({bool ok, String text})> propose({
    required String opsJson,
    required String rationale,
    required String model,
  }) async {
    proposed.add((ops: opsJson, rationale: rationale, model: model));
    return (ok: accept, text: accept ? 'Proposal saved.' : 'Not saved: x');
  }
}

void main() {
  late Directory ws;
  setUp(() => ws = Directory.systemTemp.createTempSync('room_tool_ws_'));
  tearDown(() => ws.deleteSync(recursive: true));

  AgentToolExecutor executor({_Desk? desk, bool readOnly = false}) =>
      AgentToolExecutor(
        workspaceRoot: ws.path,
        policy: ExecutionPolicy.forProject(ws.path, attended: true),
        readOnly: readOnly,
        runCommand: (_) async => const ProcessRunResult.ok(''),
        roomDesk: desk,
        roomModelLabel: 'llamacpp · qwen',
      );

  AgentToolCall call(String action, {String? content, String? reason}) =>
      AgentToolCall(
        tool: ToolType.room,
        action: action,
        content: content,
        reason: reason,
      );

  test('the name maps both ways', () {
    expect(AgentToolCall.typeFromName('workspace3d'), ToolType.room);
    expect(AgentToolCall.nameOf(ToolType.room), 'workspace3d');
  });

  test('offered only where the run has the room', () {
    bool offered({required bool room}) => AgentToolSchemas.forRun(
      CodeMapFeatures.shipped,
      sandbox: false,
      room: room,
    ).any((t) => (t['function'] as Map)['name'] == 'workspace3d');
    expect(offered(room: true), isTrue);
    expect(offered(room: false), isFalse);
  });

  test('it is bookkeeping: nothing changes until the person accepts', () {
    expect(capabilityOfCall(call('propose')), CapabilityClass.bookkeeping);
    expect(isChangingTool(ToolType.room), isTrue);
  });

  test('without the room the tool refuses and says why', () async {
    final out = await executor().execute(call('describe'));
    expect(out.ok, isFalse);
    expect(out.output, contains('only reachable from the chat'));
  });

  test('describe returns the room', () async {
    final out = await executor(desk: _Desk()).execute(call('describe'));
    expect(out.ok, isTrue);
    expect(out.output, 'Room «Principale».');
  });

  test('propose hands ops, reason and the run\'s model to the room, in '
      'plan mode too', () async {
    for (final readOnly in [false, true]) {
      final desk = _Desk();
      final out = await executor(desk: desk, readOnly: readOnly).execute(
        call('propose', content: ' [{"op":"add","id":"a"}] ', reason: ' Why '),
      );
      expect(out.ok, isTrue, reason: out.output);
      expect(desk.proposed.single, (
        ops: '[{"op":"add","id":"a"}]',
        rationale: 'Why',
        model: 'llamacpp · qwen',
      ));
    }
  });

  test('a refusal of the room comes back as a failure', () async {
    final desk = _Desk()..accept = false;
    final out = await executor(
      desk: desk,
    ).execute(call('propose', content: '[]'));
    expect(out.ok, isFalse);
    expect(out.output, 'Not saved: x');
  });

  test('propose without ops, and an unknown action', () async {
    final desk = _Desk();
    final empty = await executor(desk: desk).execute(call('propose'));
    expect(empty.ok, isFalse);
    expect(empty.output, contains('Missing "content"'));
    final odd = await executor(desk: desk).execute(call('paint'));
    expect(odd.ok, isFalse);
    expect(odd.output, contains('Unknown workspace3d action'));
    expect(desk.proposed, isEmpty);
  });
}
